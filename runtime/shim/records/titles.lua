-- 拔萝卜模拟器 233 版：61 个称号定义（设计稿 docs/design/战绩与称号墙.md）。
-- 每个称号：id、name、cat、rarity（common/rare/epic/legend）、hidden（获得前显示“？？？”）、desc（获得条件），
-- done(d) 是否达成；progress(d) 可选，返回 当前, 目标（称号墙进度条）；collect=N 表示“获得 N 个其他称号”（0 = 其余全部）。
-- d 是 shim/records/records.lua 的战绩数据（与模式存档分开，“新游戏”不清空）。表的键都用字符串（f1..f6），存成 JSON 不会变成稀疏数组。
local M = {}

-- short：称号墙分类按钮上的短名
M.cats = {
    { id = 'harvest', name = '收获之路', short = '收获' }, { id = 'coins', name = '金币财富', short = '金币' },
    { id = 'fields', name = '田地开拓', short = '田地' }, { id = 'tools', name = '工具与装备', short = '工具' },
    { id = 'special', name = '特殊萝卜', short = '特殊' }, { id = 'modes', name = '两种玩法', short = '玩法' },
    { id = 'move', name = '移动与操作', short = '移动' }, { id = 'daily', name = '打卡与时长', short = '打卡' },
    { id = 'collect', name = '称号收集', short = '收集' }, { id = 'hidden', name = '隐藏', short = '隐藏' },
}
M.rarity = {
    common = { name = '普通', color = { 18, 53, 37, 255 }, edge = { 204, 184, 140, 255 } },
    rare = { name = '稀有', color = { 44, 139, 63, 255 }, edge = { 92, 176, 96, 255 } },
    epic = { name = '史诗', color = { 214, 102, 0, 255 }, edge = { 255, 141, 21, 255 } },
    legend = { name = '传说', color = { 176, 120, 0, 255 }, edge = { 232, 178, 32, 255 } },
}
M.fieldNames = { '天光田', '梯田坡', '林间田', '矿口田', '石环田', '丰收平原' }
M.fieldTotal = 258000 -- 6 块田萝卜总数（6000+12000+24000+48000+72000+96000）

local function total(key) return function(d) return d.totals[key] or 0 end end
local function flag(key) return function(d) return d.flags[key] == true end end
local function atLeast(get, n)
    return function(d) return get(d) >= n end, function(d) return math.min(get(d), n), n end
end
local function modeSold(mode) return function(d) return (d.modes[mode] and d.modes[mode].sold) or 0 end end
local function bestCapacity(d)
    local n = 0
    for _, m in pairs(d.modes) do n = math.max(n, (m.snap and m.snap.capacity) or 0) end
    return n
end
local function fieldOpened(i)
    return function(d)
        for _, f in pairs(d.fields) do if f['f' .. i] then return true end end
        return false
    end
end

