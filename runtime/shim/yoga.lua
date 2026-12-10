-- Yoga 绑定：YG* 全局函数与枚举 → __host.yg_*（实现见 assets/scripts/host/yoga/YogaHost.ts，
-- 底层 yoga-layout 3.2.1 wasm）。
--   节点 / config 句柄：正整数（不复用）；YGNodeGetParent / YGNodeGetChild 无结果时返回 nil
--   YGUndefined = 0/0（NaN）；YGNodeStyleGet<尺寸> 返回 { value = , unit = }
--   *MaxContent / *FitContent / *Stretch：yoga 3.2 的布局把这些关键字当作未定义，这里同样处理
--   （FlexBasis → auto，Min/Max → undefined），见 docs/port/workstreams/2d.md
-- 必须在宿主注册完 yg_* 之后加载。
local H = __host
if type(H) ~= "table" or H.yg_nodeNew == nil then
    error("shim.yoga: __host.yg_* host functions are not registered", 0)
end

------------------------------------------------------------------------ 枚举
YGAlignAuto, YGAlignFlexStart, YGAlignCenter, YGAlignFlexEnd, YGAlignStretch = 0, 1, 2, 3, 4
YGAlignBaseline, YGAlignSpaceBetween, YGAlignSpaceAround, YGAlignSpaceEvenly = 5, 6, 7, 8
YGBoxSizingBorderBox, YGBoxSizingContentBox = 0, 1
YGDimensionWidth, YGDimensionHeight = 0, 1
YGDirectionInherit, YGDirectionLTR, YGDirectionRTL = 0, 1, 2
YGDisplayFlex, YGDisplayNone, YGDisplayContents = 0, 1, 2
YGEdgeLeft, YGEdgeTop, YGEdgeRight, YGEdgeBottom, YGEdgeStart, YGEdgeEnd = 0, 1, 2, 3, 4, 5
YGEdgeHorizontal, YGEdgeVertical, YGEdgeAll = 6, 7, 8
YGFlexDirectionColumn, YGFlexDirectionColumnReverse, YGFlexDirectionRow, YGFlexDirectionRowReverse = 0, 1, 2, 3
YGGutterColumn, YGGutterRow, YGGutterAll = 0, 1, 2
YGJustifyFlexStart, YGJustifyCenter, YGJustifyFlexEnd = 0, 1, 2
YGJustifySpaceBetween, YGJustifySpaceAround, YGJustifySpaceEvenly = 3, 4, 5
YGMeasureModeUndefined, YGMeasureModeExactly, YGMeasureModeAtMost = 0, 1, 2
YGNodeTypeDefault, YGNodeTypeText = 0, 1
YGOverflowVisible, YGOverflowHidden, YGOverflowScroll = 0, 1, 2
YGPositionTypeStatic, YGPositionTypeRelative, YGPositionTypeAbsolute = 0, 1, 2
YGUnitUndefined, YGUnitPoint, YGUnitPercent, YGUnitAuto = 0, 1, 2, 3
YGUnitMaxContent, YGUnitFitContent, YGUnitStretch = 4, 5, 6
YGWrapNoWrap, YGWrapWrap, YGWrapWrapReverse = 0, 1, 2

YGUndefined = 0 / 0
local NaN = YGUndefined
function YGGetUndefined() return NaN end

------------------------------------------------------------------------ config
local DEFAULT_CONFIG = 1
local h_setScale, h_getScale = H.yg_configSetPointScaleFactor, H.yg_configGetPointScaleFactor
function YGConfigGetDefault() return DEFAULT_CONFIG end
function YGConfigSetPointScaleFactor(config, f) h_setScale(config, f) end
function YGConfigGetPointScaleFactor() return h_getScale() end

