-- 蒙层/整页底色铺满全屏（233 安全区适配，2026-12-06 验收发现）。
--
-- 233 要求按钮和文字离屏幕边一段距离（横屏左右 ≥47、底 ≥21；竖屏按 233 预览基准），宿主因此给
-- GetSafeAreaInsets 返回固定的最小安全区。原版的全屏蒙层（暂停、结算、跌落面板、整页底色……）大多放在
-- UI.SafeAreaView 里面，安全区内缩后蒙层只盖到安全区，四周露出没压暗的画面——Maker 原版在没有刘海的
-- 手机上安全区为 0，蒙层是铺满整屏的。
--
-- 做法：绘制时如果某个控件的底色区域正好等于“视口减去安全区”（即铺满 SafeAreaView 内容区的蒙层/底板），
-- 就把这块底色画到整个视口。只改绘制，不改布局和点击区域，按钮与文字仍留在安全区内。
-- 圆角、渐变、底图的控件不处理（它们是卡片/面板，不是蒙层）。
local M = {}

local function patch(Widget)
    if Widget.__fullbleed then return Widget end
    Widget.__fullbleed = true
    local render = Widget.RenderFullBackground
    local UI
    function Widget:RenderFullBackground(nvg, overrides)
        local props = self.props or {}
        local rp = self.renderProps_ or {}
        local o = overrides or {}
        local bg = o.backgroundColor or rp.backgroundColor or props.backgroundColor
        if type(bg) == "table" and (bg[4] or 255) > 0 and not props.backgroundImage and not props.backgroundGradient
            and not o.backgroundGradient then
            UI = UI or package.loaded["urhox-libs/UI"]
            local ins = UI and UI.GetSafeAreaInsets and UI.GetSafeAreaInsets()
            if ins and ins.left + ins.top + ins.right + ins.bottom > 0.5 then
                local vw, vh = UI.GetViewportSize()
                local l = self:GetAbsoluteLayout()
                local sw, sh = vw - ins.left - ins.right, vh - ins.top - ins.bottom
                if math.abs(l.x - ins.left) < 1 and math.abs(l.y - ins.top) < 1
                    and math.abs(l.w - sw) < 1 and math.abs(l.h - sh) < 1 then
                    nvgBeginPath(nvg)
                    nvgRect(nvg, 0, 0, vw, vh)
                    nvgFillColor(nvg, nvgRGBA(bg[1], bg[2], bg[3], bg[4] or 255))
                    nvgFill(nvg)
                    local rest = {}
                    for k, v in pairs(o) do rest[k] = v end
                    rest.backgroundColor = { 0, 0, 0, 0 }
                    return render(self, nvg, rest)
                end
            end
        end
        return render(self, nvg, overrides)
    end
    return Widget
end

-- 游戏第一次 require UI 时（Widget 由 UI/init.lua、Core/UI.lua 载入）打补丁；已载入则直接打。
local NAME = "urhox-libs/UI/Core/Widget"
if package.loaded[NAME] then
    patch(package.loaded[NAME])
else
    local previous = package.preload[NAME]
    package.preload[NAME] = function(...)
        local mod
        if previous then
            mod = previous(...)
        else
            package.preload[NAME] = nil
            mod = require(NAME)
        end
        return patch(mod)
    end
end

M.patch = patch
return M
