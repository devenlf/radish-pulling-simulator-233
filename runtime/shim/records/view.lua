-- 拔萝卜模拟器 233 版“战绩”页（替代原版“收获排行榜”页，Views 的 page='records'）：
--   我的成绩：经典 / 爆爽两个模式各自的最佳与当前存档，加两模式合计的累计数据；
--   称号墙：分类切换 + 卡片网格（稀有度描边、未获得变灰带进度条、隐藏称号显示“？？？”）+ 详情与佩戴。
-- 面板沿用原版 v:frame（奶油色卡片、绿色标题、右上角 ×）与 FarmUI 的按钮 / 卡片 / 字号。
local UI = require('urhox-libs/UI')
local F = require('Game/FarmUI')
local R = require('shim.records.records')
local Titles = R.Titles

local M = {}
-- 小屏（可用宽度 < 640，如 568×320、667×375 横屏）：表格少两列、累计每行 3 格、标签和详情栏收窄
local function narrow()
    local ok, area = pcall(function() return require('Game/MobileHUD').viewport(true) end)
    return ok and area and area.w and area.w < 640 or false
end
local lockedBg = { 236, 230, 212, 255 }
local lockedInk = { 150, 141, 118, 255 }

local function fmt(n)
    local s = tostring(math.floor(tonumber(n) or 0))
    while true do local r, k = s:gsub('^(-?%d+)(%d%d%d)', '%1,%2'); s = r; if k == 0 then break end end
    return s
end
-- 卡片上的进度数字：一万以上用“万”，免得撑出卡片
local function short(n)
    n = math.floor(tonumber(n) or 0)
    if n >= 10000 then
        local w = n / 10000
        return (w >= 100 or w == math.floor(w)) and string.format('%d万', math.floor(w)) or string.format('%.1f万', math.floor(w * 10) / 10)
    end
    return fmt(n)
end
local function date(t)
    local ok, s = pcall(os.date, '%Y-%m-%d', t)
    return ok and s or ''
end
local function nameSize(name)
    local n = utf8.len(name) or #name
    if n <= 5 then return 16 elseif n == 6 then return 14 else return 13 end
end

-- ------------------------------------------------------------------ 我的成绩
-- 两个模式一张表：列宽固定，窄屏也不换行
local COLS = { { 'best', '最佳出售', 92, 'right' }, { 'now', '当前存档', nil, 'left' }, { 'fields', '田地', 46, 'right' },
    { 'tools', '工具', 46, 'right' }, { 'bag', '背包', 66, 'right' } }
