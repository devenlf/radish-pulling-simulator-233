-- 萝卜王 / 萝卜王子的纯逻辑：出场、走动找萝卜、吃萝卜回血、挨打、铁甲、钻地、逃跑倒计时、钻地逃跑、拽回。
-- 不碰场景节点；表现层（EndlessWorld）每帧读 x/z/state 画模型。环境通过 env 回调注入，便于无头测试：
--   env.findFood(x,z,r)    → 一根还在土里的萝卜 ref 或 nil
--   env.eat(ref)           → 吃掉（不算玩家进度和金币），成功返回 true
--   env.nearestFood(x,z,r) → 最近的萝卜坐标 x,z 或 nil
--   env.player             → {x=,z=}
--   env.random()           → [0,1)
-- 状态：emerge（钻出，1.5 秒，不计时）→ roam ⇄ eat（低头吃，僵直）/ burrow（钻地换位，无敌）
--       → dig（逃跑倒计时归零，钻地 2 秒，仍可打、伤害减半）→ escaped；血量打空 → dead。
-- 特性（spec.traits）：shell 铁甲、burrow 钻地、clone 分身（半血 emit 'split'，流程层生成假身；decoysAlive>0 时真身回血）、
--   berserk 狂暴（每 12 秒 emit 'summon' 召唤爆炸萝卜；<30% 血 emit 'rage'，移速 ×1.6、回血 ×2）、
--   regrow 疯长（每秒 emit 'regrow'，流程层在它脚下长回萝卜）。假身 kind='decoy'：不计时、不逃跑、不分身。
local C=require('Game/EndlessConfig')
local K={};K.__index=K

local function clamp(v,a,b) return math.max(a,math.min(b,v)) end
local function has(spec,trait)
    for _,t in ipairs(spec.traits or {}) do if t==trait then return true end end
    return false
end
-- opts: x,z, bounds{x0,x1,z0,z1}, timeBonus（拖延战术秒数）, slow（绊脚绳 0–1）, damageMul（弱点洞察）
function K.new(spec,opts)
    opts=opts or {}
    local self=setmetatable({spec=spec,kind=spec.kind,name=spec.name,maxHp=spec.hp,hp=spec.hp,
        x=opts.x or 0,z=opts.z or 10,heading=0,state='emerge',stateT=C.emerge,
        timeLeft=spec.time+(opts.timeBonus or 0),totalTime=spec.time+(opts.timeBonus or 0),
        eatT=C.eat.interval,fleeT=0,recent=0,recentT=0,seekT=0,burrowT=C.burrow.interval,
        bounds=opts.bounds or {x0=-8,x1=8,z0=5,z1=20},slow=clamp(opts.slow or 0,0,.6),damageMul=opts.damageMul or 1,
        revived=false,events={},hitT=0,warned=false,radius=spec.radius or C.radius},K)
    self.shellMax=has(spec,'shell') and math.floor(spec.hp*C.shell.fraction+.5) or 0
    self.shell=self.shellMax
    self.burrows=has(spec,'burrow')
    self.clones=has(spec,'clone');self.split=false;self.decoysAlive=0
    self.berserks=has(spec,'berserk');self.raged=false;self.summonT=C.berserk.every
    self.regrows=has(spec,'regrow');self.regrowT=C.regrow.every
    if spec.kind=='decoy' then self.stateT=C.emerge*.4 end
    return self
