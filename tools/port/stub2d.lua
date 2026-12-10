-- 无头运行用的 2D 占位（仅当 shim.nanovg / shim.yoga 尚未提供时）
local counter = 0
local NVG = { NVG_ALIGN_LEFT = 1, NVG_ALIGN_CENTER = 2, NVG_ALIGN_RIGHT = 4, NVG_ALIGN_TOP = 8, NVG_ALIGN_MIDDLE = 16,
    NVG_ALIGN_BOTTOM = 32, NVG_ALIGN_BASELINE = 64, NVG_ALIGN_CENTER_VISUAL = 128 }
local returns = {
    nvgCreate = function() return 1 end,
    nvgCreateFont = function() return 1 end,
    nvgFindFont = function() return 1 end,
    nvgCreateImage = function() return 1 end,
    nvgImageSize = function() return 64, 64 end,
    nvgTextBounds = function(_, x, y, s) local w = #tostring(s or "") * 8; return w, { x, y - 10, x + w, y + 4 } end,
    nvgTextMetrics = function() return 12, -4, 16 end,
    nvgRGBA = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end,
    nvgTransRGBAf = function(c) return c end,
    nvgLinearGradient = function() return {} end,
    nvgRadialGradient = function() return {} end,
    nvgBoxGradient = function() return {} end,
    nvgImagePattern = function() return {} end,
    YGNodeNew = function() return {} end,
    YGConfigGetDefault = function() return {} end,
    YGGetUndefined = function() return 0 / 0 end,
}
setmetatable(_G, { __index = function(t, k)
    if type(k) ~= "string" then return nil end
    if NVG[k] then return NVG[k] end
    if returns[k] then return returns[k] end
    if k:match("^NVG_") or k:match("^YG[A-Z][a-z]+[A-Z]") and not k:match("^YGNode") and not k:match("^YGConfig") then
        counter = counter + 1
        rawset(t, k, counter)
        return counter
    end
    if k:match("^nvg") or k:match("^YG") then
        local f = function() return 0 end
        rawset(t, k, f)
        return f
    end
    return nil
end })
