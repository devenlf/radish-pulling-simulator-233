-- 榴弹器 / 爆炸萝卜 / 丰收冲击的爆炸与发射表现、榴弹器充能进度（2026-12-07，233 / TapTap 共用）。
-- 只做表现：不改拔出力、冷却、弹道、萝卜状态和奖励。弹体逻辑位置仍由 World 计算，这里只挪显示用的节点。
--
-- 两端都能跑的手段：基础几何体 + PBRNoTexture / PBRNoTextureAlpha / NoTextureUnlit（233 着色器映射里已有），
-- 没有粒子系统和真实点光源（手机 H5 每多一盏点光，范围内物体都要多画一遍）。
-- 预算：同时最多 4 个爆炸（再来就回收最早的）；碎块 / 火星 / 烟点共用 40 个节点，不占拔萝卜土渣的 35 个额度；
-- 前一个爆炸还没散（0.5 秒内）时，新爆炸自动减量。节点在建田时一次建好，并预热渲染一帧（避免第一次爆炸现编着色器卡顿）。
--
-- 爆炸时间线（秒）：闪光 0–0.16 · 光晕 0–0.34 · 冲击波环 0–0.42（大小 = 真实爆炸半径）· 泥土 / 草叶 / 火星 0–1.2 ·
-- 尘土烟 0.03–1.05 · 地面先亮后变焦土印，2.8 秒淡出 · 近处镜头轻抖（跟随“工具摆动”设置，舒适模式关闭）· 爆炸声。
-- 发射：后坐、炮口闪光和小烟团、发射声；弹体变亮略大、从炮口飞出（0.14 秒内并回逻辑位置）、沿途留淡烟拖尾。
-- 充能：发射后到冷却结束，操作按钮变暗、外圈走进度，按钮小字“充能中”；准星下方细进度条；充满时闪一下。
local B={};B.__index=B

local SLOTS,PARTICLE_CAP,TRAIL_CAP=4,40,30
local FLASH,HALO,RING,SMOKE,SCORCH_HOLD,SCORCH_END=.17,.28,.42,1.3,1.8,2.8
local styles={
    shell ={core={1,.42,.045},halo={1,.22,.009},ring={1,.62,.19},glow={1,.26,.018},smoke={.33,.22,.13},scorch=true,
        clods=12,grass=2,sparks=6,puffs=3,flash=1,shake=.035,boom=1,pitch=1},
    carrot={core={1,.30,.025},halo={1,.12,.005},ring={1,.40,.10},glow={1,.16,.007},smoke={.26,.16,.09},scorch=true,
        clods=14,grass=3,sparks=8,puffs=3,flash=1.25,shake=.06,boom=1.15,pitch=.86},
    -- 丰收冲击：补给自己已经有彩色碎片和紫色冲击环，这里不再加环、不留焦土印
    pulse ={core={.80,.55,1},halo={.55,.26,1},glow={.58,.30,1},smoke={.76,.67,.87},scorch=false,
        clods=12,grass=3,sparks=8,puffs=3,flash=1.1,shake=.03,boom=.85,pitch=1.18},
}
B.styles=styles

local function clamp(v,a,b) return math.max(a,math.min(b,v)) end
local function easeOut(t) return 1-(1-t)^3 end
local function lerp(a,b,t) return a+(b-a)*t end
-- 颜色都是线性值（UrhoX / 233 着色器都按线性色处理，直接写 sRGB 的值看起来会发白）
local SCORCH={.051,.023,.009}

local function material(tech,color,alpha,emissive)
    local m=Material:new();m:SetTechnique(0,cache:GetResource('Technique',tech))
    m:SetShaderParameter('MatDiffColor',Variant(Color(color[1],color[2],color[3],alpha or 1)))
    if emissive then m:SetShaderParameter('MatEmissiveColor',Variant(Color(color[1]*emissive,color[2]*emissive,color[3]*emissive))) end
    m:SetShaderParameter('Roughness',Variant(1));m:SetShaderParameter('Metallic',Variant(0))
    return m
