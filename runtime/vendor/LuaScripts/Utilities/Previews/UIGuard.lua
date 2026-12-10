-- LuaScripts/Utilities/Previews/UIGuard.lua
-- UI-related compatibility layer and guards

if not NVG_ALIGN_CENTER_VISUAL then
    NVG_ALIGN_CENTER_VISUAL = NVG_ALIGN_CENTER
end

-- Safe area insets (added in newer versions)
if not GetSafeAreaInsets then
    -- Return zero Rect (no safe area) for old binaries
    GetSafeAreaInsets = function(calcScale)
        return Rect(0, 0, 0, 0)
    end
end

-- Yoga config functions (added in newer versions)
if not YGConfigGetDefault then
    YGConfigGetDefault = function() return nil end
end
if not YGConfigSetPointScaleFactor then
    YGConfigSetPointScaleFactor = function(config, scale) end
    print("[UI] Warning: YGConfigSetPointScaleFactor not available, using legacy screen pixel layout")
end

-- Yoga flexBasis extended functions (added in newer versions)
if not YGNodeStyleSetFlexBasisMaxContent then
    YGNodeStyleSetFlexBasisMaxContent = function(node) end
end
if not YGNodeStyleSetFlexBasisFitContent then
    YGNodeStyleSetFlexBasisFitContent = function(node) end
end
if not YGNodeStyleSetFlexBasisStretch then
    YGNodeStyleSetFlexBasisStretch = function(node) end
end

-- Yoga min/max width/height extended functions (added in newer versions)
if not YGNodeStyleSetMinWidthMaxContent then
    YGNodeStyleSetMinWidthMaxContent = function(node) end
end
if not YGNodeStyleSetMinWidthFitContent then
    YGNodeStyleSetMinWidthFitContent = function(node) end
end
if not YGNodeStyleSetMinWidthStretch then
    YGNodeStyleSetMinWidthStretch = function(node) end
end
if not YGNodeStyleSetMinHeightMaxContent then
    YGNodeStyleSetMinHeightMaxContent = function(node) end
end
if not YGNodeStyleSetMinHeightFitContent then
    YGNodeStyleSetMinHeightFitContent = function(node) end
end
if not YGNodeStyleSetMinHeightStretch then
    YGNodeStyleSetMinHeightStretch = function(node) end
end
if not YGNodeStyleSetMaxWidthMaxContent then
    YGNodeStyleSetMaxWidthMaxContent = function(node) end
end
if not YGNodeStyleSetMaxWidthFitContent then
    YGNodeStyleSetMaxWidthFitContent = function(node) end
end
if not YGNodeStyleSetMaxWidthStretch then
    YGNodeStyleSetMaxWidthStretch = function(node) end
end
if not YGNodeStyleSetMaxHeightMaxContent then
    YGNodeStyleSetMaxHeightMaxContent = function(node) end
end
if not YGNodeStyleSetMaxHeightFitContent then
    YGNodeStyleSetMaxHeightFitContent = function(node) end
end
if not YGNodeStyleSetMaxHeightStretch then
    YGNodeStyleSetMaxHeightStretch = function(node) end
end

-- Yoga style getter functions returning YGValue table (added in newer versions)
if not YGNodeStyleGetFlexBasis then
    YGNodeStyleGetFlexBasis = function(node) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetWidth then
    YGNodeStyleGetWidth = function(node) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetHeight then
    YGNodeStyleGetHeight = function(node) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetMinWidth then
    YGNodeStyleGetMinWidth = function(node) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetMinHeight then
    YGNodeStyleGetMinHeight = function(node) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetMaxWidth then
    YGNodeStyleGetMaxWidth = function(node) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetMaxHeight then
    YGNodeStyleGetMaxHeight = function(node) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetPosition then
    YGNodeStyleGetPosition = function(node, edge) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetMargin then
    YGNodeStyleGetMargin = function(node, edge) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetPadding then
    YGNodeStyleGetPadding = function(node, edge) return {value = 0, unit = 0} end
end
if not YGNodeStyleGetGap then
    YGNodeStyleGetGap = function(node, gutter) return {value = 0, unit = 0} end
end

-- NanoVG render order function (added in newer versions)
if not nvgSetRenderOrder then
    nvgSetRenderOrder = function(ctx, renderOrder) end
end
