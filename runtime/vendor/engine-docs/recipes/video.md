# 视频播放开发指南

> **本指南是 UrhoX 视频播放功能的权威参考。**
> AI 助手在生成视频播放相关代码前，必须阅读本指南并遵循约束。

---

## 📌 快速开始

```lua
local UI = require("urhox-libs/UI")
local Video = require("urhox-libs/Video")

UI.Init({
    theme = "default-dark",
    scale = UI.Scale.DEFAULT,
})

local root = UI.Panel {
    width = "100%", height = "100%",

    Video.VideoPlayer {
        src = "videos/intro.mp4",
        width = "100%", height = "100%",
        autoPlay = true,
        objectFit = "contain",
        onEnded = function(self) print("Video ended") end,
    },
}

UI.SetRoot(root)
```

---

## 选择播放方式

| 场景 | 用法 |
|------|------|
| 使用 `urhox-libs/UI` 的游戏（默认） | `Video.VideoPlayer` Widget，见下文 |
| UI 中需要自定义渲染/手势/滤镜 | 继承 Widget，在 `Render(nvg)` 中用 UI 传入的 `nvg` 调 `nvgCreateVideo`，见「自定义视频 Widget」 |
| 完全不使用 `urhox-libs/UI` 的纯 NanoVG 游戏 | 直接 `VideoPlayer` + 自己的 NanoVG context + `nvgCreateVideo`，参考 `examples/20-video-player-nanovg.lua` |
| 3D 场景中的视频屏幕 | `VideoScreen3D`，见 [video-screen-3d.md](video-screen-3d.md) |

`nvgCreateVideo(ctx, texture)` 在任何 NanoVG context 上都可用（返回图像句柄，失败返回 `0`）。**已经使用 `urhox-libs/UI` 的游戏不要再另建 NanoVG context 画视频**：

- 视频与 UI 覆盖层分属两个 context，层级只能靠 `nvgSetRenderOrder` 手动协调，容易被 UI 盖住或盖住 UI。
- 覆盖层（加载封面、进度条）要靠外部持有的 UI 引用同步视频状态；引用过期时封面永远隐藏不掉（真实案例：视频在底层正常播放，玩家只看到一直卡在“加载中...”）。
- 要自行管理 context、`VideoPlayer`、`nvgCreateVideo` 句柄以及 Update/NanoVGRender 订阅的创建与释放，漏一项就泄漏或崩溃。Widget 方案全部自动处理。

**平台**：解码器不可用时异步加载以 `VIDEO_LOAD_ERROR_NO_DECODER` 失败，Widget 显示 “Video not available” 并触发 `onLoadError`，游戏应提供不依赖视频的后备流程。

---

## 🟢 Video.VideoPlayer Widget 完整用法

### Props 参考

| 属性 | 类型 | 默认值 | 说明 |
|------|------|--------|------|
| `src` | string | — | 视频源：虚拟路径（如 `"videos/intro.mp4"`）、UUID 引用（如 `"uuid://B_J0gVyL..."`）或 HTTPS URL。虚拟路径和 uuid:// 会被路由到实际地址；HTTPS URL 直接使用。别名 `source` |
| `autoPlay` | boolean | false | 是否自动播放 |
| `loop` | boolean | false | 是否循环 |
| `muted` | boolean | false | 是否静音 |
| `volume` | number | 1.0 | 音量 0-1 |
| `textureWidth` | number | 1920 | 纹理初始宽度 |
| `textureHeight` | number | 1080 | 纹理初始高度 |
| `objectFit` | string | "contain" | 缩放模式：`"contain"` / `"cover"` / `"fill"` |
| `playbackRate` | number | 1.0 | 播放速率（0.25 ~ 4.0），音频音调随速率变化 |
| `backgroundColor` | table | {0,0,0,255} | 背景色 |
| `width` / `height` | 同 Widget | — | 布局尺寸（支持百分比）。未给 `height`/`flex`/`aspectRatio` 时默认 `aspectRatio = 16/9`、`width = "100%"` |

### 回调

| 回调 | 参数 | 触发时机 |
|------|------|----------|
| `onReady` | (self) | 视频解码器就绪，首帧可用 |
| `onPlay` | (self) | 开始播放 |
| `onPause` | (self) | 暂停 |
| `onEnded` | (self) | 播放结束（非循环模式） |
| `onTimeUpdate` | (self, time, duration) | 播放进度更新（约 10 次/秒） |
| `onLoadError` | (self, errorCode, errorName) | 异步加载失败；`errorCode` 为 `VIDEO_LOAD_ERROR_*` 常量值，`errorName` 如 `"ERROR_NO_DECODER"` |

### 控制方法

```lua
local player = Video.VideoPlayer { src = "videos/intro.mp4" }

player:Play()
player:Pause()
player:Stop()
player:Seek(30.0)          -- 跳到第 30 秒
player:SetVolume(0.5)
player:SetMuted(true)
player:SetPlaybackRate(2.0)  -- 2倍速播放（音调随速率变化）
player:IsPlaying()         -- boolean
player:IsReady()           -- boolean
player:GetCurrentTime()    -- number (秒)
player:GetDuration()       -- number (秒)
player:GetPlaybackRate()   -- number (当前播放速率)
player:IsMuted()           -- boolean
player:SetSrc("videos/next.mp4")  -- 切换视频源（重新异步加载）
player:Destroy()           -- 立即释放视频纹理和解码器
```