local function modeTable(v)
    local u = F.unit()
    local small = v.recordsNarrow
    local function cellProps(c, extra)
        local p = { textAlign = c[4], maxLines = 1 }
        if c[3] then p.width, p.flexGrow, p.flexShrink = c[3] * u, 0, 0 else p.flexGrow, p.flexBasis = 1, 0 end
        for k, x in pairs(extra or {}) do p[k] = x end
        return p
    end
    local cols = {}
    for _, c in ipairs(COLS) do if not (small and (c[1] == 'fields' or c[1] == 'tools')) then cols[#cols + 1] = c end end
    local nameW = (small and 58 or 72) * u
    local head = { F.label('', 11, { width = nameW, flexShrink = 0 }) }
    for _, c in ipairs(cols) do head[#head + 1] = F.label(c[2], 11, cellProps(c, { fontColor = F.muted })) end
    local rows = { F.row(head, { height = 18 * u, gap = 8 * u, paddingHorizontal = 8 * u, width = '100%' }) }
    v.recordsMode = {}
    for _, mode in ipairs(R.modes) do
        local cells, line = { F.label(small and R.modeNames[mode]:gsub('模式', '') or R.modeNames[mode], 14, { width = nameW, flexShrink = 0, fontColor = F.green }) }, {}
        for _, c in ipairs(cols) do
            local l = F.label('', 14, cellProps(c)); line[c[1]] = l; cells[#cells + 1] = l
        end
        v.recordsMode[mode] = line
        rows[#rows + 1] = F.row(cells, { id = 'records-mode-' .. mode, height = 28 * u, gap = 8 * u, paddingHorizontal = 8 * u, width = '100%',
            borderRadius = 8 * u, backgroundColor = { 255, 255, 248, 255 }, borderWidth = u, borderColor = F.line })
    end
    return F.card(rows, { id = 'records-modes', gap = 4 * u, paddingHorizontal = 8 * u, paddingVertical = 6 * u })
end

local TOTALS = {
    { 'sold', '累计出售', '根' }, { 'coins', '赚到金币', '' }, { 'pulls', '拔出萝卜', '根' }, { 'longPulls', '长萝卜', '根' },
    { 'living', '活萝卜', '只' }, { 'explosions', '爆炸萝卜', '个' }, { 'keys', '获得钥匙', '把' }, { 'jumps', '跳跃', '次' },
    { 'travels', '地图传送', '次' }, { 'playSec', '游玩时长', '' }, { 'dayCount', '打卡天数', '天' }, { 'firstDay', '首次游玩', '' },
}

local function buildMine(v)
    local u = F.unit()
    local modes = modeTable(v)
    v.recordsTotals = {}
    local cells = {}
    for _, t in ipairs(TOTALS) do
        local value = F.label('', 14, { maxLines = 1 })
        v.recordsTotals[#v.recordsTotals + 1] = { def = t, value = value }
        cells[#cells + 1] = UI.Panel { width = v.recordsNarrow and '30%' or '15%', flexGrow = 1, height = 37 * u, justifyContent = 'center', gap = 0,
            paddingHorizontal = 8 * u, borderRadius = 9 * u, backgroundColor = { 255, 255, 248, 255 },
            borderWidth = u, borderColor = F.line, children = { F.label(t[2], 11, { fontColor = F.muted, maxLines = 1 }), value } }
    end
    local totals = F.card({ F.label('累计（两种模式合计，新游戏不清空）', 13, { fontColor = F.green }),
        UI.Panel { flexDirection = 'row', flexWrap = 'wrap', gap = 5 * u, width = '100%', children = cells } },
        { id = 'records-totals', gap = 4 * u, paddingHorizontal = 10 * u, paddingVertical = 6 * u })
    return F.scroll({ modes, totals }, { id = 'records-mine', gap = 6 * u })
end

local function refreshMine(v)
    local d = R.data
    for _, mode in ipairs(R.modes) do
        local m, l = d.modes[mode], v.recordsMode[mode]
        local snap = m.snap
        l.best:SetText(fmt(m.best) .. ' 根')
        if snap then
            l.now:SetText(fmt(snap.sold) .. ' 根' .. (l.fields and (' · ' .. (snap.zone or '')) or ''))
            if l.fields then l.fields:SetText(snap.fields .. '/6'); l.tools:SetText(snap.tools .. '/5') end
            l.bag:SetText(fmt(snap.capacity) .. ' 格')
        else
            l.now:SetText('还没玩过'); l.bag:SetText('—')
            if l.fields then l.fields:SetText('—'); l.tools:SetText('—') end
        end
    end
    for _, c in ipairs(v.recordsTotals) do
        local key, unit = c.def[1], c.def[3]
        local text
        if key == 'playSec' then text = R.duration(d.totals.playSec)
        elseif key == 'dayCount' then text = fmt(d.dayCount) .. ' 天'
        elseif key == 'firstDay' then text = d.firstDay and d.firstDay:gsub('^%d%d%d%d%-', '') or '—'
        else text = fmt(d.totals[key]) .. (unit ~= '' and (' ' .. unit) or '') end
        c.value:SetText(text)
    end
end

-- ------------------------------------------------------------------ 称号墙
local function equipState(v)
    local d, id = R.data, v.recordsSelected
    if not id then return 'none' end
    if not d.titles[id] then return 'locked' end
    return d.equipped == id and 'equipped' or 'ready'
end

local function buildWall(v)
    local u = F.unit()
    local chips = {}
    local cats = { { id = 'all', short = '全部' } }
    for _, c in ipairs(Titles.cats) do cats[#cats + 1] = c end
    for _, c in ipairs(cats) do
        chips[#chips + 1] = F.button(c.short, function() v.recordsCat = c.id; v:render() end,
            { id = 'title-cat-' .. c.id, skin = v.recordsCat == c.id and 'orange' or 'cream', height = 30 * u, minWidth = 0,
                flexGrow = 1, flexBasis = 0, paddingHorizontal = 0, fontSize = 14 * u, borderRadius = 15 * u })
    end
    local catRow = F.row(chips, { gap = 4 * u, width = '100%', flexShrink = 0 }) -- 等宽，窄屏也一行放下

    v.recordsCards = {}
    local cards = {}
    for _, t in ipairs(Titles.list) do
        if v.recordsCat == 'all' or v.recordsCat == t.cat then
            local name = F.label('', nameSize(t.name), { textAlign = 'center', width = '100%', maxLines = 1 })
            local sub = F.label('', 11, { textAlign = 'center', width = '100%', maxLines = 1, fontColor = F.muted })
            local bar = UI.Panel { height = 3 * u, width = '0%', backgroundColor = F.green, borderRadius = 2 * u }
            local track = UI.Panel { height = 3 * u, width = '84%', backgroundColor = { 222, 212, 186, 255 }, borderRadius = 2 * u, children = { bar } }
            local card = UI.Panel { id = 'title-card-' .. t.id, width = 128 * u, height = 58 * u, borderRadius = 12 * u, paddingHorizontal = 6 * u,
                gap = 3 * u, alignItems = 'center', justifyContent = 'center', borderWidth = 1.5 * u,
                onClick = function() v.recordsSelected = t.id; M.refreshWall(v) end, children = { name, sub, track } }
            v.recordsCards[#v.recordsCards + 1] = { title = t, card = card, name = name, sub = sub, bar = bar, track = track }
            cards[#cards + 1] = card
        end
    end
    local grid = UI.Panel { flexDirection = 'row', flexWrap = 'wrap', gap = 7 * u, width = '100%', justifyContent = 'center', children = cards }
    local scroll = F.scroll({ grid }, { id = 'records-wall', gap = 0, paddingVertical = 2 * u })

    v.recordsDetailName = F.label('', 16, { id = 'title-detail-name', maxLines = 1 })
    v.recordsDetailTag = F.label('', 11, { fontColor = F.muted, maxLines = 1 })
    v.recordsDetailDesc = F.label('', 13, { id = 'title-detail-desc', maxLines = 2, width = '100%', whiteSpace = 'normal' })
    v.recordsEquip = F.button('佩戴', function()
        if equipState(v) == 'ready' and R.equip(v.recordsSelected) then M.refreshWall(v) end
    end, { id = 'title-equip', width = 96 * u, height = 38 * u, fontSize = 15 * u, paddingHorizontal = 0 })
    local detail = F.row({ UI.Panel { width = (v.recordsNarrow and 104 or 156) * u, flexShrink = 0, gap = 2 * u, children = { v.recordsDetailName, v.recordsDetailTag } },
        UI.Panel { flexGrow = 1, flexBasis = 0, minWidth = 0, justifyContent = 'center', children = { v.recordsDetailDesc } }, v.recordsEquip },
        { id = 'title-detail', height = 48 * u, paddingHorizontal = 10 * u, borderRadius = 12 * u, backgroundColor = { 255, 255, 248, 255 },
            borderWidth = u, borderColor = F.line, flexShrink = 0 })
    return UI.Panel { width = '100%', flexGrow = 1, flexBasis = 0, minHeight = 0, gap = 6 * u, children = { catRow, scroll, detail } }
end

function M.refreshWall(v)
    local d, u = R.data, F.unit()
    for _, c in ipairs(v.recordsCards or {}) do
        local t = c.title
        local got = d.titles[t.id] ~= nil
        local rarity = Titles.rarity[t.rarity]
        local secret = t.hidden and not got
        c.name:SetText(secret and '？？？' or t.name)
        c.name:SetFontColor(got and rarity.color or lockedInk)
        local cur, max = R.progress(t)
        local sub
        if got then sub = rarity.name .. (d.equipped == t.id and '·佩戴中' or '·已获得')
        elseif secret then sub = '隐藏称号'
        elseif cur and max and max > 1 then sub = rarity.name .. '·' .. short(cur) .. '/' .. short(max)
        else sub = rarity.name .. '·未获得' end
        c.sub:SetText(sub)
        local showBar = not got and not secret and cur and max and max > 1
        c.track:SetVisible(showBar == true)
        if showBar then c.bar:SetStyle { width = string.format('%d%%', math.floor(100 * cur / max)) } end
        local selected = v.recordsSelected == t.id
        c.card:SetStyle { backgroundColor = got and { 255, 252, 240, 255 } or lockedBg,
            borderColor = selected and F.orange or (got and rarity.edge or { 214, 204, 178, 255 }),
            borderWidth = ((selected or (got and t.rarity == 'legend')) and 2.5 or 1.5) * u }
    end
    local t = v.recordsSelected and Titles.byId[v.recordsSelected]
    local state = equipState(v)
    v.recordsEquip:SetText(state == 'equipped' and '佩戴中' or (state == 'locked' and '未获得' or '佩戴'))
    v.recordsEquip:SetDisabled(state ~= 'ready')
    if not t then
        v.recordsDetailName:SetText('点卡片查看'); v.recordsDetailName:SetFontColor(F.ink)
        v.recordsDetailTag:SetText('共 ' .. #Titles.list .. ' 个称号')
        v.recordsDetailDesc:SetText(v.recordsNarrow and '完成条件即可获得，已获得的可以佩戴。' or '完成条件即可获得称号；已获得的可以佩戴，显示在主页标题下方。')
        return
    end
    local got = d.titles[t.id] ~= nil
    local rarity = Titles.rarity[t.rarity]
    local secret = t.hidden and not got
    v.recordsDetailName:SetText(secret and '？？？' or t.name)
    v.recordsDetailName:SetFontColor(got and rarity.color or F.ink)
    v.recordsDetailDesc:SetText(secret and '隐藏称号：多尝试不同玩法，满足条件后公开' or t.desc)
    local cur, max = R.progress(t)
    local info
    if got then info = '获得于 ' .. date(d.titles[t.id]):gsub('^%d%d%d%d%-', '')
    elseif cur and max and max > 1 then info = '进度 ' .. short(cur) .. '/' .. short(max)
    else info = '尚未获得' end
    v.recordsDetailTag:SetText(rarity.name .. (t.hidden and '·隐藏' or '') .. ' · ' .. info)
    v.recordsSummaryName:SetText(R.equippedName() and ((v.recordsNarrow and '「' or '佩戴中「') .. R.equippedName() .. '」') or '还没有佩戴称号')
end

-- ------------------------------------------------------------------ 页面
function M.page(v)
    local u = F.unit()
    v.recordsTab = v.recordsTab or 'mine'
    v.recordsNarrow = narrow()
    local tabW, tabFont = (v.recordsNarrow and 84 or 120) * u, (v.recordsNarrow and 13 or 15) * u
    v.recordsCat = v.recordsCat or 'all'
    R.toasts = {}
    v.recordsSummaryName = F.label('', v.recordsNarrow and 12 or 15, { id = 'records-equipped', fontColor = F.green, flexGrow = 1, flexBasis = 0, maxLines = 1 })
    v.recordsSummaryCount = F.label('', v.recordsNarrow and 11 or 13, { id = 'records-count', fontColor = F.muted })
    local summary = F.row({ v.recordsSummaryName, v.recordsSummaryCount },
        { flexGrow = 1, flexBasis = 0, minWidth = 0, height = 38 * u, paddingHorizontal = 10 * u, borderRadius = 10 * u,
            backgroundColor = { 255, 255, 248, 255 }, borderWidth = u, borderColor = F.line })
    -- 标签与佩戴信息放同一行，给称号墙的卡片网格多留空间
    local tabs = F.row({
        F.button('我的成绩', function() v.recordsTab = 'mine'; v:render() end,
            { id = 'records-tab-mine', skin = v.recordsTab == 'mine' and 'orange' or 'cream', width = tabW, height = 38 * u, fontSize = tabFont, paddingHorizontal = 0 }),
        F.button('称号墙', function() v.recordsTab = 'wall'; v:render() end,
            { id = 'records-tab-wall', skin = v.recordsTab == 'wall' and 'orange' or 'cream', width = tabW, height = 38 * u, fontSize = tabFont, paddingHorizontal = 0 }),
        summary,
    }, { width = '100%', flexShrink = 0, gap = 6 * u })
    local content = v.recordsTab == 'wall' and buildWall(v) or buildMine(v)
    local body = UI.Panel { flexGrow = 1, flexBasis = 0, minHeight = 0, padding = 8 * u, gap = 6 * u, children = { tabs, content } }
    v.recordsRevision = nil
    M.update(v)
    return v:frame('战绩', {}, v.recordsBack or 'main', { body = body, width = 780, noCoins = true })
end

function M.update(v)
    if v.page ~= 'records' or v.recordsRevision == R.revision then return end
    v.recordsRevision = R.revision
    local name = R.equippedName()
    v.recordsSummaryName:SetText(name and ((v.recordsNarrow and '「' or '佩戴中「') .. name .. '」') or '还没有佩戴称号')
    v.recordsSummaryCount:SetText((v.recordsNarrow and '' or '称号 ') .. R.ownedCount() .. ' / ' .. #Titles.list)
    if v.recordsTab == 'wall' then M.refreshWall(v) else refreshMine(v) end
end

-- 主页标题下方的称号小标签
-- （主页每次打开都会重建；还没有称号时不显示）
function M.chip()
    local name = R.equippedName()
    local u = F.unit()
    return F.row({ F.label('称号', 12, { fontColor = F.cream }), F.label('「' .. (name or '') .. '」', 15, { id = 'home-title-name', fontColor = { 255, 214, 92, 255 } }) },
        { id = 'home-title-chip', alignSelf = 'flex-start', height = 28 * u, gap = 4 * u, paddingHorizontal = 12 * u, borderRadius = 14 * u,
            backgroundColor = { 24, 58, 36, 200 }, borderWidth = u, borderColor = { 255, 214, 92, 200 }, visible = name ~= nil })
end

return M
