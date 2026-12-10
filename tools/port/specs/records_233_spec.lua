-- 233 版战绩与称号（runtime/shim/records）对打补丁后的原版农场规则：出售、拔出、钥匙、活萝卜、自动装箱、
-- 购买 / 退款计数正确，且不改变原版方法的返回值；称号判定、佩戴、一次只弹一条提示。
-- 由 tools/port/patched_specs.py 在 .cache/patched-src 下运行（工程的 runtime/ 在 ../../runtime）。
package.path = 'scripts/?.lua;../../runtime/?.lua;' .. package.path
local D = require('Game/Domain')
local R = require('shim.records.records')
local T = R.Titles
local count = 0
local function test(name, fn) fn(); count = count + 1; print('PASS ' .. name) end
local function has(id) return R.data.titles[id] ~= nil end

R.load(); R.installDomain()

test('61 个称号、id 唯一、分类与稀有度齐全', function()
    local ids, rarity, cats = {}, {}, {}
    for _, c in ipairs(T.cats) do cats[c.id] = true end
    for _, t in ipairs(T.list) do
        assert(not ids[t.id], 'dup ' .. t.id); ids[t.id] = true
        assert(cats[t.cat], 'cat ' .. t.id); assert(T.rarity[t.rarity], 'rarity ' .. t.id)
        rarity[t.rarity] = (rarity[t.rarity] or 0) + 1
    end
    assert(#T.list == 61, #T.list)
    assert(rarity.common == 23 and rarity.rare == 20 and rarity.epic == 12 and rarity.legend == 6,
        string.format('%d/%d/%d/%d', rarity.common, rarity.rare, rarity.epic, rarity.legend))
end)

local d = D.afterTutorial('boom')
local g = { d = d, profile = { data = { tutorialDone = true } }, started = true, paused = false }

test('首次进入：获得并佩戴「初来乍到」，新手结业、爆爽玩过', function()
    R.checkDay(); R.observe(g); R.evaluate()
    assert(has('first_visit') and R.data.equipped == 'first_visit')
    assert(has('tutorial') and R.data.flags.played_boom and has('field_1'), 'tutorial / played / 天光田')
    assert(#R.toasts == 1 and R.toasts[1]:find('等', 1, true), '多个称号只弹一条：' .. tostring(R.toasts[1]))
    R.toasts = {}
end)

test('拔出 + 出售：计数与原版返回值一致', function()
    local z = d.s.zone
    local pulled = 0
    for id = 1, 60 do
        local before = d:state(z, id)
        local ok = d:pull(z, id, 1e9)
        if ok then pulled = pulled + 1 end
        assert(before ~= 0 or ok == true, 'pull returns original result')
    end
    assert(R.data.totals.pulls == pulled and pulled == 60, 'pulls ' .. R.data.totals.pulls)
    assert(R.data.totals.longPulls + R.data.totals.shortPulls <= 60 and R.data.totals.longPulls > 0 and R.data.totals.shortPulls > 0)
    for id = 1, 40 do assert(d:pickup(z, id) == true or #d.s.inventory >= d:capacity()) end
    local inv = #d.s.inventory
    local sold0, coins0 = R.data.totals.sold, R.data.totals.coins
    local n, coins = d:sell(false)
    assert(n == inv and n > 0, 'sell amount unchanged')
    assert(R.data.totals.sold == sold0 + n and math.abs(R.data.totals.coins - coins0 - coins) < 1e-9, 'totals')
    assert(R.data.modes.boom.sold == n, 'boom sold ' .. R.data.modes.boom.sold)
    R.evaluate()
    assert(has('sold_1') and not has('sold_100'))
end)

test('活萝卜、钥匙计数', function()
    local ok = d:capture(1)
    assert(ok == true and R.data.totals.living == 1)
    local f = d.s.zones[d.s.zone]
    f.sold = d.zoneDefs[d.s.zone].carrot_count; f.keyClaimed = false
    local keys0 = d.s.keys
    d:milestones()
    assert(d.s.keys == keys0 + 1 and R.data.totals.keys == 1, 'key')
    R.evaluate()
    assert(has('living_1') and not has('living_10'))
end)

test('单次花费 1,000 金币以上 → 一掷千金；退款 → 精打细算', function()
    d.s.coins = 100000; d.s.totalSold = 100000
    local ok = d:buyTool('launcher')
    assert(ok == true and d.s.owned.launcher, 'buy launcher')
    assert(R.data.flags.bigSpend == true, 'bigSpend (cost ' .. d:toolCost('launcher') .. ')')
    assert(d:upgrade('hand_hold') ~= nil)
    d.s.inventory = {}
    local rok = d:refund(true)
    assert(rok == true and R.data.flags.refund == true, 'refund')
    R.observe(g); R.evaluate()
    assert(has('big_spend') and has('refund') and has('tool_launcher'))
end)

test('背包满了自动装箱计数', function()
    d.s.levels.inventory = #D.branches.inventory.values -- 满级背包，允许自动装箱
    local cap = d:capacity()
    d.s.inventory = {}
    local z = d.s.zone
    for i = 1, cap do d.s.inventory[i] = { zone = z, id = 1 } end
    local before = R.data.totals.autoBox
    local id = 200
    while d:state(z, id) ~= 0 do id = id + 1 end
    assert(d:pull(z, id, 1e9) and d:pickup(z, id) == true, 'auto box pickup')
    assert(R.data.totals.autoBox == before + 1, 'autoBox ' .. R.data.totals.autoBox)
end)

test('称号进度、佩戴、未获得不能佩戴', function()
    local cur, max = R.progress(T.byId.sold_1000)
    assert(cur == R.data.totals.sold and max == 1000)
    assert(R.equip('refund') and R.equippedName() == '精打细算')
    assert(not R.equip('sold_100k'))
end)

test('经典模式 + 爆爽模式都开启丰收平原 → 双修农夫；两种模式都玩过', function()
    local c = D.afterTutorial('classic')
    for i = 2, 7 do c.s.zones[i].unlocked = true end
    for i = 2, 7 do d.s.zones[i].unlocked = true end
    R.observe({ d = c, profile = g.profile, started = true, paused = false })
    R.observe(g)
    R.evaluate()
    assert(has('both_plain') and has('both_modes') and has('field_6'), 'both_plain')
end)

test('收集类：获得 10 个称号 → 小有名气', function()
    assert(R.ownedCount() >= 10 and has('collect_10'), tostring(R.ownedCount()))
end)

print('records_233_spec: ' .. count .. ' passed')
