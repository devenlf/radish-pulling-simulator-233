-- 无尽模式的武器：6 把神器 + 徒手 / 草叉瞄准萝卜王时的近战。
--   旋耕收割机（带状持续）、飓风吸收器（准星吸拔 + 龙卷风）、电磁萝卜炮（吸附蓄能后大爆炸）、
--   兔子大炮（兔子落地刨坑、追咬萝卜王）、雷霆钉耙（扇形横扫 + 电弧链跳 + 天雷）、激光犁（延迟引爆的标记，可粘在王身上）。
--   harvest(w,tool,target)  World:harvest 里 target 算出之后调用；返回 true 表示这一下已处理
--   setTool(w)              World:setTool 末尾：神器的手持模型
--   update(w,dt)            每帧：滚筒转动、龙卷风、炮弹 / 兔子 / 电弧 / 激光标记
-- 神器按住连续生效：每 tick（0.1 秒）结算一次，World:harvest 的冷却控制节奏。拔出的萝卜直接飞进手里（入账）。
local C=require('Game/EndlessConfig')
local EW=require('Game/EndlessWorld')
local M={}

local function run() local e=require('Game/EndlessFlow').state;return e and e.run end
local function pullList(w,list,power,cap)
    local d=w.d;local p=w.player.node.position;local n=0
    for _,r in ipairs(list) do
        if n>=cap then break end
        if not r.kind then
            local state=d:state(r.zone,r.id)
            if state==1 then
                if d:pickup(r.zone,r.id) then w:animateRoot(r,'pickup',nil,nil,.06);n=n+1 end
            elseif state==0 then
                local fromY=w:rootY(r)
                if d:pull(r.zone,r.id,power,r.x,r.z) then
                    d.s.zones[r.zone].loose[tostring(r.id)].upright=false
                    d:pickup(r.zone,r.id);w:animateRoot(r,'pluckPickup',nil,nil,fromY)
                else w:animateRoot(r,'lift',nil,nil,fromY) end
                n=n+1
            end
        end
    end
    if n>0 then w.actionSerial=(w.actionSerial or 0)+1 end
    w.timer=1
    return n
