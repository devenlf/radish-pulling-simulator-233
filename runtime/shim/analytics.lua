-- 233：百度统计埋点的 Lua 入口，转给宿主 assets/scripts/platform/Analytics.ts（PlatformHost 注册的
-- trackEvent / trackMilestone / iapSource）。只传固定的事件名、玩法枚举（模式、田地、广告点位、入口）和整数，
-- 不传账号、存档内容或报错原文。宿主不可用（无头测试、纯 Lua 规则测试）或上报出错时静默忽略，绝不影响游戏。
local Analytics = {}

local function Host(name, ...)
    local ok = pcall(function(...)
        local fn = __host and __host[name]
        if fn then fn(...) end
    end, ...)
    return ok
end

local function Int(value)
    if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then return nil end
    return math.floor(value + 0.5)
end

---@param category string 宿主白名单里的分类：ad_flow / mode / field / diagnostic
function Analytics.Event(category, action, label, value)
    Host("trackEvent", category, action, type(label) == "string" and label or nil, Int(value))
end

--- 原版里程碑（kind：new_user / classic / boom / global / classic_fields / boom_fields / boom_rewards），
--- 宿主按设备去重（同一台设备同一个里程碑只报一次）。
function Analytics.Milestone(kind, point)
    if type(kind) == "string" and type(point) == "string" then Host("trackMilestone", kind, point) end
end

--- 免广告卡购买入口（rewards / settings）：宿主在下一次 iapBuy 时带上
function Analytics.IapSource(source)
    if type(source) == "string" then Host("iapSource", source) end
end

return Analytics
