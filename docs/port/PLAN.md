# 拔萝卜模拟器 → 233 乐园 H5 移植计划与进度

> 上下文被压缩后从这里续做。规则见 `工作区 MIGRATION-BRIEF.md`。
> 原版（只读）：`工作区 拔萝卜模拟器/TapTap/原版`（HEAD d7beee2）。本工程：`工作区 拔萝卜模拟器/233`。
> 端口段 18200–18299。Cocos 构建前必须拿 `工作区 .locks/cocos-build` 锁。严禁上传/创建/提交/授权。

## 已定

- 做法同 fish-pond-233：原样跑原版 Lua（Lua 5.4.5 wasm + UrhoX shim + Cocos 3.8.8 宿主）。
- 只接 233 激励视频（revenueTypes [2]）；新建游戏、原创；横屏。
- 上架素材复用 TapTap（`.project/project.json`）；icon_url 疑似填错（与牛排相同），需核对。
- 物理：Bullet 2.86（Urho3D 1.8 同版本）单独编 wasm（`runtime/physics/`，后台子任务在做），
  宿主 `assets/scripts/host/PhysicsHost.ts`，Lua 组件语义在 `runtime/shim/scene/physics.lua`（已写，待对宿主签名）。
- 碰撞层常量按原版实机日志（`交付/运行测试.txt`）：Static=1、Character=4、Kinematic=128、CollisionMaskKinematic=65467。
- KCC 重力 = PhysicsWorld 重力 × gravityFactor（UrhoX 文档）；CharacterComponent 引擎实现未公开，按文档行为实现，
  空中操控默认全量（airControlFactor=1），起跳锁存到下一物理步。
- 排行榜：233 无云 → `cloud=nil`，排行榜页只显示本机最佳 + “233 版暂不提供全服排行榜”；去掉昵称输入/保存昵称/刷新
  （因此无玩家文本输入 → 敏感词 skill 记 not-needed，报告里说明）。
- GameAlgo：MonitoringConfig 补丁 `enabled=false` 并清空 baseUrl/gameKey；`sdk/` 不打包。
- 广告：`RewardAds:supported()`（sdk:IsRewardVideoAdSupported）为假时隐藏主页/暂停/HUD“丰收福利/福利”入口、
  升级页看广告行；纯 Lua 规则测试（sdk=nil）与 testMode 视为支持。补丁全部在 `runtime/lua-patches/radish-233.mjs`。

## 进度