end
function K:traits() return self.spec.traits or {} end
-- 狂暴一旦触发就一直狂暴（回血回到 30% 以上也不解除）
function K:enraged() return self.berserks and (self.raged or self:fraction()<C.berserk.at) end
function K:healMul() return self:enraged() and C.berserk.healMul or 1 end
function K:emit(kind,data) data=data or {};data.kind=kind;self.events[#self.events+1]=data end
function K:pop() local e=self.events;self.events={};return e end
function K:alive() return self.state~='dead' and self.state~='escaped' end
function K:active() return self.state~='dead' and self.state~='escaped' and self.state~='burrow' end
function K:fraction() return self.maxHp>0 and math.max(0,self.hp/self.maxHp) or 0 end
function K:shellFraction() return self.shellMax>0 and math.max(0,self.shell/self.shellMax) or 0 end
function K:clampPos()
    local b=self.bounds;self.x=clamp(self.x,b.x0,b.x1);self.z=clamp(self.z,b.z0,b.z1)
end
function K:heal(fraction)
    self.hp=math.min(self.maxHp,self.hp+self.maxHp*fraction*self:healMul())
end
function K:update(dt,env)
    if not self:alive() then return end
    self.hitT=math.max(0,self.hitT-dt)
    self.recentT=self.recentT-dt;if self.recentT<=0 then self.recent=0 end
    if self.state=='emerge' then
        self.stateT=self.stateT-dt
        if self.stateT<=0 then self.state='roam';self:emit('emerged') end
        return
    end
    if self.state=='dig' then
        self.stateT=self.stateT-dt
        if self.stateT<=0 then self.state='escaped';self:emit('escaped') end
        return
    end
    if self.kind~='decoy' then
        self.timeLeft=self.timeLeft-dt
        if self.timeLeft<=10 and not self.warned then self.warned=true;self:emit('warn') end
        if self.timeLeft<=0 then
            self.timeLeft=0;self.state='dig';self.stateT=C.escapeDig;self:emit('dig');return
        end
    end
    -- 分身：假身活着时真身持续回血（钻地中也回）
    if self.decoysAlive>0 then self:heal(C.clone.heal*dt) end
    -- 狂暴：定时召唤爆炸萝卜（钻地中不召唤）
    if self.berserks and self.state~='burrow' then
        self.summonT=self.summonT-dt
        if self.summonT<=0 then self.summonT=C.berserk.every;self:emit('summon',{count=C.berserk.count,x=self.x,z=self.z}) end
    end
    -- 疯长：脚下长回萝卜
    if self.regrows and self.state~='burrow' then
        self.regrowT=self.regrowT-dt
        if self.regrowT<=0 then self.regrowT=C.regrow.every;self:emit('regrow',{x=self.x,z=self.z}) end
    end
    if self.state=='burrow' then
        self.stateT=self.stateT-dt
        if self.stateT<=0 then
            self.x,self.z=self.toX,self.toZ;self.state='roam';self.burrowT=C.burrow.interval
            local eaten=0
            for _=1,C.burrow.feast do
                local food=env.findFood(self.x,self.z,1.5)
                if not food or not env.eat(food) then break end
                eaten=eaten+1;self:heal(C.eat.heal)
            end
            self:emit('surface',{eaten=eaten})
        end
        return
    end
    if self.state=='eat' then
        self.stateT=self.stateT-dt
        if self.stateT<=0 then self.state='roam' end
        return
    end
    -- roam
    if self.burrows then
        self.burrowT=self.burrowT-dt
        if self.burrowT<=0 then
            local a=env.random()*math.pi*2;local r=C.burrow.hop*(.5+env.random()*.5)
            self.toX,self.toZ=self.x+math.sin(a)*r,self.z+math.cos(a)*r
            local b=self.bounds;self.toX=clamp(self.toX,b.x0,b.x1);self.toZ=clamp(self.toZ,b.z0,b.z1)
            self.state='burrow';self.stateT=C.burrow.duration;self:emit('burrow',{x=self.toX,z=self.toZ});return
        end
    end
    self.eatT=self.eatT-dt
    if self.eatT<=0 and self.fleeT<=0 then
        local food=env.findFood(self.x,self.z,C.eat.radius)
        if food and env.eat(food) then
            self:heal(C.eat.heal);self.state='eat';self.stateT=C.eat.stagger;self.eatT=C.eat.interval
            self:emit('eat',{x=food.x,z=food.z});return
        end
        self.eatT=.5
    end
    local speed=C.move.roam
    if self.fleeT>0 then
        self.fleeT=self.fleeT-dt;speed=C.move.flee
        local p=env.player or {x=self.x,z=self.z-1}
        local dx,dz=self.x-p.x,self.z-p.z;local len=math.sqrt(dx*dx+dz*dz)
        if len>.01 then self.heading=math.atan(dx,dz) end
    else
        self.seekT=self.seekT-dt
        if self.seekT<=0 then
            self.seekT=1
            local tx,tz=env.nearestFood(self.x,self.z,C.move.seek)
            self.tx,self.tz=tx,tz
            if tx then self.heading=math.atan(tx-self.x,tz-self.z)
            else self.heading=self.heading+(env.random()-.5)*2 end
        end
        -- 走到萝卜跟前就停下等着吃
        if self.tx and (self.tx-self.x)^2+(self.tz-self.z)^2<(C.eat.radius*.5)^2 then speed=0 end
    end
    speed=speed*(1-self.slow)
    if self:enraged() then speed=speed*C.berserk.speedMul end
    self.x=self.x+math.sin(self.heading)*speed*dt;self.z=self.z+math.cos(self.heading)*speed*dt
    local bx,bz=self.x,self.z;self:clampPos()
    if bx~=self.x or bz~=self.z then self.heading=self.heading+math.pi*.75 end
end
-- amount：拔力；single：单次命中的拔力（铁甲判定用，默认同 amount）。返回实际造成的伤害。
function K:damage(amount,single,source)
    if not self:active() or amount<=0 then return 0 end
    if self.state=='emerge' and self.stateT>C.emerge*.5 then return 0 end
    local mul=self.damageMul
    if self.state=='eat' then mul=mul*C.eat.staggerMul end
    if self.state=='dig' then mul=mul*C.digMul end
    if source=='explosive' then mul=mul*3 end
    local dealt=amount*mul;single=(single or amount)*mul
    if self.shell>0 then
        local hit=single>=C.shell.threshold and dealt or dealt*C.shell.weak
        self.shell=self.shell-hit
        if self.shell<=0 then
            dealt=-self.shell;self.shell=0;self:emit('shell')
        else dealt=0;self.hitT=.22;return hit end
    end
    self.hp=self.hp-dealt;self.hitT=.22
    self.recent=self.recent+dealt;self.recentT=1
    if self.recent>=self.maxHp*C.move.fleeDamage then self.fleeT=C.move.fleeTime;self.recent=0 end
    if self.hp<=0 then self.hp=0;self.state='dead';self:emit('dead');return dealt end
    if self.clones and not self.split and self.hp<=self.maxHp*C.clone.at then self.split=true;self:emit('split',{x=self.x,z=self.z}) end
    if self.berserks and not self.raged and self:enraged() then self.raged=true;self:emit('rage') end
    return dealt
end
-- 看视频拽回：带着剩下的血回来，逃跑时间 +20 秒
function K:revive(extra,x,z)
    if self.state~='escaped' and self.state~='dig' then return false end
    self.state='emerge';self.stateT=C.emerge;self.timeLeft=extra or C.reviveSeconds
    self.totalTime=self.timeLeft;self.warned=self.timeLeft<=10;self.revived=true
    if x then self.x,self.z=x,z;self:clampPos() end
    self.eatT=C.eat.interval;self.burrowT=C.burrow.interval
    return true
end
-- 射线命中（相机位置 o、方向 dir 已归一化）；身体按竖直胶囊（半径 radius，高 2.3×radius）
function K:rayHit(ox,oy,oz,dx,dy,dz,reach,groundY)
    if not self:active() then return nil end
    local r=self.radius*1.1;local top=(groundY or 0)+self.radius*2.4
    local px,pz=self.x-ox,self.z-oz
    local a=dx*dx+dz*dz;if a<1e-6 then return nil end
    local t=(px*dx+pz*dz)/a
    local cx,cz=ox+dx*t-self.x,oz+dz*t-self.z
    local miss=cx*cx+cz*cz;if miss>r*r then return nil end
    t=t-math.sqrt((r*r-miss)/a)
    if t<0 then t=0 end
    local y=oy+dy*t
    if y<(groundY or 0)-.1 or y>top then
        -- 斜着看向身体：再取最近点高度判一次
        local tc=(px*dx+pz*dz)/a;local yc=oy+dy*tc
        if yc<(groundY or 0)-.1 or yc>top then return nil end
        t=tc
    end
    local dist=t*math.sqrt(dx*dx+dy*dy+dz*dz)
    if dist>reach then return nil end
    return dist
end
function K:within(x,z,r) return (self.x-x)^2+(self.z-z)^2<=(r+self.radius)^2 end
function K:snapshot()
    return {kind=self.kind,hp=self.hp,shell=self.shell,x=self.x,z=self.z,state=self.state,stateT=self.stateT,
        timeLeft=self.timeLeft,totalTime=self.totalTime,revived=self.revived,warned=self.warned,toX=self.toX,toZ=self.toZ,burrowT=self.burrowT,
        split=self.split,raged=self.raged,summonT=self.summonT}
end
function K.restore(spec,t,opts)
    local k=K.new(spec,opts)
    if type(t)~='table' then return k end
    local function n(v,lo,hi) return type(v)=='number' and v==v and v>=lo and v<=hi end
    if n(t.hp,0,k.maxHp) then k.hp=t.hp end
    if n(t.shell,0,k.shellMax) then k.shell=t.shell end
    if n(t.x,-1e4,1e4) and n(t.z,-1e4,1e4) then k.x,k.z=t.x,t.z;k:clampPos() end
    local states={emerge=true,roam=true,eat=true,burrow=true,dig=true,escaped=true,dead=true}
    if states[t.state] then k.state=t.state end
    if k.state=='eat' or k.state=='burrow' then k.state='roam' end
    if n(t.stateT,0,60) then k.stateT=t.stateT end
    if n(t.timeLeft,0,600) then k.timeLeft=t.timeLeft end
    if n(t.totalTime,0,600) then k.totalTime=t.totalTime end
    k.revived=t.revived==true;k.warned=t.warned==true
    if n(t.burrowT,0,60) then k.burrowT=t.burrowT end
    k.split=t.split==true;k.raged=t.raged==true
    if n(t.summonT,0,60) then k.summonT=t.summonT end
    return k
end
return K
