# UrhoX Lua 引擎文档目录

本目录是 engine-docs 的完整目录：每个文件只列一次，按领域分组，行尾写它能回答的问题。先在这里定位，再只打开需要的文件。

类和方法签名不在 markdown 里，直接查工作区的 `.emmylua/<类名>.d.lua`（类名清单见 [api/index.md](api/index.md)）。引擎高层库（UI、Camera、GameHUD、Lobby 等）源码在 `urhox-libs/`。

---

## Lua 与绑定

| 文件 | 回答什么 |
|------|---------|
| [lua-scripting-guide.md](lua-scripting-guide.md) | Lua 绑定细节：eventData 访问、SendEvent、NanoVG API 映射、Vector 值语义、局部 Scene 生命周期、Unicode 转义、LSP 误报；运行/编译报错速查 |
| [gotchas/index.md](gotchas/index.md) | 已验证陷阱总表：物理、相机、节点、Lua 绑定、云服务 |
| [gotchas/physics.md](gotchas/physics.md) | Rolling Friction 与圆柱不兼容、Collision Margin 过大等物理坑 |
| [gotchas/camera.md](gotchas/camera.md) | orthoSize 是全高度、正交屏幕到世界坐标转换与缩放补偿 |
| [api/index.md](api/index.md) | 按模块列出所有绑定类，定位该看哪个 `.d.lua` |
| [api/nanovg.md](api/nanovg.md) | NanoVG 的 Lua 绑定与 C API 的差异：出参改返回值、未绑定的函数、图片来源、UrhoX 扩展 |
| [api/globals.md](api/globals.md) | 全局对象（cache/input/...）、全局函数、云服务与 SDK 全局、`ui` 已废弃 |
| [api/enums.md](api/enums.md) | 枚举与常量怎么用（按名字用，别用数值）：按键、鼠标、碰撞、声音类型、日志级别 |
| [api/core.md](api/core.md) | 创建场景、Node 增删查与变换、启用/禁用、标签与变量、Component 创建与获取、LOCAL 节点 |
| [api/math.md](api/math.md) | Vector2/Vector3 是 Lua 原生值类型（改完要写回）、Quaternion/Color、全局数学函数与 `M_PI` 等常量 |
| [recipes/procedural-lua-headless.md](recipes/procedural-lua-headless.md) | 用引擎跑一段脚本然后退出：离线生成、批处理脚本怎么写 |

## UI 与 2D 绘制

| 文件 | 回答什么 |
|------|---------|
| [recipes/ui.md](recipes/ui.md) | 游戏 UI 权威指南（urhox-libs/UI：Yoga Flexbox + NanoVG，40+ 控件、布局、主题、HUD、弹窗） |
| [recipes/ui-widgets.md](recipes/ui-widgets.md) | 控件参考：每个控件的属性、回调、方法（Button、TextField、Slider、ScrollView、Spine、SVG…） |
| [recipes/custom-lobby.md](recipes/custom-lobby.md) | 自定义大厅：模板换皮或完全自建，大厅 UI、房间、匹配入口 |
| [recipes/nanovg_bloom_glow_guide.md](recipes/nanovg_bloom_glow_guide.md) | 在 NanoVG 中模拟 Bloom/发光特效 |
| [recipes/scene-to-nanovg.md](recipes/scene-to-nanovg.md) | 在界面中显示 3D 场景预览（nvgCreateVideo、角色预览、背包模型） |

## 3D 场景与渲染

