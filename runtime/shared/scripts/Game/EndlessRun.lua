-- 无尽模式的一局：关卡号、整备面板等级、神器、补给、免费券、续命次数。纯逻辑，可无头测试。
-- 金币：关卡进行中以当关农场的 d.s.coins 为钱包，存档时写回 run.coins；面板购买传入当前余额、返回新余额。
local C=require('Game/EndlessConfig')
local R={};R.__index=R

local function branches() return require('Game/Domain').branches end
local function int(v,lo,hi) return type(v)=='number' and v==v and v%1==0 and v>=lo and v<=hi end
local function num(v,lo,hi) return type(v)=='number' and v==v and v>=lo and v<=hi end

function R.new(seed)
    seed=math.floor(tonumber(seed) or os.time())%2147483646+1
    return setmetatable({version=1,seed=seed,level=1,coins=0,levels={},attrs={},weapons={},owned={launcher=false},
        supplyTier=1,tickets=0,adTicketLevel=0,revivesUsed=0,revivedLevel=0,kingsKilled=0,princes=0,
        harvested=0,playTime=0,cleared=false},R)
end
function R:spec() return C.level(self.level,self.seed) end
function R:attr(id) return self.attrs[id] or 0 end
function R:weapon(id) return self.weapons[id] end

-- 一项升级的当前状态（面板一行）
function R:entry(id)
    local item=C.byId[id];local e={item=item,id=id}
    if item.kind=='branch' then
        local b=branches()[id];local lv=self.levels[id] or 1
        e.lv=lv-1;e.max=#b.values-1;e.count=lv-1
        e.value=tostring(b.values[lv])..(b.values[lv+1] and ('  →  '..b.values[lv+1]) or '')..' '..(b.unit or '')
    elseif item.kind=='attr' then
        e.lv=self:attr(id);e.max=item.max;e.count=e.lv;e.value=item.desc
    else
        local lv=self.weapons[id];e.owned=lv~=nil;e.lv=lv or 0;e.max=item.max;e.count=(lv or 1)-1;e.value=item.desc
    end
    if item.need and not self.owned[item.need] then e.locked='先领取'..(C.byId[item.need] and C.byId[item.need].name or '榴弹器') end
    if item.kind=='weapon' and not e.owned then e.locked='宝箱或工具补给获得' end
    e.full=e.lv>=e.max
    e.price=not e.full and C.itemPrice(item,e.count) or nil
    return e
