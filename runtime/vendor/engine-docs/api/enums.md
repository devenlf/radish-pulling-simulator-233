# 常用枚举（Enumerations）

游戏代码里**一律写常量名，不要写数字**。

> 运行时的枚举值**不是从 0 开始的顺序编号**，例如 `MOUSEB_LEFT` 是 `1`、`KEY_A` 是 `97`；`.emmylua/` 里只声明常量名，不写数值。按数字比较会静默出错。

本页只列游戏代码常用的枚举。完整集合用 LSP 补全，或在 `.emmylua/` 里按前缀搜索，例如：

```bash
grep -h '^KEY_' .emmylua/*.d.lua
```

## 输入

| 用途 | 常量 | 说明 |
|------|------|------|
| 键盘按键 | `KEY_A`…`KEY_Z`、`KEY_0`…`KEY_9`、`KEY_SPACE`、`KEY_RETURN`、`KEY_ESCAPE`、`KEY_TAB`、`KEY_BACKSPACE`、`KEY_UP`/`KEY_DOWN`/`KEY_LEFT`/`KEY_RIGHT`、`KEY_LSHIFT`/`KEY_RSHIFT`、`KEY_LCTRL`/`KEY_RCTRL`、`KEY_F1`…`KEY_F12`、`KEY_KP_0`… | `input:GetKeyDown(KEY_W)` / `GetKeyPress` / `GetKeyRelease`；`KeyDown` 事件的 `eventData["Key"]:GetInt()` |
| 物理键位 | `SCANCODE_*` | 与键盘布局无关，配合 `input:GetScancodeDown()` 使用 |
| 鼠标按键 | `MOUSEB_LEFT`、`MOUSEB_MIDDLE`、`MOUSEB_RIGHT` | 位掩码（运行时为 1/2/4），**不要用 0 代替左键**；`input:GetMouseButtonDown(MOUSEB_LEFT)`、事件字段 `Button` |
| 鼠标模式 | `MM_ABSOLUTE`、`MM_RELATIVE`、`MM_WRAP`、`MM_FREE` | `input.mouseMode`；用法见 [input.md](input.md) |
| 修饰键 | `QUAL_SHIFT`、`QUAL_CTRL`、`QUAL_ALT`、`QUAL_ANY` | 位掩码；`input:GetQualifierDown(QUAL_SHIFT)` |
| 手柄 | `CONTROLLER_BUTTON_*`、`CONTROLLER_AXIS_*`、`HAT_*` | 通过 `JoystickState` 读取 |

事件里的 `Buttons`、`Qualifiers` 字段是按位组合的掩码，判断某一位用 `buttons & MOUSEB_LEFT ~= 0`。

```lua
if button == MOUSEB_LEFT then ... end           -- ✅
if input:GetKeyPress(KEY_ESCAPE) then ... end   -- ✅
if button == 0 then ... end                      -- ❌ MOUSEB_LEFT 运行时不是 0
```

## 场景与节点

| 用途 | 常量 | 说明 |
|------|------|------|
| 变换空间 | `TS_LOCAL`、`TS_PARENT`、`TS_WORLD` | `Translate` / `Rotate` / `Yaw` / `Pitch` / `Roll` 默认 `TS_LOCAL`；`LookAt` 默认 `TS_WORLD` |
| 创建模式 | `REPLICATED`、`LOCAL` | `CreateChild` / `CreateComponent` 的 `mode`；联网时 `LOCAL` 只存在于本端 |
| 自动删除 | `REMOVE_DISABLED`、`REMOVE_COMPONENT`、`REMOVE_NODE` | 例如 `SoundSource:SetAutoRemoveMode(REMOVE_NODE)`：播完删除节点 |
| 属性动画循环 | `WM_LOOP`、`WM_ONCE`、`WM_CLAMP` | `ValueAnimation` / `ObjectAnimation` |
| 骨骼动画混合 | `ABM_LERP`、`ABM_ADDITIVE` | `AnimationState:SetBlendMode()` |

## 物理

| 用途 | 常量 | 说明 |
|------|------|------|
| 3D 刚体类型 | **无枚举** | 静态：`mass = 0`（默认）；动态：`mass > 0`；运动学：`SetKinematic(true)`；触发器：`SetTrigger(true)` |
| 2D 刚体类型 | `BT_STATIC`、`BT_KINEMATIC`、`BT_DYNAMIC` | **仅 `RigidBody2D`**（`body.bodyType`），3D `RigidBody` 没有 `bodyType` |
| 碰撞事件模式 | `COLLISION_NEVER`、`COLLISION_ACTIVE`（默认）、`COLLISION_ALWAYS` | `RigidBody:SetCollisionEventMode()` |
| 碰撞形状 | `SHAPE_BOX`、`SHAPE_SPHERE`、`SHAPE_CAPSULE`、`SHAPE_CYLINDER`、`SHAPE_CONVEXHULL`、`SHAPE_TRIANGLEMESH`… | 通常直接调 `shape:SetBox()` / `SetSphere()` / `SetCapsule()`，不必手写枚举 |