end
local PBR,ALPHA,UNLIT='Techniques/PBR/PBRNoTexture.xml','Techniques/PBR/PBRNoTextureAlpha.xml','Techniques/NoTextureUnlit.xml'
local function setColor(m,c,a,emissive)
    m:SetShaderParameter('MatDiffColor',Variant(Color(c[1],c[2],c[3],a)))
    if emissive then m:SetShaderParameter('MatEmissiveColor',Variant(Color(c[1]*emissive,c[2]*emissive,c[3]*emissive))) end
end

local particleShape={clod='Box',clod2='Sphere',grass='Box',spark='Sphere',puff='Sphere'}
function B.new(world)
    local self=setmetatable({w=world,time=0,slots={},free={},active={},count=0,shells=setmetatable({},{__mode='k'}),
        recoil=0,shakeT=0,shakeAmp=0,readyFlash=0,charging=false,chargeTotal=0,sourceIndex=1},B)
    self.root=world.root:CreateChild('BlastFX')
    local function solid(c) return material(PBR,c) end
    self.mats={
        core=material(UNLIT,{1,.76,.19}),spark=material(UNLIT,{1,.62,.12}),muzzle=material(ALPHA,{1,.31,.021},.85,1.3),
        shell=material(PBR,{1,.19,.007},1,.8),puff=material(ALPHA,{.67,.60,.50},.30,.12),
        clod=solid({.16,.065,.021}),clod2=solid({.33,.14,.045}),grass=solid({.18,.43,.034}),
    }
    for i=1,SLOTS do
        local s={index=i,active=false,mats={core=material(PBR,{1,.5,.06},1,1),halo=material(ALPHA,{1,.5,.1},0,1),ring=material(ALPHA,{1,.8,.45},0,1),
            disk=material(ALPHA,{1,.55,.12},0,1),smoke=material(ALPHA,{.5,.4,.3},0,.05)}}
        s.core=self:node('BlastCore','Sphere',s.mats.core)
        s.halo=self:node('BlastHalo','Sphere',s.mats.halo)
        s.ring=self:node('BlastWave','Torus',s.mats.ring)
        s.disk=self:node('BlastScorch','Cylinder',s.mats.disk)
        s.smoke={}
        for j=1,3 do s.smoke[j]={node=self:node('BlastSmoke','Sphere',s.mats.smoke)} end
        self.slots[i]=s
    end
    self.muzzleNode=self:node('MuzzleFlash','Sphere',self.mats.muzzle)
    self.muzzleCore=self:node('MuzzleCore','Sphere',self.mats.core)
    self.sources={}
    for i=1,3 do self.sources[i]=self.root:CreateChild('BlastAudio'):CreateComponent('SoundSource') end
    self.sounds={boom=cache:GetResource('Sound','audio/blast_boom.wav'),launch=cache:GetResource('Sound','audio/blast_launch.wav')}
    -- 上一个世界（换田 / 重开）结束时如果正在抖动，把镜头放回原位
    if B.cameraBase and world.player and world.player.cameraNode then world.player.cameraNode.position=B.cameraBase end
    self:prewarm()
    return self
