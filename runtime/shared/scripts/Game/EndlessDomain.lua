-- 无尽模式的一关农场：沿用萝卜原版 Domain（拔取判定、抗力、散落、补给箱、空间索引全部照用），只改：
--   - 田地只有「练习田占位 + 本关田」两块，当前在第 2 块（0.38 米间距、不出田门/图腾/泉水）；
--   - 拔出来的萝卜直接按无尽价入账（不进背包、不用跑出售站）：pull 成功后排队，下一帧 flush；
--     草叉自动收集 / 徒手拾取走 pickup，同样直接入账；
--   - 萝卜长短按关卡种子与长萝卜占比生成；萝卜王吃掉的萝卜不算进度也不给钱；
--   - 不走模式存档（s.endless 标记；main.lua 的 game:save 改走 EndlessFlow.save）。
local D=require('Game/Domain')
local C=require('Game/EndlessConfig')
local Traits=require('Game/CarrotTraits')
local Supplies=require('Game/Supplies')
local E=setmetatable({},{__index=D});E.__index=E

local function copy(v)
    if type(v)~='table' then return v end
    local o={};for k,x in pairs(v) do o[k]=copy(x) end;return o
end
local function key(id) return string.format('%.0f',id) end
local function field() return {unlocked=true,sold=0,states={},damage={},loose={},keyClaimed=true,clear=false,
    livingCaptured=false,totem=false,stations={},chests={},capturedLiving={}} end

-- spec：EndlessConfig.level()；run：EndlessRun；settings：玩家在经典 / 爆爽里的设置（操作布局、灵敏度等）
function E.create(spec,run,settings)
    local d=D.new(nil,'classic');setmetatable(d,E)
    local s=d.s
    d.zoneDefs={
        {id='T00',name='练习田',carrot_count=10,soil_resistance=7,key_at_sold_fraction=1},
        {id='EN'..spec.level,name='第 '..spec.level..' 关',carrot_count=spec.carrots,soil_resistance=spec.soil,
            key_at_sold_fraction=C.targetFraction,clear_at_sold_fraction=1,living_carrot_required=0,
            living_carrot_total=0,living_active_max=0,extra_sell_point_cost=0},
    }
    s.zones={field(),field()};s.zones[1].sold=10;s.zones[1].clear=true
    for id=1,10 do s.zones[1].states[tostring(id)]=3 end
    s.zone=2;s.totalSold=0;s.keys=0
    s.onboarding={version=1,status='complete',step=9,completionSeen=true}
    s.startSupplyStep=99
    if type(settings)=='table' then s.settings=copy(settings) end
    s.owned={hands=true,fork=true};s.tool='fork'
    s.levels.hand_hold=2;s.levels.fork_collect=2;s.levels.inventory=#D.branches.inventory.values
    s.coins=run and run.coins or 0
    s.endless={version=1,level=spec.level,seed=spec.seed,eaten=0,taken=0,harvested=0,earned=0,elapsed=0}
    s.supplies=nil;d.supplyLayouts=nil;d.supplyAnchors=nil;Supplies.init(d)
    d.spec=spec;d.run=run;d.pending={};d.traitCache={}
    d:plantAffixes()
    if run then run:applyTo(d) end
    return d
