# 3D 视频屏幕（IMAX 效果）

> 在 3D 世界中创建视频屏幕的完整指南

---

## 📌 快速开始

```lua
local VideoScreen3D = require("urhox-libs/Video/VideoScreen3D")

-- 创建视频屏幕
local screen = VideoScreen3D.Create(scene, {
    videoUrl = "https://example.com/video.mp4",
    videoWidth = 1280,   -- 初始纹理宽度，必须 > 0
    videoHeight = 720,   -- 初始纹理高度，必须 > 0
    autoPlay = true,
    autoResizeToVideo = true,  -- 按 videoWidth:videoHeight 的比例调整屏幕高度
})

-- 每帧更新（必须调用！）
function HandleUpdate(eventType, eventData)
    screen:Update()
end
```

### ⚠️ 注意：纹理尺寸不能为 0

```lua
-- ❌ 错误：尺寸为 0 会导致纹理初始化失败
local screen = VideoScreen3D.Create(scene, {
    videoUrl = "video.mp4",
    videoWidth = 0,   -- ERROR!
    videoHeight = 0,  -- ERROR!
})

-- ✅ 正确：填视频的分辨率（或至少是相同宽高比的预估值）
local screen = VideoScreen3D.Create(scene, {
    videoUrl = "video.mp4",
    videoWidth = 1280,
    videoHeight = 720,
    autoResizeToVideo = true,
})
```

视频纹理会在加载后自动调整为实际视频尺寸，所以分辨率不必精确；但 `autoResizeToVideo` 只按这里填写的 `videoWidth`/`videoHeight` 计算屏幕比例，**不会**读取实际视频尺寸。比例不确定时见下文「按实际视频比例调整屏幕」。

---

## 🔴 常见问题及解决方案

### 问题 1: 屏幕不可见

**现象**: 创建的屏幕看不到

**原因**:
- 距离太远（超过迷雾范围）
- 高度太高/太低，超出相机视野
- 屏幕背面朝向玩家

**解决方案**:
```lua
-- 控制距离和高度
local screen = VideoScreen3D.Create(scene, {
    position = Vector3(0, 5, 20),  -- 前方 20 米，高度 5 米
})

-- 或使用默认配置（自动面向原点）
local screen = VideoScreen3D.Create(scene, {
    defaultDistance = 20,  -- 前方距离
    defaultHeight = 5,     -- 屏幕中心高度
})

-- 让屏幕面向指定位置
screen:LookAt(cameraNode.position)
```

### 问题 2: 视频画面偏黑

**现象**: 视频能播放但颜色很暗

**原因**: 材质的 `MatDiffColor` 不是白色，视频颜色被乘以深色

**解决方案**:
```lua
-- VideoScreen3D 已自动处理，手动创建时需要：
local material = Material:new()
material:SetTechnique(0, cache:GetResource("Technique", "Techniques/DiffUnlit.xml"))
-- 关键：设置为纯白色！
material:SetShaderParameter("MatDiffColor", Variant(Color(1.0, 1.0, 1.0, 1.0)))
material:SetTexture(TU_DIFFUSE, videoPlayer:GetTexture())
```

### 问题 3: 画面被拉伸或留黑边

**原因**: 屏幕（米）的宽高比与视频不一致。`autoResizeToVideo` 只按配置的 `videoWidth`/`videoHeight` 计算比例。

**解决方案**: 填写与视频相同宽高比的 `videoWidth`/`videoHeight` 并开启 `autoResizeToVideo`；比例未知时在视频就绪后按实际尺寸调整，见「按实际视频比例调整屏幕」。

### 问题 4: 自己搭建视频网格时方向或镜像错误

推荐直接用 `VideoScreen3D`。需要自己搭网格时，不要用内置 `Models/Plane.mdl`（它是水平的 XZ 平面），参考 `urhox-libs/Video/VideoScreen3D.lua` 的 `CreateScreenGeometry()`：用 `CustomGeometry` 在节点本地 XY 平面建一个四边形（`TRIANGLE_LIST`，两个三角形），节点用 `node:LookAt(观众位置, Vector3.UP)` 朝向观众，顶点 UV 如下：

