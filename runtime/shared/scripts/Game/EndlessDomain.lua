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
    if run then run:applyTo(d) end
    return d
end
-- 关卡存档里的田地状态还原（萝卜状态、累计伤害、补给箱、已售、金币）
function E:stage()
    self:flush()
    local f=self.s.zones[2]
    return {level=self.spec.level,states=copy(f.states),damage=copy(f.damage),sold=f.sold,coins=self.s.coins,
        supplies=copy(self.s.supplies),endless=copy(self.s.endless),tool=self.s.tool}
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
    if stat=='pull_power' and self.run then m=m*(1+C.byId.power.per*self.run:attr('power')) end
    return m
end
-- 入账：只对已拔出（散落）的萝卜生效
function E:collect(z,id)
    if self:state(z,id)~=1 then return false end
    self:setState(z,id,3);self.s.zones[z].loose[key(id)]=nil
    local f=self.s.zones[z];f.sold=f.sold+1;self.s.totalSold=self.s.totalSold+1
    local coins=self:unitPrice();self.s.coins=self.s.coins+coins
    local e=self.s.endless;e.harvested=e.harvested+1;e.earned=e.earned+coins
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
    return self.spec.carrots-f.sold-e.eaten-e.taken
end
function E:fieldValue() return self.spec.carrots*self:unitPrice() end
-- 田间补给箱领取（Supplies.collect 里 notify('supply')）：交给无尽流程掷宝箱神器（EndlessFlow.install 设 onCrate）
function E:notify(event,value)
    D.notify(self,event,value)
    if event=='supply' and self.onCrate then self.onCrate() end
end
-- 无尽农场不走模式存档；返回 true 只为让原版逻辑里的校验分支照常通过
function E:validate() return true end
return E