end
-- 词缀：石头田（石头占格，状态记 3：不渲染、拔不动；爆炸炸碎）、金萝卜田（金萝卜格子列表，表现层画金光）
function E:plantAffixes()
    local spec=self.spec;local f=self.s.zones[2]
    self.stoneSet={};self.stoneList={};self.broken={};self.goldSet={};self.goldList={}
    if not spec.stones and not spec.gold then return end
    local anchors=self.supplyAnchors and self.supplyAnchors[2] or {}
    for id=1,spec.carrots do
        if spec.stones and C.isStone(spec,id) and not anchors[id] then
            local x,z=self:position(2,id)
            self.stoneSet[id]=true;self.stoneList[#self.stoneList+1]={id=id,x=x,z=z};f.states[key(id)]=3
        elseif spec.gold and C.isGold(spec,id) then
            local x,z=self:position(2,id)
            self.goldSet[id]=true;self.goldList[#self.goldList+1]={id=id,x=x,z=z}
        end
    end
    self.rootRevision=(self.rootRevision or 0)+1
end
function E:isStone(id) return self.stoneSet[id]==true end
function E:stoneLeft(id) return self.stoneSet[id]==true and not self.broken[id] end
-- 爆炸炸碎石头（拔力 ≥ 8 才算爆炸；丰收光环之类的小拔力不算）。返回炸碎的块数。
function E:breakStones(x,z,radius,power)
    if not self.spec.stones or power<8 then return 0 end
    local n=0;local r2=radius*radius
    for _,s in ipairs(self.stoneList) do
        if not self.broken[s.id] and (s.x-x)^2+(s.z-z)^2<=r2 then
            self.broken[s.id]=true;n=n+1
            local coins=self:unitPrice()*C.affixFx.stonePay;self.s.coins=self.s.coins+coins
            local e=self.s.endless;e.earned=e.earned+coins;e.stones=(e.stones or 0)+1
        end
    end
    if n>0 then self.stoneRevision=(self.stoneRevision or 0)+1;self.s.dirty=true end
    return n
end
-- 每根萝卜的金币倍数（金萝卜 ×10、长萝卜田的长萝卜 ×2）
function E:payMul(z,id)
    if z~=2 then return 1 end
    local spec=self.spec
    if spec.gold and self.goldSet[id] then return C.affixFx.goldPay end
    if spec.long and select(2,self:carrotTrait(z,id))==3 then return C.affixFx.longPay end
    return 1
end
-- 关卡存档里的田地状态还原（萝卜状态、累计伤害、补给箱、已售、金币）
function E:stage()
    self:flush()
    local f=self.s.zones[2];local states={}
    for k,v in pairs(f.states) do if not self.stoneSet[tonumber(k)] then states[k]=v end end
    local broken={};for id in pairs(self.broken) do broken[#broken+1]=id end
    return {level=self.spec.level,states=states,damage=copy(f.damage),sold=f.sold,coins=self.s.coins,
        supplies=copy(self.s.supplies),endless=copy(self.s.endless),tool=self.s.tool,broken=broken}
end
function E:restore(t)
    if type(t)~='table' or t.level~=self.spec.level then return false end
    local f=self.s.zones[2];local n=self.spec.carrots
    for k,v in pairs(type(t.states)=='table' and t.states or {}) do
        local id=tonumber(k)
        if id and id>=1 and id<=n and id%1==0 and (v==3) then f.states[key(id)]=3 end
    end
    for k,v in pairs(type(t.damage)=='table' and t.damage or {}) do
        local id=tonumber(k)
        if id and id>=1 and id<=n and type(v)=='number' and v>0 and v<1e6 and not f.states[key(id)] then f.damage[key(id)]=v end
    end
    if type(t.sold)=='number' and t.sold>=0 and t.sold<=n then f.sold=math.floor(t.sold) end
    if type(t.coins)=='number' and t.coins>=0 and t.coins<1e12 then self.s.coins=t.coins end
    if type(t.supplies)=='table' then self.s.supplies=copy(t.supplies);self.supplyLayouts=nil;Supplies.init(self) end
    if type(t.endless)=='table' then
        for k,v in pairs(t.endless) do if type(v)=='number' or type(v)=='boolean' then self.s.endless[k]=v end end
    end
    if t.tool and self.s.owned[t.tool] then self.s.tool=t.tool end
    for _,id in ipairs(type(t.broken)=='table' and t.broken or {}) do
        if type(id)=='number' and self.stoneSet[id] then self.broken[id]=true end
    end
    self.looseIndex=nil;self.rootRevision=(self.rootRevision or 0)+1
    return true
end
-- 萝卜长短：按关卡种子哈希，短 30% / 长 longWeight% / 其余普通
function E:carrotTrait(z,id)
    if z~=2 then return Traits.get(z,id) end
    local c=self.traitCache[id];if c then return c[1],c[2] end
    local h=((id+self.spec.seed*31)*48271)%2147483647;h=(h*48271)%2147483647
    local roll=h%100;local index=roll<30 and 1 or roll<30+self.spec.longWeight and 3 or 2
    local tier=Traits.tiers[index]
    self.traitCache[id]={tier,index}
    return tier,index
end
function E:unitPrice()
    return self.spec.price*(1+C.byId.midas.per*(self.run and self.run:attr('midas') or 0))*self:multiplier('sell_income')
end
function E:multiplier(stat)
    local m=D.multiplier(self,stat)
    if stat=='pull_power' and self.run then m=m*(1+C.byId.power.per*self.run:attr('power'))*(1+C.byId.overload.per*self.run:attr('overload')) end
    return m
end
-- 入账：只对已拔出（散落）的萝卜生效
function E:collect(z,id)
    if self:state(z,id)~=1 then return false end
    self:setState(z,id,3);self.s.zones[z].loose[key(id)]=nil
    local f=self.s.zones[z];f.sold=f.sold+1;self.s.totalSold=self.s.totalSold+1
    local mul=self:payMul(z,id);local coins=self:unitPrice()*mul;self.s.coins=self.s.coins+coins
    local e=self.s.endless;e.harvested=e.harvested+1;e.earned=e.earned+coins
    if mul>=C.affixFx.goldPay then e.gold=(e.gold or 0)+1;if self.onGold then self.onGold(coins) end end
    self:notify('sell')
    return true
end
function E:pull(z,id,power,x,y)
    local freed=D.pull(self,z,id,power,x,y)
    if freed then self.pending[#self.pending+1]={z,id} end
    return freed
end
function E:pickup(z,id) return self:collect(z,id) end
-- 一帧结束时把这帧拔出来的萝卜全部入账（拔出动画照常播放，落地后自然消失）
function E:flush()
    local list=self.pending;if #list==0 then return 0 end
    self.pending={};local n=0
    for _,r in ipairs(list) do if self:collect(r[1],r[2]) then n=n+1 end end
    return n
end
-- 萝卜王吃掉 / 卷走：状态记为 3，但不计进度和金币
function E:consume(z,id,why)
    local state=self:state(z,id)
    if state~=0 and state~=1 then return false end
    self:setState(z,id,3);self.s.zones[z].loose[key(id)]=nil;self.s.zones[z].damage[key(id)]=nil
    local e=self.s.endless;if why=='taken' then e.taken=e.taken+1 else e.eaten=e.eaten+1 end
    return true
end
function E:progress()
    return self.s.zones[2].sold,self.spec.target
end
function E:remaining()
    local f=self.s.zones[2];local e=self.s.endless
    return self.spec.carrots-f.sold-e.eaten-e.taken-#self.stoneList
end
function E:fieldValue() return (self.spec.carrots-#self.stoneList)*self:unitPrice() end
-- 萝卜疯长（混合萝卜王）：把 (x,z) 周围 radius 内已经没了的格子长回萝卜，最多 count 根；返回长回的根数
function E:regrow(x,z,radius,count)
    local def=self.zoneDefs[2];local cols=math.ceil(math.sqrt(def.carrot_count*1.3));local sp=.38
    local c0=math.floor(x/sp+(cols-1)/2+.5);local r0=math.floor((z-5)/sp+.5);local span=math.ceil(radius/sp)
    local f=self.s.zones[2];local n=0
    for dr=-span,span do
        for dc=-span,span do
            if n>=count then return n end
            local col,row=c0+dc,r0+dr
            if col>=0 and col<cols and row>=0 then
                local id=row*cols+col+1
                if id>=1 and id<=def.carrot_count and not self.stoneSet[id] and f.states[key(id)]==3 and not f.loose[key(id)] then
                    local px,pz=self:position(2,id)
                    if (px-x)^2+(pz-z)^2<=radius*radius then
                        self:setState(2,id,0);f.damage[key(id)]=nil;n=n+1
                    end
                end
            end
        end
    end
    return n
end
-- 田间补给箱领取（Supplies.collect 里 notify('supply')）：交给无尽流程掷宝箱神器（EndlessFlow.install 设 onCrate）
function E:notify(event,value)
    D.notify(self,event,value)
    if event=='supply' and self.onCrate then self.onCrate() end
end
-- 无尽农场不走模式存档；返回 true 只为让原版逻辑里的校验分支照常通过
function E:validate() return true end
return E