| 文件 | 回答什么 |
|------|---------|
| [api/graphics.md](api/graphics.md) | 图形类速查、ComputeDispatch 入口、AnimatedModel 骨骼挂点；相机和灯光用法请看下面的 recipes |
| [recipes/camera.md](recipes/camera.md) | 相机选型：第一/第三人称、ThirdPersonCamera 库、俯视/正交、相机陷阱 |
| [recipes/rendering.md](recipes/rendering.md) | 渲染配置：灯光组预设、雾、天空盒/天空球、后效开关、点光/追光 |
| [recipes/lights-and-shadows.md](recipes/lights-and-shadows.md) | 灯光类型与亮度、级联阴影、局部光阴影、时域阴影、灯光数量预算 |
| [recipes/sky-and-environment-lighting.md](recipes/sky-and-environment-lighting.md) | 动态天空：ProceduralSky、SkyLightCapture 环境光跟随天空、自写 sky shader |
| [recipes/surface-shader-addons/cloud.md](recipes/surface-shader-addons/cloud.md) | 体积云：SkyAtmosphere + VolumetricCloud 最小场景、`shader_type cloud` 自定义云材质；需桌面图形和 compute，移动前向不画云 |
| [recipes/volumetric-fog.md](recipes/volumetric-fog.md) | 体积雾与体积光：光柱、丁达尔、灯光光晕、LocalFogVolume |
| [recipes/grass.md](recipes/grass.md) | 草地 GrassField：GPU 生成的风吹草叶、草簇、踩踏互动、地形密度图 |
| [recipes/post-processing.md](recipes/post-processing.md) | 后处理：SSR/SSGI/GTAO/运动模糊/泛光/色调映射/自动曝光/景深 |
| [recipes/deferred-rendering.md](recipes/deferred-rendering.md) | 延迟渲染何时用、怎么开、管线选择、各平台限制、GBuffer 后处理入口 |
| [recipes/deferred-scene-weather-lighting.md](recipes/deferred-scene-weather-lighting.md) | 昼夜循环、晴雨天气、闪电、湿地面、打光规范、大面积水面（配套 examples/30-pelican-bike） |
| [recipes/materials.md](recipes/materials.md) | 材质列表与参数、预制材质怎么选 |
| [recipes/built-in-models.md](recipes/built-in-models.md) | 内置基础模型（Box/Sphere/Plane 等）的精确尺寸，长度单位为米 |
| [recipes/procedural-geometry.md](recipes/procedural-geometry.md) | three.js 风格程序化几何体（BoxGeometry/ExtrudeGeometry/...），生成 Model 或填充 CustomGeometry |
| [recipes/surface-shader.md](recipes/surface-shader.md) | 自定义 Surface Shader：材质 XML、透明、PBR、卡通、描边、顶点动画、实例化、uniform |
| [recipes/surface-shader-addons/gbuffer-postprocess.md](recipes/surface-shader-addons/gbuffer-postprocess.md) | 延迟表面后处理（gbuffer_postprocess）：光照前改写当前像素 GBuffer |
| [recipes/surface-shader-addons/compute.md](recipes/surface-shader-addons/compute.md) | GPU 计算 shader_type compute：ComputeDispatch、ComputeBuffer、异步回读 |
| [recipes/tile-terrain-guide.md](recipes/tile-terrain-guide.md) | 瓦片地形程序化生成与加载（仅托管沙箱可用） |

## 物理与角色

| 文件 | 回答什么 |
|------|---------|
| [api/physics.md](api/physics.md) | 3D 物理类清单（RigidBody/CollisionShape/Constraint/RaycastVehicle 等）；陷阱见 gotchas/physics.md |
| [api/physics-2d.md](api/physics-2d.md) | Box2D 类清单（RigidBody2D/CollisionShape2D/各类约束） |
| [recipes/voxel-physics.md](recipes/voxel-physics.md) | 体素物理：爆炸挖掘、碎块、浮力、体素角色、抓取、铰链、载具（Teardown 风格） |
| [recipes/voxel-networking.md](recipes/voxel-networking.md) | 体素联网：服务端权威、资源预热、Ready、两域色板、晚加入与重连 |

## 动画

| 文件 | 回答什么 |
|------|---------|
| [recipes/state-machine.md](recipes/state-machine.md) | 动画状态机：Pose Graph、BlendSpace、AimOffset、Root Motion、后处理骨骼挂点；模板见 `recipes/templates/fsm/` |
| [recipes/kawaii-physics.md](recipes/kawaii-physics.md) | 次级骨骼运动（预览版，也叫弹性骨骼、骨骼物理）：头发、尾巴、裙摆、胸臀辅助骨骼；模拟空间、碰撞与参数曲线 |
| [recipes/shared-skeleton-animation.md](recipes/shared-skeleton-animation.md) | 多个体型共享一套动画、BlendSpace 和 FSM（同名同层级骨骼） |
| [recipes/templates/fsm/StandardLocomotion_Template.fsm](recipes/templates/fsm/StandardLocomotion_Template.fsm) | 标准移动状态机模板 |
| [recipes/templates/fsm/MovementBlendSpace1D_Template.blendspace](recipes/templates/fsm/MovementBlendSpace1D_Template.blendspace) | 一维速度混合空间模板 |
| [recipes/templates/fsm/MovementBlendSpace2D_Polar_Template.blendspace](recipes/templates/fsm/MovementBlendSpace2D_Polar_Template.blendspace) | 二维极坐标移动混合空间模板 |