| 顶点（本地坐标） | UV |
|------|----|
| 左下 `(-W/2, -H/2, 0)` | `(1, 1)` |
| 右下 `( W/2, -H/2, 0)` | `(0, 1)` |
| 右上 `( W/2,  H/2, 0)` | `(0, 0)` |
| 左上 `(-W/2,  H/2, 0)` | `(1, 0)` |

三角形顺序为「左下→右下→右上」「左下→右上→左上」（顺序反了会被背面剔除）。纹理 UV 原点在图像左上角（V 向下）；观众位于节点 +Z 一侧，看到的本地 X 轴是反的，所以 U 也要翻转。

---

## 🎛️ VideoScreen3D API

### 创建

```lua
local screen = VideoScreen3D.Create(scene, {
    -- 视频源
    -- 视频源：虚拟路径 / uuid://{uuid} / https:// URL
    videoUrl = "url",

    -- 初始纹理尺寸，必须 > 0；也是 autoResizeToVideo 使用的宽高比
    -- 常见分辨率: 720p=1280×720, 1080p=1920×1080, 4K=3840×2160
    videoWidth = 1280,
    videoHeight = 720,

    -- 屏幕尺寸（米）
    width = 16,
    height = 9,

    -- 按 videoWidth:videoHeight 调整屏幕高度（保持 width）
    autoResizeToVideo = false,

    -- 位置（可选）
    position = Vector3(0, 5, 20),
    -- 或使用默认计算
    defaultDistance = 20,
    defaultHeight = 5,
    rotation = nil,             -- 不填时自动面向 (0, 屏幕高度, 0)

    -- 双面渲染（false = 只有正面显示视频）
    doubleSided = false,

    -- 播放设置
    autoPlay = false,
    loop = false,
    volume = 1.0,
    muted = false,

    -- 边框
    showFrame = true,
    frameWidth = 0.3,
    frameColor = Color(0.1, 0.1, 0.1, 1.0),

    -- 调试（打印尺寸检测信息、警告等）
    debug = false,
})
```

> **videoUrl 支持三种格式**：虚拟路径（如 `"videos/intro.mp4"`）、UUID 引用（如 `"uuid://B_J0gVyL..."`）、HTTPS URL（如 `"https://example.com/video.mp4"`）。虚拟路径和 uuid:// 会被路由到实际地址（本地或远端）；HTTPS URL 直接使用，不经过路由。其他格式尚不支持。

### 控制方法

```lua
-- 播放控制
screen:Play()
screen:Pause()
screen:Stop()
screen:Seek(10.5)          -- 跳转到 10.5 秒

-- 音量控制
screen:SetVolume(0.8)      -- 0.0 - 1.0
screen:SetMuted(true)
screen:SetLoop(true)

-- 状态查询
screen:IsPlaying()         -- boolean
screen:IsReady()           -- boolean
screen:IsMuted()           -- boolean
screen:GetCurrentTime()    -- float（秒）
screen:GetDuration()       -- float（秒）
screen:GetVideoWidth()     -- int
screen:GetVideoHeight()    -- int

-- 位置控制
screen:SetPosition(Vector3(0, 10, 30))
screen:SetRotation(Quaternion(0, 45, 0))
screen:LookAt(targetPosition)  -- 面向目标

-- 调整大小
screen:SetSize(20, 11.25)  -- 宽度, 高度（米）

-- 节点
screen:GetNode()           -- 根节点（含屏幕和边框）
screen:GetScreenNode()     -- 屏幕网格节点

-- 每帧更新（必须调用！）
screen:Update()

-- 销毁
screen:Destroy()
```

### 工具方法

```lua
-- 根据视频宽高比计算屏幕尺寸
local w, h = VideoScreen3D.CalculateScreenSize(16, 1280, 720)
-- 结果: 16, 9（16:9 比例）

local w, h = VideoScreen3D.CalculateScreenSizeByHeight(9, 1280, 720)
-- 结果: 16, 9（根据高度计算宽度）
```

### 材质工厂方法

```lua
-- 创建视频材质（自动配置好所有参数）
local material = VideoScreen3D.CreateVideoMaterial(videoTexture)
-- 自动设置：
--   Technique = DiffUnlit
--   MatDiffColor = (1,1,1,1)

-- 创建无光照纯色材质
local material = VideoScreen3D.CreateUnlitMaterial(Color(0.1, 0.1, 0.1, 1.0))
```

