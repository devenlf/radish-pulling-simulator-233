-- 233：¥4.9 永久免广告卡（233 内购，无服务端、本地发货；宿主 assets/scripts/platform/Iap.ts）。
-- 三款 233 版（牛排 / 拔萝卜 / 忍者）共用同一份文件。
--   · 开通后宿主的 adShow 直接回“完整观看”（PlatformHost.ts），游戏原有的激励视频流程照常发奖，
--     次数、冷却等原版规则不变；宿主不支持激励视频时奖励入口也照常显示（不需要看视频）。
--   · 界面上「观看激励视频」类文案在绘制时换成「免广告」（runtime/shim/nanovg.lua 的文案钩子，只改绘制）。
--   · 购买入口与弹窗由各游戏自己的界面实现，状态与按钮文字统一用这里的 Status / ButtonText。
local AdFree = {}
AdFree.PRICE = '¥4.9'
AdFree.NAME = '永久免广告卡'

local cachedState, cachedAt = 'none', nil

--- "owned" / "none" / "pending"（233 登录还没回来）。每秒最多问一次宿主（文案钩子每次绘制都会调）。
function AdFree.State()
    local now = os.time()
    if cachedAt ~= now then
        cachedAt = now
        local ok, state = pcall(function()
            return sdk and type(sdk.GetAdFreeState) == 'function' and sdk:GetAdFreeState() or 'none'
        end)
        cachedState = ok and (state == 'owned' or state == 'pending') and state or 'none'
    end
    return cachedState
end

function AdFree.Owned() return AdFree.State() == 'owned' end

--- 购买结束后立即重新读取，不用等下一秒
function AdFree.Refresh() cachedAt = nil end

--- {status, owned, pending, recovery, price}
function AdFree.Info()
    local ok, info = pcall(function() return sdk and type(sdk.GetIapInfo) == 'function' and sdk:GetIapInfo() or nil end)
    if ok and type(info) == 'table' then return info end
    return { status = 'unavailable', owned = false, pending = false, recovery = 'none', price = '' }
end

--- 拉起 233 购买；callback({kind, message})。返回 false 表示没有发起（宿主不可用）。
function AdFree.Buy(callback)
    local function done(result)
        AdFree.Refresh()
        if type(callback) == 'function' then callback(result) end
    end
    local ok, started = pcall(function()
        return sdk and type(sdk.BuyAdFree) == 'function' and sdk:BuyAdFree(done)
    end)
    if not ok or not started then
        done({ kind = 'unavailable', message = '当前环境暂不支持购买，请在 233 乐园 App 内打开游戏购买。' })
        return false
    end
    return true
end

--- 卡片上的状态说明
function AdFree.Status(info)
    info = info or AdFree.Info()
    if info.owned then return '已开通：激励视频奖励点一下直接领取' end
    if info.pending then return '正在拉起 233 支付…' end
    if info.recovery == 'saving' then return '已付款，权益还没保存，点“重试保存”即可，不会再次扣款' end
    if info.recovery == 'unresolved' then return '有一笔支付结果待确认，已暂停重复购买' end
    if info.status == 'idle' or info.status == 'initializing' then return '正在连接 233 账号…' end
    if info.status == 'login_failed' then return '233 账号登录已失效，请重新打开游戏后购买' end
    if info.status ~= 'ready' then return '当前环境暂不支持购买，请在 233 乐园 App 内打开' end
    return '一次购买，永久有效（绑定当前 233 账号）'
end

--- 可以正常购买、没有待处理订单（卡片上不必重复“永久有效”的状态说明）
function AdFree.Plain(info)
    info = info or AdFree.Info()
    return info.status == 'ready' and not info.owned and not info.pending and info.recovery == 'none'
end

--- 购买按钮文字；第二个返回值：能否点击
function AdFree.ButtonText(info)
    info = info or AdFree.Info()
    if info.owned then return '已开通', false end
    if info.pending then return '支付中…', false end
    if info.recovery == 'saving' then return '重试保存', true end
    if info.recovery == 'unresolved' then return '结果待确认', false end
    if info.status ~= 'ready' then return AdFree.PRICE .. ' 开通', false end
    return AdFree.PRICE .. ' 开通', true
end

------------------------------------------------------------------------ 文案
-- 按顺序替换（Lua 模式）；替换后的文案不再含待替换词。只在开卡后生效。
-- 注意：购买弹窗自己的说明不要写“看广告 / 观看激励视频”，否则开卡后也会被替换。
AdFree.RULES = {
    { '观看激励视频 · ', '免广告 · ' },                 -- 拔萝卜：观看激励视频 · 领 N 金币 / 开启60秒狂热 / 免费扩容…
    { '观看激励视频，', '免广告，' },                     -- 牛排：观看激励视频，返回掉落点
    { '完整观看 1 次激励视频', '免广告直接领取' },        -- 拔萝卜：福利卡说明
    { '看完激励视频即可领取', '免广告卡直接领取' },
    { '完整观看激励视频', '免广告' },                     -- 拔萝卜：达到出售目标后，完整观看激励视频领取下一档
    { '观看激励视频', '免广告领取' },
    { '看激励视频', '免广告' },
    { '看视频', '免广告' },
    { '看广告', '免广告' },
}

function AdFree.Text(text)
    if type(text) ~= 'string' or not (text:find('视频', 1, true) or text:find('广告', 1, true)) then return text end
    if AdFree.State() ~= 'owned' then return text end
    for _, rule in ipairs(AdFree.RULES) do text = text:gsub(rule[1], rule[2]) end
    return text
end

--- 装上绘制时的文案钩子（游戏启动时调用一次）
function AdFree.install()
    if AdFree.installed then return end
    AdFree.installed = true
    if type(__nvgSetTextFilter) == 'function' then __nvgSetTextFilter(AdFree.Text) end
end

return AdFree
