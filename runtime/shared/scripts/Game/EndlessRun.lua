-- 无尽模式的一局：关卡号、整备面板等级、神器、补给、宝箱神器、免费券、续命次数。纯逻辑，可无头测试。
-- 金币：关卡进行中以当关农场的 d.s.coins 为钱包，存档时写回 run.coins；面板购买传入当前余额、返回新余额。
-- 视频奖励与烧草（大海捞针）无尽海草塔一一对应：工具补给 = 火种补给、宝箱神器 = 宝箱神装、每关免费券、拽回 = 续时。
local C=require('Game/EndlessConfig')
local R={};R.__index=R

local function branches() return require('Game/Domain').branches end
local function int(v,lo,hi) return type(v)=='number' and v==v and v%1==0 and v>=lo and v<=hi end
local function num(v,lo,hi) return type(v)=='number' and v==v and v>=lo and v<=hi end
local function contains(list,x) for _,v in ipairs(list) do if v==x then return true end end return false end
local function now(t) return math.floor(tonumber(t) or os.time()) end
local SUPPLY_DONE=#C.supply+1

function R.new(seed)
    seed=math.floor(tonumber(seed) or os.time())%2147483646+1
    return setmetatable({version=1,seed=seed,level=1,coins=0,levels={},attrs={},weapons={},owned={launcher=false},
        supplyTier=1,tickets=0,adTicketLevel=0,revivesUsed=0,revivedLevel=0,kingsKilled=0,princes=0,
        harvested=0,playTime=0,cleared=false,pending={},godDry=0,godLevel=0},R)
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
    if item.from and self.level<item.from then e.locked='第 '..item.from..' 关起开放' end
    if item.kind=='weapon' and not e.owned then
        e.pending=self.pending[id]~=nil
        e.locked=e.pending and '宝箱已开出 · 看视频解锁' or contains(C.drop.weapons,id) and ('第 '..C.drop.minLevel..' 关起宝箱开出，看视频解锁')
            or '工具补给看视频领取'
    end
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