------------------------------------------------------------------------ 节点与树
local h_new, h_free, h_freeRec, h_reset = H.yg_nodeNew, H.yg_nodeFree, H.yg_nodeFreeRecursive, H.yg_nodeReset
local h_insert, h_remove, h_removeAll = H.yg_insertChild, H.yg_removeChild, H.yg_removeAllChildren
local h_getChild, h_count, h_parent = H.yg_getChild, H.yg_getChildCount, H.yg_getParent
local h_calc, h_markDirty, h_isDirty, h_live = H.yg_calculateLayout, H.yg_markDirty, H.yg_isDirty, H.yg_liveCount
local h_setBaseline, h_clearBaseline = H.yg_setBaseline, H.yg_clearBaseline

function YGNodeNew() return h_new() end
function YGNodeFree(n) if n then h_free(n) end end
function YGNodeFreeRecursive(n) if n then h_freeRec(n) end end
function YGNodeReset(n) h_reset(n) end
function YGNodeInsertChild(n, c, i) h_insert(n, c, i or 0) end
YGNodeRemoveChild, YGNodeRemoveAllChildren = h_remove, h_removeAll
function YGNodeGetChild(n, i)
    local c = h_getChild(n, i or 0)
    if c == 0 then return nil end
    return c
end
function YGNodeGetChildCount(n) return h_count(n) end
function YGNodeGetParent(n)
    local p = h_parent(n)
    if p == 0 then return nil end
    return p
end
function YGNodeCalculateLayout(n, w, h, dir) h_calc(n, w, h, dir or YGDirectionLTR) end
function YGNodeMarkDirty(n) h_markDirty(n) end
function YGNodeIsDirty(n) return h_isDirty(n) end
function YGNodeGetLiveCount() return h_live() end
function YGNodeSetBaselineValue(n, v) h_setBaseline(n, v) end
function YGNodeClearBaselineValue(n) h_clearBaseline(n) end

------------------------------------------------------------------------ 布局结果
local h_left, h_top, h_right, h_bottom = H.yg_layoutLeft, H.yg_layoutTop, H.yg_layoutRight, H.yg_layoutBottom
local h_width, h_height = H.yg_layoutWidth, H.yg_layoutHeight
local h_lmargin, h_lpadding, h_lborder = H.yg_layoutMargin, H.yg_layoutPadding, H.yg_layoutBorder
YGNodeLayoutGetLeft, YGNodeLayoutGetTop, YGNodeLayoutGetRight, YGNodeLayoutGetBottom = h_left, h_top, h_right, h_bottom
YGNodeLayoutGetWidth, YGNodeLayoutGetHeight = h_width, h_height
YGNodeLayoutGetMargin, YGNodeLayoutGetPadding, YGNodeLayoutGetBorder = h_lmargin, h_lpadding, h_lborder

------------------------------------------------------------------------ 样式 setter
-- 参数一一对应的直接用宿主函数本身（省一层 Lua 调用）
local function direct(name, method)
    local f = H["yg_" .. method]
    if f == nil then error("shim.yoga: missing host function yg_" .. method, 0) end
    _G[name] = f
end
local set0, set1, set2 = direct, direct, direct