**移除前先 `Destroy()`**：视频纹理很大，从 UI 树移除 VideoPlayer（如 `parent:ClearChildren()`、切换页面）前调用 `player:Destroy()`。脱离 UI 树超过 5 秒仍未 Destroy 时库会输出错误日志。

### 子元素叠加

VideoPlayer Widget 支持子元素，子元素会自动渲染在视频画面之上。用于添加自定义的覆盖层 UI（加载封面、标题栏、进度条、控制按钮等）：

```lua
Video.VideoPlayer {
    src = "videos/intro.mp4",
    width = "100%", height = "100%",
    autoPlay = true,

    onReady = function(self)
        -- 在自身 Widget 树内查找，不依赖外部引用
        local cover = self:FindById("loadingCover")
        if cover then cover:SetVisible(false) end
    end,

    onTimeUpdate = function(self, time, duration)
        local bar = self:FindById("progressFill")
        if bar and duration > 0 then
            local pct = math.min(time / duration, 1.0)
            bar:SetStyle({ width = tostring(math.floor(pct * 100)) .. "%" })
        end
    end,

    -- 加载封面（onReady 时隐藏）
    UI.Panel {
        id = "loadingCover",
        position = "absolute", top = 0, left = 0, right = 0, bottom = 0,
        backgroundColor = { 0, 0, 0, 255 },
        justifyContent = "center", alignItems = "center",
        UI.Label { text = "加载中...", fontSize = 18, fontColor = { 200, 200, 200, 255 } },
    },

    -- 底部进度条
    UI.Panel {
        position = "absolute", bottom = 0, left = 0, right = 0, height = 4,
        backgroundColor = { 40, 40, 50, 255 },
        UI.Panel { id = "progressFill", width = "0%", height = "100%", backgroundColor = { 100, 180, 255, 255 } },
    },
}
```

### 点击行为

Widget 内置了点击切换播放/暂停的行为（`OnPointerUp`）。如果不需要，在 VideoPlayer 上方放一个全尺寸透明 Panel 拦截触摸事件即可。

---

## 🟡 自定义视频 Widget

`Video.VideoPlayer` 的默认行为不满足需求（自定义手势、画中画、视频滤镜等）时，继承 Widget，在 `Render(nvg)` 中用 UI 系统传入的 `nvg` 绘制视频帧：

```lua
local UI = require("urhox-libs/UI")
local Widget = require("urhox-libs/UI/Core/Widget")

local MyVideoPlayer = Widget:Extend("MyVideoPlayer")

function MyVideoPlayer:Init(props)
    self.player_ = VideoPlayer:new()
    self.player_:AsyncLoad(props.src, 1920, 1080, function(result)
        if result ~= VIDEO_LOAD_SUCCESS then print("video load failed: " .. result) end
    end)
    self.player_:Play()  -- 加载完成前调用会延后到就绪时开始
    Widget.Init(self, props)
end

function MyVideoPlayer:Update(dt)
    if self.player_ then self.player_:Update() end  -- 每帧必须调用
end

function MyVideoPlayer:Render(nvg)
    local l = self:GetAbsoluteLayout()
    if self.player_ and self.player_:IsReady() then
        if not self.nvgImage_ then
            local handle = nvgCreateVideo(nvg, self.player_:GetTexture())
            if handle > 0 then self.nvgImage_ = handle end
        end
        if self.nvgImage_ then
            nvgBeginPath(nvg)
            nvgRect(nvg, l.x, l.y, l.w, l.h)
            nvgFillPaint(nvg, nvgImagePattern(nvg, l.x, l.y, l.w, l.h, 0, self.nvgImage_, 1))
            nvgFill(nvg)
        end
    end
    -- 子元素由框架自动渲染在视频上方
end

function MyVideoPlayer:Destroy()
    if self.nvgImage_ then
        nvgDeleteVideo(UI.GetNVGContext(), self.nvgImage_)  -- 先释放 NanoVG 句柄
        self.nvgImage_ = nil
    end
    if self.player_ then
        self.player_:Dispose()  -- 立即释放纹理和解码器
        self.player_ = nil
    end
    Widget.Destroy(self)
end
```

**关键点**：`Render(nvg)` 的 `nvg` 是 UI 系统的 NanoVG context，不要自己 `nvgCreate`；纹理尺寸不必与视频一致，引擎会按实际视频尺寸调整。

---

## 📚 3D 视频屏幕

如果需要在 3D 场景中放置视频屏幕（IMAX 效果），使用 `VideoScreen3D`：

→ 详见 **[video-screen-3d.md](video-screen-3d.md)**

---

## 📎 相关资源

- **UI 开发指南**: [ui.md](ui.md)
- **3D 视频屏幕**: [video-screen-3d.md](video-screen-3d.md)
- **示例 - UI 视频播放器**: `examples/19-video-player-ui.lua`
- **示例 - NanoVG 视频播放器**（不使用 UI 库的纯 NanoVG 游戏）: `examples/20-video-player-nanovg.lua`
