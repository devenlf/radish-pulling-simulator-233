# UrhoX UI 开发指南

> `urhox-libs/UI` 是 UrhoX 的 UI 库（Yoga 布局 + NanoVG 渲染，40+ 控件），游戏里的菜单、HUD、字幕、弹窗一律用它。写 UI 代码前请通读「快速开始」。
>
> **不确定某个 API/属性是否存在时，直接读源码**：
> - 顶层导出（`UI.Panel` / `UI.Init` / `UI.SetRoot` ...）：[`urhox-libs/UI/init.lua`](../../urhox-libs/UI/init.lua)、[`urhox-libs/UI/Core/UI.lua`](../../urhox-libs/UI/Core/UI.lua)
> - 通用属性与实例方法（`:SetVisible` / `:FindById` ...）：[`urhox-libs/UI/Core/Widget.lua`](../../urhox-libs/UI/Core/Widget.lua) 头部的 `---@class WidgetProps`
> - 每个控件自己的属性：`urhox-libs/UI/Widgets/` 下对应控件文件头部的 `---@class <Name>Props`（**不认识的属性会被静默忽略，不报错**，拼错名字就没效果）

## 目录

- [快速开始](#快速开始)
- [初始化：UI.Init / SetRoot / Shutdown](#初始化uiinit--setroot--shutdown)
- [分辨率缩放（scale）](#分辨率缩放scale)
- [布局系统（Yoga）](#布局系统yoga)
- [Widget 基类](#widget-基类)
- [控件索引](#控件索引)（各控件详细参考在 [ui-widgets.md](ui-widgets.md)）
- [主题系统](#主题系统)
- [事件系统](#事件系统)
- [渲染与自定义控件](#渲染与自定义控件)（含 [层级与上下文](#层级与上下文)）
- [事后更新控件（update patterns）](#事后更新控件update-patterns)
- [常用模式](#常用模式)
- [常见陷阱](#常见陷阱)

---

## 快速开始

### 最小示例

```lua
local UI = require("urhox-libs/UI")

function Start()
    -- 1. 初始化（整个进程只调一次）
    UI.Init({
        theme = "default-dark",     -- 内置主题自带字体；另有 "default-taptap"
        scale = UI.Scale.DEFAULT,   -- 推荐，见「分辨率缩放」
    })

    -- 2. 构建控件树
    local label = UI.Label { text = "Hello UrhoX!", fontSize = 18 }
    local root = UI.Panel {
        width = "100%", height = "100%",
        justifyContent = "center", alignItems = "center",
        children = {
            label,
            UI.Button { text = "Click", variant = "primary",
                onClick = function(self) label:SetText("Clicked!") end },
        },
    }

    -- 3. 设置根控件（必须！否则什么都不显示）
    UI.SetRoot(root)
end
```

之后不需要手动调用 Update/Render：`UI.Init` 默认自动订阅输入、`Update` 和 `NanoVGRender` 事件（`autoEvents`，见下节）。

### 必须遵守的规则（模型常犯的错误）

1. **必须 `UI.Init(...)` 然后 `UI.SetRoot(root)`。** 漏掉 `SetRoot` 是最常见错误，界面空白；自动化测试/验证脚本会调 `UI.GetRoot()` 检查，拿到 `nil` 就判失败。`Modal:Open()` 等也依赖已设置的 root。
2. **`Could not find Lua function: Start`**：引擎找不到全局 `Start`，几乎总是因为 `main.lua` **顶层代码报错**（`require` 路径写错、模块名拼错、顶层调用了 nil 等），报错发生在 `function Start()` 定义之前/之中。先看日志里 `Start` 之前的第一条 Lua 错误。UI 库的正确路径是 `require("urhox-libs/UI")`（无 `.lua` 后缀，斜杠分隔）。
3. **`FindById` 之后调 `SetText` 等子类方法，LSP 报 `undefined-field`**：`FindById` 返回基类 `Widget`。用行内收窄 `root:FindById("score") --[[@as Label?]]`，或直接保留 local 引用（见「事后更新控件」）。
4. **禁止用原生 NanoVG（`nvgCreate`）或旧版原生 UI（`ui.root`、`Text()`、`Button()`、`UIElement`）做菜单/HUD/字幕。** 它们与 `urhox-libs/UI` 的渲染顺序、输入、DPR 缩放、安全区不兼容。自定义绘制只在自定义控件的 `Render(nvg)` 里用 `nvg*` 函数（见「渲染与自定义控件」）。
5. **Yoga 不是 CSS：`flexShrink` 默认 0**（子元素不会自动收缩，会溢出）；`flexDirection` 默认 `column`；盒模型是 border-box。见「布局系统」。
6. **安全区**：交互内容放进 `UI.SafeAreaView`，背景放在其外（见 [SafeAreaView](ui-widgets.md#safeareaview)）。
7. **不要把 `variant` 和 `color` 混用**：Chip 的 `variant="filled"` + `color="primary"`；Button 的 `variant="primary"` 已含颜色语义（见「常见陷阱」）。
8. **回调签名**：`onClick = function(self, event)`；指针/手势回调是 `function(event, widget)`（顺序相反）。
9. **想要风格化 UI**（astroon、pixelforge 等）先查是否有对应 `ui-*` skill，不要自己编造风格。

### 布局速览

```lua
UI.Panel {
    width = "100%", height = "100%",     -- 数字=基准像素，"50%"=父容器百分比，"auto"
    flexDirection = "column",            -- 默认 column（CSS 默认 row）
    justifyContent = "center",           -- 主轴
    alignItems = "center",               -- 交叉轴
    gap = 8, padding = 16,
    children = {
        UI.Panel { height = 60 },                                -- 固定高度
        UI.ScrollView { flexGrow = 1, flexBasis = 0 },           -- 填充剩余空间且可滚动
        UI.Panel { flexShrink = 1, height = 100 },               -- 需要收缩时必须显式 flexShrink = 1
    },
}
```

- 父容器没有确定宽高时，子元素的 `"50%"` 无效。
- 内容区要 `flexGrow` 时，父容器必须用 `height`，不能只用 `maxHeight`（见「常见陷阱」）。

### 事件速览

```lua
UI.Button { text = "OK", onClick = function(self, event) end }
UI.Panel  { onPointerDown = function(event, widget) print(event.x, event.y) end,
            onTap = function(event, widget) end }
UI.TextField { onChange = function(self, value) end, onSubmit = function(self, value) end }
```

游戏层（点屏幕跳跃、拖动转视角…）要跳过落在 UI 上的点击，见下文「pointerEvents 与游戏输入协调」。

滚动列表（`ScrollView`）里的可点项用 `onClick`：开始拖动滚动时按下状态会被取消，不会误触发；`onPointerDown` 一按下就触发，滚动时也会触发。

### 更新控件速览

保留 local 引用直接调方法（`label:SetText(...)`），或给控件加 `id` 后 `root:FindById("id") --[[@as Label?]]`。详见 [事后更新控件](#事后更新控件update-patterns)。

---

## 初始化：UI.Init / SetRoot / Shutdown

### UI.Init(options)

`UI.Init` 只能调一次（未 `Shutdown` 就再调会告警并被忽略）。常用写法：

```lua
-- 内置主题（推荐，自带字体）
UI.Init({ theme = "default-dark", scale = UI.Scale.DEFAULT })

-- 自定义字体：fonts 优先级高于主题字体
UI.Init({
    theme = "default-dark",
    fonts = { { family = "sans", weights = {
        normal = "Fonts/MyFont-Regular.ttf", bold = "Fonts/MyFont-Bold.ttf" } } },
    scale = UI.Scale.DEFAULT,
})

-- 自定义主题表：基于默认主题扩展
local myTheme = UI.Theme.ExtendTheme(UI.Theme.defaultTheme, {
    colors = { primary = { 255, 100, 0, 255 } },
})
UI.Init({ theme = myTheme, scale = UI.Scale.DEFAULT })   -- 或先 RegisterTheme 再按名字传入
```

不传 `theme` 会使用旧的 `Theme.defaultTheme`（不推荐）。

| 选项 | 默认 | 说明 |
|------|------|------|
| `theme` | 旧默认主题 | 字符串（`"default-dark"` / `"default-taptap"` / 已 `RegisterTheme` 的名字）或主题表 |
| `fonts` | 主题字体 → 内置 MiSans | `{ family, weights = { normal, bold } }` 数组（旧格式 `{ name, path }` 亦可） |
| `scale` | **`1`（物理像素，无缩放）** | 数字或函数；**推荐显式传 `UI.Scale.DEFAULT`**，见「分辨率缩放」 |
| `autoEvents` | `true` | `true`/`false`，或 `{ input = bool, update = bool, render = bool }` 细粒度开关 |
| `fontSizeMethod` | `"pixel"` | `"pixel"` 或 `"char"`，一般不改 |
| `designSize` | 无 | 旧选项；等价于 `scale = 短边 / designSize`。优先用 `scale` |
| `replaceFonts` | `false` | 同名字体重新绑定（切换主题时用） |

> 注意：不传 `scale` 时是 **1**（不是 `UI.Scale.DEFAULT`）。高 DPI 设备上控件会偏小，所以新项目都应显式传 `UI.Scale.DEFAULT`。

### UI.SetRoot(root, destroyOld)

```lua
UI.SetRoot(root)              -- 在构建完控件树之后调用
UI.SetRoot(newRoot, true)     -- 切换界面时销毁旧根
local r = UI.GetRoot()        -- 当前根控件（可能为 nil）
UI.FindById("score")          -- 从当前根向下查找，等价 UI.GetRoot():FindById
```

`SetRoot` 会在根控件未显式设置时把它的 `pointerEvents` 设为 `"box-none"`（根容器不拦截点击，但子控件正常接收），避免全屏根容器吞掉游戏输入；会打印一行提示，显式设置 `pointerEvents` 可消除。

### 从 .ui.json 加载

`UI.LoadJSON(resourceId, props)` 加载 `.ui.json` 描述的控件树，返回带 `GetRoot()` / `Find` / `FindAll` / `Serialize` 的实例（失败返回 `nil, err`）；再 `UI.SetRoot(inst:GetRoot())`。

### UI.Shutdown()

场景退出/重新初始化前调用，清理 UI 系统。之后可再次 `UI.Init`。

### 手动事件模式

仅当 `autoEvents = false`（或某一项为 false）时才需要自己驱动：

```lua
UI.Update(dt)    -- 每帧更新（动画、手势）
UI.Render()      -- 在 NanoVGRender 事件内调用
UI.Layout()      -- 强制重算布局（Render 在布局脏时会自动调用）
```

也可运行时开关：`UI.EnableAutoEvents()` / `UI.DisableAutoEvents()`（以及 `...Input/Update/Render` 分项版本）。

---

## 分辨率缩放（scale）

**物理像素 = 基准像素 × scale。** 代码里所有尺寸都是基准像素（`width = 200` 就是 200 基准像素）。`scale` 由 `UI.Init` 的 `scale` 选项决定：数字（固定值）或函数（分辨率变化时重算）。**不传则为 1（直接用物理像素）——这不是推荐设置，推荐 `UI.Scale.DEFAULT`。**

| 预设 | 说明 |
|------|------|
| `UI.Scale.DEFAULT`（= `DPR_DENSITY_ADAPTIVE`） | **推荐**。1 基准像素 = 1 CSS 像素，并对小屏做密度自适应 |
| `UI.Scale.DPR` | 纯 DPR：`graphics:GetDPR()`；小屏上 UI 占屏比偏高 |
| `UI.Scale.DESIGN_RESOLUTION(w, h)` | 按设计稿 `min(W/w, H/h)`，**仅用户明确要求设计分辨率时使用**。按物理像素计算、不看 DPR，同一套代码在不同手机、网页预览和 App 内看到的大小会不同 |
| `UI.Scale.DESIGN_SHORT_SIDE(n)` | 按短边 `n` 个基准像素缩放 |

```lua
UI.Init({ theme = "default-dark", scale = UI.Scale.DEFAULT })
```

`DPR_DENSITY_ADAPTIVE` 的算法：`dpr × clamp(sqrt(短边CSS像素 / 720), 0.625, 1.0)`，小屏 scale 变小 → 逻辑分辨率变大 → UI 元素占屏比降低；下限 0.625 保证 48px 按钮仍有约 30px 可触摸高度。

自定义函数：

```lua
UI.Init({ theme = "default-dark", scale = function()
    return graphics:GetDPR() * myFactor     -- 横竖屏不同策略、特定设备修正等
end })
```

运行时相关 API：`UI.GetScale()`、`UI.SetScale(n)`、`UI.Scale(value)`（返回 `value × scale`）、`UI.ScaleMultiple(...)`、`UI.GetWidth()/GetHeight()`（基准像素视口大小）、`UI.GetSafeAreaInsets()`。

### 转屏

游戏内切换横竖屏用 `common.setDeviceOrientation()`，只支持 **Android / iOS**。桌面、WASM、鸿蒙走 `onError`，`errMsg` 为 `"unsupported"`。

```lua
common.setDeviceOrientation({
    value = "landscape", -- "portrait" 或 "landscape"
    onSuccess = function() end, -- 只表示请求已被接受
    onError = function(err) end, -- err.errMsg: "invalid value" | "unsupported" | "rejected"
})
```

- `onSuccess` 不代表画面尺寸已经变化。UI 库会在实际宽高变化后自动重算 `scale` 和布局；自己缓存了宽高的逻辑，要在 `ScreenMode` 里刷新。
- `"landscape"` 允许左右两个横屏方向，遵循系统旋转锁，不能指定某一侧。
- 监听方向变化：`common.onDeviceOrientationChange(function(res) end)`。只保留一个监听，新的覆盖旧的，传 `nil` 注销。`res.value` 为 `"portrait"`、`"landscape"`、`"landscapeReverse"`（仅上报，不能设置）或 `"unknown"`。注册时不会立刻回调当前方向。
- 不要用 `graphics:SetOrientations()`，该接口已禁用；`graphics.orientations` 只读。

---

## 布局系统（Yoga）

### 与 CSS 的差异

| 属性 | CSS 默认 | Yoga（UrhoX）默认 | 影响 |
|------|---------|-------------------|------|
| `flexShrink` | 1 | **0** | 子元素不收缩，会溢出；需要时显式 `flexShrink = 1` |
| `flexDirection` | row | **column** | 默认纵向排列 |
| 盒模型 | content-box | **border-box** | padding 包含在 width/height 内 |

### 尺寸、Flex、间距、定位

```lua
{ width = 200, height = 100 }                    -- 基准像素
{ width = "50%", height = "100%" }               -- 百分比（父容器须有确定尺寸）
{ width = "auto" }                               -- 适应内容
{ minWidth = 100, maxWidth = 500, minHeight = 50, maxHeight = 300 }
{ aspectRatio = 16/9 }                           -- 设了宽度后高度自动计算

{ flexDirection = "row" }        -- "row" | "column" | "row-reverse" | "column-reverse"
{ justifyContent = "space-between" } -- "flex-start"|"center"|"flex-end"|"space-between"|"space-around"|"space-evenly"
{ alignItems = "center" }        -- "flex-start"|"center"|"flex-end"|"stretch"|"baseline"（Label 自动提供基线）
{ alignSelf = "flex-end" }       -- 覆盖父容器 alignItems
{ flexGrow = 1, flexShrink = 1, flexBasis = 0 }  -- flex = 1 为简写
{ flexWrap = "wrap" }            -- "no-wrap"(默认) | "wrap" | "wrap-reverse"

{ gap = 8 }  { rowGap = 8, columnGap = 16 }
{ margin = 16, marginTop = 8, marginHorizontal = 16, marginVertical = 8, margin = "auto" }
{ padding = 16, paddingHorizontal = 16, paddingVertical = 8, paddingTop = 8 }
-- margin/padding 还支持表：{10} / {10,20} / {10,20,30} / {10,20,30,40}（CSS 简写顺序）
-- 或命名键 { top=, right=, bottom=, left=, horizontal=, vertical= }（命名键优先）

{ position = "relative" }                        -- 默认，参与 flex
{ position = "absolute", top = 10, right = 10 }  -- 脱离 flex 流，相对父容器
{ overflow = "hidden" }                          -- "visible"(默认) | "hidden" | "scroll"
```

### Border-Box

`width = 100, paddingHorizontal = 20` → 总宽 100，内容区 60；不设 width 时 padding 会增加自动尺寸。

### 布局辅助

```lua
UI.Row { gap = 8, children = {...} }       -- flexDirection = "row" 的 Panel
UI.Column { gap = 8, children = {...} }    -- flexDirection = "column" 的 Panel
UI.Spacer()                                -- flexGrow = 1 的空白，把兄弟推向两端（UI.Spacer(2) 为 flexGrow=2）
UI.Box(100, 50)                            -- 固定尺寸占位盒
UI.ButtonGroup {                           -- 自动换行按钮组（row + wrap，gap 默认 8）
    UI.Button { text = "保存", variant = "primary" },
    UI.Button { text = "取消" },
}
```

### 固定 / 粘性定位

```lua
UI.Panel { position = "fixed", bottom = 20, right = 20, width = 60, height = 60 }  -- 相对视口，不随滚动
UI.Panel { position = "sticky", stickyOffset = 0, height = 50 }                    -- 仅 ScrollView 内垂直方向有效
```

---

## Widget 基类

所有控件由 `Widget:Extend("Name")` 派生。以下属性与方法对所有控件通用（权威列表：`Widget.lua` 的 `WidgetProps`）。

### 创建与树操作

```lua
local w = UI.Panel { width = 200, children = { child1, child2 } }   -- 声明式（推荐）
w:AddChild(c)  w:InsertChild(c, index)  w:RemoveChild(c)   -- InsertChild 为 1-based
w:ClearChildren()  w:RemoveAllChildren()                    -- 后者是别名
w:FindById("id")  w:GetNumChildren()  w:GetChildAt(i)  w:GetChildren()   -- GetChildren 只读勿改
w:Show()  w:Hide()  w:SetVisible(b)  w:IsVisible()   -- 隐藏后不占布局空间（display:none）；要保留位置用 SetStyle({ visibility = "hidden" })
w:Remove()      -- 从父控件移除（可再 AddChild）
w:Destroy()     -- 销毁控件及子控件
w:SetStyle({ width = 300, backgroundColor = {0,0,255,255} })   -- 合并样式并更新布局
w:SetState({k=v})  w:GetState()  w.state  w.props
w:GetLayout() / GetAbsoluteLayout()   -- {x,y,w,h}（相对父 / 绝对，基准像素）
w:GetComputedSize()  -- (w, h)      w:GetAbsolutePosition()  -- (x, y)
```

### 透明属性路由

对 `widget.foo = v`，若类上存在 `SetFoo` 则自动路由到 `widget:SetFoo(v)`；读取返回 `props.foo`。`label.text = "x"` 等价 `label:SetText("x")`。显式 `Set*()` 始终可用。

### 通用属性速查

| 类别 | 属性 |
|------|------|
| 标识/子节点 | `id`、`visible`、`children` |
| 尺寸 | `width` `height` `minWidth` `maxWidth` `minHeight` `maxHeight` `aspectRatio` |
| Flex | `flexDirection` `justifyContent` `alignItems` `alignSelf` `alignContent` `flexWrap` `flexGrow` `flexShrink` `flexBasis` `flex` `gap` `rowGap` `columnGap` |
| 间距 | `margin*` `padding*`（含 Top/Right/Bottom/Left/Horizontal/Vertical） |
| 定位 | `position`（relative/absolute/fixed/sticky）`top` `right` `bottom` `left` `overflow` `zIndex` `stickyOffset` |
| 背景 | `backgroundColor`（`false` 关闭）`backgroundImage` `backgroundFit`（fill/contain/cover/sliced）`backgroundSlice` `backgroundImageOpacity` `imageTint` `backgroundGradient` `backdropBlur` |
| 边框/圆角 | `borderRadius`（数字或 `{TL,TR,BR,BL}`）`borderRadiusTopLeft/TopRight/BottomRight/BottomLeft` `borderColor` `borderWidth`（数字或 CSS 简写表）`border{Top,Right,Bottom,Left}{Width,Color}` `borderAlign`（center/inside/outside）`shape`（rect/circle）`clipPath` |
| 阴影 | `boxShadow`（命名字段数组）、旧式 `shadowBlur/shadowX/shadowY/shadowColor` |
| 变换/显示 | `opacity` `scale` `rotate` `translateX` `translateY` `transformOrigin` `visibility`（hidden 仍占位）`blendMode` `cursor` `transition` |
| 事件 | `pointerEvents`、各类 `onPointer*`/手势/`onClick`/`onFocus`/`onBlur`（见「事件系统」） |

### 增强外观

```lua
{ borderRadius = { 8, 16, 8, 16 } }          -- {TL, TR, BR, BL}；borderRadiusTopLeft 等单角覆盖
{ borderWidth = { 1, 3 } }                   -- CSS 简写；或 { top = 3, left = 3 }
{ borderTopWidth = 2, borderTopColor = { 255, 0, 0, 255 } }
{ backgroundGradient = { type = "linear", direction = "to-bottom",   -- 或 "to-right" 等 / 角度数字(0=to-top, 90=to-right)
    from = { 59,130,246,255 }, to = { 147,51,234,255 } } }
{ backgroundGradient = { type = "radial", innerRadius = 0, outerRadius = 100, from = {...}, to = {...} } }
{ boxShadow = {                                -- boxShadow 优先于 shadowBlur
    { x = 0, y = 2, blur = 8, spread = 0, color = { 0,0,0,40 } },
    { x = 0, y = 1, blur = 3, color = { 0,0,0,20 }, inset = true } } }
{ backdropBlur = 10 }                          -- 近似模糊，非真高斯
{ clipPath = "circle" }  { clipPath = { type = "ellipse", rx = 80, ry = 40 } }
{ opacity = 0.5, scale = 1.5, rotate = 45, translateX = 10, translateY = 20, transformOrigin = "center" }
{ blendMode = "lighter" }                      -- normal/lighter/copy/xor/destination-over/source-in/...
{ zIndex = 10 }                                -- 同级渲染与命中顺序
```

颜色统一为 `{ r, g, b, a }`（0-255）；多数样式属性也接受 hex 字符串（如 `"#FF6B35"`）。`cursor` 当前被禁用。

### 背景图

```lua
UI.Panel { backgroundImage = "Images/bg.png", backgroundFit = "cover" }   -- "fill" | "contain" | "cover" | "sliced"
UI.Panel { backgroundImage = "Images/frame.png", backgroundFit = "sliced",
           backgroundSlice = { top = 10, right = 10, bottom = 10, left = 10 } }   -- 九宫格
UI.Panel { backgroundImage = "Images/p.png", backgroundFit = "cover", imageTint = { 115,115,115,255 } }  -- 乘法叠色
```

> 设了 `backgroundImage` 就不要再设 `backgroundColor`（除非要缺图兜底）：底色画在图下层，图片透明区/`contain` 留白处会透出一圈色块底座。

`backgroundImage` 只接受资源路径（经 ResourceCache 加载）。存档目录里的文件、运行时生成的图都加载不到；加载失败时日志有 `nvgCreateImageUrho: Failed to load texture: <路径>`，而且该路径按失败缓存，之后不再重试。运行时生成的像素放进 `Texture2D`，在自定义控件里用 `nvgCreateVideo` 包成图片：

```lua
local tex   -- 要一直被引用：图片句柄不持有 Texture2D

-- Start() 里：生成像素 → Texture2D
local image = Image()
image:SetSize(64, 64, 4)
for y = 0, 63 do
    for x = 0, 63 do image:SetPixel(x, y, Color(x / 63, y / 63, 0.5, 1)) end
end
tex = Texture2D()
tex:SetData(image, true)

local GenImage = UI.Widget:Extend("GenImage")
function GenImage:Render(nvg)
    if not self.img_ then
        self.nvg_, self.img_ = nvg, nvgCreateVideo(nvg, tex)   -- 失败返回 0
    end
    if self.img_ == 0 then return end
    local l = self:GetAbsoluteLayout()
    nvgBeginPath(nvg)
    nvgRect(nvg, l.x, l.y, l.w, l.h)
    nvgFillPaint(nvg, nvgImagePattern(nvg, l.x, l.y, l.w, l.h, 0, self.img_, 1))
    nvgFill(nvg)
end
-- 不再显示时：nvgDeleteVideo(self.nvg_, self.img_)
```

### 过渡与关键帧动画

```lua
UI.Panel { transition = "all 0.3s easeOut", opacity = 1 }                 -- 简写
UI.Panel { transition = "backgroundColor 0.8s easeInOut, scale 0.3s easeOutBack" }  -- 每属性独立
UI.Panel { transition = { properties = { "opacity", "scale" }, duration = 0.3, easing = "easeOut" } }
widget:SetStyle({ opacity = 0.5 })      -- 配置过的属性在 SetStyle 时平滑过渡
```

- 可过渡属性：`opacity` `scale` `rotate` `translateX` `translateY` `borderRadius` `borderWidth` `shadowBlur` `shadowOffsetX` `shadowOffsetY` `backgroundColor` `borderColor` `shadowColor` `fontColor`；ProgressBar 另支持 `value`。
- 缓动：`linear` `easeIn` `easeOut` `easeInOut` `easeInCubic` `easeOutCubic` `easeInOutCubic` `easeInExpo` `easeOutExpo` `easeInBack` `easeOutBack` `easeInOutBack` `spring`；时长 `"0.3s"` | `"300ms"` | `"0.3"`。
- Button 的 hover/press 背景色切换同样受 `transition` 控制。

```lua
widget:Animate({
    keyframes = { [0] = { opacity = 0, translateY = 20 }, [0.5] = { opacity = 1, translateY = 5 }, [1] = { opacity = 1, translateY = 0 } },
    duration = 0.5, easing = "easeOut",
    loop = true,              -- true=无限，数字=次数
    direction = "alternate",  -- "normal" | "reverse" | "alternate"
    fillMode = "forwards",    -- "none"(默认，结束回弹原值) | "forwards" | "backwards" | "both"
    onComplete = function() end,
})
widget:StopAnimation()   widget:HasActiveTransitions()   widget:GetRenderProp("opacity")
```

---

## 控件索引

每个控件的属性、回调、方法和示例见 [ui-widgets.md](ui-widgets.md)。均以 `UI.<名称>` 访问；回调第一个参数一般是控件自身（`onClick(self, event)`、`onChange(self, value)`）。

| 分类 | 控件 | 要点 |
|------|------|------|
| 布局与文本 | [Panel](ui-widgets.md#panel) | 通用容器 |
| | [Label](ui-widgets.md#label) | 文本，默认点击穿透 |
| | [Divider](ui-widgets.md#divider) | 分割线，可带文字 |
| | [SafeAreaView](ui-widgets.md#safeareaview) | 安全区容器（刘海、圆角、TapTap 胶囊） |
| | [SimpleGrid](ui-widgets.md#simplegrid) | 等宽列网格 |
| | [ScrollView](ui-widgets.md#scrollview) | 滚动容器，需要受约束的高度 |
| 输入 | [Button](ui-widgets.md#button) | `variant` 含颜色语义，没有 `color` |
| | [TextField](ui-widgets.md#textfield) | 单行文本输入框（TextInput / EditBox、软键盘、输入法） |
| | [Checkbox](ui-widgets.md#checkbox) | 复选框，`checked` |
| | [Toggle](ui-widgets.md#toggle) | 开关，属性是 `value` |
| | [Slider](ui-widgets.md#slider) | 滑条，`max` 默认 1 |
| | [Stepper](ui-widgets.md#stepper) | 步骤进度指示器，不是数字加减 |
| | [Rating](ui-widgets.md#rating) | 星级评分，半星用 `precision = 0.5` |
| | [FileUpload](ui-widgets.md#fileupload) | 文件选择，`onFileSelect` |
| 选择 | [Dropdown](ui-widgets.md#dropdown) | 下拉选择 |
| | [DatePicker](ui-widgets.md#datepicker) | 日期选择，值是 `{ year, month, day }` |
| | [TimePicker](ui-widgets.md#timepicker) | 时间滚轮，`onChange` 收一张表 |
| | [ColorPicker](ui-widgets.md#colorpicker) | 颜色选择，值是 `{ r, g, b, a }` 命名键表 |
| | [Calendar](ui-widgets.md#calendar) | 整月日历，`onDateSelect` |
| | [Menu](ui-widgets.md#menu) | 上下文/下拉菜单 |
| | [Tree](ui-widgets.md#tree) | 树形列表 |
| 展示 | [Card](ui-widgets.md#card) | 卡片 |
| | [Badge](ui-widgets.md#badge) | 角标、计数 |
| | [Chip](ui-widgets.md#chip) | 标签，`variant` 是外观、`color` 是配色 |
| | [Avatar](ui-widgets.md#avatar) | 头像 |
| | [Alert](ui-widgets.md#alert) | 提示条，级别用 `severity` |
| | [Tooltip](ui-widgets.md#tooltip) | 悬停提示，包裹触发控件 |
| | [Skeleton](ui-widgets.md#skeleton) | 加载占位 |
| | [RichText](ui-widgets.md#richtext) | 标记文本，属性是 `content`，`<b>` 风格标签 |
| | [ProgressBar](ui-widgets.md#progressbar) | 进度条、血条 |
| | [Spine](ui-widgets.md#spine) | Spine 骨骼动画 |
| | [Svg](ui-widgets.md#svg预览版) | SVG 显示与动画（预览版） |
| | [Sprite](ui-widgets.md#sprite) | 图集帧动画 |
| 导航 | [Tabs](ui-widgets.md#tabs) | 标签页 |
| | [Breadcrumb](ui-widgets.md#breadcrumb) | 面包屑 |
| | [Pagination](ui-widgets.md#pagination) | 分页 |
| 容器与数据 | [Accordion](ui-widgets.md#accordion) | 折叠面板 |
| | [Carousel](ui-widgets.md#carousel) | 轮播，`items` 是数据表 |
| | [Timeline](ui-widgets.md#timeline) | 时间线 |
| | [Table](ui-widgets.md#table) | 表格，列标题字段是 `label` |
| | [List](ui-widgets.md#list) | 列表 |
| 浮层 | [Modal](ui-widgets.md#modal) | 模态对话框，`Open()` 前须已 `SetRoot` |
| | [Drawer](ui-widgets.md#drawer) | 侧边抽屉，先挂入树再 `Open()` |
| | [Popover](ui-widgets.md#popover) | 锚定到触发控件的浮动面板 |
| | [Toast](ui-widgets.md#toast) | 临时通知，静态 API |
| 高级组件 | [VirtualList](ui-widgets.md#virtuallist) | 长列表（对象池） |
| | [ChatWindow](ui-widgets.md#chatwindow) | 聊天窗口，没有 `onSend` |
| | [DragDropContext](ui-widgets.md#dragdropcontext) | 拖拽层，`onDragEnd` |
| | [ItemSlot / ItemTooltip / InventoryManager / SkillTree](ui-widgets.md#itemslot--itemtooltip--inventorymanager--skilltree) | 背包与技能树 |
| 工具 | `UI.Row` · `UI.Column` · `UI.Spacer` · `UI.Box` · `UI.ButtonGroup` | 见「布局系统」 |
| | `UI.Theme` · `UI.Style` · `UI.Transition` · `UI.SpriteSheet` | |

**属性名拼错会被静默忽略**：常见错配见「常见陷阱」第 8 条；拿不准就看 `urhox-libs/UI/Widgets/` 下对应控件文件头部的 `---@class XxxProps`。

预置风格主题（`ui-astroon`、`ui-brawlforge`、`ui-pixelforge` 等）以 skill 形式提供，含配色、字体、圆角、阴影规范与代码模板。用户请求带风格特征的 UI 时，**必须先查询是否有对应 skill，禁止自己编造**。

---

## 主题系统

### 内置主题

| 名称 | 风格 | 字体 |
|------|------|------|
| `"default-dark"` | 微体积感暗色：深海军蓝背景、钢蓝青主色、底部描边深度 | Noto Sans SC |
| `"default-taptap"` | 扁平圆润亮色：薄荷绿背景、青绿主色、1px 细边框、无阴影 | Resource Han Rounded CN |

```lua
UI.Init({ theme = "default-dark", scale = UI.Scale.DEFAULT })
UI.Theme.RegisterTheme("my-theme", myThemeTable)       -- 注册自定义主题
UI.Init({ theme = "my-theme", scale = UI.Scale.DEFAULT })
```

**颜色/圆角/组件默认值的权威来源是源码，不要凭记忆写具体数值**：[`urhox-libs/UI/Core/Theme.lua`](../../urhox-libs/UI/Core/Theme.lua) 的 `Theme.defaultTheme`（不传 `theme` 时的旧默认），[`urhox-libs/UI/Theme/DefaultDark.lua`](../../urhox-libs/UI/Theme/DefaultDark.lua)、[`urhox-libs/UI/Theme/DefaultTaptap.lua`](../../urhox-libs/UI/Theme/DefaultTaptap.lua)（内置主题）。各主题数值不同（例：`primary` 在 default-dark 是 `{88,196,246,255}`，在 `defaultTheme` 是 `{70,130,180,255}`）；写代码时用 `UI.Theme.Color("primary")` 取当前主题的值，而不是硬编码。

常用颜色 token（各主题基本都有）：`primary` `secondary` `success` `warning` `error`（及 `…Hover` `…Pressed`）、`background` `surface` `surfaceAlt`、`text` `textSecondary` `textDisabled`/`disabledText`、`border` `borderFocus` `disabled` `transparent` `hover`；内置主题还有 `primaryDeep` `primarySoft` `textMuted` `overlay` `…Soft` 等。

间距（`defaultTheme`）：`xs=4 sm=8 md=16 lg=24 xl=32 xxl=48`。圆角（`defaultTheme`）：`none=0 xs=2 sm=4 md=8 lg=16 xl=24 full=9999`；default-dark 为 `xs=2 sm=8 md=12 lg=16 full=999`，default-taptap 为 `xs=5 sm=8 md=10 lg=14 full=999`。

### 主题 API

```lua
UI.Theme.Color("primary")            -- { r, g, b, a }
UI.Theme.NvgColor("primary")         -- NVGcolor，用于 nvgFillColor
UI.Theme.Spacing("md")               -- 基准像素
UI.Theme.Radius("md")
UI.Theme.GetTheme()                  -- 当前主题表
UI.Theme.ComponentStyle("Button")    -- 组件默认值（如 height、borderRadius）

-- 字号（pt）：display 24 · headline 18 · title 15 · subtitle 14 · bodyLarge 12 · body 11(默认) · bodySmall 10 · small 9 · caption 8
UI.Theme.FontSizeOf("body")          -- 语义字号 → NanoVG 可用尺寸
UI.Theme.FontSize(12)                -- pt → NanoVG 尺寸
UI.Theme.FontFace("sans", "bold")    -- "sans-bold"
UI.Theme.FontFamily()                -- 默认字体 "sans"

UI.Theme.SetTheme(t)  UI.Theme.ExtendTheme(base, overrides)
UI.Theme.RegisterTheme(name, t)  UI.Theme.GetRegisteredTheme(name)
```

---

## 事件系统

### 指针事件（鼠标 + 触摸统一）

鼠标 `pointerId = 0`，触摸为触摸 ID。

```lua
UI.Panel {
    onPointerEnter = function(event, widget) end,    -- 指针回调：(event, widget)
    onPointerLeave = ..., onPointerDown = ..., onPointerUp = ..., onPointerMove = ..., onPointerCancel = ...,
    onClick = function(widget, event) end,           -- 点击：(widget, event)，顺序相反！
}
```

| PointerEvent 字段 | 说明 |
|------|------|
| `type` `x` `y` | 类型；基准像素坐标 |
| `pointerId` `pointerType` | 0=鼠标，N=触摸；`"mouse"|"touch"` |
| `button` `buttons` | 0 左/1 中/2 右；按下按钮位掩码 |
| `isPrimary` `pressure` | |

方法：`event:StopPropagation()` `PreventDefault()` `IsTouch()` `IsMouse()` `IsPrimaryButton()`。

### 手势事件

回调签名 `(event, widget)`：`onTap` `onDoubleTap` `onLongPress` `onLongPressStart` `onLongPressEnd` `onSwipe` `onSwipeLeft/Right/Up/Down` `onPan` `onPanStart` `onPanMove` `onPanEnd`（Start 返回 true 表示处理）`onPinch` `onPinchStart/Move/End`（多点触摸）。

| GestureEvent 字段 | 说明 |
|------|------|
| `type` `x` `y` `target` | |
| `direction` `velocity` | 滑动方向 `left/right/up/down`；速度(px/ms) |
| `deltaX` `deltaY` / `totalDeltaX` `totalDeltaY` | 拖拽帧增量 / 自起点累计 |
| `scale` | 捏合比例 |

### 焦点、键盘、滚轮

`onFocus = function(widget)` / `onBlur`（TextField 等可聚焦控件）。自定义控件可重写：`OnKeyDown(key)` `OnKeyUp(key)` `OnTextInput(text)` `OnWheel(dx, dy)`。全局焦点：`UI.SetFocus(w)` `UI.GetFocus()` `UI.ClearFocus()`。

### 命令式监听 OnEvent / OffEvent

```lua
local btn = UI.Button { text = "Hover" }
btn:OnEvent("pointerenter", function(event, widget) widget:SetStyle({ scale = 1.1 }) end)
local h = function(event, widget) end
btn:OnEvent("click", h);  btn:OffEvent("click", h)   -- 移除指定处理器
btn:OffEvent("click")                                 -- 移除该事件全部处理器
```

事件名：`pointerenter pointerleave pointerdown pointerup pointermove pointercancel click tap doubletap longpressstart longpressend swipe panstart panmove panend pinchstart pinchmove pinchend focus blur`。

### pointerEvents 与游戏输入协调

```lua
UI.Panel { pointerEvents = "auto" }       -- 默认：接收事件
UI.Label { pointerEvents = "none" }       -- 穿透（Label 默认）
-- "box-none"：自身不接收，子控件可以（根容器默认）；"box-only"：自身接收，子控件不接收

local id = UI.Input.On("PointerDown", function(event) end)   -- 控件树之外的全局监听
UI.Input.Off("PointerDown", id)
```

游戏层自己处理点击时，先按坐标判断这一下是否落在 UI 上，落在 UI 上就不当作游戏操作：

```lua
-- 屏幕像素坐标；UI 内部用基准像素，要除以缩放
local function IsOverUI(x, y)
    local s = UI.GetScale()
    return UI.FindWidgetAt(x / s, y / s) ~= nil
end

-- 订阅 MouseButtonDown 即可：手机上运行时会把触屏也送到这个处理函数，事件参数里的 X/Y 就是触点位置
function HandleMouseDown(eventType, eventData)
    local x, y = eventData["X"]:GetInt(), eventData["Y"]:GetInt()
    if IsOverUI(x, y) then return end   -- 点在按钮/面板上：交给 UI
    Jump()
end
```

- 同时又单独订阅了 `TouchBegin` 的话，手机触屏只走 `TouchBegin` 的处理函数，两边都要做同样的判断。
- 全屏的布局容器要设 `pointerEvents = "box-none"`，否则整块屏幕都算 UI，游戏层收不到任何点击；纯展示的 `Label` 默认穿透。
- 打开的 `Modal` 等浮层也会被 `FindWidgetAt` 命中，弹窗期间游戏层自然不响应。

---

## 渲染与自定义控件

坐标系：代码里用**基准像素**；UI 渲染时通过 `nvgScale(scale, scale)` 自动换算为物理像素（见「分辨率缩放」）。

### 自定义控件

```lua
local MyWidget = UI.Widget:Extend("MyWidget")

function MyWidget:Init(props)
    props = props or {}
    props.height = props.height or 40                 -- 在父类 Init 之前设置默认值
    props.backgroundColor = props.backgroundColor or { 200, 200, 200, 255 }
    UI.Widget.Init(self, props)
    self.myField_ = 0
end

function MyWidget:Render(nvg)
    self:RenderFullBackground(nvg)                    -- 阴影 + 背景 + 边框
    local l = self:GetAbsoluteLayout()                -- { x, y, w, h }（基准像素）

    nvgFontFace(nvg, UI.Theme.FontFace("sans", "normal"))
    nvgFontSize(nvg, UI.Theme.FontSize(12))
    nvgTextAlign(nvg, NVG_ALIGN_LEFT + NVG_ALIGN_MIDDLE)
    nvgFillColor(nvg, UI.Theme.NvgColor("text"))
    nvgText(nvg, l.x + 8, l.y + l.h / 2, "Hello")

    nvgBeginPath(nvg)
    nvgRoundedRect(nvg, l.x, l.y, l.w, l.h, 8)
    nvgFillColor(nvg, nvgRGBA(255, 0, 0, 128))
    nvgFill(nvg)

    nvgSave(nvg)                                      -- 裁剪必须配对 Save/Restore
    nvgIntersectScissor(nvg, l.x, l.y, l.w, l.h)
    -- ... 被裁剪的内容 ...
    nvgRestore(nvg)
end

function MyWidget:Update(dt) end                      -- 每帧（动画）
function MyWidget:OnClick(event) end
return MyWidget
```

`nvg*` 函数与 NanoVG C API 同名、参数顺序相同，返回值约定和未绑定的函数见 [api/nanovg.md](../api/nanovg.md)；**只在控件的 `Render` 里使用**，不要自己 `nvgCreate` 另起一个 NanoVG 上下文做 UI。手动事件模式下 `UI.Render()` 须在 `NanoVGRender` 事件里调用。

### 层级与上下文

每个 NanoVG 上下文按 render order 从小到大依次绘制，数值大的盖在上面：

| 绘制者 | render order | 说明 |
|------|------|------|
| 自己 `nvgCreate` 的上下文 | -1（默认） | 画在 UI 下面；要盖住 UI 就 `nvgSetRenderOrder` 设更大的值 |
| `urhox-libs/UI`（`UI.Init` 创建） | 999990 | 所有控件、Modal、Toast 都在这一个上下文里 |
| VirtualControls / GameHUD | 999999 | 摇杆和按钮画在 UI 之上，打开的 Modal 也盖不住它们 |

`nvgSetRenderOrder`、`UI.Init`、`VirtualControls.Initialize`（以及会自动初始化的 `CreateJoystick` / `CreateButton`、`GameHUD.Initialize`）都要在 `Start` 或 `Update` 里调用，**不能放在 `NanoVGRender` 处理函数或控件的 `Render` 里**。在绘制回调里调用时，日志报 `nvgSetRenderOrderUrho: Cannot modify render order during rendering callback`，该上下文保持默认的 -1，层级就乱了。

---

## 事后更新控件（update patterns）

`urhox-libs/UI` 是声明式的：一次性构建控件树后 `SetRoot`。之后改文字/可见性/样式有两种合法模式：

### 模式 A：保留 local 引用

适合少量动态元素（FPS Label、血条），或创建与更新在同一作用域。LSP 知道具体类型，补全准确、拼错立即报错。

```lua
local fpsLabel = UI.Label { text = "FPS: --", fontSize = 14 }
UI.SetRoot(UI.Panel { children = { fpsLabel } })
fpsLabel:SetText("FPS: 60")
fpsLabel:SetVisible(false)
```

### 模式 B：id 标签 + FindById

适合 HUD 元素多、创建与更新函数分散或跨模块。给控件加 `id`，之后用任一祖先的 `:FindById(id)`（或 `UI.FindById(id)`，从当前 root 查找）递归查找。

```lua
local uiRoot = UI.Panel { children = {
    UI.Label { id = "score", text = "Score: 0" },
    UI.ProgressBar { id = "hp", value = 100, max = 100 },
} }
UI.SetRoot(uiRoot)

function UpdateHUD(state)
    -- FindById 返回 Widget|nil：调子类方法前必须行内收窄，否则 LSP 报 undefined-field ERROR
    local score = uiRoot:FindById("score") --[[@as Label?]]
    if score then score:SetText("Score: " .. state.score) end
    local hp = uiRoot:FindById("hp") --[[@as ProgressBar?]]
    if hp then hp:SetValue(state.hp) end
end
```

- 只调基类方法（`SetVisible` `Show` `Hide` `SetStyle`）无需收窄；`id` 写错运行时返回 nil。
- 每帧 `FindById` 有遍历开销：高频更新的控件请在创建后缓存到 local。
- 模板 `templates/scaffold-2d.lua`、`scaffold-2d-physics.lua` 用模式 B，`scaffold-3d-scene.lua` 用模式 A。

整屏切换：构建新树后 `UI.SetRoot(newRoot, true)`（销毁旧根）。

---

## 常用模式

### 全屏布局（顶栏 + 内容 + 底栏）

```lua
UI.SetRoot(UI.Panel {
    width = "100%", height = "100%", flexDirection = "column",
    children = {
        UI.Panel { height = 60, flexDirection = "row", alignItems = "center", paddingHorizontal = 16,
                   backgroundColor = UI.Theme.Color("primary"),
                   children = { UI.Label { text = "我的应用", fontColor = {255,255,255,255}, fontWeight = "bold" } } },
        UI.ScrollView { flexGrow = 1, flexBasis = 0, children = { contentPanel } },   -- flexBasis=0 必须
        UI.Panel { height = 50, justifyContent = "center", alignItems = "center", children = { UI.Label { text = "底栏" } } },
    },
})
```

### 横向自动换行 / 表单

```lua
UI.Panel { flexDirection = "row", flexWrap = "wrap", gap = 8,
           children = { UI.Chip { label = "A" }, UI.Chip { label = "B" } } }

UI.Panel { gap = 16, padding = 20, children = {
    UI.Label { text = "用户名", fontWeight = "bold" },
    UI.TextField { placeholder = "请输入用户名", onChange = function(self, v) username = v end },
    UI.TextField { placeholder = "密码", password = true, onChange = function(self, v) password = v end },
    UI.Button { text = "登录", variant = "primary", onClick = function() login(username, password) end },
} }
```

### 弹窗销毁

关闭时销毁一次性弹窗：

```lua
local modal = UI.Modal { title = "编辑", size = "md", onClose = function(self) self:Destroy() end }
modal:AddContent(UI.TextField { placeholder = "姓名" })
modal:Open()
```

需要复用的弹窗不要销毁，`Open()`/`Close()` 反复用。销毁浮层控件前先 `Close()`（从浮层栈移除）。

---

## 常见陷阱

**1. 忘记 `UI.SetRoot(root)`** → 什么都不渲染；验证脚本 `UI.GetRoot()` 为 nil。

**2. 子元素溢出（`flexShrink` 默认 0）**：固定高度容器里放总高超出的子元素会溢出，给子元素设 `flexShrink = 1`。

**3. ScrollView 不滚动**：`flexGrow = 1` 要配 `flexBasis = 0`，或给固定 `height`；父链上也要有确定高度。

**4. 混淆 `variant` 与 `color`**：

```lua
UI.Chip   { label = "标签", variant = "filled", color = "primary" }   -- Chip：variant 是外观，color 是配色
UI.Button { text = "确定", variant = "primary" }                      -- Button：variant 含颜色语义
```

各控件 `variant` 取值：Button `primary|secondary|danger|error|success`；Chip `filled|outlined|soft`；Card `elevated|outlined|filled`；Tabs `line|enclosed|pills`；Accordion `default|outlined|separated`；Alert 用 `severity` 表示级别（`variant` 是 `filled|outlined|standard` 外观）；Badge/ProgressBar `primary|success|warning|error`（Badge 另有 `secondary`）。

**5. 回调签名**：`onClick = function(self, event)`；指针/手势 `function(event, widget)`；各控件 `onChange` 参数见 [ui-widgets.md](ui-widgets.md) 各自小节（TimePicker/ColorPicker/DatePicker 的值是单个表）。

**6. 百分比宽度无效**：父容器没有确定宽度时，子元素 `"50%"` 无从计算。

**7. Border-Box**：`width = 100, padding = 20` 总宽 100（不是 140），内容区 60。

**8. 属性名拼错会被静默忽略**：常见错配 —— Toggle 用 `value`（非 `checked`）、Rating 用 `precision`（非 `allowHalf`）、Carousel 用 `autoPlayInterval`/`showIndicators`、FileUpload 用 `onFileSelect`、Calendar 用 `onDateSelect`、DragDropContext 用 `onDragEnd`、RichText 用 `content`、Table 列用 `label`。拿不准就看 `urhox-libs/UI/Widgets/` 下对应控件文件头部的 `---@class XxxProps`。

**9. `maxHeight` 让 `flexGrow` 子元素坍缩为 0**：`flexGrow` 需要父容器有**确定的主轴尺寸**，`maxHeight` 只是上界。

```lua
-- 错误：ScrollView 高度 0，只看到 header
UI.Panel { maxHeight = "85%", children = { UI.Panel { height = 56 }, UI.ScrollView { flexGrow = 1, flexBasis = 0 } } }
-- 正确：用 height
UI.Panel { height = "85%",    children = { UI.Panel { height = 56 }, UI.ScrollView { flexGrow = 1, flexBasis = 0 } } }
```

**10. 销毁浮层控件**：先 `Close()` 再 `Destroy()`，或在 `onClose` 里 `self:Destroy()`。
