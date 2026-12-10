-- 拔萝卜模拟器 233 版：本机战绩与称号（设计稿 docs/design/战绩与称号墙.md）。
-- 233 没有排行榜，原“排行榜”的三个入口改成“战绩”：只和自己比。纯本地存储，不联网、不需要输入文字；
-- 称号只做荣誉展示，不影响玩法数值，也不和看广告挂钩（看激励视频得到的金币不计入“赚到金币”）。
--
-- 存档 carrot_records_v1_{0,1}.json（双槽写入），与模式存档分开：点“新游戏”重开模式不会清掉战绩和称号。
-- 事件来源（install 时包装原版类方法，不改原版流程与返回值）：
--   Domain  sellRefs 出售数/金币 · pull 拔出（工具、长短、时段）· pickup 背包满自动装箱 · notify('key') 钥匙
--           capture 活萝卜 · upgrade/buyTool 单次花费 · refund 退款
--   World   harvestArea 当前工具 · blast 爆炸萝卜爆炸 / 一发榴弹拔出数
--   Player  jump 跳跃（含二段跳）· game.travel 地图传送（田门进入不算）
-- 田地、工具、升级、背包、通关等能从模式存档直接算的，每秒对照一次当前存档判定。
local Titles = require 'shim.records.titles'

local R = { revision = 0 }
R.Titles = Titles
R.modes = { 'classic', 'boom' }
R.modeNames = { classic = '经典模式', boom = '爆爽模式' }

local FILE = 'carrot_records_v1_'
local RANK = { common = 1, rare = 2, epic = 3, legend = 4 }

local function blank()
    local d = {
        version = 1, sequence = 0,
        totals = { sold = 0, coins = 0, pulls = 0, handPulls = 0, shortPulls = 0, longPulls = 0, living = 0, explosions = 0,
            keys = 0, jumps = 0, travels = 0, autoBox = 0, playSec = 0 },
        modes = {}, fields = {}, flags = {}, days = {}, dayCount = 0, firstDay = nil,
        titles = {}, equipped = nil,
    }
    for _, m in ipairs(R.modes) do d.modes[m] = { best = 0, sold = 0 }; d.fields[m] = {} end
    return d
end

local function readSlot(slot)
    if not fileSystem or not File or not cjson then return nil end
    local path = FILE .. slot .. '.json'
    if not fileSystem:FileExists(path) then return nil end
    local file = File(path, FILE_READ)
    if not file or not file:IsOpen() then return nil end
    local ok, data = pcall(function() return cjson.decode(file:ReadString()) end)
    file:Close()
    if ok and type(data) == 'table' and type(data.sequence) == 'number' and type(data.totals) == 'table' then return data end
end

local function merge(into, from)
    for k, v in pairs(from) do
        if type(v) == 'table' and type(into[k]) == 'table' then merge(into[k], v) else into[k] = v end
    end
    return into
end

function R.load()
    local a, b = readSlot(0), readSlot(1)
    local saved = (a and (not b or a.sequence >= b.sequence) and a) or b
    local d = blank()
    if saved then merge(d, saved) else d.fresh = true end
    R.data = d
    R.revision = R.revision + 1
    return d
end

-- 与原版存档同样的双槽：写完新槽才算数，坏一个槽也能读回上一份。
function R.save()
    local d = R.data
    if not d or not fileSystem or not File or not cjson then return false end
    d.fresh = nil
    d.sequence = (d.sequence or 0) + 1
    local ok, raw = pcall(cjson.encode, d)
    if not ok then return false end
    local file = File(FILE .. (d.sequence % 2) .. '.json', FILE_WRITE)
    if not file or not file:IsOpen() then return false end
    file:WriteString(raw); file:Close()
    R.dirty = false
    return true
end

local function data() return R.data or R.load() end
local function changed() R.dirty = true; R.revision = R.revision + 1 end
R.changed = changed

-- ------------------------------------------------------------------ 称号判定
local function owned(d, id) return d.titles[id] ~= nil end
function R.ownedCount(except)
    local d, n = data(), 0
    for id in pairs(d.titles) do if id ~= except and Titles.byId[id] then n = n + 1 end end
    return n