-- ---------------------------------------------------------------- 工具补给（同海草塔火种补给）
-- supplyTier：1 = 只有草叉，2 = 已有榴弹器，3 = 补给领完（已有旋耕收割机）
function R:nextSupply() return C.supply[self.supplyTier] end
-- 视频补给的终点（旋耕收割机）；领完返回 nil
function R:supplyGoal()
    if self.supplyTier>=SUPPLY_DONE then return nil end
    return C.supply[#C.supply]
end
-- 看 1 次视频：不论现在在哪一步，直接拿到补给链终点的神器，没买过的榴弹器一起给。返回终点 def。
function R:grantSupply()
    local goal=self:supplyGoal();if not goal then return nil end
    for i=self.supplyTier,#C.supply do
        local def=C.supply[i]
        if def.tool then self.owned[def.tool]=true end
        if def.weapon then self.weapons[def.weapon]=math.max(self.weapons[def.weapon] or 0,1) end
    end
    self.supplyTier=SUPPLY_DONE
    return goal
end
-- 金币只能买补给链上标了价的过渡工具（榴弹器）；界面只在视频不可用时露出
function R:buySupply(coins)
    local def=self:nextSupply()
    if not def then return false,coins,'补给已领完' end
    if not def.coins then return false,coins,'只能观看激励视频领取' end
    if coins<def.coins then return false,coins,'金币不足' end
    if def.tool then self.owned[def.tool]=true end
    self.supplyTier=self.supplyTier+1
    return true,coins-def.coins,def
end
function R:grantWeapon(id)
    self.weapons[id]=math.max(self.weapons[id] or 0,1)
    self.pending[id]=nil
    -- 补给链终点的神器拿到了，补给就算领完
    local goal=self:supplyGoal()
    if goal and goal.weapon==id then
        for i=self.supplyTier,#C.supply do local def=C.supply[i];if def.tool then self.owned[def.tool]=true end end
        self.supplyTier=SUPPLY_DONE
    end
end

-- ---------------------------------------------------------------- 宝箱神器（同海草塔宝箱神装）
-- pending[id] = 过期时刻（os.time 秒）；开出后保留 C.drop.offerSeconds，过期回到掉落池。
function R:dropPool()
    local out={}
    for _,id in ipairs(C.drop.weapons) do
        if not self.weapons[id] and not self.pending[id] then out[#out+1]=id end
    end
    return out
end
function R:expirePending(t)
    t=now(t);local gone={}
    for id,untilT in pairs(self.pending) do if untilT<=t then gone[#gone+1]=id end end
    table.sort(gone)
    for _,id in ipairs(gone) do self.pending[id]=nil end
    return gone
end
-- 每开一个宝箱调一次；chanceRoll / pickRoll 为 [0,1) 均匀数。每关最多开出 1 把，没开出就涨保底。
-- 第 4 关之前不开出，也不涨保底。返回开出的神器 id 或 nil。
function R:rollDrop(level,chanceRoll,pickRoll,t)
    t=now(t);self:expirePending(t)
    if level<C.drop.minLevel then return nil end
    local pool=self:dropPool()
    if #pool==0 or self.godLevel==level then return nil end
    if chanceRoll>=C.dropChance(self.godDry) then self.godDry=self.godDry+1;return nil end
    local id=pool[math.min(#pool-1,math.floor(math.max(0,pickRoll)*#pool))+1]
    self.godDry=0;self.godLevel=level;self.pending[id]=t+C.drop.offerSeconds
    return id
end
-- 还剩几秒（0 = 没有 / 已过期）
function R:pendingLeft(id,t)
    local untilT=self.pending[id];if not untilT then return 0 end
    return math.max(0,untilT-now(t))
end
-- 正在等看视频解锁的神器（按剩余时间从少到多）
function R:pendingList(t)
    t=now(t);local out={}
    for id,untilT in pairs(self.pending) do if untilT>t then out[#out+1]=id end end
    table.sort(out,function(a,b) return self.pending[a]<self.pending[b] end)
    return out
end
-- 看完视频：永久解锁（Lv1）
function R:unlockPending(id,t)
    self:expirePending(t)
    if not self.pending[id] or self.weapons[id] then self.pending[id]=nil;return false end
    self:grantWeapon(id);return true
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
        cleared=self.cleared==true,stage=self.stage,pending={},godDry=self.godDry,godLevel=self.godLevel}
    for k,v in pairs(self.levels) do t.levels[k]=v end
    for k,v in pairs(self.attrs) do t.attrs[k]=v end
    for k,v in pairs(self.weapons) do t.weapons[k]=v end
    for k,v in pairs(self.pending) do t.pending[k]=v end
    return t
end
-- 校验并重建；任何字段不合法返回 nil, 原因。t：当前时刻（os.time 秒，测试可注入）
function R.fromSnapshot(t,at)
    if type(t)~='table' or t.version~=1 then return nil,'版本不符' end
    if not int(t.seed,1,2147483647) or not int(t.level,1,100000) then return nil,'关卡数据无效' end
    -- 1.0.27 视频领旋耕时补给步数会多记 1（写成 4）：读档时收回到「领完」
    if int(t.supplyTier,1,SUPPLY_DONE+1) and t.supplyTier>SUPPLY_DONE then t.supplyTier=SUPPLY_DONE end
    if not num(t.coins,0,1e12) or not int(t.tickets,0,1000) or not int(t.supplyTier,1,SUPPLY_DONE) then return nil,'金币或补给无效' end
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
    -- 宝箱神器（1.0.27 的存档没有这些字段）
    if t.godDry~=nil and not int(t.godDry,0,1e6) then return nil,'宝箱保底无效' end
    if t.godLevel~=nil and not int(t.godLevel,0,100000) then return nil,'宝箱关卡无效' end
    r.godDry=t.godDry or 0;r.godLevel=t.godLevel or 0
    local cur=now(at)
    for id,untilT in pairs(type(t.pending)=='table' and t.pending or {}) do
        if not contains(C.drop.weapons,id) or not num(untilT,0,1e12) then return nil,'宝箱神器无效' end
        -- 伪造的远期过期时刻最多给到现在 + 5 分钟
        if not r.weapons[id] and untilT>cur then r.pending[id]=math.min(math.floor(untilT),cur+C.drop.offerSeconds) end
    end
    -- 补给链终点的神器已有 ⇒ 补给领完（含 1.0.27 Boss 宝箱先送了旋耕的局）
    local goal=C.supply[#C.supply]
    if goal.weapon and r.weapons[goal.weapon] then r.supplyTier=SUPPLY_DONE end
    if r.supplyTier>1 and C.supply[1].tool then r.owned[C.supply[1].tool]=true end
    return r
end
return R