### 手动创建视频材质（不使用 VideoScreen3D）

```lua
-- 如果你需要自己处理视频渲染：
local material = Material:new()
material:SetTechnique(0, cache:GetResource("Technique", "Techniques/DiffUnlit.xml"))
material:SetShaderParameter("MatDiffColor", Variant(Color(1.0, 1.0, 1.0, 1.0)))  -- 必须白色！
material:SetTexture(TU_DIFFUSE, videoPlayer:GetTexture())
```

---

## 💡 最佳实践

### 1. 按实际视频比例调整屏幕

视频就绪后才能拿到实际分辨率：

```lua
local resized = false

function HandleUpdate(eventType, eventData)
    screen:Update()
    if not resized and screen:IsReady() then
        local vw, vh = screen:GetVideoWidth(), screen:GetVideoHeight()
        if vw > 0 and vh > 0 then
            screen:SetSize(VideoScreen3D.CalculateScreenSize(16, vw, vh))  -- 宽 16 米，高按比例
            resized = true
        end
    end
end
```

### 2. 根据地形高度放置屏幕

```lua
-- 获取地形高度
local terrain = scene:GetComponent("Terrain")
local groundHeight = terrain:GetHeight(Vector3(0, 0, 20))

-- 屏幕底部距地面 1 米
local screenHeight = 9
local screenY = groundHeight + 1 + screenHeight / 2

local screen = VideoScreen3D.Create(scene, {
    position = Vector3(0, screenY, 20),
    -- ...
})
```

### 3. 多个屏幕

```lua
local screens = {}

-- 创建多个屏幕
for i = 1, 3 do
    local screen = VideoScreen3D.Create(scene, {
        videoUrl = "video" .. i .. ".mp4",
        position = Vector3((i - 2) * 20, 5, 30),
        videoWidth = 1280,
        videoHeight = 720,
    })
    table.insert(screens, screen)
end

-- 更新所有屏幕
function HandleUpdate()
    for _, screen in ipairs(screens) do
        screen:Update()
    end
end
```

---

## 🔧 调试技巧

```lua
-- 启用调试模式
local screen = VideoScreen3D.Create(scene, {
    debug = true,  -- 打印详细信息
})

-- 手动检查材质
local mat = screen.material_
print("MatDiffColor: " .. mat:GetShaderParameter("MatDiffColor"):GetColor():ToString())

-- 检查纹理
local tex = screen.player_:GetTexture()
print("Texture size: " .. tex:GetWidth() .. "x" .. tex:GetHeight())

-- 检查视频实际尺寸
print("Video size: " .. screen:GetVideoWidth() .. "x" .. screen:GetVideoHeight())
```

---

## ⚠️ 注意事项

1. **平台不支持视频解码时**加载失败（日志 `Failed to load video`），屏幕不显示视频，`screen:IsReady()` 一直为 `false`，游戏应有后备表现
2. **纹理尺寸不必精确匹配视频分辨率** - 引擎会按实际视频尺寸调整纹理；`videoWidth`/`videoHeight` 用于初始纹理分配（必须 > 0）和 `autoResizeToVideo` 的比例
3. **必须每帧调用 `Update()`** - 否则视频画面不会更新
4. **使用无光照材质** - 避免视频颜色受光照影响变暗
5. **注意雾效范围** - 屏幕距离不要超过 `zone.depthFogEnd`

---

## 📁 相关文件

- `urhox-libs/Video/VideoScreen3D.lua` - 视频屏幕组件
- `urhox-libs/Video/VideoPlayer.lua` - 视频播放器 UI Widget

### 示例

| # | 文件 | 说明 |
|---|------|------|
| 19 | `examples/19-video-player-ui.lua` | UI Widget 方式播放视频，支持 UI 叠加 |
| 20 | `examples/20-video-player-nanovg.lua` | NanoVG 裸搓视频渲染，不依赖 UI 库 |
| 21 | `examples/21-video-screen-3d.lua` | 3D 场景 IMAX 视频屏幕 |