end
function R:panel()
    local out={}
    for _,item in ipairs(C.items) do out[#out+1]=self:entry(item.id) end
    return out
end
-- 面板上最便宜的一项（HUD「升级」按钮提示用）
function R:cheapest()
    local best
    for _,e in ipairs(self:panel()) do
        if not e.locked and not e.full and (not best or e.price<best) then best=e.price end
    end
    return best
end
-- 先用免费券，再扣金币。返回 ok, 新余额, {cost=, ticket=, lv=}
function R:buy(id,coins)
    local item=C.byId[id];if not item then return false,coins,'未知升级' end
    local e=self:entry(id)
    if e.locked then return false,coins,e.locked end
    if e.full then return false,coins,'已满级' end
    local ticket=self.tickets>0
    if not ticket and coins<e.price then return false,coins,'金币不足' end
    if ticket then self.tickets=self.tickets-1 else coins=coins-e.price end
    if item.kind=='branch' then self.levels[id]=(self.levels[id] or 1)+1
    elseif item.kind=='attr' then self.attrs[id]=self:attr(id)+1
    else self.weapons[id]=self.weapons[id]+1 end
    return true,coins,{cost=ticket and 0 or e.price,ticket=ticket,lv=e.lv+1}
end

-- ---------------------------------------------------------------- 工具补给
function R:nextSupply() return C.supply[self.supplyTier] end
function R:grantSupply()
    local def=self:nextSupply();if not def then return nil end
    if def.tool then self.owned[def.tool]=true end
    if def.weapon then self:grantWeapon(def.weapon) end
    self.supplyTier=self.supplyTier+1
    return def
end
function R:buySupply(coins)
    local def=self:nextSupply()
    if not def then return false,coins,'补给已领完' end
    if not def.coins then return false,coins,'只能观看激励视频领取' end
    if coins<def.coins then return false,coins,'金币不足' end
    self:grantSupply();return true,coins-def.coins,def
end
function R:grantWeapon(id)
    self.weapons[id]=math.max(self.weapons[id] or 0,1)
    -- 补给链上的神器被宝箱先送了，补给这一步就算领过
    local def=self:nextSupply()
    if def and def.weapon==id then self.supplyTier=self.supplyTier+1 end
end
-- Boss 宝箱：必出一把还没有的神器；都有了就给等级最低的一把 +1；都满级折成金币
function R:bossReward()
    for _,id in ipairs(C.weaponOrder) do
        if not self.weapons[id] then self:grantWeapon(id);return {kind='weapon',id=id,lv=1} end
    end
    local pick
    for _,id in ipairs(C.weaponOrder) do
        local lv=self.weapons[id]
        if lv<C.byId[id].max and (not pick or lv<self.weapons[pick]) then pick=id end
    end
    if pick then self.weapons[pick]=self.weapons[pick]+1;return {kind='upgrade',id=pick,lv=self.weapons[pick]} end
    return {kind='coins'}
end
-- Boss 宝箱看视频：刚拿到的神器直接升到 Lv2（或再 +1）
function R:bossDouble(id)
    local lv=self.weapons[id];if not lv or lv>=C.byId[id].max then return false end
    self.weapons[id]=lv+1;return true
end

-- ---------------------------------------------------------------- 免费券、拽回
function R:canClaimTicket() return self.adTicketLevel~=self.level end
function R:claimTicket()
    if not self:canClaimTicket() then return false end
    self.adTicketLevel=self.level;self.tickets=self.tickets+1;return true
end
function R:revivesLeft() return math.max(0,C.reviveLimit-self.revivesUsed) end
function R:canRevive() return self.revivesUsed<C.reviveLimit and self.revivedLevel~=self.level end
function R:revive()
    if not self:canRevive() then return false end
    self.revivesUsed=self.revivesUsed+1;self.revivedLevel=self.level;return true
end

-- ---------------------------------------------------------------- 写进当关农场
function R:applyTo(d)
    local s=d.s;local b=branches()
    for _,item in ipairs(C.items) do
        if item.kind=='branch' then
            local lv=math.max(1,math.min(#b[item.id].values,self.levels[item.id] or 1))
            s.levels[item.id]=lv
        end
    end
    s.owned.launcher=self.owned.launcher==true or nil
    for _,id in ipairs(C.weaponOrder) do s.owned[id]=self.weapons[id]~=nil or nil end
    if not s.owned[s.tool] then s.tool='fork' end
    s.dirty=true
end
-- 下一关
function R:advance()
    self.level=self.level+1;self.cleared=false;self.stage=nil
end

-- ---------------------------------------------------------------- 存档
function R:snapshot()
    local t={version=1,seed=self.seed,level=self.level,coins=self.coins,levels={},attrs={},weapons={},
        owned={launcher=self.owned.launcher==true},supplyTier=self.supplyTier,tickets=self.tickets,
        adTicketLevel=self.adTicketLevel,revivesUsed=self.revivesUsed,revivedLevel=self.revivedLevel,
        kingsKilled=self.kingsKilled,princes=self.princes,harvested=self.harvested,playTime=self.playTime,
        cleared=self.cleared==true,stage=self.stage}
    for k,v in pairs(self.levels) do t.levels[k]=v end
    for k,v in pairs(self.attrs) do t.attrs[k]=v end
    for k,v in pairs(self.weapons) do t.weapons[k]=v end
    return t
end
-- 校验并重建；任何字段不合法返回 nil, 原因
function R.fromSnapshot(t)
    if type(t)~='table' or t.version~=1 then return nil,'版本不符' end
    if not int(t.seed,1,2147483647) or not int(t.level,1,100000) then return nil,'关卡数据无效' end
    if not num(t.coins,0,1e12) or not int(t.tickets,0,1000) or not int(t.supplyTier,1,#C.supply+1) then return nil,'金币或补给无效' end
    for _,k in ipairs({'adTicketLevel','revivesUsed','revivedLevel','kingsKilled','princes','harvested'}) do
        if not int(t[k],0,1e9) then return nil,k..' 无效' end
    end
    if t.revivesUsed>C.reviveLimit or not num(t.playTime,0,1e9) then return nil,'续命次数无效' end
    local r=R.new(t.seed);local b=branches()
    for k,v in pairs(type(t.levels)=='table' and t.levels or {}) do
        local item=C.byId[k]
        if not item or item.kind~='branch' or not int(v,1,#b[k].values) then return nil,'升级数据无效' end
        r.levels[k]=v
    end
    for k,v in pairs(type(t.attrs)=='table' and t.attrs or {}) do
        local item=C.byId[k]
        if not item or item.kind~='attr' or not int(v,0,item.max) then return nil,'属性数据无效' end
        r.attrs[k]=v
    end
    for k,v in pairs(type(t.weapons)=='table' and t.weapons or {}) do
        local item=C.byId[k]
        if not item or item.kind~='weapon' or not int(v,1,item.max) then return nil,'神器数据无效' end
        r.weapons[k]=v
    end
    for _,k in ipairs({'level','coins','tickets','supplyTier','adTicketLevel','revivesUsed','revivedLevel','kingsKilled','princes','harvested','playTime'}) do r[k]=t[k] end
    r.owned.launcher=type(t.owned)=='table' and t.owned.launcher==true
    r.cleared=t.cleared==true
    r.stage=type(t.stage)=='table' and t.stage or nil
    return r
end
return R