end
function R.isDone(t)
    local d = data()
    if t.collect then
        local need = t.collect > 0 and t.collect or (#Titles.list - 1)
        return R.ownedCount(t.id) >= need
    end
    local ok, done = pcall(t.done, d)
    return ok and done == true
end
function R.progress(t)
    if t.collect then
        local need = t.collect > 0 and t.collect or (#Titles.list - 1)
        return math.min(R.ownedCount(t.id), need), need
    end
    if t.progress then
        local ok, cur, max = pcall(t.progress, data())
        if ok then return cur, max end
    end
end

R.toasts = {}
function R.evaluate()
    local d = data()
    local gained = {}
    for _ = 1, 3 do -- 称号收集类依赖已获得数量，多扫几遍
        local any = false
        for _, t in ipairs(Titles.list) do
            if not owned(d, t.id) and R.isDone(t) then
                d.titles[t.id] = os.time(); gained[#gained + 1] = t; any = true
            end
        end
        if not any then break end
    end
    if #gained > 0 then
        if not d.equipped then d.equipped = owned(d, 'first_visit') and 'first_visit' or gained[1].id end
        -- 同一时刻获得多个称号只提示一次，先报最稀有的
        table.sort(gained, function(a, b)
            local ra, rb = RANK[a.rarity] or 0, RANK[b.rarity] or 0
            if ra ~= rb then return ra > rb end
            return a.index < b.index
        end)
        local text = '获得称号「' .. gained[1].name .. '」'
        if #gained > 1 then text = text .. ' 等 ' .. #gained .. ' 个' end
        R.toasts[#R.toasts + 1] = text
        changed(); R.save()
    end
    return gained
end

function R.equip(id)
    local d = data()
    if not Titles.byId[id] or not owned(d, id) then return false end
    d.equipped = id
    changed(); R.save()
    return true
end
function R.equippedName()
    local d = data()
    local t = d.equipped and Titles.byId[d.equipped]
    return t and t.name or nil
end

-- ------------------------------------------------------------------ 打卡
local function today()
    local ok, s = pcall(os.date, '%Y-%m-%d')
    return ok and s or nil
end
function R.checkDay()
    local d, day = data(), today()
    if not day or d.days[day] then return end
    d.days[day] = true
    d.dayCount = (d.dayCount or 0) + 1
    d.firstDay = d.firstDay or day
    changed()
end
local function hour()
    local ok, t = pcall(os.date, '*t')
    return ok and t and t.hour or 12
end

-- ------------------------------------------------------------------ 对照当前模式存档（每秒一次）
local function maxed(branch, level) return level ~= nil and level >= #branch.values end
function R.observe(g)
    local dm = g and g.d
    if not dm or not dm.s then return end
    local d, s = data(), dm.s
    local f = d.flags
    local function set(key) if not f[key] then f[key] = true; changed() end end
    if g.profile and g.profile.data and g.profile.data.tutorialDone then set('tutorial') end
    -- 无尽模式（runtime/shared Game/EndlessDomain）的临时农场不计入经典 / 爆爽的“我的成绩”；拔出数等总计照常累加
    if s.sharedTutorial or s.endless then return end
    local mode = s.mode
    if g.started and not g.paused then set('played_' .. mode) end
    -- 田地（zones[1] 是新手田，2..7 对应 天光田..丰收平原）
    local fields, opened, clear, allClear, livingAll = d.fields[mode], 0, false, true, true
    for i = 1, 6 do
        local z, def = s.zones[i + 1], dm.zoneDefs[i + 1]
        if z and z.unlocked then
            opened = opened + 1
            if not fields['f' .. i] then fields['f' .. i] = true; changed() end
        end
        if z and z.clear then clear = true else allClear = false end
        local total = def and def.living_carrot_total or 0
        if not z or dm:livingCount(i + 1) < total then livingAll = false end
    end
    if clear then set('fieldClear') end
    if allClear then set('allClear') end
    if livingAll then set('livingAll') end
    if dm:completed() then set('completed') end
    -- 工具与升级
    local tools = 0
    for _, t in ipairs(dm.config.tools) do
        if s.owned[t.id] then tools = tools + 1; if t.id ~= 'hands' then set('tool_' .. t.id) end end
    end
    if dm:value('carrot_vision') > 0 then set('vision') end
    if dm:value('double_jump') > 0 then set('doubleJump') end
    local groups, all = {}, true
    for id, b in pairs(dm.branches) do
        local ok = maxed(b, s.levels[id])
        if groups[b.group] == nil then groups[b.group] = ok else groups[b.group] = groups[b.group] and ok end
        all = all and ok
    end
    for name, ok in pairs(groups) do if ok and name ~= '玩家' then set('toolMax') end end
    if all then set('allMax') end
    if maxed(dm.branches.sprint, s.levels.sprint) then set('sprintMax') end
    -- 本模式快照（战绩页“我的成绩”）
    local m = d.modes[mode]
    local snap = { sold = s.totalSold, fields = opened, tools = tools, capacity = dm:capacity(), coins = math.floor(s.coins),
        zone = dm.zoneDefs[s.zone] and dm.zoneDefs[s.zone].name or '' }
    local old = m.snap
    if not old or old.sold ~= snap.sold or old.fields ~= snap.fields or old.tools ~= snap.tools or old.capacity ~= snap.capacity
        or old.coins ~= snap.coins or old.zone ~= snap.zone then
        m.snap = snap; changed()
    end
    if s.totalSold > (m.best or 0) then m.best = s.totalSold; changed() end
end

-- 第一次运行：导入原版 profile 里各模式最佳出售数和现有模式存档（老玩家不从零开始）
function R.import(g)
    local d = data()
    if not d.fresh then return end
    local records = g.profile and g.profile.data and g.profile.data.records or {}
    for _, mode in ipairs(R.modes) do
        local r = records[mode]
        if type(r) == 'table' and type(r.best) == 'number' then d.modes[mode].best = math.max(d.modes[mode].best, math.floor(r.best)) end
    end
    if g.loadSlot then
        for _, mode in ipairs(R.modes) do
            local ok, dm, status = pcall(g.loadSlot, g, mode)
            if ok and dm and dm.s and status ~= 'new' and status ~= 'corrupt' and not dm.s.sharedTutorial then
                local m = d.modes[mode]
                m.best = math.max(m.best, dm.s.totalSold or 0)
                m.sold = math.max(m.sold, dm.s.totalSold or 0)
                d.totals.sold = d.totals.sold + (dm.s.totalSold or 0)
                d.flags['played_' .. mode] = true
            end
        end
    end
    changed()
end

-- ------------------------------------------------------------------ 原版类方法包装（只计数，不改结果）
local function wrap(class, name, after)
    local orig = class[name]
    if type(orig) ~= 'function' or class['__records_' .. name] then return end
    class['__records_' .. name] = orig
    class[name] = function(self, ...) return after(orig, self, ...) end
end

-- 农场规则（纯 Lua，规则测试 tools/port/specs/records_233_spec.lua 直接调用）
function R.installDomain()
    local D = require('Game/Domain')
    local Traits = require('Game/CarrotTraits')
    wrap(D, 'sellRefs', function(orig, self, ...)
        local amount, earned = orig(self, ...)
        if (amount or 0) > 0 then
            local d = data()
            d.totals.sold = d.totals.sold + amount
            d.totals.coins = d.totals.coins + (earned or 0)
            if not self.s.sharedTutorial and d.modes[self.s.mode] then d.modes[self.s.mode].sold = d.modes[self.s.mode].sold + amount end
            changed(); R.pending = true
        end
        return amount, earned
    end)
    wrap(D, 'pull', function(orig, self, z, id, ...)
        local ok = orig(self, z, id, ...)
        if ok then
            local t = data().totals
            t.pulls = t.pulls + 1
            if R.tool == 'hands' then t.handPulls = t.handPulls + 1 end
            local tier = Traits.get(z, id)
            if tier and tier.id == 'long' then t.longPulls = t.longPulls + 1 elseif tier and tier.id == 'short' then t.shortPulls = t.shortPulls + 1 end
            if R.blastPulls then R.blastPulls = R.blastPulls + 1 end
            local h = hour()
            if h >= 6 and h < 8 then data().flags.earlyBird = true elseif h < 4 then data().flags.nightOwl = true end
            changed(); R.pending = true
        end
        return ok
    end)
    wrap(D, 'pickup', function(orig, self, z, id, robot, ...)
        local full = not robot and self.s and #self.s.inventory >= self:capacity()
        local ok = orig(self, z, id, robot, ...)
        if ok and full then data().totals.autoBox = data().totals.autoBox + 1; changed(); R.pending = true end
        return ok
    end)
    wrap(D, 'notify', function(orig, self, event, value)
        if event == 'key' then data().totals.keys = data().totals.keys + 1; changed(); R.pending = true
        elseif event == 'capture' then data().totals.living = data().totals.living + 1; changed(); R.pending = true end
        return orig(self, event, value)
    end)
    local function spend(orig, self, ...)
        local before = self.s.coins
        local ok, msg = orig(self, ...)
        if ok and before - self.s.coins >= 1000 then data().flags.bigSpend = true; changed(); R.pending = true end
        return ok, msg
    end
    wrap(D, 'upgrade', spend)
    wrap(D, 'buyTool', spend)
    wrap(D, 'refund', function(orig, self, ...)
        local ok, msg = orig(self, ...)
        if ok then data().flags.refund = true; changed(); R.pending = true end
        return ok, msg
    end)
end

-- 场景与角色（需要引擎）
function R.installWorld()
    local W = require('Game/World')
    local P = require('Game/Player')

    wrap(W, 'harvestArea', function(orig, self, tool, ...)
        local prev = R.tool; R.tool = tool
        local a, b, c = orig(self, tool, ...)
        R.tool = prev
        return a, b, c
    end)
    wrap(W, 'blast', function(orig, self, x, z, ...)
        local e = self.explosive
        if e and e.x == x and e.z == z then
            data().totals.explosions = data().totals.explosions + 1; changed(); R.pending = true
            local prev = R.tool; R.tool = 'explosive'
            local a, b = orig(self, x, z, ...)
            R.tool = prev
            return a, b
        end
        -- 榴弹落地：统计这一发拔出的萝卜
        local prevTool, prevCount = R.tool, R.blastPulls
        R.tool, R.blastPulls = 'launcher', 0
        local a, b = orig(self, x, z, ...)
        if R.blastPulls >= 20 then data().flags.carrotRain = true; changed(); R.pending = true end
        R.tool, R.blastPulls = prevTool, prevCount
        return a, b
    end)

    wrap(P, 'jump', function(orig, self, ...)
        local before = self.jumps or 0
        local a = orig(self, ...)
        if (self.jumps or 0) > before then data().totals.jumps = data().totals.jumps + 1; changed() end
        return a
    end)

end

-- game 是普通表：田门里的 travel 发生在 interact 内，不算“地图传送”
function R.installGame(g)
    R.g = g
    local interact, travel = g.interact, g.travel
    g.interact = function(self, ...)
        R.inInteract = true
        local ok, a, b = pcall(interact, self, ...)
        R.inInteract = false
        if not ok then error(a, 0) end
        return a, b
    end
    g.travel = function(self, index, ...)
        local dm = self.d
        local from = dm and dm.s.zone
        local a, b = travel(self, index, ...)
        if not R.inInteract and dm and self.d == dm and dm.s.zone ~= from and not dm.s.sharedTutorial then
            data().totals.travels = data().totals.travels + 1; changed(); R.pending = true
        end
        return a, b
    end
end

function R.install(g)
    data()
    R.installDomain()
    R.installWorld()
    R.installGame(g)
    R.import(g)
    R.checkDay()
    R.observe(g)
    R.evaluate()
    if R.dirty then R.save() end
end

-- ------------------------------------------------------------------ 每帧
R.observeTimer, R.saveTimer, R.dayTimer = 0, 0, 0
function R.tick(g, dt)
    if not R.data then return end
    local d = R.data
    d.totals.playSec = (d.totals.playSec or 0) + dt
    R.observeTimer = R.observeTimer + dt
    R.saveTimer = R.saveTimer + dt
    R.dayTimer = R.dayTimer + dt
    if R.dayTimer >= 30 then R.dayTimer = 0; R.checkDay() end
    if R.observeTimer >= 1 or R.pending then
        R.observeTimer, R.pending = 0, false
        R.observe(g)
        R.evaluate()
    end
    if R.saveTimer >= 30 then R.saveTimer = 0; R.save() end -- 游玩时长每 30 秒落一次盘
    R.showToast(g)
end

-- 获得称号提示：用原版自己的提示条（3 秒）。只在田间（HUD）弹，不挡主页 / 暂停菜单的按钮；
-- 战绩页打开时清掉（页面上已经能看到）；原版自己的提示还在显示时排队等它结束。
function R.showToast(g)
    local v = g and g.views
    if not v then return end
    -- 离开田间（打开暂停 / 主页等）时，正在显示的称号提示立即收起，不挡菜单
    if v.page ~= 'hud' and R.lastToast and v.toastText == R.lastToast and (v.toastTime or 0) > 0 then v.toastTime = 0; R.lastToast = nil end
    if #R.toasts == 0 then return end
    if v.page == 'records' then R.toasts = {}; return end
    if v.page ~= 'hud' or (v.toastTime or 0) > 0.2 or g.ads and g.ads.busy then return end
    R.lastToast = table.remove(R.toasts, 1)
    v:toast(R.lastToast)
end

function R.duration(sec)
    sec = math.floor(sec or 0)
    local h, m = sec // 3600, sec // 60 % 60
    if h > 0 then return string.format('%d时%02d分', h, m) end
    return string.format('%d分', m)
end

return R
