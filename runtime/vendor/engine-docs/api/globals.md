# 全局对象、函数与常量

以下全局无需声明或 `require`，类型定义见 `.emmylua/` 对应 `.d.lua` 底部（如 `Audio.d.lua` 声明 `audio`）。

## 引擎子系统全局对象

| 全局 | 类型 | 说明 |
|------|------|------|
| `cache` | ResourceCache | 资源加载 `cache:GetResource(type, path)` |
| `graphics` / `renderer` | Graphics / Renderer | 渲染设置、视口 |
| `input` | Input | 键盘/鼠标/触摸，见 [input.md](input.md) |
| `audio` | Audio | 音频主控，见 [audio.md](audio.md) |
| `engine` | Engine | 生命周期、退出 |
| `time` | Time | 帧时间 |
| `network` | Network | 联网，见 [network.md](network.md) |
| `fileSystem` | FileSystem | 文件系统 |
| `localization` | Localization | 多语言 |
| `log` | Log | 日志 |
| `console` / `debugHud` | Console / DebugHud | 调试控制台与调试 HUD |
| `context` | Context | 对象工厂 |
| `http` | HttpManager | HTTP 请求，见 [recipes/http.md](../recipes/http.md) |
| `database` | Database | 数据库访问 |
| `sceneArchive` | SceneArchive | 场景存档 |
| `environmentBakeCache` | EnvironmentBakeCache | 环境光烘焙缓存 |
| `runtimeDebugger` | RuntimeDebugger | 运行时调试器 |
| `ui` | UI | **已废弃**：原生 Urho3D UI 根，不要用于游戏界面。游戏 UI 一律使用 `urhox-libs/UI`，见 [recipes/ui.md](../recipes/ui.md) |

## 平台与云服务全局

| 全局 | 说明 | 文档 |
|------|------|------|
| `sdk` | 广告、震动、成就、TapDB 等平台接口 | [recipes/sdk.md](../recipes/sdk.md) |
| `clientCloud` / `clientScore` | 客户端云变量与排行榜 | [recipes/client-cloud-score.md](../recipes/client-cloud-score.md) |
| `serverCloud` | 服务端云变量 | [recipes/server-cloud-score.md](../recipes/server-cloud-score.md) |
| `common` | 云服务公共模块（含 `common.get_server_time`） | [recipes/server-time.md](../recipes/server-time.md) |
| `score` | 排行榜常量（如 `score.readonly_map`） | `.emmylua/Score.d.lua` |
| `cjson` | JSON 编解码（内置，无需 `require`） | [recipes/json.md](../recipes/json.md) |

## 全局函数

- 事件：`SubscribeToEvent([sender,] eventName, handler)`、`UnsubscribeFromEvent`、`UnsubscribeFromAllEvents`、`SendEvent(eventName, data)`、`HasSubscribedToEvent`
- 全局变量：`SetGlobalVar(key, value)` / `GetGlobalVar(key)`
- 运行模式：`IsServerMode()` / `IsClientMode()` / `IsNetworkMode()` / `GetRuntimeMode()`
- 平台：`GetPlatform()`、`GetNativePlatform()`、`GetSafeAreaInsets(calcScale?)`、`GetArguments()`、`GetUserNickname(options)`
- 单例取得函数：`GetCache()`、`GetGraphics()`、`GetInput()`、`GetUI()`、`GetHttp()`、`GetTime()` 等，与上表全局等价
- 数学与随机：`Lerp`、`Clamp`、`Random`、`RandomInt`、`SmoothStep`、`Sqrt` 等，见 [math.md](math.md)
- 字符串/路径：`ToString`、`ToVector3`、`GetFileName`、`GetExtension`、`GetParentPath`、`AddTrailingSlash` 等
- 程序化几何体：`BoxGeometry`、`SphereGeometry` 等 three.js 风格构造函数，见 [recipes/procedural-geometry.md](../recipes/procedural-geometry.md)
- NanoVG：`nvgBeginPath`、`nvgFill` 等，见 `.emmylua/NanoVG.d.lua` 与 [recipes/ui.md](../recipes/ui.md)

枚举与常量见 [enums.md](enums.md)（`SOUND_*`、`LOG_*` 等）；`M_PI`、`M_DEGTORAD` 等见 [math.md](math.md)；碰撞层 `CollisionLayer*` / `CollisionMask*` 见 `.emmylua/CollisionLayer.d.lua`。
