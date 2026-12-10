-- NanoVG 绑定：nvg* 全局函数 / NVG_* 常量 → __host.nvg_*（实现见 assets/scripts/host/nvg/）。
-- 值的表示（与 UrhoX Lua 绑定的可观察行为一致，见 docs/port/workstreams/2d.md）：
--   NVGcontext  一张表 { [1] = 宿主整数 id }，元表名 NVGContextWrapper（可作事件 sender、可做表键）
--   NVGcolor    打包整数 r | g<<8 | b<<16 | a<<24（各 0..255；type() 为 number，不是 table）
--   NVGpaint    表 { kind, ... }（1 线性 2 盒 3 高斯盒 4 径向 5 图像 6 着色图像）
--   图像        全局整数 id（>0；nvgCreateImage 失败 -1，nvgCreateVideo 失败 0）
--   字体        每个 context 自己的整数 id（从 0 起；找不到 -1）
-- 必须在宿主注册完 nvg_* 之后加载（宿主函数在加载时缓存为局部变量）。
local H = __host
if type(H) ~= "table" or H.nvg_create == nil then
    error("shim.nanovg: __host.nvg_* host functions are not registered", 0)
end

local type, tostring, floor, setmetatable = type, tostring, math.floor, setmetatable

------------------------------------------------------------------------ 常量
NVG_CCW, NVG_CW = 1, 2
NVG_SOLID, NVG_HOLE = 1, 2
NVG_BUTT, NVG_ROUND, NVG_SQUARE, NVG_BEVEL, NVG_MITER = 0, 1, 2, 3, 4
NVG_ALIGN_LEFT, NVG_ALIGN_CENTER, NVG_ALIGN_RIGHT = 1, 2, 4
NVG_ALIGN_TOP, NVG_ALIGN_MIDDLE, NVG_ALIGN_BOTTOM, NVG_ALIGN_BASELINE = 8, 16, 32, 64
NVG_ALIGN_CENTER_VISUAL = 128
NVG_ZERO, NVG_ONE = 1, 2
NVG_SRC_COLOR, NVG_ONE_MINUS_SRC_COLOR = 4, 8
NVG_DST_COLOR, NVG_ONE_MINUS_DST_COLOR = 16, 32
NVG_SRC_ALPHA, NVG_ONE_MINUS_SRC_ALPHA = 64, 128
NVG_DST_ALPHA, NVG_ONE_MINUS_DST_ALPHA = 256, 512
NVG_SRC_ALPHA_SATURATE = 1024
NVG_SOURCE_OVER, NVG_SOURCE_IN, NVG_SOURCE_OUT, NVG_ATOP = 0, 1, 2, 3
NVG_DESTINATION_OVER, NVG_DESTINATION_IN, NVG_DESTINATION_OUT, NVG_DESTINATION_ATOP = 4, 5, 6, 7
NVG_LIGHTER, NVG_COPY, NVG_XOR = 8, 9, 10
NVG_IMAGE_GENERATE_MIPMAPS, NVG_IMAGE_REPEATX, NVG_IMAGE_REPEATY = 1, 2, 4
NVG_IMAGE_FLIPY, NVG_IMAGE_PREMULTIPLIED, NVG_IMAGE_NEAREST = 8, 16, 32
NVG_COLOR_GAMMA, NVG_COLOR_LINEAR = 0, 1
NVG_SIZE_PIXEL, NVG_SIZE_CHAR = 0, 1
NVG_TEXT_SCALE_FULL, NVG_TEXT_SCALE_DPR_ONLY = 0, 1

------------------------------------------------------------------------ 颜色（纯 Lua）
-- tolua 把参数转成 unsigned char：截断小数；这里越界钳到 0..255（原生越界是未定义行为）。
local function u8(v)
    v = tonumber(v)
    if v == nil or v ~= v or v <= 0 then return 0 end
    if v >= 255 then return 255 end
    return floor(v)
end
local function f8(v)
    v = tonumber(v)
    if v == nil or v ~= v or v <= 0 then return 0 end
    if v >= 1 then return 255 end
    return floor(v * 255 + 0.5)
