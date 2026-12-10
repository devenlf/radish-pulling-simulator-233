-- 233：原版 Game/Monitoring.lua 的上报端，代替 TapTap 的 sdk.GameAlgo，改为上报百度统计（shim/analytics.lua → 宿主）。
-- Monitoring.lua 的调用时机、去重和参数都不改（只在 showReward 里多报一次“请求”，见 runtime/lua-patches/baidu-analytics.mjs），
-- 这里只实现它用到的接口（都是模块函数，Monitoring:call 按 client[name](...) 调用，不带 self）：
--   TrackMilestone(kind, point)   原版里程碑 → milestone / <中文名> / <kind>（每台设备一次）
--                                 “进入经典模式 / 进入爆爽模式 / 开始新手教程”另报 mode / enter / classic|boom|tutorial（每次打开一次）
--   Snapshot / TrackLevelStart    每块田地第一次开始 → field / start / <模式>_f<田地序号>
--   TrackLevelEnd                 田地清空并出售（win）或重新开局放弃（quit）→ field / win|quit / <模式>_f<序号> / 在这块田玩的秒数
--   TrackAdRequest                （233 新增）每次点看激励视频 → ad_flow / request / <点位>；没拉起来另报 ad_flow / not_started / <点位>
--   ExtractAdTrackId + TrackAdPlacement  视频结束 → ad_flow / completed|free|dismissed|failed|unavailable|busy / <点位>
--                                 （free：已开永久免广告卡，没有播放视频）
--   TrackEvent('monitoring_error') 存档异常 → diagnostic / save_failed|save_recovered|save_rebuilt|monitor_error
--   Init / TrackSessionEnd / Flush 不需要（切后台、离开页面由宿主 Analytics.ts 记录；百度统计自己排队发送）
-- 点位是原版奖励位名（classic_coins、boom_boost、classic_supply、boom_supply），不是平台广告位 ID。
local Analytics = require("shim.analytics")

local Client = {}

local MODES = { ["经典模式"] = "classic", ["爆爽模式"] = "boom", ["新手教程"] = "tutorial" }
local ENTER = { ["进入经典模式"] = "classic", ["进入爆爽模式"] = "boom" }
local DIAGNOSTICS = {
    ["存档写入失败"] = "save_failed",
    ["存档备份恢复"] = "save_recovered",
    ["存档损坏重建"] = "save_rebuilt",
    ["业务监控异常"] = "monitor_error",
}
local OUTCOMES = { unavailable = true, busy = true }

-- 原版配置 placements（名字 → GameAlgo 广告位 ID）反查名字
local placementNames
local function PlacementName(id)
    if not placementNames then
        placementNames = {}
        local ok, config = pcall(require, "Game/MonitoringConfig")
        if ok and type(config) == "table" and type(config.placements) == "table" then
            for name, gap in pairs(config.placements) do placementNames[gap] = name end
        end
    end
    return type(id) == "string" and placementNames[id] or "other"
end

local function FieldLabel(p)
    local mode = type(p) == "table" and MODES[p.mode] or nil
    local no = type(p) == "table" and math.tointeger(p.level_no) or nil
    return (mode or "other") .. "_f" .. (no and tostring(no) or "0")
end

function Client.Init() return true end

function Client.TrackMilestone(kind, point)
    if type(point) ~= "string" then return true end
    Analytics.Milestone(type(kind) == "string" and kind or "other", point)
    if kind == "global" and ENTER[point] then Analytics.Event("mode", "enter", ENTER[point])
    elseif kind == "new_user" and point == "开始新手教程" then Analytics.Event("mode", "enter", "tutorial") end
    return true
end

-- 原版用 sessionId 拼田地尝试 ID（存进存档、只用来配对开始/结束），这里给固定值即可
function Client.Snapshot() return { sessionId = "h5" } end

function Client.TrackLevelStart(identity)
    Analytics.Event("field", "start", FieldLabel(identity))
    return true
end

function Client.TrackLevelEnd(payload)
    local result = type(payload) == "table" and payload.result
    Analytics.Event("field", result == "win" and "win" or "quit", FieldLabel(payload),
        type(payload) == "table" and payload.duration_seconds or nil)
    return true
end

function Client.TrackAdRequest(placement, started)
    local name = type(placement) == "string" and placement or "other"
    Analytics.Event("ad_flow", "request", name)
    if started ~= true then Analytics.Event("ad_flow", "not_started", name) end
    return true
end

-- 视频结束：shim 的 sdk:ShowRewardVideoAd 回 {success, msg, extra}（msg 是宿主 Ads.ts 的结果，extra='ad_free' 表示免广告卡直接发奖）
local lastOutcome
function Client.ExtractAdTrackId(result)
    local outcome = "failed"
    if type(result) == "table" then
        if result.success == true then outcome = result.extra == "ad_free" and "free" or "completed"
        elseif result.msg == "dismissed" then outcome = "dismissed"
        elseif OUTCOMES[result.msg] then outcome = result.msg end
    end
    lastOutcome = outcome
    return "h5" -- 233 没有广告追踪编号；给固定值，避免原版报“追踪编号缺失”
end

function Client.TrackAdPlacement(placementId, _, _, props)
    local outcome = lastOutcome or (type(props) == "table" and props.reward_completed == true and "completed" or "failed")
    lastOutcome = nil
    Analytics.Event("ad_flow", outcome, PlacementName(placementId))
    return true
end

function Client.TrackEvent(name, props)
    if name == "monitoring_error" and type(props) == "table" and DIAGNOSTICS[props.stage] then
        Analytics.Event("diagnostic", DIAGNOSTICS[props.stage])
    end
    return true
end

function Client.TrackSessionEnd() return true end
function Client.Flush() return true end

return Client