## 音频与视频

| 文件 | 回答什么 |
|------|---------|
| [api/audio.md](api/audio.md) | 播放音效、改 pitch（frequency 是绝对 Hz 不是倍率）、复用 SoundSource |
| [recipes/video.md](recipes/video.md) | 视频播放：Video.VideoPlayer 控件的 Props/回调/控制方法、自定义视频控件、选择播放方式 |
| [recipes/video-screen-3d.md](recipes/video-screen-3d.md) | 3D 世界里的视频屏幕（IMAX 效果、材质贴视频） |

## 输入

| 文件 | 回答什么 |
|------|---------|
| [api/input.md](api/input.md) | 鼠标模式（锁定/相对/自由）何时设置、典型场景、Web 平台 Pointer Lock 限制 |
| [recipes/input-controls.md](recipes/input-controls.md) | 跨平台输入：GameHUD 虚拟摇杆、触摸视角、PC 键鼠、加速度计、输入架构 |

## 联网与云

| 文件 | 回答什么 |
|------|---------|
| [recipes/network-game-guide.md](recipes/network-game-guide.md) | 联网游戏：服务端/客户端架构、节点复制与 Node Vars、远程事件、输入同步、兴趣管理、连接与会话生命周期、返回大厅 |
| [api/network.md](api/network.md) | 网络类清单（Network/Connection/NetworkPriority/HttpClient） |
| [recipes/client-cloud-score.md](recipes/client-cloud-score.md) | 客户端云变量 clientCloud 与排行榜（单机/客户端专用） |
| [recipes/server-cloud-score.md](recipes/server-cloud-score.md) | 服务端云变量 serverCloud：联网游戏服务器存取玩家数据与排行榜 |
| [recipes/scene-cloud-save.md](recipes/scene-cloud-save.md) | 场景云存档与读档：个人/世界存档、体素进度、场景替换 |
| [recipes/server-time.md](recipes/server-time.md) | 权威服务器时间 common.get_server_time：限时活动、冷却、防改系统时间 |
| [recipes/http.md](recipes/http.md) | HTTP/HTTPS 异步请求（全局 http）：访问第三方 API |
| [recipes/text-moderation.md](recipes/text-moderation.md) | 客户端文本审核 CheckText：聊天、昵称等玩家输入的敏感词检查 |

## 存储与数据

| 文件 | 回答什么 |
|------|---------|
| [recipes/file-storage.md](recipes/file-storage.md) | 本地文件存档：目录隔离、读写路径（云端存档另见 client-cloud-score） |
| [recipes/json.md](recipes/json.md) | JSON 编解码：内置 cjson（无需 require） |

## 资源与构建

| 文件 | 回答什么 |
|------|---------|
| [recipes/preload-and-build-refs.md](recipes/preload-and-build-refs.md) | resources.json 的构建引用策略、预下载、资源裁剪、Could not find resource 排查 |
| [recipes/download-while-playing.md](recipes/download-while-playing.md) | 边玩边下（DWP）：占位与热替换、手动下载 API、进度监听 |
| [recipes/i18n-translation.md](recipes/i18n-translation.md) | 多语言文本翻译：翻译键提取、构建替换、运行时切换语言 |
| [recipes/i18n-resource.md](recipes/i18n-resource.md) | 多语言资源变体：按语言替换图片/音频等媒体资源 |

## 平台与 SDK

| 文件 | 回答什么 |
|------|---------|
| [recipes/sdk.md](recipes/sdk.md) | 全局 sdk：激励视频广告、设备震动、退出胶囊、TapDB 埋点、成就 |