set1("YGNodeStyleSetDirection", "setDirection")
set1("YGNodeStyleSetFlexDirection", "setFlexDirection")
set1("YGNodeStyleSetJustifyContent", "setJustifyContent")
set1("YGNodeStyleSetAlignContent", "setAlignContent")
set1("YGNodeStyleSetAlignItems", "setAlignItems")
set1("YGNodeStyleSetAlignSelf", "setAlignSelf")
set1("YGNodeStyleSetPositionType", "setPositionType")
set1("YGNodeStyleSetFlexWrap", "setFlexWrap")
set1("YGNodeStyleSetOverflow", "setOverflow")
set1("YGNodeStyleSetDisplay", "setDisplay")
set1("YGNodeStyleSetFlex", "setFlex")
set1("YGNodeStyleSetFlexGrow", "setFlexGrow")
set1("YGNodeStyleSetFlexShrink", "setFlexShrink")
set1("YGNodeStyleSetFlexBasis", "setFlexBasis")
set1("YGNodeStyleSetFlexBasisPercent", "setFlexBasisPercent")
set0("YGNodeStyleSetFlexBasisAuto", "setFlexBasisAuto")
set0("YGNodeStyleSetFlexBasisMaxContent", "setFlexBasisAuto")
set0("YGNodeStyleSetFlexBasisFitContent", "setFlexBasisAuto")
set0("YGNodeStyleSetFlexBasisStretch", "setFlexBasisAuto")
set2("YGNodeStyleSetPosition", "setPosition")
set2("YGNodeStyleSetPositionPercent", "setPositionPercent")
set1("YGNodeStyleSetPositionAuto", "setPositionAuto")
set2("YGNodeStyleSetMargin", "setMargin")
set2("YGNodeStyleSetMarginPercent", "setMarginPercent")
set1("YGNodeStyleSetMarginAuto", "setMarginAuto")
set2("YGNodeStyleSetPadding", "setPadding")
set2("YGNodeStyleSetPaddingPercent", "setPaddingPercent")
set2("YGNodeStyleSetBorder", "setBorder")
set1("YGNodeStyleSetWidth", "setWidth")
set1("YGNodeStyleSetWidthPercent", "setWidthPercent")
set0("YGNodeStyleSetWidthAuto", "setWidthAuto")
set1("YGNodeStyleSetHeight", "setHeight")
set1("YGNodeStyleSetHeightPercent", "setHeightPercent")
set0("YGNodeStyleSetHeightAuto", "setHeightAuto")
set1("YGNodeStyleSetAspectRatio", "setAspectRatio")
set1("YGNodeStyleSetBoxSizing", "setBoxSizing")
set2("YGNodeStyleSetGap", "setGap")
set2("YGNodeStyleSetGapPercent", "setGapPercent")
for _, dim in ipairs({ "MinWidth", "MinHeight", "MaxWidth", "MaxHeight" }) do
    set1("YGNodeStyleSet" .. dim, "set" .. dim)
    set1("YGNodeStyleSet" .. dim .. "Percent", "set" .. dim .. "Percent")
    local f = H["yg_set" .. dim]
    local function undef(n) f(n, NaN) end
    _G["YGNodeStyleSet" .. dim .. "MaxContent"] = undef
    _G["YGNodeStyleSet" .. dim .. "FitContent"] = undef
    _G["YGNodeStyleSet" .. dim .. "Stretch"] = undef
end

------------------------------------------------------------------------ 样式 getter
local get0 = direct
get0("YGNodeStyleGetFlexDirection", "getFlexDirection")
get0("YGNodeStyleGetJustifyContent", "getJustifyContent")
get0("YGNodeStyleGetAlignContent", "getAlignContent")
get0("YGNodeStyleGetAlignItems", "getAlignItems")
get0("YGNodeStyleGetAlignSelf", "getAlignSelf")
get0("YGNodeStyleGetPositionType", "getPositionType")
get0("YGNodeStyleGetFlexWrap", "getFlexWrap")
get0("YGNodeStyleGetFlexGrow", "getFlexGrow")
get0("YGNodeStyleGetFlexShrink", "getFlexShrink")

local function getV(name, method)
    local f = H["yg_" .. method]
    _G[name] = function(n)
        local v, u = f(n)
        return { value = v, unit = u }
    end
end
local function getEV(name, method)
    local f = H["yg_" .. method]
    _G[name] = function(n, e)
        local v, u = f(n, e)
        return { value = v, unit = u }
    end
end
getV("YGNodeStyleGetFlexBasis", "getFlexBasis")
getV("YGNodeStyleGetWidth", "getWidth")
getV("YGNodeStyleGetHeight", "getHeight")
getV("YGNodeStyleGetMinWidth", "getMinWidth")
getV("YGNodeStyleGetMinHeight", "getMinHeight")
getV("YGNodeStyleGetMaxWidth", "getMaxWidth")
getV("YGNodeStyleGetMaxHeight", "getMaxHeight")
getEV("YGNodeStyleGetPosition", "getPosition")
getEV("YGNodeStyleGetMargin", "getMargin")
getEV("YGNodeStyleGetPadding", "getPadding")
getEV("YGNodeStyleGetGap", "getGap")

return true