end
-- 碎块池一次建好；所有特效节点在镜头前缩成看不见的大小渲染一帧，让各材质的着色器在建田时就编好
local POOL={clod=10,clod2=10,grass=4,spark=10,puff=8}
function B:prewarm()
    local warm={}
    for kind,n in pairs(POOL) do
        local pool=self.free[kind] or {};self.free[kind]=pool
        for _=1,n do pool[#pool+1]=self:node('BlastBit',particleShape[kind],self.mats[kind]) end
        warm[#warm+1]=pool[1]
    end
    for _,s in ipairs(self.slots) do
        for _,n in ipairs({s.core,s.halo,s.ring,s.disk,s.smoke[1].node}) do warm[#warm+1]=n end
        setColor(s.mats.halo,{1,.5,.1},.01,1);setColor(s.mats.ring,{1,.8,.45},.01,1)
        setColor(s.mats.disk,{1,.55,.12},.01,1);setColor(s.mats.smoke,{.5,.4,.3},.01,.05)
    end
    warm[#warm+1]=self.muzzleNode;warm[#warm+1]=self.muzzleCore
    local cam=self.w.player and self.w.player.cameraNode
    if not cam then return end
    local at=cam:LocalToWorld(Vector3(0,0,1.5))
    for _,n in ipairs(warm) do n.enabled=true;n.position=at;n.scale=Vector3.ONE*.001 end
    self.warm=warm
end
function B:node(name,model,mat)
    local n=self.root:CreateChild(name)
    local m=n:CreateComponent('StaticModel');m.model=cache:GetResource('Model','Models/'..model..'.mdl');m.material=mat;m.castShadows=false
    n.enabled=false
    return n
end

---------------------------------------------------------------------------- 粒子（泥块 / 草叶 / 火星 / 烟点）
function B:acquire(kind,cap)
    if self.count>=(cap or PARTICLE_CAP) then return nil end
    local pool=self.free[kind];local node=pool and table.remove(pool)
    if not node then node=self:node('BlastBit',particleShape[kind],self.mats[kind]) end
    node.enabled=true;self.count=self.count+1
    local p={node=node,kind=kind,t=0};self.active[#self.active+1]=p
    return p
end
function B:release(i)
    local p=table.remove(self.active,i);p.node.enabled=false;self.count=self.count-1
    local pool=self.free[p.kind] or {};self.free[p.kind]=pool;pool[#pool+1]=p.node
end
local function randomSpin() return (math.random()-.5)*900,(math.random()-.5)*700,(math.random()-.5)*900 end
function B:debris(x,z,ground,radius,style,lite)
    local reach=math.sqrt(clamp(radius,1,5.5)/1.5)
    local clods,grass,sparks=style.clods,style.grass,style.sparks
    if lite then clods,grass,sparks=math.ceil(clods/2),math.min(1,grass),math.ceil(sparks/2) end
    local spread=radius*(style==styles.pulse and .35 or .18)
    for i=1,clods+grass do
        local kind=i>clods and 'grass' or (i%2==0 and 'clod2' or 'clod')
        local p=self:acquire(kind);if not p then break end
        local a=math.random()*math.pi*2;local h=(1.1+math.random()*2.3)*reach*(kind=='grass' and .7 or 1)
        local o=math.random()*spread
        p.x,p.y,p.z=x+math.cos(a)*o,ground+.25,z+math.sin(a)*o
        p.vx,p.vz=math.cos(a)*h,math.sin(a)*h;p.vy=(kind=='grass' and 3 or 4)+math.random()*3.5
        p.g=kind=='grass' and 6.5 or 13;p.ground=ground;p.bounce=kind=='grass' and 0 or .3
        p.life=kind=='grass' and 1.25 or .95+math.random()*.3
        local s=kind=='grass' and Vector3(.035,.2,.07) or Vector3(.09+math.random()*.11,.07+math.random()*.08,.09+math.random()*.1)
        p.size=s;p.half=s.y*.5;p.rx,p.ry,p.rz=math.random()*360,math.random()*360,math.random()*360
        p.sx,p.sy,p.sz=randomSpin()
    end
    for i=1,sparks do
        local p=self:acquire('spark');if not p then break end
        local a=(i/sparks+math.random()*.15)*math.pi*2;local h=(3.6+math.random()*3)*math.min(1.4,reach)
        p.x,p.y,p.z=x,ground+.3,z
        p.vx,p.vz=math.cos(a)*h,math.sin(a)*h;p.vy=1.8+math.random()*3.2
        p.g=9;p.ground=ground;p.bounce=0;p.life=.3+math.random()*.2;p.s0=.09+math.random()*.04;p.half=.02
    end
end
function B:puff(pos,s0,s1,life,vy)
    local p=self:acquire('puff',TRAIL_CAP);if not p then return end
    p.x,p.y,p.z=pos.x,pos.y,pos.z;p.vx,p.vz=0,0;p.vy=vy or .35;p.g=0;p.life=life;p.s0=s0;p.s1=s1;p.ground=-99;p.bounce=0;p.half=0
    p.node.position=pos;p.node.scale=Vector3.ONE*s0
end
function B:updateParticles(dt)
    for i=#self.active,1,-1 do
        local p=self.active[i];p.t=p.t+dt
        if p.t>=p.life then self:release(i)
        else
            p.vy=p.vy-p.g*dt;p.x=p.x+p.vx*dt;p.y=p.y+p.vy*dt;p.z=p.z+p.vz*dt
            local floor=p.ground+p.half
            if p.y<floor then
                p.y=floor
                if p.bounce>0 and p.vy<-1.2 then p.vy=-p.vy*p.bounce;p.vx=p.vx*.5;p.vz=p.vz*.5;p.bounce=0
                else p.vy=0;p.vx=p.vx*.55;p.vz=p.vz*.55;if p.sx then p.sx,p.sy,p.sz=p.sx*.4,p.sy*.4,p.sz*.4 end end
            end
            local n=p.node;n.position=Vector3(p.x,p.y,p.z)
            local left=p.life-p.t
            if p.kind=='spark' then n.scale=Vector3.ONE*math.max(.004,p.s0*left/p.life)
            elseif p.kind=='puff' then
                local u=p.t/p.life;n.scale=Vector3.ONE*lerp(p.s0,p.s1,easeOut(u))*(u>.7 and (1-u)/.3 or 1)
            else
                n.rotation=Quaternion(p.rx+p.t*p.sx,p.ry+p.t*p.sy,p.rz+p.t*p.sz)
                n.scale=p.size*(left<.25 and math.max(.01,left/.25) or 1)
            end
        end
    end
end

---------------------------------------------------------------------------- 爆炸
local function groundAt(w,x,z)
    local ok,h=pcall(function() return require('Game/Environment').height(x,z,w.width or 0,w.length or 0) end)
    return ok and type(h)=='number' and h or 0
end
function B:explode(x,z,radius,kind)
    local style=styles[kind] or styles.shell
    local busy,slot,oldest=0,nil,nil
    for _,s in ipairs(self.slots) do
        if s.active then
            if s.t<.5 then busy=busy+1 end
            if not oldest or s.t>oldest.t then oldest=s end
        elseif not slot then slot=s end
    end
    slot=slot or oldest
    local w=self.w;local ground=groundAt(w,x,z)
    local cam=w.player.cameraNode.worldPosition
    local dist=math.sqrt((cam.x-x)^2+(cam.y-ground-.3)^2+(cam.z-z)^2)
    radius=math.max(.6,radius)
    slot.active=true;slot.t=0;slot.style=style;slot.x,slot.z,slot.ground,slot.radius=x,z,ground,radius
    -- 闪光 / 光晕不能把镜头包进去（站在爆炸中心时只看到地面和四周）
    slot.flashR=math.min(clamp(.3+.12*radius,.45,.8)*style.flash,dist*.5)
    slot.haloR=math.min(clamp(.55*radius,.95,1.75)*style.flash,dist*.78)
    slot.diskR=clamp(radius*.45,.6,1.5)
    for _,node in ipairs({slot.core,slot.halo,slot.disk}) do node.enabled=true end
    slot.core.position=Vector3(x,ground+.5,z);slot.core.scale=Vector3.ONE*.01
    slot.halo.position=Vector3(x,ground+.5,z);slot.halo.scale=Vector3.ONE*.01
    slot.ring.enabled=style.ring~=nil
    if style.ring then slot.ring.position=Vector3(x,ground+.08,z);slot.ring.scale=Vector3.ONE*.01 end
    slot.disk.position=Vector3(x,ground+.025,z);slot.disk.scale=Vector3(.01,.012,.01)
    setColor(slot.mats.core,style.core,1,.85)
    setColor(slot.mats.halo,style.halo,0,1.1)
    if style.ring then setColor(slot.mats.ring,style.ring,0,1) end
    setColor(slot.mats.disk,style.glow,0,1)
    local lite=busy>=1
    slot.puffs=lite and 1 or style.puffs
    for j,puff in ipairs(slot.smoke) do
        puff.node.enabled=false
        if j<=slot.puffs then
            local a=j*2.09+math.random()*.6;local o=style==styles.pulse and math.max(.6,radius*.35) or radius*(.08+math.random()*.12)
            puff.x,puff.z=x+math.cos(a)*o,z+math.sin(a)*o;puff.dx,puff.dz=math.cos(a)*.35,math.sin(a)*.35
            puff.delay=.03+j*.035;puff.size=math.min(2.3,1.1+.3*radius)*(.85+math.random()*.3)
        end
    end
    setColor(slot.mats.smoke,style.smoke,0,.05)
    self:debris(x,z,ground,radius,style,lite)
    -- 近处镜头轻抖：跟随设置里的“工具摆动”，舒适模式关闭
    local settings=w.d.s.settings
    if settings.shake~=false and not settings.comfort then
        local amp=style.shake*clamp(1-(dist-1.5)/9,0,1)
        if amp>.004 then self.shakeAmp=math.max(self.shakeT>0 and self.shakeAmp or 0,amp);self.shakeT=.3 end
    end
    self:play('boom',.46*style.boom*clamp(1.15-dist/32,.35,1),style.pitch*(.96+math.random()*.08))
end
function B:updateSlot(s,dt)
    s.t=s.t+dt;local t,st,r=s.t,s.style,s.radius
    -- 闪光：0.045 秒胀到最大，0.16 秒缩没
    if t<FLASH then
        local k=t<.045 and easeOut(t/.045) or 1-((t-.045)/(FLASH-.045))^1.5
        s.core.scale=Vector3.ONE*math.max(.01,s.flashR*2*k)
    elseif s.core.enabled then s.core.enabled=false end
    if t<HALO then
        local u=t/HALO;s.halo.scale=Vector3.ONE*math.max(.01,s.haloR*2*(.55+.45*easeOut(u)))
        setColor(s.mats.halo,st.halo,.55*(1-u)^1.6,1.2)
    elseif s.halo.enabled then s.halo.enabled=false end
    if st.ring then
        if t<RING then
            local u=t/RING;local radius=r*(.12+.88*easeOut(u))
            local scale=radius*2/1.2776
            s.ring.scale=Vector3(scale,.45*(1-u)+.08,scale)
            setColor(s.mats.ring,st.ring,.85*(1-u)^1.2,1.2)
        elseif s.ring.enabled then s.ring.enabled=false end
    end
    -- 地面：先亮（0–0.12），再变成焦土印，停留后淡出；丰收冲击只亮不留印
    if t<SCORCH_END then
        local d=s.diskR*2*(t<.1 and .55+.45*easeOut(t/.1) or 1)
        s.disk.scale=Vector3(d,.012,d)
        if not st.scorch then
            local u=t/.6;if u>=1 then s.disk.enabled=false else setColor(s.mats.disk,st.glow,.55*(1-u),1) end
        elseif t<.12 then setColor(s.mats.disk,st.glow,.7,1.1)
        else
            local u=clamp((t-.12)/.4,0,1)
            local c={lerp(st.glow[1],SCORCH[1],u),lerp(st.glow[2],SCORCH[2],u),lerp(st.glow[3],SCORCH[3],u)}
            local a=t<SCORCH_HOLD and lerp(.7,.55,u) or .55*(1-(t-SCORCH_HOLD)/(SCORCH_END-SCORCH_HOLD))
            setColor(s.mats.disk,c,math.max(0,a),1-u)
        end
    elseif s.disk.enabled then s.disk.enabled=false end
    -- 尘土烟：慢慢变大、上升、往外飘、淡出（同一个爆炸的几团烟共用一份材质）
    local smokeAlive=false
    for j=1,s.puffs or 0 do
        local p=s.smoke[j];local u=(t-p.delay)/SMOKE
        if u>=0 and u<1 then
            smokeAlive=true;p.node.enabled=true
            local e=easeOut(u)
            p.node.position=Vector3(p.x+p.dx*u,s.ground+.45+e*1.1,p.z+p.dz*u)
            p.node.scale=Vector3.ONE*math.max(.01,p.size*(.55+.45*e))
        elseif u>=1 and p.node.enabled then p.node.enabled=false
        elseif u<0 then smokeAlive=true end
    end
    if smokeAlive then
        local u=clamp((t-.03)/SMOKE,0,1)
        setColor(s.mats.smoke,st.smoke,.62*(u<.1 and u/.1 or (1-u)^1.2),.05)
    end
    if t>=SCORCH_END and not smokeAlive then s.active=false end
end

---------------------------------------------------------------------------- 发射
-- 炮口：手持模型包围盒在相机前方最远的那一面的中心（相机空间），首次用到时算一次
function B:muzzleLocal()
    local w=self.w;local held=w.toolNode and w.toolNode:GetChild('M07_launcher')
    if held~=self.heldNode then
        self.heldNode=held;self.muzzle=nil
        local model=held and held:GetComponent('StaticModel')
        local box=model and model.model and model.model.boundingBox
        if box then
            local cam=w.player.cameraNode;local maxZ,sx,sy=-math.huge,0,0
            for i=0,7 do
                local corner=Vector3(i%2==0 and box.min.x or box.max.x,math.floor(i/2)%2==0 and box.min.y or box.max.y,i<4 and box.min.z or box.max.z)
                local c=cam:WorldToLocal(held:LocalToWorld(corner));maxZ=math.max(maxZ,c.z);sx=sx+c.x;sy=sy+c.y
            end
            self.muzzle=Vector3(sx/8,sy/8+.02,maxZ)
        end
    end
    return self.muzzle or Vector3(.3,-.28,1.1)
end
function B:motionScale()
    local s=self.w.d.s.settings
    return (s.shake==false or s.comfort) and .35 or 1
end
-- World:harvest 发射一轮后调用：冷却刚设好，记下总时长用来画充能进度
function B:launch()
    local w=self.w;self.chargeTotal=math.max(.05,w.cooldown or 0);self.charging=true;self.readyFlash=0
end
-- 每发弹真正出膛的那一帧（连发按 0.14 秒间隔）
function B:fire(q,v)
    local w=self.w;local cam=w.player.cameraNode
    local muzzle=cam:LocalToWorld(self.recoil>0 and self.muzzleRest or self:muzzleLocal())
    self.muzzleRest=self.muzzleRest or self:muzzleLocal()
    v.offset=muzzle-Vector3(q.x,q.y,q.z)
    self.recoil=1;self.muzzleT=.075
    self.muzzleNode.enabled=true;self.muzzleNode.position=muzzle;self.muzzleNode.scale=Vector3.ONE*.24
    self.muzzleCore.enabled=true;self.muzzleCore.position=muzzle;self.muzzleCore.scale=Vector3.ONE*.1
    self:puff(muzzle,.12,.34,.36,.45)
    self:play('launch',.34,.95+math.random()*.1)
end
function B:updateShells(dt)
    local w=self.w
    for _,q in ipairs(w.projectiles) do
        local v=self.shells[q]
        if not v then
            v={age=0,trail=0};self.shells[q]=v
            local model=q.node:GetComponent('StaticModel');if model then model.material=self.mats.shell;model.castShadows=false end
            q.node.scale=Vector3.ONE*.2
        end
        if q.delay>0 then q.node.enabled=false
        else
            if not v.flying then v.flying=true;q.node.enabled=true;self:fire(q,v) end
            v.age=v.age+dt
            local k=math.max(0,1-v.age/.14);k=k*k
            local pos=Vector3(q.x,q.y,q.z)+v.offset*k
            q.node.position=pos
            v.trail=v.trail-dt
            if v.trail<=0 and v.age>.03 then v.trail=.055;self:puff(pos,.11,.28,.34,.3) end
        end
    end
end
function B:updateTool(dt)
    local w=self.w;local tn=w.toolNode
    if self.muzzleT and self.muzzleT>0 then
        self.muzzleT=self.muzzleT-dt
        if self.muzzleT<=0 then self.muzzleNode.enabled=false;self.muzzleCore.enabled=false
        else
            local k=self.muzzleT/.075;local at=w.player.cameraNode:LocalToWorld(self.muzzleRest or self:muzzleLocal())
            self.muzzleNode.position=at;self.muzzleNode.scale=Vector3.ONE*(.06+.2*k)
            self.muzzleCore.position=at;self.muzzleCore.scale=Vector3.ONE*(.02+.08*k)
        end
    end
    local launcher=w.d.s.tool=='launcher' and not w.carrying and tn
    if self.recoil>0 then
        self.recoil=math.max(0,self.recoil-dt/.2)
        if launcher then
            local k=self.recoil*self.recoil*self:motionScale()
            tn.position=tn.position+Vector3(0,.03*k,-.12*k)
            tn.rotation=Quaternion(-15*k,Vector3.RIGHT)*Quaternion(5,155,0)
            self.recoiled=true
        end
    elseif self.recoiled then
        self.recoiled=false
        if launcher then tn.rotation=Quaternion(5,155,0) end
    end
end

---------------------------------------------------------------------------- 镜头与声音
function B:updateShake(dt)
    local cam=self.w.player.cameraNode
    if self.shakeT>0 then
        if not B.cameraBase then B.cameraBase=cam.position end
        self.shakeT=math.max(0,self.shakeT-dt)
        local k=self.shakeT/.3;local a=self.shakeAmp*k*k;local t=self.time
        cam.position=B.cameraBase+Vector3(math.sin(t*83)*a,math.sin(t*61+1.7)*a*.8,0)
        if self.shakeT==0 then cam.position=B.cameraBase end
    end
end
function B:play(name,gain,pitch)
    local sound=self.sounds[name];if not sound then return end
    local volume=(self.w.d.s.settings.sound or .8)*gain
    if volume<=0 then return end
    local src=self.sources[self.sourceIndex];self.sourceIndex=self.sourceIndex%#self.sources+1
    src:Play(sound,sound:GetFrequency()*(pitch or 1),volume)
end

---------------------------------------------------------------------------- 每帧（World:update 末尾，暂停时不走）
function B:update(dt)
    if self.warm then
        for _,n in ipairs(self.warm) do n.enabled=false end
        self.warm=nil
    end
    self.time=self.time+dt
    self:updateShells(dt)
    for _,s in ipairs(self.slots) do if s.active then self:updateSlot(s,dt) end end
    self:updateParticles(dt)
    self:updateTool(dt)
    self:updateShake(dt)
    if self.charging and (self.w.cooldown or 0)<=0 then self.charging=false;self.readyFlash=1 end
    if self.readyFlash>0 then self.readyFlash=math.max(0,self.readyFlash-dt/.4) end
end
-- 充能进度（0–1）与充满时的闪光（1 → 0）；没拿榴弹器、搬箱子时不显示
function B:chargeState()
    local w=self.w
    if w.d.s.tool~='launcher' or w.carrying then return 0,0 end
    local value=0
    if self.charging and (w.cooldown or 0)>0 then value=clamp(1-w.cooldown/self.chargeTotal,.02,1) end
    return value,self.readyFlash
end

---------------------------------------------------------------------------- HUD（UI 库只在这里懒加载，纯 Lua 规则测试不受影响）
local Charge
local function chargeClass()
    if Charge then return Charge end
    local Widget=require('urhox-libs/UI/Core/Widget')
    Charge=Widget:Extend('BlastCharge')
    function Charge:Init(props)
        props=props or {};self.value_=0;self.flash_=0;Widget.Init(self,props)
    end
    function Charge:Render(nvg)
        local v,f=self.value_ or 0,self.flash_ or 0
        if v<=0 and f<=0 then return end
        local l=self:GetAbsoluteLayout();local th=self.props.thickness or 4
        local CW,ROUND=NVG_CW or 2,NVG_ROUND or 1
        nvgSave(nvg)
        if self.props.mode=='ring' then
            local cx,cy=l.x+l.w/2,l.y+l.h/2;local r=math.min(l.w,l.h)/2-th/2
            if v>0 then
                nvgBeginPath(nvg);nvgCircle(nvg,cx,cy,r+th/2-1);nvgFillColor(nvg,nvgRGBA(10,18,12,110));nvgFill(nvg)
                nvgBeginPath(nvg);nvgCircle(nvg,cx,cy,r);nvgStrokeWidth(nvg,th);nvgStrokeColor(nvg,nvgRGBA(255,244,214,60));nvgStroke(nvg)
                nvgBeginPath(nvg);nvgArc(nvg,cx,cy,r,-math.pi/2,-math.pi/2+math.pi*2*v,CW)
                nvgLineCap(nvg,ROUND);nvgStrokeWidth(nvg,th)
                nvgStrokeColor(nvg,nvgRGBA(255,math.floor(lerp(150,222,v)),math.floor(lerp(40,92,v)),255));nvgStroke(nvg)
            end
            if f>0 then
                nvgBeginPath(nvg);nvgCircle(nvg,cx,cy,r+(1-f)*th*1.6)
                nvgStrokeWidth(nvg,th*(.5+f));nvgStrokeColor(nvg,nvgRGBA(255,238,150,math.floor(235*f)));nvgStroke(nvg)
            end
        else
            local radius=l.h/2
            nvgBeginPath(nvg);nvgRoundedRect(nvg,l.x-1,l.y-1,l.w+2,l.h+2,radius+1)
            nvgFillColor(nvg,nvgRGBA(18,36,24,math.floor(170*math.max(v>0 and 1 or 0,f))));nvgFill(nvg)
            local fill=v>0 and v or 1
            nvgBeginPath(nvg);nvgRoundedRect(nvg,l.x,l.y,math.max(l.h,l.w*fill),l.h,radius)
            if v>0 then nvgFillColor(nvg,nvgRGBA(255,math.floor(lerp(150,222,v)),math.floor(lerp(40,92,v)),240))
            else nvgFillColor(nvg,nvgRGBA(255,238,150,math.floor(240*f))) end
            nvgFill(nvg)
        end
        nvgRestore(nvg)
    end
    return Charge
end
-- 操作按钮里的充能圈（MobileHUD：harvest_face 第一个子节点，压在图标和文字下面）
function B.ringMake(v,face,u)
    local ring=chargeClass()({id='hud_launcher_charge',mode='ring',thickness=5*u,position='absolute',left=0,top=0,
        width='100%',height='100%',pointerEvents='none'})
    face:InsertChild(ring,1);v.blastRing=ring
end
-- 准星下方的细进度条
function B.chargeBar(v,u)
    local UI=require('urhox-libs/UI')
    local width,height=44*u,4*u
    v.blastBar=chargeClass()({id='hud_launcher_bar',mode='bar',position='absolute',left=UI.GetWidth()/2-width/2,
        top=UI.GetHeight()/2+11*u,width=width,height=height,pointerEvents='none'})
    return v.blastBar
end
function B.hud(v)
    local fx=v.g and v.g.world and v.g.world.blastFX
    local value,flash=0,0
    if fx then value,flash=fx:chargeState() end
    for _,widget in ipairs({v.blastRing or false,v.blastBar or false}) do
        if widget then widget.value_=value;widget.flash_=flash end
    end
end
function B.actionHint(v,hint)
    local fx=v.g and v.g.world and v.g.world.blastFX
    if fx and fx:chargeState()>0 then return '充能中' end
    return hint
end
return B
