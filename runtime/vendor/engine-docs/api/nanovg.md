# NanoVG（Lua 绑定）

`nvg*` 函数的签名在工作区 `.emmylua/` 里，LSP 自动加载：

- `NanoVG.d.lua`：上下文、路径、绘制、文字、图片等全部全局函数
- `NanoVGTypes.d.lua`：`NVGcolor` / `NVGpaint` 与 `nvgRGBA`、`nvgHSLA` 等颜色函数
- `NanoVGEnums.d.lua`：`NVG_ALIGN_*`、`NVG_IMAGE_*` 等常量
- `NanoVG.manual.d.lua`：上下文类型 `NVGContextWrapper`、`GetNanoVGContext()`

游戏 UI 用 `urhox-libs/UI`，`nvg*` 只在自定义控件的 `Render(nvg)` 里用，见 [ui.md「渲染与自定义控件」](../recipes/ui.md#渲染与自定义控件)。自己 `nvgCreate` 的上下文先定分辨率模式，见 `nvg-resolution-mode` skill。

## 与上游 C API 的差异

函数名和参数顺序与上游 C API 相同，`ctx` 是 `nvgCreate(1)` 返回的对象。以下几点不同。

**C 的输出参数在 Lua 里变成返回值**，不要照 C 的参数位置去接：

```lua
local advance, b = nvgTextBounds(vg, x, y, "Score")   -- b = { xmin, ymin, xmax, ymax }
local box = nvgTextBoxBounds(vg, x, y, 200, text)     -- 只返回一张表，box[4] 是底边
local w, h = nvgImageSize(vg, img)
local ascender, descender, lineh = nvgTextMetrics(vg)
```

`local _, _, _, bottom = nvgTextBoxBounds(...)` 拿到的是 `nil`，要写 `box[4]`。两个 Bounds 函数可在末尾多传一张表来复用，省去每帧分配。

`nvgCurrentTransform(vg)` 和 `nvgTransformIdentity/Translate/Scale/Rotate/SkewX/SkewY` 返回一张新的 6 元素表，不接收 `dst` 参数（`.d.lua` 里还写着 `dst`，以运行时行为为准）。

**没有绑定**（调用得到 nil）：`nvgCreateImageMem`、`nvgCreateImageRGBA`、`nvgUpdateImage`、`nvgCreateFontMem`、`nvgTextGlyphPositions`、`nvgTextBreakLines`、`nvgTransformPoint`、`nvgTransformMultiply`、`nvgTransformPremultiply`、`nvgTransformInverse`，以及 `nvglu*` 帧缓冲函数。

**图片只有两个来源**：

- 资源路径：`nvgCreateImage(vg, "Images/a.png", flags)`，经 ResourceCache 加载，失败返回 `-1`。存档目录里的文件不在资源路径里，加载不到。
- 已有的 `Texture2D`：`nvgCreateVideo(vg, texture)`，失败返回 `0`，用完 `nvgDeleteVideo`。视频、3D 场景预览、运行时生成的像素都走这条路，见 [ui.md「背景图」](../recipes/ui.md#背景图)、[scene-to-nanovg.md](../recipes/scene-to-nanovg.md)、[video.md](../recipes/video.md)。

## UrhoX 扩展（上游没有）

| 函数 | 用途 |
|------|------|
| `nvgImagePatternTinted` | 图片乘法叠色，见 [lua-scripting-guide](../lua-scripting-guide.md)「NanoVG API 映射规则」 |
| `nvgBoxGradientGaussian` | 高斯衰减的盒阴影/外发光，见 [Bloom 模拟指南](../recipes/nanovg_bloom_glow_guide.md) |
| `nvgSetRenderOrder` | 多个上下文之间的绘制先后，见 [ui.md「层级与上下文」](../recipes/ui.md#层级与上下文) |
| `nvgSetRenderTarget` | 把上下文画到 `Texture2D`，传 `nil` 恢复画到屏幕 |
| `nvgSetBloomEnabled` / `nvgSetColorSpace` | 上下文级 Bloom 后处理与颜色空间（`NVG_COLOR_GAMMA` / `NVG_COLOR_LINEAR`） |
| `nvgCreateVideo` / `nvgDeleteVideo` | 把 `Texture2D` 包成图片句柄 |
| `nvgTextScaleMode`、`nvgGetFontSize`、`nvgDeleteFont` | 带变换时的字号计算方式、读当前字号、删除字体 |
| `GetNanoVGContext()` | 取（必要时创建）一个全局共享的上下文 |
