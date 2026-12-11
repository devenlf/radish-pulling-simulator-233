-- 无尽模式的场景表现与命中判定（需要引擎；纯规则在 EndlessKing / EndlessFlow）。
--   build(w)        World:build 末尾：去掉经典互动（出售站、谷仓、拉杆、路牌），挂上萝卜王表现与「下一关」路牌
--   blast(w,...)    World:blast 开头：爆炸范围内的萝卜王挨打（榴弹、二段跳落地、爆炸萝卜 ×3、丰收冲击、丰收光环）
--   area(w,...)     World:harvestArea：草叉翻土 / 徒手作用区里的萝卜王挨打
-- 萝卜王用活萝卜模型 M02_living 放大 + 程序化王冠、铁甲箍、头顶血条；不加动态光（安卓 GLES 稳定）。
local C=require('Game/EndlessConfig')
local M={}
local Fx={};Fx.__index=Fx

local function flow() return require('Game/EndlessFlow') end
function M.build(w)
    local F=flow();local e=F.state
    w.endless=e;w.interactions={}
    -- World:build 已经清空了场景根节点：上一关的炮弹 / 兔子 / 标记 / 龙卷风节点都没了，只清列表
    w.endlessShots={};w.endlessFlashes={};w.endlessMarks={};w.endlessTornadoes={};w.endlessBeam=nil;w.endlessBeamNode=nil
    w.endlessStonesDirty=true
    if e then for _,b in ipairs(e.bombs or {}) do b.node=nil end end
    w.endlessFx=Fx.new(w)
    if w.d.s.endless.cleared then w.endlessFx:showNext() end
    if e then for _,b in ipairs({e.king,e.prince}) do if b and b:alive() then w.endlessFx:spawned(b,true) end end end