## 渲染

| 用途 | 常量 | 说明 |
|------|------|------|
| 灯光类型 | `LIGHT_DIRECTIONAL`、`LIGHT_POINT`、`LIGHT_SPOT`、`LIGHT_RECT` | `light.lightType`；用法见 [lights-and-shadows.md](../recipes/lights-and-shadows.md) |
| 图元类型 | `TRIANGLE_LIST`、`TRIANGLE_STRIP`、`TRIANGLE_FAN`、`LINE_LIST`、`LINE_STRIP`、`POINT_LIST` | `CustomGeometry:BeginGeometry(index, type)` |
| 混合模式 | `BLEND_REPLACE`、`BLEND_ALPHA`、`BLEND_ADD`、`BLEND_MULTIPLY`、`BLEND_ADDALPHA`、`BLEND_PREMULALPHA`、`BLEND_SUBTRACT`… | `Pass:SetBlendMode()`、`StaticSprite2D.blendMode` |
| 剔除 / 填充 | `CULL_NONE`、`CULL_CCW`、`CULL_CW`；`FILL_SOLID`、`FILL_WIREFRAME`、`FILL_POINT` | `Material:SetCullMode()` / `SetFillMode()` |
| 纹理过滤 / 寻址 | `FILTER_NEAREST`（像素风）、`FILTER_BILINEAR`、`FILTER_TRILINEAR`、`FILTER_ANISOTROPIC`；`ADDRESS_WRAP`、`ADDRESS_CLAMP`、`ADDRESS_MIRROR` + `COORD_U`/`COORD_V` | `Texture:SetFilterMode()`、`Texture:SetAddressMode(coord, mode)` |
| 纹理单元 | `TU_DIFFUSE`、`TU_NORMAL`、`TU_SPECULAR`、`TU_EMISSIVE`、`TU_ENVIRONMENT` | `Material:SetTexture(unit, texture)` |
| 朝向相机 | `FC_NONE`、`FC_ROTATE_XYZ`、`FC_ROTATE_Y`、`FC_LOOKAT_XYZ`、`FC_LOOKAT_Y`… | `BillboardSet` / `Text3D` 的 `faceCameraMode` |
| 射线精度 | `RAY_AABB`、`RAY_OBB`、`RAY_TRIANGLE`、`RAY_TRIANGLE_UV` | `Octree:Raycast(ray, level, maxDistance, drawableFlags)`，`drawableFlags` 用 `DRAWABLE_GEOMETRY` 等 |
| Zone 环境 | `AMBIENT_COLOR`、`AMBIENT_SKYBOX`、`AMBIENT_PREBAKED`；`TONEMAP_MODE_*`；`BLOOM_MODE_*` | 用法见 [rendering.md](../recipes/rendering.md) 与 [post-processing.md](../recipes/post-processing.md) |
| NanoVG | `NVG_ALIGN_LEFT`/`CENTER`/`RIGHT`/`CENTER_VISUAL`、`NVG_ALIGN_TOP`/`MIDDLE`/`BOTTOM`/`BASELINE`、`NVG_IMAGE_*`、`NVG_HOLE` | 水平与垂直对齐相加组合：`nvgTextAlign(nvg, NVG_ALIGN_CENTER + NVG_ALIGN_MIDDLE)` |

## 其他

| 用途 | 常量 | 说明 |
|------|------|------|
| 声音类型（字符串常量） | `SOUND_EFFECT`、`SOUND_MUSIC`、`SOUND_AMBIENT`、`SOUND_VOICE`、`SOUND_MASTER` | `source.soundType`、`audio:SetMasterGain(SOUND_MUSIC, 0.5)` |
| 日志级别 | `LOG_DEBUG`、`LOG_INFO`、`LOG_WARNING`、`LOG_ERROR` | `log:Write(LOG_WARNING, "...")` |
| HTTP 方法 | `HTTP_GET`、`HTTP_POST`、`HTTP_PUT`、`HTTP_DELETE`、`HTTP_PATCH` | 见 [http.md](../recipes/http.md) |
| 下载状态 | `DOWNLOAD_PENDING`、`DOWNLOAD_DOWNLOADING`、`DOWNLOAD_COMPLETED`、`DOWNLOAD_FAILED`、`DOWNLOAD_CANCELLED` | 见 [download-while-playing.md](../recipes/download-while-playing.md) |
| 视频状态 | `VIDEO_STOPPED`、`VIDEO_PLAYING`、`VIDEO_PAUSED`、`VIDEO_ENDED`、`VIDEO_LOAD_*` | `VideoPlayer`；见 [video.md](../recipes/video.md) |