end
local function pack(r, g, b, a) return r | (g << 8) | (b << 16) | (a << 24) end
local function chan(c, i) return ((tonumber(c) or 0) // 1 >> (i * 8)) & 255 end

function nvgRGB(r, g, b) return pack(u8(r), u8(g), u8(b), 255) end
function nvgRGBA(r, g, b, a) return pack(u8(r), u8(g), u8(b), u8(a)) end
function nvgRGBf(r, g, b) return pack(f8(r), f8(g), f8(b), 255) end
function nvgRGBAf(r, g, b, a) return pack(f8(r), f8(g), f8(b), f8(a)) end
function nvgTransRGBA(c, a) return ((tonumber(c) or 0) // 1 & 0xFFFFFF) | (u8(a) << 24) end
function nvgTransRGBAf(c, a) return ((tonumber(c) or 0) // 1 & 0xFFFFFF) | (f8(a) << 24) end
function nvgLerpRGBA(c0, c1, u)
    u = tonumber(u) or 0
    if u < 0 then u = 0 elseif u > 1 then u = 1 end
    local oneminu = 1 - u
    local function m(i) return floor(chan(c0, i) * oneminu + chan(c1, i) * u + 0.5) end
    return pack(m(0), m(1), m(2), m(3))
end
local function hue(h, m1, m2)
    if h < 0 then h = h + 1 end
    if h > 1 then h = h - 1 end
    if h < 1 / 6 then return m1 + (m2 - m1) * h * 6
    elseif h < 3 / 6 then return m2
    elseif h < 4 / 6 then return m1 + (m2 - m1) * (2 / 3 - h) * 6 end
    return m1
end
local function clamp01(v) if v < 0 then return 0 elseif v > 1 then return 1 end return v end
function nvgHSLA(h, s, l, a)
    h = math.fmod(tonumber(h) or 0, 1)
    if h < 0 then h = h + 1 end
    s = clamp01(tonumber(s) or 0)
    l = clamp01(tonumber(l) or 0)
    local m2 = l <= 0.5 and (l * (1 + s)) or (l + s - l * s)
    local m1 = 2 * l - m2
    return pack(f8(clamp01(hue(h + 1 / 3, m1, m2))), f8(clamp01(hue(h, m1, m2))),
        f8(clamp01(hue(h - 1 / 3, m1, m2))), u8(a))
end
function nvgHSL(h, s, l) return nvgHSLA(h, s, l, 255) end

function nvgDegToRad(deg) return deg / 180 * math.pi end
function nvgRadToDeg(rad) return rad / math.pi * 180 end

-- 变换工具：运行时返回新的 6 元素表，不接收 dst（见 engine-docs/api/nanovg.md）
function nvgTransformIdentity() return { 1, 0, 0, 1, 0, 0 } end
function nvgTransformTranslate(tx, ty) return { 1, 0, 0, 1, tx, ty } end
function nvgTransformScale(sx, sy) return { sx, 0, 0, sy, 0, 0 } end
function nvgTransformRotate(a)
    local cs, sn = math.cos(a), math.sin(a)
    return { cs, sn, -sn, cs, 0, 0 }
end
function nvgTransformSkewX(a) return { 1, 0, math.tan(a), 1, 0, 0 } end
function nvgTransformSkewY(a) return { 1, math.tan(a), 0, 1, 0, 0 } end

------------------------------------------------------------------------ context 对象
local NVG = {}           -- 公开给宿主/集成层的辅助表（全局 __nvg）
local contexts = {}      -- id -> wrapper（强引用：原生 context 不会被 GC，需 nvgDelete）
local inRender = false

local Wrapper = {}
Wrapper.__index = Wrapper
Wrapper.__name = "NVGContextWrapper"
function Wrapper.GetTypeName() return "NVGContextWrapper" end
function Wrapper.GetType() return "NVGContextWrapper" end
function Wrapper:__tostring() return "NVGContextWrapper(" .. tostring(self[1]) .. ")" end

local h_create, h_delete = H.nvg_create, H.nvg_delete

function nvgCreate(edgeAntiAlias)
    local id = h_create(edgeAntiAlias or 1)
    if not id or id <= 0 then return nil end
    local c = setmetatable({ id }, Wrapper)
    contexts[id] = c
    return c
end

function nvgDelete(c)
    if type(c) ~= "table" or not c[1] then return end
    local id = c[1]
    contexts[id] = nil
    h_delete(id)
    local okE, Events = pcall(require, "shim.core.events")
    if okE and type(Events) == "table" and Events.forgetSender then Events.forgetSender(c) end
end

local sharedCtx
function GetNanoVGContext()
    if not sharedCtx or not contexts[sharedCtx[1]] then sharedCtx = nvgCreate(1) end
    return sharedCtx
end

local h_setRenderOrder, h_getRenderOrder = H.nvg_setRenderOrder, H.nvg_getRenderOrder
function nvgSetRenderOrder(c, order)
    if inRender then
        if log and log.Write then
            log:Write(LOG_WARNING or 2, "nvgSetRenderOrderUrho: Cannot modify render order during rendering callback")
        else
            print("nvgSetRenderOrderUrho: Cannot modify render order during rendering callback")
        end
        return
    end
    h_setRenderOrder(c[1], tonumber(order) or 0)
end

-- Texture2D → 宿主纹理句柄（可由集成层覆盖 __nvg.textureHandle）
function NVG.textureHandle(tex)
    if tex == nil then return 0 end
    if type(tex) == "number" then return tex end
    if type(tex) == "table" then
        if tex._hid then return tex._hid end
        if tex.__handle then return tex.__handle end
        local ok, Res = pcall(require, "shim.resource.resources")
        if ok and type(Res) == "table" and Res.ensureTexture then
            local t = Res.ensureTexture(tex)
            if t and t._hid then return t._hid end
        end
    end
    return 0
end

local h_setRenderTarget = H.nvg_setRenderTarget
function nvgSetRenderTarget(c, tex) h_setRenderTarget(c[1], NVG.textureHandle(tex)) end
local h_bloom, h_colorSpace = H.nvg_setBloomEnabled, H.nvg_setColorSpace
function nvgSetBloomEnabled(c, on) h_bloom(c[1], on and true or false) end
function nvgSetColorSpace(c, cs) h_colorSpace(c[1], cs or 0) end

------------------------------------------------------------------------ 帧与状态
local h_beginFrame, h_cancelFrame, h_endFrame = H.nvg_beginFrame, H.nvg_cancelFrame, H.nvg_endFrame
function nvgBeginFrame(c, w, h, dpr) h_beginFrame(c[1], w, h, dpr or 1) end
function nvgCancelFrame(c) h_cancelFrame(c[1]) end
function nvgEndFrame(c) h_endFrame(c[1]) end

local h_gco, h_gbf, h_gbfs = H.nvg_globalCompositeOperation, H.nvg_globalCompositeBlendFunc, H.nvg_globalCompositeBlendFuncSeparate
function nvgGlobalCompositeOperation(c, op) h_gco(c[1], op) end
function nvgGlobalCompositeBlendFunc(c, s, d) h_gbf(c[1], s, d) end
function nvgGlobalCompositeBlendFuncSeparate(c, a, b, d, e) h_gbfs(c[1], a, b, d, e) end

local h_save, h_restore, h_reset = H.nvg_save, H.nvg_restore, H.nvg_reset
function nvgSave(c) h_save(c[1]) end
function nvgRestore(c) h_restore(c[1]) end
function nvgReset(c) h_reset(c[1]) end

local h_shapeAA, h_thinDedup = H.nvg_shapeAntiAlias, H.nvg_fillThinDedup
function nvgShapeAntiAlias(c, on) h_shapeAA(c[1], on and on ~= 0) end
function nvgFillThinDedup(c, on) h_thinDedup(c[1], on and on ~= 0) end

local h_strokeColor, h_fillColor = H.nvg_strokeColor, H.nvg_fillColor
function nvgStrokeColor(c, col) h_strokeColor(c[1], col) end
function nvgFillColor(c, col) h_fillColor(c[1], col) end

local h_strokePaint, h_fillPaint = H.nvg_strokePaint, H.nvg_fillPaint
function nvgStrokePaint(c, p) h_strokePaint(c[1], p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8], p[9]) end
function nvgFillPaint(c, p) h_fillPaint(c[1], p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8], p[9]) end

local h_miter, h_sw, h_cap, h_join, h_alpha = H.nvg_miterLimit, H.nvg_strokeWidth, H.nvg_lineCap, H.nvg_lineJoin, H.nvg_globalAlpha
function nvgMiterLimit(c, v) h_miter(c[1], v) end
function nvgStrokeWidth(c, v) h_sw(c[1], v) end
function nvgLineCap(c, v) h_cap(c[1], v) end
function nvgLineJoin(c, v) h_join(c[1], v) end
function nvgGlobalAlpha(c, v) h_alpha(c[1], v) end

------------------------------------------------------------------------ 变换
local h_resetT, h_transform, h_translate, h_rotate = H.nvg_resetTransform, H.nvg_transform, H.nvg_translate, H.nvg_rotate
local h_skewX, h_skewY, h_scale, h_curT = H.nvg_skewX, H.nvg_skewY, H.nvg_scale, H.nvg_currentTransform
function nvgResetTransform(c) h_resetT(c[1]) end
function nvgTransform(c, a, b, d, e, f, g) h_transform(c[1], a, b, d, e, f, g) end
function nvgTranslate(c, x, y) h_translate(c[1], x, y) end
function nvgRotate(c, a) h_rotate(c[1], a) end
function nvgSkewX(c, a) h_skewX(c[1], a) end
function nvgSkewY(c, a) h_skewY(c[1], a) end
function nvgScale(c, x, y) h_scale(c[1], x, y) end
function nvgCurrentTransform(c)
    local a, b, d, e, f, g = h_curT(c[1])
    return { a, b, d, e, f, g }
end

------------------------------------------------------------------------ 图像
local h_createImage, h_imageSize, h_deleteImage, h_createVideo = H.nvg_createImage, H.nvg_imageSize, H.nvg_deleteImage, H.nvg_createVideo
function nvgCreateImage(c, path, flags)
    if type(path) ~= "string" then return -1 end
    return h_createImage(c[1], path, flags or 0)
end
function nvgImageSize(c, img) return h_imageSize(c[1], img or 0) end
function nvgDeleteImage(c, img) if img then h_deleteImage(c[1], img) end end
function nvgCreateVideo(c, tex)
    local handle = NVG.textureHandle(tex)
    if handle == 0 then return 0 end
    return h_createVideo(c[1], handle)
end
function nvgDeleteVideo(c, img) if img and img ~= 0 then h_deleteImage(c[1], img) end end

------------------------------------------------------------------------ 渐变 / 图案（纯 Lua 表）
function nvgLinearGradient(_, sx, sy, ex, ey, icol, ocol) return { 1, sx, sy, ex, ey, icol, ocol } end
function nvgBoxGradient(_, x, y, w, h, r, f, icol, ocol) return { 2, x, y, w, h, r, f, icol, ocol } end
function nvgBoxGradientGaussian(_, x, y, w, h, r, f, icol, ocol) return { 3, x, y, w, h, r, f, icol, ocol } end
function nvgRadialGradient(_, cx, cy, inr, outr, icol, ocol) return { 4, cx, cy, inr, outr, icol, ocol } end
function nvgImagePattern(_, ox, oy, ex, ey, angle, image, alpha)
    return { 5, ox, oy, ex, ey, angle or 0, image or 0, alpha or 1 }
end
function nvgImagePatternTinted(_, ox, oy, ex, ey, angle, image, color)
    return { 6, ox, oy, ex, ey, angle or 0, image or 0, 1, color or 0xFFFFFFFF }
end

------------------------------------------------------------------------ 裁剪与路径
local h_scissor, h_iscissor, h_rscissor = H.nvg_scissor, H.nvg_intersectScissor, H.nvg_resetScissor
function nvgScissor(c, x, y, w, h) h_scissor(c[1], x, y, w, h) end
function nvgIntersectScissor(c, x, y, w, h) h_iscissor(c[1], x, y, w, h) end
function nvgResetScissor(c) h_rscissor(c[1]) end

local h_beginPath, h_moveTo, h_lineTo, h_bezierTo, h_quadTo, h_arcTo = H.nvg_beginPath, H.nvg_moveTo, H.nvg_lineTo,
    H.nvg_bezierTo, H.nvg_quadTo, H.nvg_arcTo
local h_closePath, h_winding, h_arc, h_ellipseArc = H.nvg_closePath, H.nvg_pathWinding, H.nvg_arc, H.nvg_ellipseArc
local h_rect, h_rrect, h_rrectv, h_ellipse, h_circle = H.nvg_rect, H.nvg_roundedRect, H.nvg_roundedRectVarying,
    H.nvg_ellipse, H.nvg_circle
local h_fill, h_stroke = H.nvg_fill, H.nvg_stroke
function nvgBeginPath(c) h_beginPath(c[1]) end
function nvgMoveTo(c, x, y) h_moveTo(c[1], x, y) end
function nvgLineTo(c, x, y) h_lineTo(c[1], x, y) end
function nvgBezierTo(c, a, b, d, e, x, y) h_bezierTo(c[1], a, b, d, e, x, y) end
function nvgQuadTo(c, cx, cy, x, y) h_quadTo(c[1], cx, cy, x, y) end
function nvgArcTo(c, x1, y1, x2, y2, r) h_arcTo(c[1], x1, y1, x2, y2, r) end
function nvgClosePath(c) h_closePath(c[1]) end
function nvgPathWinding(c, dir) h_winding(c[1], dir) end
function nvgArc(c, cx, cy, r, a0, a1, dir) h_arc(c[1], cx, cy, r, a0, a1, dir) end
function nvgEllipseArc(c, cx, cy, rx, ry, rot, a0, a1, dir) h_ellipseArc(c[1], cx, cy, rx, ry, rot, a0, a1, dir) end
function nvgRect(c, x, y, w, h) h_rect(c[1], x, y, w, h) end
function nvgRoundedRect(c, x, y, w, h, r) h_rrect(c[1], x, y, w, h, r) end
function nvgRoundedRectVarying(c, x, y, w, h, tl, tr, br, bl) h_rrectv(c[1], x, y, w, h, tl, tr, br, bl) end
function nvgEllipse(c, cx, cy, rx, ry) h_ellipse(c[1], cx, cy, rx, ry) end
function nvgCircle(c, cx, cy, r) h_circle(c[1], cx, cy, r) end
function nvgFill(c) h_fill(c[1]) end
function nvgStroke(c) h_stroke(c[1]) end

------------------------------------------------------------------------ 字体与文字
local h_createFont, h_deleteFont, h_findFont = H.nvg_createFont, H.nvg_deleteFont, H.nvg_findFont
local h_fbId, h_fb = H.nvg_addFallbackFontId, H.nvg_addFallbackFont
function nvgCreateFont(c, name, path) return h_createFont(c[1], tostring(name), tostring(path)) end
function nvgDeleteFont(c, font) return h_deleteFont(c[1], font) end
function nvgFindFont(c, name) return h_findFont(c[1], tostring(name)) end
function nvgAddFallbackFontId(c, base, fb) return h_fbId(c[1], base, fb) end
function nvgAddFallbackFont(c, base, fb) return h_fb(c[1], tostring(base), tostring(fb)) end

local h_fontSize, h_getFontSize, h_fontBlur, h_spacing, h_lineHeight = H.nvg_fontSize, H.nvg_getFontSize,
    H.nvg_fontBlur, H.nvg_textLetterSpacing, H.nvg_textLineHeight
local h_align, h_faceId, h_face = H.nvg_textAlign, H.nvg_fontFaceId, H.nvg_fontFace
local h_autoHint, h_getAutoHint, h_sizeMethod, h_getSizeMethod, h_scaleMode = H.nvg_forceAutoHint,
    H.nvg_getForceAutoHint, H.nvg_fontSizeMethod, H.nvg_getFontSizeMethod, H.nvg_textScaleMode
function nvgFontSize(c, v) h_fontSize(c[1], v) end
function nvgGetFontSize(c) return h_getFontSize(c[1]) end
function nvgFontBlur(c, v) h_fontBlur(c[1], v) end
function nvgTextLetterSpacing(c, v) h_spacing(c[1], v) end
function nvgTextLineHeight(c, v) h_lineHeight(c[1], v) end
function nvgTextAlign(c, v) h_align(c[1], v) end
function nvgFontFaceId(c, v) h_faceId(c[1], v) end
function nvgFontFace(c, name) h_face(c[1], name) end
function nvgForceAutoHint(c, on) h_autoHint(c[1], on and on ~= 0) end
function nvgGetForceAutoHint(c) return h_getAutoHint(c[1]) ~= 0 end
function nvgFontSizeMethod(c, m) h_sizeMethod(c[1], m) end
function nvgGetFontSizeMethod(c) return h_getSizeMethod(c[1]) end
function nvgTextScaleMode(c, m) h_scaleMode(c[1], m) end

local h_text, h_textBox, h_textBounds, h_textBoxBounds, h_textMetrics = H.nvg_text, H.nvg_textBox,
    H.nvg_textBounds, H.nvg_textBoxBounds, H.nvg_textMetrics

local function s(v)
    if type(v) == "string" then return v end
    if v == nil then return "" end
    return tostring(v)
end

-- 末尾多余参数（end、i18n 的 false 等）忽略
-- 233：绘制时的文案替换钩子（免广告卡开通后把「观看激励视频」换成「免广告」，见 runtime/shim/adfree.lua）。
-- 只改绘制，排版测量仍用原文。
local textFilter = nil
function __nvgSetTextFilter(fn) textFilter = fn end
function nvgText(c, x, y, str)
    str = s(str)
    if textFilter then str = textFilter(str) end
    return h_text(c[1], x, y, str)
end
function nvgTextBox(c, x, y, w, str)
    str = s(str)
    if textFilter then str = textFilter(str) end
    h_textBox(c[1], x, y, w, str)
end

function nvgTextBounds(c, x, y, str, a5, a6)
    local b = type(a5) == "table" and a5 or (type(a6) == "table" and a6) or {}
    local adv, x0, y0, x1, y1 = h_textBounds(c[1], x, y, s(str))
    b[1], b[2], b[3], b[4] = x0, y0, x1, y1
    return adv, b
end

function nvgTextBoxBounds(c, x, y, w, str, a6, a7)
    local b = type(a6) == "table" and a6 or (type(a7) == "table" and a7) or {}
    local x0, y0, x1, y1 = h_textBoxBounds(c[1], x, y, w, s(str))
    b[1], b[2], b[3], b[4] = x0, y0, x1, y1
    return b
end

function nvgTextMetrics(c)
    local a, d, l = h_textMetrics(c[1])
    if a == nil then return 0, 0, 0 end
    return a, d, l
end

------------------------------------------------------------------------ 集成辅助（__nvg）
NVG.contexts = contexts

--- 已创建的 context（按 renderOrder、创建顺序）
function NVG.sorted()
    local list = {}
    for _, c in pairs(contexts) do list[#list + 1] = c end
    table.sort(list, function(a, b)
        local oa, ob = h_getRenderOrder(a[1]), h_getRenderOrder(b[1])
        if oa ~= ob then return oa < ob end
        return a[1] < b[1]
    end)
    return list
end

--- 每帧调用一次：按渲染顺序对每个 context 发送 "NanoVGRender"（sender = context）。
--- send 默认 shim.core.events 的 Events.send(sender, name, data)。期间禁止 nvgSetRenderOrder。
function NVG.dispatchRender(data, send)
    if not send then
        local ok, Events = pcall(require, "shim.core.events")
        if not ok or type(Events) ~= "table" then return end
        send = Events.send
    end
    local list = NVG.sorted()
    inRender = true
    for i = 1, #list do
        local c = list[i]
        if contexts[c[1]] == c then
            local ok, err = pcall(send, c, "NanoVGRender", data)
            if not ok then
                inRender = false
                error(err, 0)
            end
        end
    end
    inRender = false
end

function NVG.isRendering() return inRender end

__nvg = NVG
return NVG