end
local function bosses()
    local e=flow().state;if not e then return {} end
    local out={}
    if e.king and e.king:active() then out[#out+1]=e.king end
    for _,k in ipairs(e.decoys or {}) do if k:active() then out[#out+1]=k end end
    if e.prince and e.prince:active() then out[#out+1]=e.prince end
    return out
end
M.bosses=bosses
local function hit(w,boss,amount,single,source)
    local dealt=boss:damage(amount,single,source)
    if dealt>0 then
        local e=flow().state
        if e then e.lastHit={amount=dealt,t=.8,shell=boss.shell>0} end
        if w.endlessFx then w.endlessFx:hit(boss) end
    end
    return dealt
end
M.hit=hit
function M.blast(w,x,z,radius,power)
    -- 爆炸萝卜（World:updateSpecial / 打断 / 狂暴王召唤）固定半径 3.5、拔力 12
    local source=(radius==3.5 and power==12) and 'explosive' or 'blast'
    for _,b in ipairs(bosses()) do
        if b:within(x,z,radius) then hit(w,b,power,power,source) end
    end
    -- 石头田：爆炸炸碎石头
    local d=w.d
    if d.breakStones and d:breakStones(x,z,radius,power)>0 then w.endlessStonesDirty=true end
    -- 爆炸萝卜炸到玩家会晕（狂暴王召唤的；或者本关有「爆炸萝卜潮」词缀）
    local e=flow().state
    if source=='explosive' and e and (e.spec.bombs or w.endlessOwnBomb) then
        local p=w.player.node.position
        if (p.x-x)^2+(p.z-z)^2<=radius*radius then flow().stunWorld(w,C.bomb.stun) end
    end
end
function M.area(w,tool,x,z,radius,yaw)
    local d=w.d
    if tool~='hands' and tool~='fork' then return end
    local power=(tool=='hands' and d:value('hand_power')*d:multiplier('hand_power') or d:value('fork_power'))*d:multiplier('pull_power')
    for _,b in ipairs(bosses()) do
        local inside
        if tool=='fork' then
            local angle=math.rad(yaw or w.player.yaw);local dx,dz=b.x-x,b.z-z
            local across=dx*math.cos(angle)-dz*math.sin(angle);local along=dx*math.sin(angle)+dz*math.cos(angle)
            inside=math.abs(across)<=radius+b.radius and math.abs(along)<=d:value('fork_length')/2+b.radius
        else inside=b:within(x,z,radius) end
        if inside then hit(w,b,power,power,tool) end
    end
end
-- 相机射线是否看着萝卜王（徒手 / 草叉 / 神器的近战瞄准）
function M.aimed(w,reach)
    local cam=w.player.cameraNode;local o=cam.worldPosition;local dir=cam.worldDirection
    local best,bestDist
    for _,b in ipairs(bosses()) do
        local dist=b:rayHit(o.x,o.y,o.z,dir.x,dir.y,dir.z,reach,w.endlessFx and w.endlessFx:groundY(b) or 0)
        if dist and (not bestDist or dist<bestDist) then best,bestDist=b,dist end
    end
    return best,bestDist
end

-- ---------------------------------------------------------------- 表现
function Fx.new(w) return setmetatable({w=w,views={},t=0},Fx) end
local function mat(r,g,b)
    local m=Material:new();m:SetTechnique(0,cache:GetResource('Technique','Techniques/PBR/PBRNoTexture.xml'))
    m:SetShaderParameter('MatDiffColor',Variant(Color(r,g,b,1)));m:SetShaderParameter('Roughness',Variant(.6));return m
end
function Fx:material(name,r,g,b)
    self.mats=self.mats or {}
    if not self.mats[name] then self.mats[name]=mat(r,g,b) end
    return self.mats[name]
end
local function shape(parent,model,pos,scale,material)
    local n=parent:CreateChild(model);n.position=pos;n.scale=scale
    local m=n:CreateComponent('StaticModel');m.model=cache:GetResource('Model','Models/'..model..'.mdl');m.material=material;m.castShadows=false
    return n
end
function Fx:groundY(b)
    local v=self.views[b];if v and v.groundAt and v.gx==b.x and v.gz==b.z then return v.groundAt end
    local y=self.w:livingGround(b.x,b.z)
    if v then v.groundAt=y;v.gx=b.x;v.gz=b.z end
    return y
end
function Fx:spawned(b,instant)
    local old=self.views[b];if old then old.node:Remove();if old.bar then old.bar:Remove() end;if old.mound then old.mound:Remove() end end
    local w=self.w;local n=w.root:CreateChild('EndlessKing')
    local mesh=w:asset('M02_living',n)
    local height=1
    if mesh then
        local model=mesh:GetComponent('StaticModel');local bb=model.model.boundingBox
        mesh.position=Vector3(-bb.center.x,-bb.min.y,-bb.center.z);height=bb.size.y
    else
        shape(n,'Cone',Vector3(0,.5,0),Vector3(.4,1,.4),w.orange)
    end
    local scale=b.spec.scale or 3
    local unit=1/height -- 模型统一到 1 米高，再按 scale 放大
    n.scale=Vector3.ONE*scale*unit*.62
    local gold=self:material('gold',1,.78,.12)
    -- 分身没有王冠（戴王冠的才是真身）
    local crown
    if b.kind~='decoy' then
        crown=n:CreateChild('Crown');crown.position=Vector3(0,height*1.02,0)
        shape(crown,'Cylinder',Vector3(0,0,0),Vector3(height*.34,height*.12,height*.34),gold)
        for i=0,4 do
            local a=i/5*math.pi*2
            shape(crown,'Cone',Vector3(math.sin(a)*height*.14,height*.1,math.cos(a)*height*.14),Vector3(height*.07,height*.14,height*.07),gold)
        end
        if b.kind=='prince' then crown.scale=Vector3.ONE*.7 end
    end
    local shell
    if b.shellMax>0 then
        shell=shape(n,'Cylinder',Vector3(0,height*.45,0),Vector3(height*.78,height*.42,height*.78),self:material('steel',.45,.5,.55))
    end
    -- 头顶血条（不跟随模型缩放）
    local bar=w.root:CreateChild('KingBar')
    local bg=shape(bar,'Box',Vector3(0,0,0),Vector3(1.6,.14,.04),self:material('barbg',.12,.1,.08))
    local fill=shape(bar,'Box',Vector3(0,0,-.03),Vector3(1.56,.1,.04),self:material('barhp',.92,.18,.12))
    local armor=shape(bar,'Box',Vector3(0,.13,-.03),Vector3(1.56,.06,.04),self:material('barsh',.7,.75,.8))
    self.views[b]={node=n,mesh=mesh,crown=crown,shell=shell,bar=bar,fill=fill,armor=armor,height=height,
        worldHeight=scale*.62,scale=scale*unit*.62,t=0,instant=instant}
    for i=1,6 do w:soilFeedback(b.x+(math.random()-.5),b.z+(math.random()-.5),2) end
end
function Fx:hit(b)
    local v=self.views[b];if v then v.flash=.15 end
end
function Fx:showNext()
    if self.sign then return end
    local w=self.w;local x,z=3.2,2.2
    local root=w.root:CreateChild('NextLevelSign');root.position=Vector3(x,0,z)
    shape(root,'Cylinder',Vector3(0,.8,0),Vector3(.14,1.6,.14),w.wood)
    shape(root,'Box',Vector3(0,1.55,0),Vector3(1.5,.55,.1),self:material('sign',1,.55,.08))
    self.signArrow=shape(root,'Cone',Vector3(0,2.25,0),Vector3(.45,.45,.45),self:material('gold',1,.78,.12))
    self.signArrow.rotation=Quaternion(180,0,0)
    self.sign=root
    w.interactions[#w.interactions+1]={kind='endless_next',name='下一关 · 整备',x=x,z=z}
end
local function smooth(t) t=math.max(0,math.min(1,t));return t*t*(3-2*t) end
function Fx:update(dt)
    self.t=self.t+dt
    local w=self.w;local cam=w.player.cameraNode
    if self.signArrow then self.signArrow.position=Vector3(0,2.25+math.sin(self.t*4)*.12,0) end
    for b,v in pairs(self.views) do
        v.t=v.t+dt
        local ground=self:groundY(b)
        local sink=0;local spin=0;local lift=0
        if b.state=='emerge' then sink=v.instant and 0 or (1-smooth(1-b.stateT/C.emerge))
        elseif b.state=='burrow' then
            sink=smooth(1-b.stateT/C.burrow.duration)
            if not v.mound then v.mound=shape(w.root,'Sphere',Vector3(b.toX,0,b.toZ),Vector3(1.4,.35,1.4),w.soil) end
            v.mound.scale=Vector3(1.4,.2+.3*sink,1.4)
            if sink>.5 and v.mound then sink=1 end
        elseif b.state=='dig' then sink=smooth(1-b.stateT/C.escapeDig)
        elseif b.state=='dead' then
            v.dead=(v.dead or 0)+dt;lift=v.dead*v.dead*6;spin=v.dead*720
        end
        if b.state~='burrow' and v.mound then v.mound:Remove();v.mound=nil end
        local wobble=b.state=='eat' and 22 or 0
        local squash=b.hitT>0 and math.sin(b.hitT/.22*math.pi)*.18 or 0
        if b.enraged and b:enraged() then squash=squash+math.sin(self.t*18)*.05 end
        local hop=(b.state=='roam') and math.abs(math.sin(self.t*(b.fleeT>0 and 14 or 7)))*.08*v.worldHeight or 0
        v.node.position=Vector3(b.x,ground-sink*v.worldHeight*1.1+hop+lift,b.z)
        v.node.rotation=Quaternion(wobble,math.deg(b.heading)+spin,0)
        v.node.scale=Vector3(1+squash,1-squash,1+squash)*v.scale
        if v.shell then v.shell.enabled=b.shell>0 end
        -- 血条：朝向相机，只在地面以上显示
        local f=math.max(.001,b:fraction())
        v.fill.scale=Vector3(1.56*f,.1,.04);v.fill.position=Vector3(-.78*(1-f),0,-.03)
        local sf=b:shellFraction()
        v.armor.enabled=sf>0;v.armor.scale=Vector3(1.56*math.max(.001,sf),.06,.04);v.armor.position=Vector3(-.78*(1-sf),.13,-.03)
        v.bar.position=Vector3(b.x,ground+v.worldHeight*(1.25-sink)+.35+lift,b.z)
        v.bar.rotation=Quaternion(0,w.player.yaw,0)
        v.bar.enabled=b.state~='dead' and sink<.6
        if b.state=='dead' and v.dead>1.1 then
            if w.blastFX then w.blastFX:explode(b.x,b.z,3,'pulse') end
            for i=1,8 do w:soilFeedback(b.x+(math.random()-.5)*2,b.z+(math.random()-.5)*2,2) end
            v.node:Remove();v.bar:Remove();if v.mound then v.mound:Remove() end
            self.views[b]=nil
        elseif b.state=='escaped' then
            for i=1,4 do w:soilFeedback(b.x+(math.random()-.5),b.z+(math.random()-.5),2) end
            v.node:Remove();v.bar:Remove();if v.mound then v.mound:Remove() end
            self.views[b]=nil
        end
    end
    self:updateBombs(dt)
    self:updateAffixes()
    local _=cam
end
-- 狂暴王召唤的爆炸萝卜：原版 M03_explosive 模型，蹦跳着追玩家
function Fx:updateBombs(dt)
    local e=flow().state;local w=self.w
    local live={}
    for _,b in ipairs(e and e.bombs or {}) do
        live[b]=true
        if not b.node then
            b.node=w:asset('M03_explosive',nil,Vector3(b.x,0,b.z)) or shape(w.root,'Sphere',Vector3(b.x,.3,b.z),Vector3(.5,.5,.5),self:material('bomb',.9,.2,.1))
            self.bombs=self.bombs or {};self.bombs[b]=b.node
            for i=1,3 do w:soilFeedback(b.x+(math.random()-.5),b.z+(math.random()-.5),2) end
        end
        local blink=b.fuse<1.5 and (math.floor(self.t*10)%2==0) and 1.15 or 1
        b.node.position=Vector3(b.x,math.abs(math.sin(self.t*12+b.fuse))*.12,b.z);b.node.scale=Vector3.ONE*blink
    end
    for b,node in pairs(self.bombs or {}) do
        if not live[b] then node:Remove();self.bombs[b]=nil end
    end
end
-- 词缀表现：石头田的石头、金萝卜田的金光（只画玩家附近 15 米；走动 2.5 米或石头被炸碎时刷新）
local AFFIX_RADIUS=15
function Fx:affixGroup(name,model,material)
    self.groups=self.groups or {}
    if not self.groups[name] then
        local node=self.w.root:CreateChild('Affix'..name)
        local group=node:CreateComponent('StaticModelGroup')
        group.model=cache:GetResource('Model','Models/'..model..'.mdl');group.material=material;group.castShadows=false
        self.groups[name]={node=node,group=group,pool={}}
    end
    return self.groups[name]
end
function Fx:fillGroup(g,list,place)
    g.group:RemoveAllInstanceNodes()
    for i,item in ipairs(list) do
        local n=g.pool[i];if not n then n=g.node:CreateChild('I');g.pool[i]=n end
        place(n,item);g.group:AddInstanceNode(n)
    end
end
function Fx:updateAffixes()
    local w=self.w;local d=w.d
    if not d.stoneList or (#d.stoneList==0 and #d.goldList==0) then return end
    local p=w.player.node.position;local last=self.affixAt
    local moved=not last or (p.x-last.x)^2+(p.z-last.z)^2>6.25 -- 走 2.5 米刷新一次
    local goldDirty=self.goldRevision~=d.rootRevision and (self.t-(self.goldAt or -9))>.8
    if not moved and not w.endlessStonesDirty and not goldDirty then return end
    self.affixAt={x=p.x,z=p.z};w.endlessStonesDirty=false;self.goldRevision=d.rootRevision;self.goldAt=self.t
    local r2=AFFIX_RADIUS*AFFIX_RADIUS
    if #d.stoneList>0 then
        local list={}
        for _,s in ipairs(d.stoneList) do
            if not d.broken[s.id] and (s.x-p.x)^2+(s.z-p.z)^2<=r2 then list[#list+1]=s end
        end
        local g=self:affixGroup('Stones','Sphere',self:material('stone',.52,.5,.46))
        self:fillGroup(g,list,function(n,s)
            local k=.75+(s.id%7)*.06
            n.position=Vector3(s.x,.06,s.z);n.scale=Vector3(.34*k,.22*k,.3*k);n.rotation=Quaternion(0,(s.id*37)%360,0)
        end)
    end
    if #d.goldList>0 then
        local list={}
        for _,c in ipairs(d.goldList) do
            if d:state(2,c.id)==0 and (c.x-p.x)^2+(c.z-p.z)^2<=r2 then list[#list+1]=c end
        end
        local g=self:affixGroup('Gold','Sphere',self:material('goldglow',1,.82,.2))
        self:fillGroup(g,list,function(n,c) n.position=Vector3(c.x,.72,c.z);n.scale=Vector3(.13,.13,.13) end)
    end
end
M.Fx=Fx
M.shape=shape
return M
