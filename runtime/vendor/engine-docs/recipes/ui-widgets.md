# urhox-libs/UI 控件参考

> 各控件的常用属性、回调与方法，从 [ui.md](ui.md) 拆出。初始化、布局、通用属性、事件、主题、自定义控件见 ui.md。
>
> 权威属性列表在 `urhox-libs/UI/Widgets/<Name>.lua`（高级组件在 `urhox-libs/UI/Components/`）头部的 `---@class <Name>Props`。**不认识的属性会被静默忽略**，常见拼错见 [ui.md「常见陷阱」](ui.md#常见陷阱) 第 8 条。

## 目录

[布局与文本](#布局与文本控件) · [输入](#输入控件) · [选择](#选择控件) · [展示](#展示控件) · [导航](#导航控件) · [容器与数据](#容器与数据控件) · [浮层](#浮层控件) · [高级组件](#高级组件)

约定：下表只列最常用/行为相关属性；**所有控件都支持 [ui.md「通用属性速查」](ui.md#通用属性速查)**，且多数控件还有大量 `xxxColor`/`xxxBoxShadow` 等样式覆盖属性（见源码 `---@class XxxProps`）。回调第一个参数一般是控件自身（`onClick(self, event)`；`onChange(self, value)`）。以 `UI.Xxx.Yyy(...)` 形式列出的是静态便捷构造函数。

## 布局与文本控件

### Panel

通用容器，只有通用属性（背景、边框、圆角、阴影、`overflow`、flex 布局）。

```lua
UI.Panel { width = 300, height = 200, padding = 16, flexDirection = "row", gap = 8,
           backgroundColor = { 240,240,240,255 }, borderRadius = 8, borderWidth = 1, borderColor = { 200,200,200,255 },
           overflow = "hidden" }
```

### Label

文本。默认 `pointerEvents = "none"`（点击穿透）。

| 属性 | 说明 |
|------|------|
| `text` | 文本 |
| `fontSize` `fontColor`（别名 `color`）`fontFamily` `fontWeight` | 字号（pt）、颜色、字体、`"normal"|"bold"|"100"-"900"` |
| `textAlign` `verticalAlign` | `left/center/right`；`top/middle/bottom` |
| `maxLines` | 超出显示 `...` |
| `lineHeight` `letterSpacing` | 行高倍数（默认 1.4）、字间距 |
| `textDecoration` `textTransform` | `none/underline/line-through`；`none/uppercase/lowercase/capitalize` |
| `whiteSpace` `wordBreak` | `"nowrap"`（默认单行）/`"normal"`（自动换行）；`"normal"/"break-word"`（仅换行时有效） |
| `textStroke` | `{ width = 2, color = "#000000" }` 8 方向描边 |
| `textShadow` | `{ offsetX, offsetY, blur, color }`（`blur=0` 为硬阴影） |
| `minFontSize` | 自动缩字号的下限 |

文字特效绘制顺序：阴影 → 描边 → 填充。方法：`SetText` `GetText` `SetFontSize` `SetFontColor`。

### Divider

| 属性 | 说明 |
|------|------|
| `orientation` | `"horizontal"`（默认）/`"vertical"` |
| `variant` | `"solid"`/`"dashed"`/`"dotted"` |
| `thickness` `color` `spacing` `inset` | 粗细(1)、颜色、周围间距(0)、`"none"|"left"|"right"|"both"|数字` |
| `label` `labelPosition` | 中间文字；`"center"|"left"|"right"` |

静态：`Divider.Horizontal(opts)` `Divider.Vertical(opts)` `Divider.WithLabel(label, opts)` `Divider.Section(label, opts)`。

### SafeAreaView

适配刘海/圆角/TapTap 胶囊，横竖屏自动更新。交互内容放内部，背景放外面；可并列多个。

| 属性 | 默认 | 说明 |
|------|------|------|
| `edges` | `"all"` | `"all"|"none"|"horizontal"|"vertical"` 或 `{"top","bottom"}` |
| `mode` | `"padding"` | `"padding"` 或 `"margin"` |
| `nativeMenuInset` | `false` | 把 TapTap 胶囊并入 top inset |

```lua
UI.Panel { width = "100%", height = "100%", backgroundImage = "bg.png",   -- 背景铺满含刘海区
    children = { UI.SafeAreaView { width = "100%", height = "100%", children = { --[[交互 UI]] } } } }
UI.SafeAreaView { edges = { "top" }, width = "100%", children = { hudBar } }
```

SafeAreaView 上数值型的 `padding` / `margin` 与安全区 inset 相加：`padding = 20` 表示安全区之外再留 20 像素。之后 `SetStyle` 改留白、旋转或胶囊显隐、缩放变化时，结果始终是「当前用户值 + 当前 inset」，不会越叠越多。百分比和 `auto` 无法相加，启用的边上由 inset 覆盖（inset 为 0 时保留原值）。

无法满足时直接读：`UI.GetSafeAreaInsets()` → `{ left, top, right, bottom }`（基准像素）；`UI.GetSafeContentArea()` → `x, y, w, h`；TapTap 胶囊用 [`sdk:GetNativeExitMenuRect()`](sdk.md)。

### SimpleGrid

等宽列网格（flex-wrap 实现，非 CSS Grid；同行项目高度独立）。

| 属性 | 说明 |
|------|------|
| `columns` | 列数（默认 4） |
| `minColumnWidth` | 响应式最小列宽（覆盖 `columns`） |
| `gap` | 行列间距 |

### ScrollView

可滚动容器，惯性滚动 + 滚动条。**需要受约束的高度**：`flexGrow = 1` 时必须同时 `flexBasis = 0`（漏写时会自动修正并打印提示），或给固定 `height`。

| 属性 | 默认 | 说明 |
|------|------|------|
| `scrollX` / `scrollY` | false / true | 滚动方向 |
| `showScrollbar` | true | 显示滚动条 |
| `scrollbarInteractive` | 桌面 true | 可拖拽滚动条 |
| `bounces` | true | 边缘回弹 |
| `scrollSnapType` | 无 | `"y mandatory"|"y proximity"|"x mandatory"|"x proximity"`；子元素设 `scrollSnapAlign = "start"|"center"|"end"`；proximity 仅距离 < 40% 容器尺寸时吸附 |
| `onScroll` | | `function(self, x, y)` |

方法：`ScrollBy(dx, dy)` `SetScroll(x, y)` `GetScroll()` `ScrollToTop()` `ScrollToBottom()` `GetContentSize()`。

```lua
UI.ScrollView { width = "100%", flexGrow = 1, flexBasis = 0, children = { ... } }
```

## 输入控件

### Button

| 属性 | 说明 |
|------|------|
| `text` `disabled` `fontSize` | |
| `variant` | `"primary"|"secondary"|"danger"|"error"|"success"`（含颜色语义，**没有 `color` 属性**；自定义颜色用 `backgroundColor`/`textColor`） |
| `textColor` `hoverBackgroundColor` `pressedBackgroundColor` `disabledBackgroundColor` `disabledTextColor` | 各状态颜色 |
| `backgroundGradient` `hover/pressed/disabledBackgroundGradient` `hoverBoxShadow` … | 渐变/阴影（另有 `variantXxx` 按 variant 覆盖的版本） |
| `minFontSize` `letterSpacing` | |
| `onClick` | `function(self, event)` |

方法：`SetText` `SetDisabled` `IsDisabled`。

### TextField

单行文本输入框（又称 TextInput / EditBox；聚焦时自动打开软键盘和输入法）。

| 属性 | 说明 |
|------|------|
| `value` `placeholder` `password` `maxLength` `disabled` `error` `fontSize` | `error=true` 显示错误边框 |
| `onChange` | `function(self, value)` |
| `onSubmit` | `function(self, value)`（回车） |
| `onFocus` `onBlur` | `function(self)` |

方法：`SetValue(v)`/`SetText(v)` `GetValue()`/`GetText()` `SetPlaceholder` `Clear` `SelectAll` `SetDisabled`。

不用 UI 库、自己用 NanoVG 画输入框时：聚焦时调 `input:SetScreenKeyboardVisible(true)` 开启文本输入（软键盘、输入法），订阅 `TextInput` 事件，用 `eventData["Text"]:GetString()` 取输入的文字，失焦时 `input:SetScreenKeyboardVisible(false)`。

### Checkbox

| 属性 | 说明 |
|------|------|
| `checked` `label` `size`（20）`disabled` | |
| `onChange` | `function(self, checked)` |

方法：`Toggle()` `SetChecked(b)` `IsChecked()` `SetLabel` `SetDisabled`。

### Toggle

开关。**属性是 `value`（不是 `checked`），没有 `SetChecked/IsChecked`。**

| 属性 | 说明 |
|------|------|
| `value` `label` `disabled` | |
| `trackWidth`(48) `trackHeight`(26) `thumbSize`(22) | |
| `onChange` | `function(self, value)` |

方法：`Toggle()` `SetValue(b)` `GetValue()` `SetLabel` `SetDisabled`。

### Slider

| 属性 | 默认 | 说明 |
|------|------|------|
| `value` `min` `max` `step` | `min`、0、**1**、— | 注意 `max` 默认 1 |
| `disabled` `trackHeight`(4) `thumbSize`(16) | | |
| `onChange` | | 拖动中 `function(self, value)` |
| `onChangeEnd` | | 拖动结束 |

方法：`SetValue` `GetValue` `SetRange(min, max)` `SetDisabled`。

### Stepper

**步骤进度指示器**（向导/下单流程），不是数字加减输入；数字加减请用 Button + Label 自行组合。步骤序号 **从 0 开始**。

```lua
UI.Stepper {
    steps = { { label = "登录" }, { label = "选择", description = "可选", optional = true }, { label = "完成" } },
    activeStep = 1,
    orientation = "horizontal",     -- "horizontal" | "vertical"
    variant = "default",            -- "default" | "dots" | "simple"
    size = "md",                    -- "sm" | "md" | "lg"
    clickable = true,               -- 允许点击步骤
    alternativeLabel = false,       -- 标签放图标下方（仅横向）
    onChange = function(self, step, oldStep) end,
}
```

步骤项字段：`id` `label` `description` `icon` `optional` `error` `disabled`。方法：`SetActiveStep` `GetActiveStep` `NextStep` `PrevStep` `Reset` `Complete` `SetSteps` `SetStepError` `GetStepState` `IsCompleted` `IsFirstStep` `IsLastStep`。静态：`Stepper.FromLabels(labels, opts)` `Stepper.Wizard(steps, opts)` `Stepper.Checkout(opts)`。

### Rating

星级评分。**半星用 `precision = 0.5`（没有 `allowHalf`）。**

| 属性 | 说明 |
|------|------|
| `value`(0) `max`(5) | |
| `precision` | `1` 整星 / `0.5` 半星 / `0.1` |
| `size` | `"xs"|"sm"|"md"|"lg"|"xl"`；`iconSize` 数值覆盖 |
| `icon` | `"star"|"heart"|"circle"|"square"` |
| `readOnly` `disabled` `showLabel` `labelFormat(value, max)` | |
| `activeColor` `inactiveColor` `hoverColor` `gap` | |
| `onChange` / `onHover` | `function(self, value)` |

方法：`SetValue` `GetValue` `SetMax` `SetPrecision` `SetReadOnly` `SetDisabled`。静态：`Rating.Stars/Hearts/Display/WithLabel/Product/Emoji/Feedback`。

### FileUpload

| 属性 | 说明 |
|------|------|
| `variant` | `"dropzone"`(默认)/`"button"`/`"inline"` |
| `accept`("*") `multiple` `maxSize`(字节) `maxFiles`(10) | |
| `label` `hint` `icon` `disabled` `showFileList` `showProgress` | |
| `onFileSelect` | `function(self, file)`（**不是 `onSelect`**） |
| `onFileRemove` `onUploadProgress(self, file, progress)` `onUploadComplete(self, file)` `onError(self, message)` | |

方法：`AddFile` `RemoveFile` `ClearFiles` `GetFiles` `SetFileProgress` `SetFileError`。静态：`FileUpload.Dropzone/Button/Image/Document/Multiple`。

## 选择控件

### Dropdown

下拉选择（浮层渲染）。

```lua
UI.Dropdown {
    options = { { value = 1, label = "选项 A" }, { value = 2, label = "选项 B", disabled = true } },
    value = 1, placeholder = "请选择...", maxVisibleItems = 6, itemHeight = nil, disabled = false,
    onChange = function(self, value, option) end,
}
```

方法：`SetValue` `GetValue` `GetSelected`/`GetSelectedOption` `SetOptions` `AddOption` `RemoveOption` `Open` `Close` `Toggle` `IsOpen` `SetDisabled`。

### DatePicker

| 属性 | 说明 |
|------|------|
| `value`（别名 `selectedDate`） | `{ year, month, day }` |
| `format`("yyyy-mm-dd") `placeholder` `size` `variant`(outlined/filled/standard) `disabled` `readOnly` | |
| `minDate` `maxDate` | `{ year, month, day }` |
| `selectionMode` | `"single"|"range"|"multiple"`；对应值 `rangeStart/rangeEnd` 或 `selectedDates` |
| `onChange` | `function(self, value)`：single 为 `{year,month,day}`，range 为 `{ start, ["end"] }`，multiple 为数组 |
| `onOpen` `onClose` | |

方法：`GetValue` `SetValue` `Clear` `Open` `Close` `Toggle` `IsOpen` `GoToToday`。静态：`DatePicker.Basic/Birthday/Future/Multiple/Range/WithFormat`。

### TimePicker

滚轮式选择，支持滚轮/触摸惯性。

| 属性 | 说明 |
|------|------|
| `hour` `minute` `second` 或 `value = {hour, minute, second}` | 初始值 |
| `use24Hour`(true) `showSeconds` `minuteStep` `secondStep` `minTime` `maxTime` | |
| `size` `variant` `placeholder` `disabled` `readOnly` | |
| `onChange` | `function(self, value)`，`value = { hour, minute, second }`（**单个表参数，不是三个数字**） |

方法：`GetValue` `SetValue` `SetHour/SetMinute/SetSecond` `Clear` `Open/Close/Toggle/IsOpen`。静态：`TimePicker.Time12/Time24/WithSeconds/WithStep/WorkingHours/Duration`。

### ColorPicker

| 属性 | 说明 |
|------|------|
| `value` | **`{ r, g, b, a }` 命名键表**（或 `{ h, s, v, a }`），不是 `{255,0,0,255}` 数组；`color = "#RRGGBB"` 也可 |
| `showAlpha` `showInput`(true) `showPresets`(true) `presets`(hex 数组) `size` `variant` `disabled` | |
| `onChange` | `function(self, value)`，`value = { r, g, b, a, h, s, v, hex }` |
| `onOpen` `onClose` | |

方法：`GetValue` `SetValue` `GetRGB()`→`r,g,b,a` `SetRGB` `GetHex` `SetHex` `Open/Close/Toggle`。静态：`ColorPicker.Basic/Compact/Grayscale/Material/WithAlpha/WithPresets`。

### Calendar

整月日历。

| 属性 | 说明 |
|------|------|
| `selectedDate` `year` `month` | `{ year, month, day }` / 初始年月 |
| `variant` | `"default"|"compact"|"full"` |
| `firstDayOfWeek`(0=周日) `showWeekNumbers` `cellSize`(40) `events` | |
| `onDateSelect` | `function(self, date)`（**不是 `onSelect`**） |
| `onMonthChange(self, year, month)` `onEventClick(self, events, date)` | |

方法：`GetSelectedDate` `SetSelectedDate` `SelectDate` `SetMonth` `GetYear/GetMonth` `PrevMonth/NextMonth/PrevYear/NextYear` `GoToToday` `AddEvent` `SetEvents` `GetEventsForDate`。静态：`Calendar.Basic/Compact/MondayFirst/WithEvents/WithWeekNumbers`。

### Menu

上下文/下拉菜单（`type = "divider"|"header"|"submenu"` 的项可混排）。

```lua
UI.Menu {
    items = {
        { label = "复制", shortcut = "Ctrl+C", onClick = function(item, index) end },   -- item.onClick(item, index)
        { type = "divider" },
        { label = "更多", items = { { label = "子项" } } },                              -- 子菜单
        { label = "删除", disabled = true },
    },
    size = "md", variant = "elevated",     -- "elevated" | "outlined" | "flat"
    onItemClick = function(self, item, index) end, onClose = function(self) end,
}
```

方法：`Open(x, y)` `Close` `Toggle` `IsOpen` `SetItems` `AddItem` `RemoveItem`。静态：`Menu.FromLabels(labels, onClick)` `Menu.Context(items, x, y)` `Menu.Actions(actions)` `Menu.Navigation(routes, onNavigate)` `Menu.Select(options, selected, onSelect)`。

### Tree

| 属性 | 说明 |
|------|------|
| `nodes`（别名 `data`） | `{ key/id, label, children, expanded, icon, disabled, data }[]` |
| `selectable`(true) `multiSelect` `checkable` `showLines` `showIcons` `expandOnClick` `defaultExpandAll` `defaultExpandedKeys` | |
| `size` `indent` `fontSize` | |
| `onSelect` | `function(self, selectedKeys, node)` |
| `onCheck(self, checkedKeys)` `onExpand/onCollapse(self, key, node)` `onNodeClick/onNodeDoubleClick(self, node, key)` | |

方法：`SetNodes` `Expand/Collapse(key)` `ExpandAll/CollapseAll` `Select/Deselect/ClearSelection` `GetSelectedKeys` `Check/Uncheck/GetCheckedKeys` `GetNodeByKey`。静态：`Tree.FromFlatData/FileTree/Checkable/Menu/Organization`。

## 展示控件

### Card

| 属性 | 说明 |
|------|------|
| `variant` | `"elevated"|"outlined"|"filled"` |
| `elevation`(2, 0-5) `hoverable` `clickable` `onClick` | |
| `header`（字符串或 Widget）`footer` `coverImage` `coverHeight`(160) `showDividers`(true) | |

方法：`SetHeader` `AddBody(child)` `ClearBody` `SetFooter` `AddAction(btn)` `SetVariant` `SetElevation`。静态：`Card.Simple(title, content, opts)` `Card.Media(opts)` `Card.Action(opts)`。

### Badge

| 属性 | 说明 |
|------|------|
| `content`（数字/字符串）`max`（超过显示 `99+`）`showZero` `dot` `pulse` | |
| `variant` | `"primary"|"secondary"|"success"|"warning"|"error"` |
| `size` `position` | `sm/md/lg`；`top-right/top-left/bottom-right/bottom-left` |
| `standalone` | 独立显示而非叠加 |

方法：`SetContent` `SetCount` `Increment(n)` `Decrement(n)` `Clear` `SetDot` `SetMax` `SetVariant`。静态：`Badge.Wrap(child, content, opts)`（如 `UI.Badge.Wrap(btn, 3, { variant = "error" })`）。

### Chip

| 属性 | 说明 |
|------|------|
| `label` | |
| `variant` | `"filled"|"outlined"|"soft"`（外观）；**颜色用独立的 `color`**：`"default"|"primary"|"secondary"|"success"|"warning"|"error"` |
| `size` `icon` `avatar` | |
| `deletable`（别名 `removable`）`selectable` `selected` `disabled` | |
| `onDelete`（别名 `onRemove`）`function(self)`；`onSelect` `function(self, selected)` | |

静态：`Chip.Filter(label, opts)` `Chip.Input(label, opts)` `Chip.Action(label, onClick, opts)` `Chip.Group(labels, opts)`。方法：`SetSelected` `IsSelected` `SetLabel` 等。

### Avatar

| 属性 | 说明 |
|------|------|
| `src` `name`（自动首字母）`initials` | |
| `size` | `"xs"(24)|"sm"(32)|"md"(40)|"lg"(56)|"xl"(80)` 或数字 |
| `shape` | `"circle"|"rounded"|"square"` |
| `status` `statusPosition` `showBorder` | `online/offline/away/busy` |

静态：`Avatar.Group(avatars, { max = 3 })`。

### Alert

| 属性 | 说明 |
|------|------|
| `severity` | `"info"|"success"|"warning"|"error"`（没有 `variant=` 颜色语义） |
| `variant` | 外观 `"filled"|"outlined"|"standard"` |
| `title` `message`（别名 `text`）`size` `showIcon` `icon` | |
| `closable`（别名 `closeable`/`dismissible`）`onClose(self)` | |
| `action` | `{ text, onClick }` 操作按钮 |

方法：`Close` `SetMessage` `SetTitle` `SetSeverity`。静态：`Alert.Info/Success/Warning/Error(message, props)` `Alert.WithTitle` `Alert.Closeable` `Alert.WithAction` `Alert.Banner`。

### Tooltip

**包裹一个触发控件**（`children[1]`），悬停该控件时显示提示。

```lua
UI.Tooltip { content = "提示文本", position = "top", delay = 0.3, offset = 8, maxWidth = 250,
    children = { UI.Button { text = "悬停我" } } }
```

`position`：`top|bottom|left|right`。方法：`SetContent` `SetPosition`。

### Skeleton

加载占位。

| 属性 | 说明 |
|------|------|
| `variant` | `"text"|"rectangular"|"circular"|"rounded"` |
| `animation` | `"pulse"`(默认)/`"wave"`/`"none"` |
| `lines`(1) `lineHeight`(16) `lineSpacing`(8) `lastLineWidth`("80%") `width` `height` | |

静态：`Skeleton.Text(lines)` `Circle(size)` `Rect(w, h)` `Rounded(w, h)` `Card()` `ListItem()` `AvatarWithText()` `Paragraph(lines)`。

### RichText

标记文本，**属性是 `content`（不是 `text`），标记是 `<b>` 风格，不是 Markdown**。

```lua
UI.RichText {
    content = "普通 <b>粗体</b> <color=#FF0000>红色</color> <size=20>大字</size><br>换行",
    fontSize = 14, lineHeight = 1.4, fontColor = { 255,255,255,255 }, linkColor = { 80,160,255,255 },
    wrapWidth = nil,                                     -- 默认容器宽度
    onLinkClick = function(url, text) end,
    itemResolver = function(id) return { name = "剑", color = {...} } end,   -- <item id=123>
    emojiResolver = function(name) return {...} end,                        -- <emoji name=X>
}
```

内置标签：`<b> <color=…> <size=N> <br>`（`<i>` 会被解析，但当前不渲染斜体）；游戏标签 `<item> <link> <emoji> <img>`。`UI.RichText.RegisterTag(name, parser)` / `UnregisterTag` 扩展自定义标签。方法：`SetContent` `GetContent`。

### ProgressBar

| 属性 | 说明 |
|------|------|
| `value`(0) `max`(1) | `value` 范围 0~max |
| `variant` | `"primary"|"success"|"warning"|"error"` |
| `showLabel` `indeterminate` | |
| `fillColor` / `fillGradient` | 自定义填充（渐变 `{ direction = "to-right"|"to-left"|"to-top"|"to-bottom", from, to }`，优先于 fillColor/variant） |
| `transition` | `"value 0.3s easeOut"` → `SetValue` 自动平滑过渡，无需手动 lerp |

方法：`SetValue` `GetValue` `GetPercent` `SetMax` `SetVariant` `SetIndeterminate` `SetShowLabel`。

```lua
local bar = UI.Panel { width = 400, height = 36, children = {
    UI.ProgressBar { value = 0.75, width = "100%", height = "100%", backgroundColor = "#EDE1CA",
        borderColor = "#D2A382", borderWidth = 3, borderRadius = 18,
        fillGradient = { direction = "to-right", from = "#B8E75C", to = "#8DC63F" }, transition = "value 0.3s easeOut" },
    UI.Label { text = "75%", fontColor = "#FFFFFF", textStroke = { width = 2, color = "#729233" }, textAlign = "center",
        position = "absolute", top = 0, left = 0, right = 0, bottom = 0 },
} }
```

### Spine

Spine 骨骼动画，支持 3.8 / 4.x 资源。

```lua
local spine = UI.Spine {
    src = "Spines/hero.skel",    -- .skel 或 .json
    animation = "idle", loop = true, width = 300, height = 400,
    skin = "warrior", pma = true,        -- pma：3.8 atlas 无此字段需手动指定，4.x 从 atlas 读取
    flipX = false, objectFit = "contain", -- contain | cover | fill
    speed = 1.0, defaultMix = nil,
}
```

| 类别 | 方法 |
|------|------|
| 动画 | `SetAnimation(name, loop)` / `SetAnimation(track, name, loop)` `AddAnimation(name, loop, delay)` `SetEmptyAnimation(track, mixDuration)` `ClearTrack(i)` `ClearTracks()` `Stop()` `SetSpeed(n)` `SetTimeScale(n)` `SetTrackAlpha(track, a)` `SetMix(from, to, dur)` |
| 外观 | `SetSkin(name)` `SetAttachment(slot, name)` `SetColor(r,g,b,a)`(0-1) `SetToSetupPose()` |
| 骨骼 | `FindBone(name)`→`SpineBone`（`SetX/SetY` `WorldToLocal` `LocalToWorld` `GetParent`）`FindSlot` `UpdateWorldTransform()` |
| 坐标 | `ScreenToSkeleton(x, y)` `LocalToSkeleton(x, y)` |
| 回调 | `SetCompleteListener/SetStartListener/SetEndListener/SetDisposeListener(function(track, anim))` `SetEventListener(function(track, name, intVal, floatVal, strVal))` |
| 查询 | `GetAnimationNames` `GetSkinNames` `GetBoneNames` `GetSlotNames` `IsLoaded` `IsAnimationComplete(track)` `GetTrackTime(track)` `GetAnimationDuration(track)` |

IK 瞄准 + 射击（多轨道）：track 0 移动、track 1 `aim` 常驻、track 2 `shoot` 一次性叠加。

```lua
spine:SetAnimation(1, "aim", true)
local crosshair = spine:FindBone("crosshair")
-- 每帧：
local sx, sy = spine:ScreenToSkeleton(mouseX, mouseY)   -- event.x/y 是屏幕坐标，必须转换
crosshair:SetX(sx); crosshair:SetY(sy)
spine:UpdateWorldTransform()                             -- 设骨骼位置后必须调用，否则 IK 延迟一帧
spine:SetAnimation(2, "shoot", false)                    -- 放在比 aim 更高的轨道，不要替换 aim 轨道
```

### SVG（预览版）

`UI.Svg` 在 UI 布局中显示 SVG，自动绘制并播放动画。

```lua
local svg = UI.Svg {
    src = "Vectors/scene.svg",
    width = 240, height = 120,
    objectFit = "contain",
    onClick = function(self, event)
        local element = self:HitTestElement(event.x, event.y)
        if element and element.id == "wheel" then
            element.opacity = 0.5
        end
    end,
}
parent:AddChild(svg)
```

通过 `GetNativeInstance()` 操作原生实例；时间控制和元素查询沿用 H5 对应命名，方法采用大驼峰（PascalCase）。完整接口见 `.emmylua/Svg.d.lua`。

```lua
local instance = svg:GetNativeInstance()
instance:PauseAnimations()
instance.currentTime = 1.25 -- 秒
instance.playbackRate = 2
instance:UnpauseAnimations()

local element = instance:GetElementById("wheel")
if element then element.rotate = 30 end
```

支持常用图形、基础文字和 SVG 声明式动画（SMIL）子集；暂不支持 `mask/filter`、`animateMotion` 及浏览器 JS/CSS 动画。

**SVG 引用资源**：图片 `href` 和字体 `font-family` 支持相对 `.svg` 的路径。字体也可使用引擎资源路径（不带 `assets/` 前缀），无需调用 `nvgCreateFont`，且不支持 NanoVG 字体别名。

```xml
<text x="0" y="24" font-family="Fonts/SymbolNotes.ttf" font-size="24">♪♫</text>
```

### Sprite

图集（SpriteSheet）帧动画控件。

| 属性 | 说明 |
|------|------|
| `sheet` / `src` | 就绪的 SpriteSheet 或路径（优先）/ 单图集 JSON 路径（二选一） |
| `animations` | 动画分布在多个图集时的映射 |
| `defaultAnimation` `autoPlay`(true) `loop` `speed`(1) | 自动播放的动画、循环覆盖、速度 |
| `frame` | 静态显示指定帧 key（内部 `GotoAndStop`） |
| `objectFit` `objectPosition` `flipX` `flipY` | `contain|cover|fill|none` |
| `onComplete(name)` `onLoop(count)` `onFrameChange(frame, localFrame)` `onPlay(name, prevName)` | |

方法：`Play` `Pause` `Resume` `Stop` `GotoAndPlay` `GotoAndStop` `AddAnimation` `RemoveAnimation` `GetCurrentAnimation` `GetCurrentFrame` `IsPlaying` `Chain` `SetSpeed` `SetFlipX/SetFlipY`。`UI.SpriteSheet` 是对应的图集加载类。

## 导航控件

### Tabs

```lua
UI.Tabs {
    tabs = { { id = "a", label = "常规", content = panelA }, { id = "b", label = "设置", content = panelB }, { id = "c", label = "关于", disabled = true } },
    activeTab = "a",
    variant = "line",             -- "line" | "enclosed" | "pills"
    orientation = "horizontal",   -- "horizontal" | "vertical"
    tabHeight = 40,
    onChange = function(self, tabId, tab) end,
}
```

方法：`SetActiveTab(id)` `GetActiveTab()` `AddTab(tab, content)` `RemoveTab(id)` `SetTabContent(id, widget)` `GetTabContent` `NextTab` `PrevTab` `UpdateTab` `SetTabs`。

### Breadcrumb

| 属性 | 说明 |
|------|------|
| `items` | `{ label, icon, onClick }[]`，最后一项为当前页 |
| `separator` | `"slash"`(默认)/`"arrow"`/`"chevron"`/`"dot"`/`"dash"`（不是 `"/"` 字符） |
| `size` `maxItems` `showHomeIcon`(true) | 超过 `maxItems` 折叠 |
| `onItemClick` | `function(self, item, index)` |

静态：`Breadcrumb.FromLabels/FromPath/Navigation/FilePath/Collapsible`。方法：`SetItems` `AddItem` `RemoveItem` `Collapse` `Expand`。

### Pagination

| 属性 | 说明 |
|------|------|
| `currentPage`(1，别名 `page`) `totalPages`(1，别名 `count`) | |
| `siblingCount`(1) `boundaryCount`(1) `showFirstButton` `showLastButton` `showPrevNext`(true) | |
| `size` `variant`(outlined/filled/text) `shape`(rounded/circular/square) `disabled` | |
| `onChange` | `function(self, page)` |

方法：`SetCurrentPage` `GetCurrentPage` `SetTotalPages` `GoToFirst/GoToLast/GoToNext/GoToPrev`。静态：`Pagination.Simple/Compact/Full(totalPages, currentPage, props)` `Pagination.ForData(totalItems, perPage, currentPage, props)`。

## 容器与数据控件

### Accordion

```lua
UI.Accordion {
    items = { { id = "s1", title = "第一节", content = panel1 },       -- content 为 Widget 或字符串
              { id = "s2", title = "第二节", content = "文本", defaultExpanded = true } },
    variant = "default",          -- "default" | "outlined" | "separated"
    allowMultiple = false, headerHeight = 48, animationDuration = 0.2,
    onChange = function(self, expandedItems) end,
}
```

方法：`ToggleItem(id)` `ExpandItem` `CollapseItem` `ExpandAll` `CollapseAll` `IsExpanded` `GetExpandedItems` `SetItemContent(id, content)` `AddItem` `RemoveItem` `SetItems`。静态：`Accordion.FAQ({ {question, answer} })` `Accordion.FromData` `Accordion.Settings`。

### Carousel

轮播。**`items` 是数据表**（不是控件）：`{ image, title, description, backgroundColor/color, titleColor, ... }`，由 Carousel 自己绘制。

```lua
UI.Carousel {
    items = { { title = "第一页", description = "...", backgroundColor = { 60,90,160,255 } }, { image = "Images/b.png", title = "活动" } },
    autoPlay = true, autoPlayInterval = 3,     -- 秒（不是 interval）
    showIndicators = true, showArrows = true,  -- （不是 showDots）
    transition = "slide",                      -- "slide" | "fade" | "none"
    loop = true, pauseOnHover = true, initialIndex = 1,
    onChange = function(self, index) end,
}
```

方法：`Next` `Prev` `GoTo(i)` `First` `Last` `GetCurrentIndex` `StartAutoPlay` `StopAutoPlay` `ToggleAutoPlay` `SetItems` `AddItem` `RemoveItem`。静态：`Carousel.Images/Banners/AutoPlay/Fade/FromItems`。

### Timeline

```lua
UI.Timeline {
    items = { { title = "步骤 1", description = "说明", time = "10:00", status = "completed" },   -- status: completed | active | pending
              { title = "步骤 2", status = "active", color = "primary" } },
    position = "right",            -- "left" | "right" | "alternate"
    variant = "default", size = "md", showConnector = true,
    onItemClick = function(self, item, index) end,
}
```

静态：`Timeline.FromData/Activity/History/OrderTracking(steps, currentStep)/Process/Alternate`。

### Table

```lua
UI.Table {
    columns = { { key = "name", label = "姓名", width = 200, sortable = true },     -- 列标题字段是 label（不是 title）
                { key = "age",  label = "年龄", width = 80, align = "right" },
                { key = "tag",  label = "标签", render = function(value, row, index) return "#" .. value end } },
    data = { { name = "Alice", age = 30, tag = "a" } },
    variant = "default",           -- "default" | "striped" | "bordered"
    sortable = false, selectable = false, multiSelect = false, hoverable = true, showHeader = true,
    pagination = false, pageSize = 10, rowHeight = nil,
    onRowClick = function(self, row, index) end,
    onRowSelect = function(self, selectedIndices) end,
    onSort = function(self, column, direction) end,
    onPageChange = function(self, page) end,
}
```

列宽只支持数字或 `"XX%"`（没有 `flexGrow` 列）。方法：`SetData` `GetData` `SetColumns` `Sort` `SelectRow` `SelectAll` `ClearSelection` `GetSelectedRows` `SetPage` `NextPage/PrevPage/FirstPage/LastPage`。静态：`Table.FromData/Sortable/Selectable/Paginated/Striped/Bordered(columns, data, props)`。

### List

纵向列表（可选中、可嵌套展开）。

```lua
UI.List {
    items = { { id = 1, text = "项目 1", secondaryText = "副文本", icon = "..", trailing = "›" },   -- text 别名 primary/label
              { id = 2, text = "项目 2", disabled = true } },
    variant = "simple",            -- "simple" | "inset" | "dense"
    selectable = false, multiSelect = false, showDividers = false, expandable = false,
    onItemClick = function(self, item) end,            -- 注意：只有 (self, item)，没有 index
    onItemDoubleClick = function(self, item) end,
    onSelect = function(self, selected) end,
}
```

方法：`SetItems` `AddItem` `RemoveItem` `GetSelected` `SetSelected` `SelectItem` `ClearSelection` `ExpandItem/CollapseItem/ToggleItem` `ExpandAll/CollapseAll`。静态：`List.FromStrings/Navigation/Settings`。长列表用 [VirtualList](#virtuallist)。

## 浮层控件

浮层渲染在其他内容之上，由浮层栈管理（`widget:Open()` → `UI.PushOverlay`，`Close()` → `UI.PopOverlay`；内置控件无需手动调）。

### Modal

模态对话框。`Open()` 时若还没有父节点会**自动挂到当前 root**（因此须先 `UI.SetRoot`）。

```lua
local modal = UI.Modal {
    title = "确认", size = "md",           -- "sm" | "md" | "lg" | "xl" | "fullscreen"
    closeOnOverlay = true, closeOnEscape = true, showCloseButton = true,
    onOpen = function(self) end,
    onClose = function(self) end,
}
modal:AddContent(UI.Label { text = "你确定吗？" })
modal:SetFooter(UI.Panel { flexDirection = "row", gap = 8, children = {
    UI.Button { text = "取消", onClick = function() modal:Close() end },
    UI.Button { text = "确定", variant = "primary", onClick = function() modal:Close() end } } })
modal:Open()

UI.Modal.Confirm({ title = "删除？", message = "不可撤销。", confirmText = "确定", cancelText = "取消",
                   onConfirm = function() end, onCancel = function() end })
UI.Modal.Alert({ title = "成功", message = "已完成。", buttonText = "OK", onClose = function() end })
```

方法：`Open` `Close` `Toggle` `IsOpen` `SetTitle` `SetSize` `AddContent` `RemoveContent` `ClearContent` `SetFooter`。

### Drawer

侧边抽屉。**需要先挂入树**（`root:AddChild(drawer)`），再 `Open()`。

| 属性 | 说明 |
|------|------|
| `position` | `"left"`(默认)/`"right"`/`"top"`/`"bottom"` |
| `size` | 左右为宽、上下为高（300） |
| `variant` | `"temporary"`(默认)/`"permanent"`/`"persistent"` |
| `showOverlay`(true) `overlayOpacity`(0.5) `header` `content` `footer` `headerHeight`(56) `showCloseButton` `isOpen` | |
| `onOpen` `onClose` `onChange(self, isOpen)` | |

方法：`Open` `Close` `Toggle` `IsOpen` `SetContent` `SetHeader` `SetFooter`。静态：`Drawer.Left/Right/Top/Bottom(props)` `Drawer.Navigation(title, items, props)` `Drawer.BottomSheet(props)`。

### Popover

锚定到触发控件的浮动面板：把触发控件放进 `children[1]`（`trigger = "click"` 时点击自动开关）。

```lua
UI.Popover {
    placement = "bottom",     -- top|bottom|left|right 以及 -start/-end 变体
    trigger = "click",        -- "click" | "hover" | "focus" | "manual"
    title = "标题", content = "弹出内容",   -- content 为字符串或 function(nvg, x, y, w, h)
    showArrow = true, maxWidth = 300, offset = 8,
    closeOnClickOutside = true, closeOnEsc = true,
    onOpen = function(self) end, onClose = function(self) end,
    children = { UI.Button { text = "打开" } },
}
```

方法：`Open(anchorBounds)` `Close` `Toggle(anchorBounds)` `IsOpen` `SetContent` `SetTitle` `SetAnchor`。静态：`Popover.Text(content, props)` `WithTitle(title, content, props)` `Confirm(message, onConfirm, props)` `Menu(items, props)`。

### Toast

临时通知。静态 API 自动注册全局实例并渲染，无需放进树。

```lua
UI.Toast.Show("已保存！", { duration = 3, type = "success", showClose = true })   -- type: info|success|warning|error
UI.Toast.Show({ message = "已保存！", variant = "success", duration = 3 })         -- 表形式可用 variant
UI.Toast.InfoGlobal / SuccessGlobal / WarningGlobal / ErrorGlobal(message, duration)
```

`duration` 秒，`0` 不自动关闭；返回 toast id（`Dismiss(id)` / `DismissAll()`）。位置/数量是**实例**属性（`position`：`top|top-left|top-right|bottom|bottom-left|bottom-right`，`maxToasts`(5)，`spacing`），通过 `UI.Toast.GetGlobal({ position = "top" })` 首次创建时设置或 `GetGlobal():SetPosition(...)`，不是 `Show` 的选项。

## 高级组件

位于 `UI/Components/`，同样以 `UI.Xxx` 访问。

### VirtualList

高性能长列表（对象池，只渲染可见项）。

```lua
UI.VirtualList {
    data = items, itemHeight = 40, itemGap = 0, height = 300,     -- height 为百分比时需另给 viewportHeight
    createItem = function() return UI.Panel { height = 40, children = { UI.Label { id = "t" } } } end,
    bindItem = function(widget, data, index) (widget:FindById("t") --[[@as Label]]):SetText(data.name) end,
    tickItem = function(widget, data, index, dt) end,             -- 每帧更新动态内容（可选）
    onItemClick = function(data, index, widget) end,              -- 注意：没有 self 参数
    poolBuffer = 3, showScrollbar = true, bounces = true,
}
```

方法：`SetData(newData)` `GetData` `Refresh` `GetItemCount` `ScrollToIndex(i)` `ScrollToTop` `ScrollToBottom` `GetVisibleRange` `GetPoolStats`。

### ChatWindow

聊天窗口（气泡 + RichText 内容）。**没有 `onSend`**：它只显示消息，输入用 `UI.TextField` 自行搭配，提交后调 `AddMessage`。

```lua
local chat = UI.ChatWindow { width = 400, height = 300, maxMessages = 100,
    onLinkClick = function(url, text) end, onItemClick = function(item) end }
chat:AddMessage({ sender = "Alice", content = "你好 <b>世界</b>", isSelf = false, isSystem = false, timestamp = os.time() })
```

方法：`AddMessage` `ClearMessages` `GetMessageCount` `ScrollToBottom` `SetAutoScroll(b)` `IsAutoScrollEnabled`。

### DragDropContext

拖拽管理层（配合 ItemSlot/InventoryManager）。回调是 **`onDragEnd`**（没有 `onDrop`）。

```lua
local dragCtx = UI.DragDropContext {
    onDragStart  = function(itemData, sourceSlot) end,
    onDragEnd    = function(itemData, sourceSlot, targetSlot, success) end,
    onDragCancel = function(itemData, sourceSlot) end,
    canDrop      = function(itemData, sourceSlot, targetSlot) return true end,
}
root:AddChild(dragCtx)   -- 拖拽层在自身 Render 中绘制，需放入控件树
```

方法：`StartDrag(itemData, iconWidget, sourceSlot)` `EndDrag(targetSlot)` `CancelDrag` `IsDragging` `GetDragData` `GetSourceSlot` `RegisterDropTarget` `UnregisterDropTarget`。

### ItemSlot / ItemTooltip / InventoryManager / SkillTree

游戏背包与技能树组件：

- `UI.InventoryManager { equipmentSlots, inventoryItems, inventorySize, onChange, onItemMoved(fromSlot, toSlot, item), onItemSwapped(...) }`：数据管理（`MoveItem` `AddToInventory` `GetInventoryItem` `SetInventoryItem` `GetEquipmentItem` `SetEquipmentItem` `CanPlaceItem` …）。
- `UI.ItemSlot { slotId, slotCategory("equipment"|"inventory"), slotType, size(64), item, inventoryManager, dragContext, onSlotClick(slot, item) }`：`SetItem` `GetItem` `GetSlotId` `CanAcceptType`。
- `UI.ItemTooltip`：静态 `Show` `Hide` `IsVisible` `GetItem`。
- `UI.SkillTree { nodes, nodeSize(64), nodeShape("circle"|"rounded"|"square"), lineWidth, minZoom, maxZoom, colors, onNodeClick(node), onNodeUnlock(node) }`：`SetNodes` `UnlockNode` `LockNode` `GetNodeState` `CanLock` `IsUnlockable` `CenterOnNode` `SetZoom` `SetPan`。