| 步骤 | 状态 |
|---|---|
| 1 复制 fish-pond-233 起工程（排除生成物，.cache 软链 emsdk/urho3d-src/venv/bin） | 完成 |
| 2 `233 check`、`skill sync iaa` 并读 SKILL.md | 完成 |
| 3 改名/新 uuid/原版路径（build.mjs、pack-lua、tools/port、assets/config、Boot、DomUi、Engine） | 完成 |
| 4 清单：可达 Lua、引擎 API 缺口、资源 | 完成（docs/port/inventory.*） |
| 5 物理：Bullet 2.86.1 wasm（`runtime/physics`）+ `PhysicsHost.ts` + `shim/scene/physics.lua` | 完成；宿主返回多值（不是表），已对齐 |
| 6 其他缺口：CascadeParameters、StaticModelGroup、ProceduralSky（`effects/radish-sky` + 宿主 sky 对象）、Pyramid 内置模型、材质 `<surfacetexture>` | 完成 |
| 7 GameAlgo 关闭、排行榜本机化、去昵称输入、广告入口隐藏（lua-patches） | 完成；原版 tests/*.lua 打补丁后与基准一致（11 过 5 败，同原版） |
| 8 资源管线（audio wav、Shaders/BLGL、MiSans-Bold 别名+合成粗体、排除不用的高模、去 UI Examples） | 完成（126 个在用文件） |
| 9 构建、浏览器验证（核心循环/广告 Mock/性能/原版引擎内验收）、静态模型 GPU instancing | 完成 |
| 10 store-assets、publish.json、README、skill 记录（offer iaa / sensitive not-needed） | 完成 |
| 11 最终构建 → bundle-pack/check → 兼容复查 → `233 preview` 小屏/常见尺寸 | 完成，见下方「交付」 |

## 验证（2026-12-05）

- `tools/browser/scenarios/play.mjs`（844×390@3、触摸、Android Chrome 80 UA）：开始→教程→摇杆走动→按键拔取→出售→
  升级页→暂停/设置→保存后刷新金币仍在；音频上下文 running、背景声在播、拔取音效触发。全部 PASS。
- `ads.mjs`：33/33 PASS。classic_supply / boom_boost / boom_supply / 升级页（classic_coins、boom_boost）各测完成发奖、
  取消不发奖并提示、失败不发奖并提示；连点只发一次请求；boom 领后 45 秒冷却；isAdSupport data 0 时主页/HUD/暂停/升级页无广告入口。
  经典模式丰收福利页本来就只有“狂热”（原版设计），classic_coins 在升级页。
- `perf.mjs --gpu`（M 系 Mac）：密集田地 1800 根可见，60 fps；draw call 1386 → 16（静态模型走 GPU instancing 后）。
  SwiftShader 软件渲染约 15–20 fps，只作对错参考。
- `acceptance.mjs`：原版引擎内验收脚本在浏览器跑，结果与说明见 `docs/port/acceptance-baseline.md`。

## 已知差异（对照原版）

- 排行榜只显示本机最佳；无昵称输入（原版 progression_acceptance 第 147 行的“保存昵称”步骤因此不适用）。
- 不打包 4 个游戏从不实例化的高模（M01_carrot、M16_oak、M18_grass 高模、M19_oak 高模；游戏用 _low 版本），
  原版 acceptance.lua 第 161 行“Tripo resource must load”逐个加载 Assets 表因此失败，属预期。
- 角色站在地形三角网格上脚底 y=0.04（Urho3D/Bullet 默认 margin 0.04）；原版 11-01 运行日志为 0.0。高 4 cm，不影响玩法。
- MiSans-Bold 原版缺文件：用 Regular + 合成粗体。
- 动态刚体按运动学处理（游戏里唯一的带质量刚体是玩家，线/角因子为 0）。

## 交付（2026-12-05，只打包，未上传）

- ZIP：`build/233/game-20261205-092015.zip`，4,345,180 字节，MD5 `b1c32d7ff4f92c4f6d245db932870bba`（98 个文件）。
  最终构建 `BUILD_EXIT=0`（拿锁构建）；构建后 play.mjs 全过、ads.mjs 33/33。
- `233 bundle-check`：`bundle=ok`、`bundle-engine=h5`（只查 ZIP 结构）。
- 兼容复查（解包后逐个查产物）：12 个 JS + index.html 内联脚本按 chrome80/safari15 降级前后输出一致（无高于基线的语法）；
  3 个 wasm（luavm、bullet、yoga）只用 sign-ext / nontrapping-fptoint，无 SIMD/异常/BigInt；无 sourcemap；路径全 ASCII；
  CSS 无 gap/inset/aspect-ratio；OffscreenCanvas、FinalizationRegistry 都有特性检测回退；外部脚本只有 233 广告 SDK。
- `233 preview --orientation landscape --port 18210` + `tools/browser/preview-check.mjs`：320 小屏边界（568×320）、Redmi 9A（800×360）、
  Redmi Note 13（873×393）、iPhone 14 Pro（852×393），主页/HUD/暂停/升级/福利/设置/排行榜截图里按钮和文字都在左右 47、下 21
  检查带以内；预览页报告 0 控件 / 0 文字 / 无横向溢出。截图 `.cache/browser/preview/`。
- `233 skill offer status new` = iaa；`skill sensitive status new` = not-needed（已记录）。
- 注意：bundle-pack 生成的 ZIP 条目权限位为 0（`?---------`，工具行为），本机解包要 `chmod -R u+r` 才能读，不影响上传。
- 待用户确认后由主会话执行：game/create → upload-build/publish（H5 需 `--compatibility-reviewed`）。

## 记录

- 无头：`sh tools/port/headless.sh [帧数] [driver.lua]`。headless 跳过 shim.nanovg/yoga 用 stub2d；
  只报 `Fonts/MiSans-Bold.ttf` 缺失（无头直接读原版资源，没有别名；浏览器构建有别名）。
- 原版 tests 基准：11 过 5 败（原版自身就败：inventory_ads、monitoring、performance2_spec、progression、start_flow），
  见 docs/port/lua-test-baseline.md；`python3 -I tools/port/patched_specs.py` 逐条“same”。
- fish-pond-233 的 `runtime/lua-patches/ads-availability.mjs` 是鱼塘专用，已移出本工程。
- **事故**：物理子任务第一次编 Bullet 时，经 `.cache/emsdk` 软链清空并重建了 `fish-pond-233/.cache/emsdk/.../emscripten/cache`
  （只读目录的工具缓存，非源码）。已在 `runtime/physics/build.sh`、`runtime/vm/build.sh` 设 `EM_CACHE=$ROOT/.cache/emcache`；
  fish-pond-233 下次构建会重建一次缓存。Python 一律 `PYTHONDONTWRITEBYTECODE=1`（venv 也是软链）。
- TapTap `icon_url`（ef4719…）是通用手柄占位图，不是萝卜；`交付/发布素材_2026-11-02/04_游戏图标/` 有原版自己的两版图标
  （带标题 / 无标题）。截图与宣传图的 md5 与 TapTap 图片 ID 一致（即上传原件），直接用原件。
- 浏览器调试：`window.cc` 可用；启动组件 `RadishGame` 的 `.engine.vm.doString(code)` 执行 Lua；`CarrotGame` 是全局测试接口。

## 2026-12-05 第二轮：去掉排行榜 + 激励视频按 233 IAA 规范复核

- 排行榜（233 无接口，用户要求直接去掉）：`runtime/lua-patches/radish-233.mjs` 删除主页标题栏、暂停菜单、HUD 顶栏的“排行榜”按钮，
  删除排行榜页（ProgressView.ranks）与 main.lua 的榜单创建/同步/改名逻辑，`Game/Leaderboard.lua` 不再打包；暂停菜单按钮数为奇数时最后一个占满整行；
  “独立排行”“昵称…保留”“不增加排行榜出售数量”等文案改写。游戏内已无玩家文字输入。
- 广告：所有入口写明“观看激励视频 · 领 N 金币 / 开启60秒狂热 / 领取××补给 / 免费扩容”；去掉 Lua 侧 180 秒 deadline（宿主 Ads.ts 判定）；
  未发奖提示按宿主结果区分“激励视频未看完”/“暂不可用”；播放期间静音；不支持时隐藏主页/暂停/HUD/升级页入口。
  `platform/Ads.ts`：关闭/跳过后 1.5 秒宽限收迟到的 status 4；开始播放后上限 10 分钟；重复回调只发一次。
- 验证（`.cache/final/`）：unit 全过；patched_specs 全过（含 reward_ads_233_spec 4 场景，原版 tests 基准不变）；play 7/7；ads 90/90
  （各点位完成/关闭/跳过/失败、连点只发一次、刷新不丢不重、45 秒冷却、40 秒后 completed、时钟 +300 秒仍发奖、不支持时全部隐藏）。
  `ads.mjs` 爆爽升级页用例先把金币清零（原版规则：金币不够才显示看广告行）。
- 新包 `build/233/game-20261205-191931.zip`（4340806 B，md5 4254174d…），bundle=ok。未上传；publish.json 旧版备份 `.233-agent/publish.before-noranking.json`。

## 2026-12-06：与 Maker 原版逐屏验收（功能/样式/蒙层/按钮）

- 基准：本机 Maker 官方原生 Runtime（~/.taptap-maker/runtime）跑原版副本（工作区 .acceptance/<游戏>-maker，原版目录未动），
  同一份 Lua 驱动（工作区 .acceptance/drivers/*.lua）在原版与 233 版走同样界面序列逐屏截图，对比图在 工作区 .acceptance/compare/。
  注意：本机 Runtime 的 Res/Fonts/MiSans-Regular.ttf 是 Maker 从 macOS 拷的 Arial Unicode MS 兜底，真机用 engine-res 的真 MiSans。
- 蒙层：233 版宿主强制安全区，原版放在 UI.SafeAreaView 里的全屏蒙层只盖到安全区、四周露出未压暗画面。
  新增 runtime/shim/fullbleed.lua：铺满安全区的底色画到整个视口（只改绘制，不改布局/点击），蒙层恢复全屏。
- 字体：runtime/vendor/Fonts/MiSans-Regular.ttf 原先误放的是 Noto Sans SC Thin（偏细）。换成官方 engine-res 1.34.10 的真 MiSans，
  并加 Twemoji Mozilla 作缺字回退（原生引擎即如此：MiSans 没有 ▶ 等字符，原版“▶ 看广告”显示为彩色图标）。
  tools/assets/config.mjs font.fallbacks、build-gamedata.mjs 子集化回退字体；nvg 的 types/NvgHost/NvgContext + Engine.ts 默认回退。
  旧字体备份 .cache/old-fonts/。按字体名合成粗体的尝试已撤销（原生不对共用 TTF 的 "-bold" 加粗）。
- 滚动条：原版截图里常显是桌面鼠标模式（ScrollView scrollbarInteractive），手机触控模式与 233 版一样滚动时才显示，不算差异。
- 升级页：233 安全区下可用宽约 744 < 原版阈值 780，进入窄版、行图标消失；radish-233.mjs 把阈值降到 700，常见机型与原版一致显示图标。
- 失焦自动暂停：原版 InputFocus → 暂停；233 版宿主在页面隐藏时发 InputFocus（shim/input.lua），行为一致。