end
-- 旋耕收割机：身前一条带状区域
local function tiller(w,lv)
    local def=C.weapons.tiller;local d=w.d
    local power=def.power(lv)*d:multiplier('pull_power');local width,length=def.width(lv)*d:multiplier('area_size'),def.length(lv)
    local p=w.player.node.position;local yaw=math.rad(w.player.yaw)
    local cx,cz=p.x+math.sin(yaw)*(def.offset+length/2),p.z+math.cos(yaw)*(def.offset+length/2)
    w.supplies:blast(cx,cz,width/2,1)
    local list={}
    for _,r in ipairs(w:nearby(cx,cz,math.sqrt((width/2)^2+(length/2)^2))) do
        local dx,dz=r.x-cx,r.z-cz
        local across=dx*math.cos(yaw)-dz*math.sin(yaw);local along=dx*math.sin(yaw)+dz*math.cos(yaw)
        if math.abs(across)<=width/2 and math.abs(along)<=length/2 then list[#list+1]=r end
    end
    pullList(w,list,power,def.cap)
    for _,b in ipairs(EW.bosses()) do
        local dx,dz=b.x-cx,b.z-cz
        local across=dx*math.cos(yaw)-dz*math.sin(yaw);local along=dx*math.sin(yaw)+dz*math.cos(yaw)
        if math.abs(across)<=width/2+b.radius and math.abs(along)<=length/2+b.radius then EW.hit(w,b,power,power,'tiller') end
    end
    if math.random()<.5 then w:soilFeedback(cx+(math.random()-.5)*width,cz+(math.random()-.5)*length,2) end
    w.cooldown=def.tick/d:multiplier('harvest_rate')
end
-- 飓风吸收器：准星附近一圈（最远 6 米）；Lv3 起每 6 秒放出一股龙卷风
local function cyclone(w,lv,dt)
    local def=C.weapons.cyclone;local d=w.d
    local power=def.power(lv)*d:multiplier('pull_power');local radius=def.radius(lv)*d:multiplier('area_size')
    local x,z,dist=w:aim();local p=w.player.node.position
    if dist>def.range then
        local yaw=math.rad(w.player.yaw);x,z=p.x+math.sin(yaw)*def.range,p.z+math.cos(yaw)*def.range
    end
    w.supplies:blast(x,z,radius,1)
    pullList(w,w:nearby(x,z,radius),power,def.cap)
    for _,b in ipairs(EW.bosses()) do if b:within(x,z,radius) then EW.hit(w,b,power,power,'cyclone') end end
    if math.random()<.6 then w:soilFeedback(x+(math.random()-.5)*radius,z+(math.random()-.5)*radius,2) end
    w.cooldown=def.tick/d:multiplier('harvest_rate')
    if lv>=def.tornadoFrom then
        w.endlessTornadoT=(w.endlessTornadoT or 0)
        if w.endlessTornadoT<=0 then
            w.endlessTornadoT=def.tornadoEvery
            local yaw=math.rad(w.player.yaw)
            w.endlessTornadoes=w.endlessTornadoes or {}
            local node=w.root:CreateChild('Tornado');node.position=Vector3(x,0,z)
            local cone=node:CreateChild('Funnel');cone.position=Vector3(0,1.3,0);cone.scale=Vector3(1.6,2.6,1.6);cone.rotation=Quaternion(180,0,0)
            local m=cone:CreateComponent('StaticModel');m.model=cache:GetResource('Model','Models/Cone.mdl');m.material=w.green;m.castShadows=false
            w.endlessTornadoes[#w.endlessTornadoes+1]={x=x,z=z,vx=math.sin(yaw)*1.6,vz=math.cos(yaw)*1.6,t=def.tornadoTime,tick=0,node=node,spin=cone}
            w.message='龙卷风！'
        end
    end
end
-- ---------------------------------------------------------------- 新神器的公共小件
local function rate(w) return w.d:multiplier('harvest_rate') end
local function pullPower(w,base) return base*w.d:multiplier('pull_power') end
local function shots(w) w.endlessShots=w.endlessShots or {};return w.endlessShots end
-- 准星落点（限制在 range 内）；瞄着萝卜王时落到王身上
local function target(w,range)
    local x,z,dist=w:aim();local p=w.player.node.position
    if dist>range then local yaw=math.rad(w.player.yaw);x,z=p.x+math.sin(yaw)*range,p.z+math.cos(yaw)*range end
    local boss=EW.aimed(w,range+1)
    if boss then return boss.x,boss.z,boss end
    return x,z,nil
end
local function nearestBoss(x,z,range,skip)
    local best,bd
    for _,b in ipairs(EW.bosses()) do
        if not (skip and skip[b]) then
            local d2=(b.x-x)^2+(b.z-z)^2
            if d2<=(range+b.radius)^2 and (not bd or d2<bd) then best,bd=b,d2 end
        end
    end
    return best
end
-- 神器爆炸：和原版 World:blast 一样结算补给箱 / 萝卜王 / 石头 / 晕眩，但每发拔起的萝卜最多 cap 根
local function explode(w,x,z,radius,power,kind,cap)
    if w.blastFX then w.blastFX:explode(x,z,radius,kind or 'launcher') end
    w.supplies:blast(x,z,radius,power)
    EW.blast(w,x,z,radius,power)
    local d=w.d;local n=0
    for _,r in ipairs(w:nearby(x,z,radius)) do
        if n>=(cap or 48) then break end
        if not r.kind and d:state(r.zone,r.id)==0 then
            local fromY=w:rootY(r)
            if d:pull(r.zone,r.id,power,r.x,r.z) then
                d.s.zones[r.zone].loose[tostring(r.id)].upright=false
                w:animateRoot(r,'pull',r.x,r.z,fromY)
            else w:animateRoot(r,'lift',nil,nil,fromY) end
            n=n+1
        end
    end
    w.timer=1
end
local function fxMat(w,name,r,g,b)
    local fx=w.endlessFx;if fx then return fx:material(name,r,g,b) end
    return w.orange
end
-- 电磁萝卜炮：发一颗电磁弹，飞到落点吸附 delay 秒后爆炸（粘在王身上就跟着王）
local function railgun(w,lv)
    local def=C.weapons.railgun;local p=w.player.node.position
    local x,z,boss=target(w,def.range)
    local dist=math.sqrt((x-p.x)^2+(z-p.z)^2)
    local node=EW.shape(w.root,'Sphere',Vector3(p.x,1.2,p.z),Vector3(.28,.28,.28),fxMat(w,'rail',.35,.75,1))
    shots(w)[#shots(w)+1]={kind='rail',lv=lv,x0=p.x,z0=p.z,x=x,z=z,boss=boss,t=0,travel=math.max(.08,dist/def.speed),
        hold=def.delay,node=node}
    w.cooldown=def.cadence(lv)/rate(w);w.endlessRecoil=.12
end
-- 兔子大炮：一发 1–3 只兔子，落点偏向附近的萝卜王；落地刨一圈，之后追着王咬
local function bunny(w,lv)
    local def=C.weapons.bunny;local p=w.player.node.position
    local x,z=target(w,def.range)
    local snap=nearestBoss(x,z,def.snap);if snap then x,z=snap.x,snap.z end
    local n=def.count(lv)
    for i=1,n do
        local a=(i-1)/n*math.pi*2;local off=n>1 and .9 or 0
        local tx,tz=x+math.sin(a)*off,z+math.cos(a)*off
        local node=w.root:CreateChild('Bunny');node.position=Vector3(p.x,1,p.z)
        local white=fxMat(w,'bunny',1,.97,.93)
        EW.shape(node,'Sphere',Vector3(0,.2,0),Vector3(.42,.36,.5),white)
        EW.shape(node,'Sphere',Vector3(0,.42,.2),Vector3(.26,.24,.26),white)
        EW.shape(node,'Cylinder',Vector3(-.07,.62,.2),Vector3(.06,.24,.04),white)
        EW.shape(node,'Cylinder',Vector3(.07,.62,.2),Vector3(.06,.24,.04),white)
        shots(w)[#shots(w)+1]={kind='bunny',lv=lv,x0=p.x,z0=p.z,x=tx,z=tz,t=0,travel=def.flight+(i-1)*.08,node=node,
            chase=def.chase,bite=0}
    end
    w.cooldown=def.cadence(lv)/rate(w);w.endlessRecoil=.12
end
-- 一道电弧（表现）：两点之间一根细长方块，0.15 秒后消失
local function arc(w,x0,z0,x1,z1)
    local dx,dz=x1-x0,z1-z0;local len=math.sqrt(dx*dx+dz*dz);if len<.05 then return end
    local node=EW.shape(w.root,'Box',Vector3((x0+x1)/2,.55,(z0+z1)/2),Vector3(.06,.06,len),fxMat(w,'volt',.55,.85,1))
    node.rotation=Quaternion(0,math.deg(math.atan(dx,dz)),0)
    w.endlessFlashes=w.endlessFlashes or {};w.endlessFlashes[#w.endlessFlashes+1]={node=node,t=.15}
end
local function bolt(w,x,z,radius,power)
    local node=EW.shape(w.root,'Cylinder',Vector3(x,4,z),Vector3(.35,8,.35),fxMat(w,'volt',.55,.85,1))
    w.endlessFlashes=w.endlessFlashes or {};w.endlessFlashes[#w.endlessFlashes+1]={node=node,t=.22}
    explode(w,x,z,radius,power,'pulse',24)
end
-- 雷霆钉耙：身前扇形横扫；电弧从命中点链跳（先跳王 / 分身，再跳萝卜）；每几挥引一次天雷
local function thunder(w,lv)
    local def=C.weapons.thunder;local d=w.d;local p=w.player.node.position;local yaw=math.rad(w.player.yaw)
    local reach=def.reach(lv)*d:multiplier('area_size');local half=math.rad(def.angle/2);local power=pullPower(w,def.power(lv))
    local list={}
    for _,r in ipairs(w:nearby(p.x,p.z,reach)) do
        local a=math.atan(r.x-p.x,r.z-p.z)-yaw;a=(a+math.pi)%(2*math.pi)-math.pi
        if math.abs(a)<=half then list[#list+1]=r end
    end
    pullList(w,list,power,def.cap)
    w.supplies:blast(p.x+math.sin(yaw)*reach*.5,p.z+math.cos(yaw)*reach*.5,reach*.5,1)
    local hitSet={};local from
    for _,b in ipairs(EW.bosses()) do
        local a=math.atan(b.x-p.x,b.z-p.z)-yaw;a=(a+math.pi)%(2*math.pi)-math.pi
        if math.abs(a)<=half+.3 and (b.x-p.x)^2+(b.z-p.z)^2<=(reach+b.radius)^2 then
            EW.hit(w,b,power,power,'thunder');hitSet[b]=true;from=from or {x=b.x,z=b.z}
        end
    end
    from=from or (list[1] and {x=list[1].x,z=list[1].z}) or {x=p.x+math.sin(yaw)*reach*.6,z=p.z+math.cos(yaw)*reach*.6}
    local chainPower=power*def.chainMul
    for _=1,def.chains(lv) do
        local b=nearestBoss(from.x,from.z,def.chainRange,hitSet)
        if b then
            arc(w,from.x,from.z,b.x,b.z);EW.hit(w,b,chainPower,chainPower,'thunder');hitSet[b]=true;from={x=b.x,z=b.z}
        else
            local r=w:nearby(from.x,from.z,3)[1]
            if not r then break end
            arc(w,from.x,from.z,r.x,r.z);pullList(w,{r},chainPower,1);from={x=r.x,z=r.z}
        end
    end
    w.endlessSwings=(w.endlessSwings or 0)+1
    if lv>=def.boltFrom and w.endlessSwings%def.boltEvery(lv)==0 then
        local x,z=target(w,12)
        for i=1,def.boltCount(lv) do bolt(w,x+(i-1)*1.4,z,def.boltRadius,pullPower(w,def.boltPower(lv))) end
    end
    w.cooldown=def.cadence(lv)/rate(w);w.swing=.3
end
-- 激光犁：每 tick 在光束末端落一个标记（打在王身上就粘着王），delay 秒后引爆
local function laser(w,lv)
    local def=C.weapons.laser;local p=w.player.node.position
    w.endlessMarks=w.endlessMarks or {}
    local beams=def.beams(lv)
    for i=1,beams do
        if #w.endlessMarks>=def.max(lv) then break end
        local x,z,boss=target(w,def.range(lv))
        if beams>1 and i>1 then
            local yaw=math.rad(w.player.yaw+(i==2 and def.spread or -def.spread));local dist=math.sqrt((x-p.x)^2+(z-p.z)^2)
            x,z,boss=p.x+math.sin(yaw)*dist,p.z+math.cos(yaw)*dist,nil
        end
        local node=EW.shape(w.root,'Cylinder',Vector3(x,.03,z),Vector3(.5,.03,.5),fxMat(w,'laser',1,.2,.15))
        w.endlessMarks[#w.endlessMarks+1]={x=x,z=z,boss=boss,ox=boss and x-boss.x or 0,oz=boss and z-boss.z or 0,t=def.delay(lv),lv=lv,node=node}
        if i==1 then w.endlessBeam={x=x,z=z,t=.2} end
    end
    w.cooldown=def.tick/rate(w)
end
M.fire={tiller=function(w,lv) tiller(w,lv) end,cyclone=function(w,lv) cyclone(w,lv) end,
    railgun=railgun,bunny=bunny,thunder=thunder,laser=laser}

function M.harvest(w,tool,target)
    local r=run();if not r then return false end
    local d=w.d
    if M.fire[tool] then
        local lv=r.weapons[tool] or 1
        M.fire[tool](w,lv)
        w.firing=.15
        return true
    end
    if tool~='hands' and tool~='fork' then return false end
    local boss=EW.aimed(w,tool=='hands' and 3.6 or 5)
    if not boss then return false end
    if tool=='hands' then
        local power=d:value('hand_power')*d:multiplier('hand_power')*d:multiplier('pull_power')
        EW.hit(w,boss,power,power,'hands')
        w.cooldown=1/(d:value('hand_rate')*d:multiplier('harvest_rate'));w.swing=.38;w:harvestSound('tug',.05)
        return true
    end
    -- 草叉：对着萝卜王的脚下翻土（翻土这一下由 harvestArea 的挂点结算到萝卜王身上）
    w.cooldown=1/(d:value('fork_rate')*d:multiplier('harvest_rate'))
    w.forkDig={x=boss.x,z=boss.z,yaw=w.player.yaw,t=0,duration=math.min(.62,w.cooldown*.9),struck=false,
        startTip=w.toolNode:LocalToWorld(w.forkTip),startRotation=w.toolNode.worldRotation}
    return true
end
function M.setTool(w)
    local tool=w.d.s.tool
    w.endlessSpinner=nil
    if not M.fire[tool] or w.carrying then return end
    w.toolNode:RemoveAllChildren()
    if tool=='railgun' or tool=='bunny' or tool=='laser' then
        local held=w:asset('M07_launcher',w.toolNode,Vector3.ZERO,.55)
        if held then held:GetComponent('StaticModel').castShadows=false end
        local color=tool=='railgun' and {.35,.75,1} or tool=='laser' and {1,.25,.18} or {1,.97,.93}
        w.endlessSpinner=EW.shape(w.toolNode,'Cylinder',Vector3(0,.12,.42),Vector3(.2,.08,.2),fxMat(w,'hold'..tool,color[1],color[2],color[3]))
        w.toolNode.position=Vector3(.38,-.44,.75);w.toolNode.rotation=Quaternion(5,155,0)
    elseif tool=='thunder' then
        local held=w:asset('M05_fork',w.toolNode,Vector3.ZERO,.6)
        if held then held:GetComponent('StaticModel').castShadows=false;held.rotation=Quaternion(0,0,180);held.position=Vector3(0,.8,0) end
        w.endlessSpinner=EW.shape(w.toolNode,'Sphere',Vector3(0,-.05,0),Vector3(.22,.22,.22),fxMat(w,'volt',.55,.85,1))
        w.toolNode.position=Vector3(.38,-.44,.75);w.toolNode.rotation=Quaternion(55,-30,-8)
    elseif tool=='cyclone' then
        local held=w:asset('M06_vacuum',w.toolNode,Vector3.ZERO,.62)
        if held then held:GetComponent('StaticModel').castShadows=false end
        w.endlessSpinner=EW.shape(w.toolNode,'Cylinder',Vector3(0,.05,.45),Vector3(.32,.05,.32),w.highlight)
        w.toolNode.position=Vector3(.38,-.44,.75);w.toolNode.rotation=Quaternion(5,155,0)
    else
        local held=w:asset('M05_fork',w.toolNode,Vector3.ZERO,.62)
        if held then
            held:GetComponent('StaticModel').castShadows=false
            held.rotation=Quaternion(0,0,180);held.position=Vector3(0,.82,0)
        end
        local axle=w.toolNode:CreateChild('TillerAxle');axle.position=Vector3(0,-.02,0);axle.rotation=Quaternion(0,0,90)
        w.endlessSpinner=EW.shape(axle,'Cylinder',Vector3.ZERO,Vector3(.42,.18,.42),w.orange)
        w.toolNode.position=Vector3(.38,-.44,.75);w.toolNode.rotation=Quaternion(55,-30,-8)
    end
end
function M.update(w,dt)
    w.firing=math.max(0,(w.firing or 0)-dt)
    if w.endlessSpinner and w.firing>0 then
        local s=w.endlessSpinner;s.rotation=s.rotation*Quaternion(0,dt*900,0)
    end
    if w.endlessTornadoT then w.endlessTornadoT=math.max(0,w.endlessTornadoT-dt) end
    M.updateShots(w,dt)
    local list=w.endlessTornadoes;if not list then return end
    local def=C.weapons.cyclone;local d=w.d
    for i=#list,1,-1 do
        local t=list[i];t.t=t.t-dt;t.x=t.x+t.vx*dt;t.z=t.z+t.vz*dt;t.tick=t.tick-dt
        t.node.position=Vector3(t.x,0,t.z);t.spin.rotation=t.spin.rotation*Quaternion(0,dt*600,0)
        if t.tick<=0 then
            t.tick=def.tornadoTick
            local power=def.tornadoPower*d:multiplier('pull_power')
            pullList(w,w:nearby(t.x,t.z,def.tornadoRadius),power,24)
            for _,b in ipairs(EW.bosses()) do if b:within(t.x,t.z,def.tornadoRadius) then EW.hit(w,b,power,power,'tornado') end end
        end
        if t.t<=0 then t.node:Remove();table.remove(list,i) end
    end
end
-- 炮弹、兔子、电弧闪光、激光标记
function M.updateShots(w,dt)
    local list=w.endlessShots or {}
    for i=#list,1,-1 do
        local sh=list[i];sh.t=sh.t+dt;local done=false
        if sh.kind=='rail' then
            local def=C.weapons.railgun
            if sh.t<sh.travel then
                local k=sh.t/sh.travel
                sh.node.position=Vector3(sh.x0+(sh.x-sh.x0)*k,1.2-1.1*k,sh.z0+(sh.z-sh.z0)*k)
            else
                if sh.boss and sh.boss:alive() then sh.x,sh.z=sh.boss.x,sh.boss.z end
                sh.hold=sh.hold-dt
                local pulse=1+math.sin(sh.t*40)*.25
                sh.node.position=Vector3(sh.x,.15,sh.z);sh.node.scale=Vector3(.34,.34,.34)*pulse
                if sh.hold<=0 then
                    local lv=sh.lv;local radius=def.radius(lv)*w.d:multiplier('area_size');local power=pullPower(w,def.power(lv))*(sh.mul or 1)
                    explode(w,sh.x,sh.z,radius,power,'pulse',def.cap)
                    if lv>=def.subFrom and not sh.split then
                        for k=-1,1,2 do explode(w,sh.x+k*radius*.9,sh.z+radius*.4,radius*def.subRadius,power*def.subMul,'launcher',def.cap/3) end
                    end
                    if lv>=def.splitAt and not sh.split then
                        for k=-1,1,2 do
                            local node=EW.shape(w.root,'Sphere',Vector3(sh.x,.15,sh.z),Vector3(.28,.28,.28),fxMat(w,'rail',.35,.75,1))
                            list[#list+1]={kind='rail',lv=sh.lv,x0=sh.x,z0=sh.z,x=sh.x+k*radius*1.3,z=sh.z-radius*.6,t=0,travel=.15,hold=.25,node=node,split=true,mul=def.splitMul}
                        end
                    end
                    done=true
                end
            end
        elseif sh.kind=='bunny' then
            local def=C.weapons.bunny
            if sh.t<sh.travel then
                local k=sh.t/sh.travel
                sh.node.position=Vector3(sh.x0+(sh.x-sh.x0)*k,1+math.sin(k*math.pi)*2.2-k,sh.z0+(sh.z-sh.z0)*k)
            else
                if not sh.landed then
                    sh.landed=true
                    explode(w,sh.x,sh.z,def.radius(sh.lv)*w.d:multiplier('area_size'),pullPower(w,def.power(sh.lv)),'launcher',def.cap)
                end
                sh.chase=sh.chase-dt;sh.bite=sh.bite-dt
                local b=nearestBoss(sh.x,sh.z,def.seek)
                if b then
                    local dx,dz=b.x-sh.x,b.z-sh.z;local len=math.sqrt(dx*dx+dz*dz)
                    if len>b.radius+.3 then local step=math.min(len,def.hop*dt);sh.x=sh.x+dx/len*step;sh.z=sh.z+dz/len*step
                    elseif sh.bite<=0 then
                        sh.bite=def.biteTick;local bite=pullPower(w,def.bite(sh.lv));EW.hit(w,b,bite,bite,'bunny')
                    end
                end
                sh.node.position=Vector3(sh.x,math.abs(math.sin(sh.t*10))*.25,sh.z)
                if sh.chase<=0 then done=true end
            end
        end
        if done then sh.node:Remove();table.remove(list,i) end
    end
    local flashes=w.endlessFlashes or {}
    for i=#flashes,1,-1 do
        local f=flashes[i];f.t=f.t-dt
        if f.t<=0 then f.node:Remove();table.remove(flashes,i) end
    end
    local marks=w.endlessMarks or {}
    local def=C.weapons.laser
    for i=#marks,1,-1 do
        local m=marks[i];m.t=m.t-dt
        if m.boss then
            if m.boss:alive() then m.x,m.z=m.boss.x+m.ox*.3,m.boss.z+m.oz*.3 end
        end
        local s2=.5+.15*math.sin(m.t*20)
        m.node.position=Vector3(m.x,.03,m.z);m.node.scale=Vector3(s2,.03,s2)
        if m.t<=0 then
            local radius=def.radius(m.lv)*(m.lv>=def.burstFrom and def.burstMul or 1)*w.d:multiplier('area_size')
            local power=pullPower(w,def.power(m.lv))
            explode(w,m.x,m.z,radius,power,'pulse',def.cap) -- 粘在王身上的标记就在王脚下炸（爆炸半径含王的身体）
            m.node:Remove();table.remove(marks,i)
        end
    end
    -- 光束：从手里到落点的一根细红线（按住时）
    local beam=w.endlessBeam
    if beam then
        beam.t=beam.t-dt
        local p=w.player.node.position
        if beam.t<=0 then if w.endlessBeamNode then w.endlessBeamNode.enabled=false end;w.endlessBeam=nil
        else
            if not w.endlessBeamNode then w.endlessBeamNode=EW.shape(w.root,'Box',Vector3.ZERO,Vector3.ONE,fxMat(w,'laser',1,.2,.15)) end
            local dx,dz=beam.x-p.x,beam.z-p.z;local len=math.max(.1,math.sqrt(dx*dx+dz*dz))
            local n=w.endlessBeamNode;n.enabled=true
            n.position=Vector3((p.x+beam.x)/2,.7,(p.z+beam.z)/2);n.scale=Vector3(.05,.05,len)
            n.rotation=Quaternion(math.deg(math.atan(1.3,len)),math.deg(math.atan(dx,dz)),0)
        end
    end
end
-- 换关 / 离开时清掉飞行物
function M.clear(w)
    for _,sh in ipairs(w.endlessShots or {}) do sh.node:Remove() end
    for _,f in ipairs(w.endlessFlashes or {}) do f.node:Remove() end
    for _,m in ipairs(w.endlessMarks or {}) do m.node:Remove() end
    w.endlessShots={};w.endlessFlashes={};w.endlessMarks={};w.endlessBeam=nil
end
return M