M.list = {}
local function add(t)
    if t.count then t.done, t.progress = atLeast(t.count[1], t.count[2]); t.count = nil end
    M.list[#M.list + 1] = t
end

-- A. 收获之路（累计出售，两模式合计，含新手教程）
add { id = 'sold_1', name = '第一根萝卜', cat = 'harvest', rarity = 'common', desc = '出售第 1 根萝卜', count = { total('sold'), 1 } }
add { id = 'sold_100', name = '小有收成', cat = 'harvest', rarity = 'common', desc = '累计出售 100 根萝卜', count = { total('sold'), 100 } }
add { id = 'sold_1000', name = '千根萝卜', cat = 'harvest', rarity = 'common', desc = '累计出售 1,000 根萝卜', count = { total('sold'), 1000 } }
add { id = 'sold_10k', name = '萝卜大户', cat = 'harvest', rarity = 'rare', desc = '累计出售 10,000 根萝卜', count = { total('sold'), 10000 } }
add { id = 'sold_50k', name = '五万担', cat = 'harvest', rarity = 'epic', desc = '累计出售 50,000 根萝卜', count = { total('sold'), 50000 } }
add { id = 'sold_100k', name = '十万萝卜大军', cat = 'harvest', rarity = 'epic', desc = '累计出售 100,000 根萝卜', count = { total('sold'), 100000 } }
add { id = 'farm_complete', name = '拔光全图', cat = 'harvest', rarity = 'legend', desc = '完成整座农场：6 块田拔完、图腾全部激活（出现通关画面）', done = flag('completed') }

-- B. 金币财富（只算出售萝卜赚到的金币；看激励视频得到的金币不计入）
add { id = 'coins_100', name = '第一桶金', cat = 'coins', rarity = 'common', desc = '出售萝卜累计赚到 100 金币', count = { total('coins'), 100 } }
add { id = 'coins_1k', name = '小康之家', cat = 'coins', rarity = 'common', desc = '出售萝卜累计赚到 1,000 金币', count = { total('coins'), 1000 } }
add { id = 'coins_10k', name = '萝卜富翁', cat = 'coins', rarity = 'rare', desc = '出售萝卜累计赚到 10,000 金币', count = { total('coins'), 10000 } }
add { id = 'coins_50k', name = '金萝卜', cat = 'coins', rarity = 'epic', desc = '出售萝卜累计赚到 50,000 金币', count = { total('coins'), 50000 } }
add { id = 'refund', name = '精打细算', cat = 'coins', rarity = 'common', desc = '用过一次“升级退款”', done = flag('refund') }
add { id = 'big_spend', name = '一掷千金', cat = 'coins', rarity = 'rare', desc = '单次购买花费 1,000 金币以上', done = flag('bigSpend') }

-- C. 田地开拓
add { id = 'tutorial', name = '新手结业', cat = 'fields', rarity = 'common', desc = '完成新手教程', done = flag('tutorial') }
local fieldRarity = { 'common', 'common', 'rare', 'rare', 'epic', 'epic' }
local fieldTitle = { '天光田主', '梯田坡主', '林间田主', '矿口田主', '石环田主', '丰收平原之王' }
for i = 1, 6 do
    add { id = 'field_' .. i, name = fieldTitle[i], cat = 'fields', rarity = fieldRarity[i], desc = '开启' .. M.fieldNames[i], done = fieldOpened(i) }
end
add { id = 'field_clear', name = '清田达人', cat = 'fields', rarity = 'rare', desc = '任意一块正式田地的萝卜全部出售', done = flag('fieldClear') }
add { id = 'all_clear', name = '寸草不留', cat = 'fields', rarity = 'legend', desc = '同一个存档里 6 块田的萝卜全部出售', done = flag('allClear') }
add { id = 'keys_5', name = '钥匙收藏家', cat = 'fields', rarity = 'rare', desc = '累计获得 5 把钥匙', count = { total('keys'), 5 } }

-- D. 工具与装备
add { id = 'hands_1000', name = '徒手党', cat = 'tools', rarity = 'common', desc = '徒手拔出 1,000 根萝卜', count = { total('handPulls'), 1000 } }
add { id = 'tool_fork', name = '草叉翻土工', cat = 'tools', rarity = 'common', desc = '解锁草叉', done = flag('tool_fork') }
add { id = 'tool_vacuum', name = '吸尘萝卜机', cat = 'tools', rarity = 'rare', desc = '解锁吸收器', done = flag('tool_vacuum') }
add { id = 'tool_launcher', name = '榴弹农夫', cat = 'tools', rarity = 'epic', desc = '解锁榴弹器', done = flag('tool_launcher') }
add { id = 'tool_robot', name = '机器人管家', cat = 'tools', rarity = 'rare', desc = '解锁辅助机器人', done = flag('tool_robot') }
add { id = 'vision', name = '萝卜雷达', cat = 'tools', rarity = 'common', desc = '解锁萝卜侦测', done = flag('vision') }
add { id = 'tool_max', name = '满级工具', cat = 'tools', rarity = 'epic', desc = '任一工具的全部升级项升到满级', done = flag('toolMax') }
add { id = 'all_max', name = '全能农夫', cat = 'tools', rarity = 'legend', desc = '全部工具与玩家升级升到满级', done = flag('allMax') }
add { id = 'bag_1000', name = '大背包', cat = 'tools', rarity = 'rare', desc = '背包容量达到 1,000 格', count = { bestCapacity, 1000 } }
add { id = 'bag_20000', name = '移动仓库', cat = 'tools', rarity = 'epic', desc = '背包容量达到 20,000 格', count = { bestCapacity, 20000 } }

-- E. 特殊萝卜
add { id = 'living_1', name = '抓到你了', cat = 'special', rarity = 'common', desc = '抓到第 1 只活萝卜', count = { total('living'), 1 } }
add { id = 'living_10', name = '活萝卜猎人', cat = 'special', rarity = 'rare', desc = '累计抓到 10 只活萝卜', count = { total('living'), 10 } }
add { id = 'living_all', name = '萝卜驯兽师', cat = 'special', rarity = 'epic', desc = '同一个存档里抓齐 6 块田的全部活萝卜', done = flag('livingAll') }
add { id = 'boom_1', name = '小心爆炸', cat = 'special', rarity = 'common', desc = '第一次遇到爆炸萝卜爆炸（打断或躲开都算）', count = { total('explosions'), 1 } }
add { id = 'boom_50', name = '爆破专家', cat = 'special', rarity = 'rare', desc = '累计 50 个爆炸萝卜爆炸', count = { total('explosions'), 50 } }
add { id = 'long_500', name = '长萝卜收藏家', cat = 'special', rarity = 'rare', desc = '拔出 500 根长萝卜', count = { total('longPulls'), 500 } }
add { id = 'short_500', name = '短小精悍', cat = 'special', rarity = 'common', desc = '拔出 500 根短萝卜', count = { total('shortPulls'), 500 } }

-- F. 两种玩法
add { id = 'both_modes', name = '双线开荒', cat = 'modes', rarity = 'common', desc = '经典、爆爽两种模式都玩过', done = function(d) return d.flags.played_classic == true and d.flags.played_boom == true end }
add { id = 'classic_10k', name = '经典派', cat = 'modes', rarity = 'rare', desc = '经典模式累计出售 10,000 根', count = { modeSold('classic'), 10000 } }
add { id = 'boom_10k', name = '爆爽派', cat = 'modes', rarity = 'rare', desc = '爆爽模式累计出售 10,000 根', count = { modeSold('boom'), 10000 } }
add { id = 'both_plain', name = '双修农夫', cat = 'modes', rarity = 'legend', desc = '两种模式都开启丰收平原',
    done = function(d) return (d.fields.classic or {}).f6 == true and (d.fields.boom or {}).f6 == true end }

-- G. 移动与操作
add { id = 'double_jump', name = '二段跳', cat = 'move', rarity = 'common', desc = '解锁二段跳', done = flag('doubleJump') }
add { id = 'sprint_max', name = '冲刺选手', cat = 'move', rarity = 'rare', desc = '冲刺速度升到满级', done = flag('sprintMax') }
add { id = 'jumps_500', name = '跳跳萝卜', cat = 'move', rarity = 'common', desc = '累计跳跃 500 次', count = { total('jumps'), 500 } }
add { id = 'travel_20', name = '环游农场', cat = 'move', rarity = 'common', desc = '用地图传送 20 次', count = { total('travels'), 20 } }

-- H. 打卡与时长
add { id = 'first_visit', name = '初来乍到', cat = 'daily', rarity = 'common', desc = '第一次进入游戏', done = function() return true end }
add { id = 'days_3', name = '农场打卡', cat = 'daily', rarity = 'common', desc = '累计 3 天进入游戏', count = { function(d) return d.dayCount or 0 end, 3 } }
add { id = 'days_7', name = '勤劳农夫', cat = 'daily', rarity = 'rare', desc = '累计 7 天进入游戏', count = { function(d) return d.dayCount or 0 end, 7 } }
add { id = 'days_30', name = '农场主', cat = 'daily', rarity = 'legend', desc = '累计 30 天进入游戏', count = { function(d) return d.dayCount or 0 end, 30 } }
add { id = 'play_1h', name = '认真种田', cat = 'daily', rarity = 'rare', desc = '累计游玩 1 小时', count = { function(d) return math.floor((d.totals.playSec or 0) / 60) end, 60 } }
add { id = 'play_10h', name = '田园生活', cat = 'daily', rarity = 'epic', desc = '累计游玩 10 小时', count = { function(d) return math.floor((d.totals.playSec or 0) / 60) end, 600 } }

-- I. 称号收集
add { id = 'collect_10', name = '小有名气', cat = 'collect', rarity = 'common', desc = '获得 10 个称号', collect = 10 }
add { id = 'collect_30', name = '远近闻名', cat = 'collect', rarity = 'epic', desc = '获得 30 个称号', collect = 30 }
add { id = 'collect_all', name = '萝卜之王', cat = 'collect', rarity = 'legend', desc = '获得其余全部称号', collect = 0 }

-- J. 隐藏（获得前显示“？？？”）
add { id = 'early_bird', name = '早起的萝卜', cat = 'hidden', rarity = 'rare', hidden = true, desc = '在早上 6:00–8:00 之间拔萝卜', done = flag('earlyBird') }
add { id = 'night_owl', name = '披星戴月', cat = 'hidden', rarity = 'rare', hidden = true, desc = '在凌晨 0:00–4:00 之间拔萝卜', done = flag('nightOwl') }
add { id = 'carrot_rain', name = '萝卜雨', cat = 'hidden', rarity = 'epic', hidden = true, desc = '一发榴弹拔出 20 根以上萝卜', done = flag('carrotRain') }
add { id = 'bag_full', name = '背包爆满', cat = 'hidden', rarity = 'common', hidden = true, desc = '背包满了仍自动装箱 100 次', count = { total('autoBox'), 100 } }

M.byId = {}
for i, t in ipairs(M.list) do t.index = i; M.byId[t.id] = t end

return M
