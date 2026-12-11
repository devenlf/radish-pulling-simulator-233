# 拔萝卜模拟器（233 乐园 H5 移植版）

把 TapTap Maker 版《拔萝卜模拟器》（`../TapTap/原版`，UrhoX + Lua，只读）移植成 233 乐园 H5 游戏
（`packageType = 1024`，横屏，只接 233 激励视频）。做法与 `fish-pond-233` 相同：**原版 Lua 脚本原样运行**——
Lua 5.4.5（wasm）+ UrhoX API 垫片（`runtime/shim`）+ Cocos Creator 3.8.8 宿主（`assets/scripts/host`）。
进度、决定与已知差异见 [`docs/port/PLAN.md`](docs/port/PLAN.md)。

## 目录

| 路径 | 内容 |
|---|---|
| `assets/scripts/Boot.ts` | 启动组件 `RadishGame`、屏幕适配、生命周期 |
| `assets/scripts/host/` | 宿主：`Engine.ts`（启动/帧循环）、`scene/`（模型、材质、天空、灯光）、`nvg/`（NanoVG 2D/文字）、`yoga/`（布局）、`AudioHost.ts`、`InputHost.ts`、`PhysicsHost.ts`、`PlatformHost.ts` |
| `assets/scripts/platform/Ads.ts` | 233 激励视频（`window.MetaH5Ad`；只有 code 0、adType 1、status 4 才发奖，同时只允许一个请求） |
| `assets/scripts/platform/Analytics.ts` | 百度统计（启动/停留/前后台/广告支持/免广告卡购买 + Lua 侧玩法事件，见下文「百度统计」） |
| `assets/resources/effects/` | 着色器：`urho-pbr` / `urho-unlit`（Urho technique）、`blgl-lit`（原版 BLGL：CarrotSoft、FarmGround，生成物）、`radish-sky`（ProceduralSky） |
| `runtime/shim/` | UrhoX Lua API 垫片（场景、物理、UI 资源、平台 sdk、音频…） |
| `runtime/lua-patches/radish-233.mjs` | 对原版脚本的少量文本补丁（去掉 GameAlgo 地址与密钥、排行榜本机化、去昵称输入、不支持广告时隐藏入口） |
| `runtime/lua-patches/baidu-analytics.mjs` | 原版 `Game/Monitoring.lua` 的上报端从 GameAlgo 换成百度统计（`runtime/shim/baidu_monitor.lua`） |
| `runtime/physics/` | Bullet 2.86.1 → wasm（`dist/bullet.js`，构建时拷到 `lib/`），语义见 `docs/port/workstreams/physics.md` |
| `runtime/vm/` | Lua 5.4.5 → wasm |
| `runtime/vendor/` | urhox-libs（UI 等）快照、CoreData |
| `tools/build.mjs` | 着色器映射 + Lua 打包 + 资源管线 + Cocos 命令行构建 + 233 页面注入（广告 / 内购 SDK、百度统计引导脚本 `tools/analytics-bootstrap.mjs`）+ chrome80/safari15 转译 |
| `tools/pack-lua.mjs` | 把运行需要的 Lua 打成 `gamedata/lua-pack.json` |
| `tools/assets/` | 资源管线（只打在用资源；图片转 webp、音频转 mp3、字体别名），规则在 `config.mjs` |
| `tools/browser/` | puppeteer-core 驱动本机 Chrome 的验证脚本（手机横屏视口 + 触摸，拦截 233 广告 SDK 换成 Mock） |
| `tools/port/` | 清单、原版 Lua 规则测试基准、无头 Lua 5.4.5 运行器 |
| `store-assets/` | 上架素材（图标、5 张截图、首页宣传图） |
| `publish.json` | 233 提交清单草稿（尚未创建游戏） |

## 常用命令

```bash
npm install
npm run check          # TypeScript 类型检查（需先构建一次生成 temp/）
npm test               # 不依赖引擎的模块测试（Ads、Iap、Analytics、百度统计引导脚本）

# 构建（Cocos 命令行，多工程共用机器时先拿锁，见 MIGRATION-BRIEF「Cocos 构建串行」）
npm run build          # → build/web-mobile（BAIDU_TONGJI_ID=<32 位统计代码 ID> 覆盖百度统计站点；为空则不接）

# 只改了 Lua / lua-patches 时不用重跑 Cocos：
node tools/pack-lua.mjs && cp .cache/gamedata/lua-pack.json build/web-mobile/gamedata/lua-pack.json

# 浏览器验证（端口段 18200–18299；截图与日志在 .cache/browser/）
node tools/browser/run.mjs tools/browser/scenarios/play.mjs        # 开始→教程→摇杆→拔取→出售→升级→设置→刷新存档、音频
node tools/browser/run.mjs tools/browser/scenarios/ads.mjs         # 全部广告点位 × 完成/取消/失败 + 不支持时入口隐藏
node tools/browser/run.mjs tools/browser/scenarios/perf.mjs --gpu  # 帧率与 draw call（--gpu 用本机 GPU）
node tools/browser/acceptance.mjs --gpu                            # 原版引擎内验收脚本（Tests/*_acceptance.lua）在浏览器里跑

# 原版规则测试（纯 Lua，与原版基准逐条对照）与无头启动
PYTHONDONTWRITEBYTECODE=1 python3 -I tools/port/patched_specs.py
sh tools/port/headless.sh 120

# 233 打包、结构检查与横屏预览
sh tools/pack.sh                    # bundle-pack + bundle-check → build/233/game-*.zip
PREVIEW=1 sh tools/pack.sh          # 同上并在 18210 端口开横屏预览
node tools/browser/preview-check.mjs # 预览开着时：4 个参考机型 × 主页/HUD/暂停/升级/福利/设置/排行榜截图 + 预览页 DOM 报告
```

## 233 版与原版的差异

- 只接 233 激励视频：宿主确认支持（isAdSupport code 0 且 data 1）时与原版一致；不支持时隐藏主页/暂停/HUD 的
  “丰收福利/福利”与升级页的看广告行。
- 233 没有云端排行榜：排行榜页只显示本机最佳成绩并注明“233 版暂不提供全服排行榜”；去掉了昵称输入框与“保存昵称”，
  因此游戏内没有玩家文字输入（敏感词能力记为 not-needed）。
- 不向 GameAlgo / TapTap 发任何请求，包内不带上报地址、凭据与 `sdk/`；原版埋点的调用时机不变，上报端改成百度统计（见下文）。
- 存档写在浏览器本地存储（刷新后仍在；清除 233 应用数据会丢失）。
- `Fonts/MiSans-Bold.ttf` 原版资源缺失，用 MiSans-Regular + 浏览器合成粗体代替（字宽按 Regular）。
- 其余见 `docs/port/PLAN.md`「已知差异」。

## 无尽模式「萝卜王来了」（三端共用，2026-12-10）

- 设计稿：`../资料/无尽模式-萝卜王-设计方案.md`。代码全部在 `runtime/shared/scripts/Game/Endless*.lua`
  （Config 数值 / Run 一局 / King 萝卜王 / Domain 无尽田 / Save 存档 / Flow 流程 / World 场景与命中 / Weapons 神器 /
  HUD / Views 页面），挂点一行一处写在 `runtime/shared/patches.mjs` 第 4 节，所有挂点先判断 `d.s.endless`。
- 改完：`node tools/pack-lua.mjs`（233 锚点校验）→ `node tools/taptap-export.mjs ../TapTap/maker工程`（TapTap 版，可重复执行）
  → `python3 -I tools/port/patched_specs.py`（含 `tools/port/specs/endless_spec.lua`、`endless_flow_spec.lua`）。
  新脚本在 Maker 工程的 `.meta` 用 `.cache/maker-mcp/meta.mjs` 调官方 `generate_resource_meta` 生成。
- 存档：独立文件 `carrots-endless-save.json` / `-backup.json`，不碰经典 / 爆爽 / 教程存档。233 战绩不计无尽农场
  （`runtime/shim/records/records.lua` 的 `observe`）。
- 商业化（2026-12-11，用户要求与烧草 / 大海捞针的无尽海草塔一致）：4 个激励视频位，无每日上限、只认完整看完：
  工具补给（= 火种补给：1 次视频直接拿旋耕收割机，榴弹器一起给；视频当场拉不起来后 60 秒内才露出 240 金币买榴弹器）、
  神器解锁（= 宝箱神装：第 4 关起田间补给箱 / 王子宝箱可能开出飓风吸收器，保底 12% + 15%/箱，每关最多 1 把，保留 5 分钟）、
  免费升级（每关 1 次）、拽回（= 续时：+20 秒，每只王 1 次、每局 5 次，没有金币拽回）。Boss 只给赏金 + 1 张免费券。
  广告位 `endless_supply` / `endless_weapon` / `endless_ticket` / `endless_revive` 已在 GameAlgo 登记，ID 由
  `runtime/shared/patches.mjs` 第 5 节写进 `Game/MonitoringConfig.lua`（TapTap 报表与 233 百度统计都按入口分开）。
  233 / 虎扑开了免广告卡时 `PlatformHost.ts` 的 `adShow` 直接回“看完”，四个位都直接领。
- M3 玩法（2026-12-11）：分身王（半血分出 2 个无王冠假身，打掉一个 +5 秒，假身在时真身每秒回 1%）、
  狂暴王（每 12 秒召唤 2 个追人的爆炸萝卜，可引去炸它；<30% 血狂暴且不解除）、第 30 关起混合王（随机 2 / 第 50 关起 3 个特性 + 萝卜疯长）；
  6 把神器（旋耕 / 飓风 / 电磁萝卜炮 / 兔子大炮 / 雷霆钉耙 / 激光犁），后 5 把进宝箱掉落池；
  丰收关词缀（第 6 关起 1 个、第 15 关起 2 个）：板结硬土、长萝卜田、爆炸萝卜潮、石头田、金萝卜田、王子出没。
  石头 / 金萝卜按关卡种子哈希（一个哈希值分两段区间，互不重叠）。
- 界面改版（2026-12-11，全游戏）：新脚本 `Game/Theme.lua`，由 `runtime/shared/patches.mjs` 第 6 节挂到原版
  FarmUI / Views / RewardUI 末尾（配色、卡片、按钮、页面外框、提示条位置、视频按钮红点只留一个）。无尽页面在 `EndlessViews.lua` 重做。
  看效果：`cp .cache/gamedata/lua-pack.json .cache/web-preview/gamedata/`（web-preview = build/web-mobile 副本）→
  `node tools/browser/run.mjs tools/browser/scenarios/ui-tour.mjs --dir .cache/web-preview --out .cache/browser/ui-xxx` →
  `node tools/browser/contact-sheet.mjs .cache/browser/ui-xxx`；玩法巡游 `scenarios/endless-m3.mjs`。

## 233 兼容要求（每次改动都要守住）

- 兼容基线 Android Chrome/WebView 80、iOS Safari/WKWebView 15：JS 转译到该目标；wasm 不用 SIMD、异常、BigInt；
  无顶层 await；CSS 不用 flex `gap`、`inset`、`aspect-ratio`。
- 横屏安全区：左右 ≥ 47 CSS px、底部 ≥ 21（`ui/SafeArea.ts` 取 50/50/22，顶部 10，并与系统 env 取大）。
- 包内路径只能 ASCII，不带 sourcemap、`node_modules`、源码目录；白名单外的扩展名补 `.bin`（构建脚本检查）。
- 上传、创建、提交（`upload-build`、`publish`、`game/*`、`auth`）必须先给用户看提交预览并取得确认，由主会话执行。

## ¥4.9 永久免广告卡（233 内购，2026-12-06）

一次买断，商品 code `ad_free_permanent`，490 分，无服务端、本地发货；`publish.json` 的 `revenueTypes` 为 `[1, 2]`。
appKey `10000080783`、cpId `112068707`（`233 game/iap-config` 查得）写在 `assets/scripts/platform/Iap.ts`（同农场超市 / 包塘 233 版）。

- 支付：启动时 `H5MetaApi.init` → `login` 取 uid；SDK 由 `tools/build.mjs` 在 index.html 里运行时加载，不打进包。
  购买前先写订单锁，`pay` 结果只认数字 0/8/10，其余算结果未知、保留订单锁、不发货；付款成功但保存失败可重试保存，
  不会再次扣款。权益按 233 uid 存在本机 localStorage（`carrot.iap.v1.<uid>`），换设备或清数据无法自动恢复。
- 入口：丰收福利页（爆爽 / 经典）和设置页最上面各一张卡片（`runtime/shim/adfree_ui.lua`，由 `radish-233.mjs` 接入）；开卡后各项福利点一下直接领取（档位、冷却、次数照旧）；
  “观看激励视频”类文案绘制时换成“免广告”（`runtime/shim/adfree.lua` + `runtime/shim/nanovg.lua` 文案钩子）。
- 生效方式：宿主 `PlatformHost.ts` 的 `adShow` 在已开卡时不拉起视频，直接回“完整观看”，游戏原有激励视频流程照常发奖；
  `adSupported` 在已开卡时为 true（不支持激励视频的环境里奖励入口也照常显示）。
- 测试：`node tools/test.mjs`（Iap 状态机）；`node tools/browser/run.mjs tools/browser/scenarios/adfree.mjs --size 844x390@2 [--no-iap]`（测试 Mock 只在测试工具里，不进发布包）。
  真实登录和支付面板只能在 233 乐园 App 里验证。


## 百度统计（2026-12-07）

站点：百度统计「拔萝卜模拟器」baluobo.233leyuan.com（siteId 23756944，2026-12-07 建，行业 游戏-手机游戏）。统计代码 ID `e3af27b5c841c05987daa30219d3dec0` 写在 `tools/build.mjs` 的
`BAIDU_TONGJI_ID` 默认值里；可用环境变量 `BAIDU_TONGJI_ID` 覆盖，设为空字符串则不注入。
`index.html` 的 `<head>` 里注入引导脚本（`tools/analytics-bootstrap.mjs`）：先建 `window._hmt` 队列、记 lifecycle 事件，
再异步加载 `hm.js`，所以“页面打开了但游戏没起来”也能看到。

只上报固定的事件名、玩法枚举和整数：不传 233 账号、存档内容、原始报错或设备信息；“首次/回访”只看本机标记。
统计失败（脚本没加载、宿主不可用）绝不影响游戏。原版验收（testMode）、纯 Lua 规则测试不上报。

| 分类 | 动作 | 标签 | 值 | 来源 |
|---|---|---|---|---|
| `lifecycle` | `document_start` / `script_load_error` / `runtime_error` / `unhandled_rejection` | 固定 | — | 引导脚本，每次打开各一次 |
| `flow` | `app_start` | `first` / `returning` / `unknown` | — | `Boot.ts` |
| `flow` | `game_ready` / `boot_failed` | 同上 | 打开到可玩（失败）的秒数 | `Boot.ts`（原版 Start 建完场景才算 ready） |
| `flow` | `fatal` | `<oom\|lua\|js\|gl_lost>_boot` | 打开到失败的秒数 | 启动失败 |
| `flow` | `frame_error` | `oom` / `lua` / `js` / `gl_lost` | 打开后的秒数 | `Engine.ts` 帧循环第一次报错（每次打开一次，游戏不停） |
| `flow` | `context_lost` | `webgl` | 打开后的秒数 | 图形上下文丢失 |
| `flow` | `active_30s` … `active_1800s` | 访问类型 | 前台累计秒数 | 每次打开各一次 |
| `flow` | `background` / `foreground` / `page_leave` | 访问类型 | 本段前台秒数 / 在后台秒数 / 本次前台累计秒数 | 切后台、回前台、离开页面 |
| `ad` | `support` | `supported` / `unsupported` | — | 233 激励视频 SDK 结论 |
| `iap_flow` | `request` / `success` / `owned` / `cancelled` / `failed` / `unknown` / `error` / `busy` / … | `rewards` / `settings` / `other` | — | 免广告卡：点购买、购买结果（入口由 `adfree_ui.lua` 告知宿主） |
| `milestone` | 原版里程碑中文名（`进入主页`、`首次拔出萝卜`、`首次出售萝卜`、`首次购买升级`、`解锁按住拔取`、`完成教程并开启田门`、`进入经典模式`、`进入<田地名>`、`开启<田地名>`、`首次购买<工具名>`、`首次领取田间补给箱`、`首次捕获活萝卜`、`首次激活传送图腾`、`首次领取广告助力/补给`、`<福利档位名>` …） | 种类：`new_user` / `classic` / `boom` / `global` / `classic_fields` / `boom_fields` / `boom_rewards` | 达成时本次前台秒数 | 原版 `Game/Monitoring.lua`，每台设备每个里程碑一次 |
| `mode` | `enter` | `classic` / `boom` / `tutorial` | — | 每次打开、每种模式第一次真正开始玩 |
| `field` | `start` | `<classic\|boom\|tutorial>_f<田地序号>` | — | 一块田第一次开始（同一存档只一次；老存档里已开的田不补报） |
| `field` | `win` / `quit` | 同上 | 在这块田玩的秒数（只算游戏进行时间） | 清空并出售（win）；重新开局放弃（quit） |
| `ad_flow` | `request` / `not_started` | 奖励位 `classic_coins` / `boom_boost` / `classic_supply` / `boom_supply` / `endless_supply` / `endless_weapon` / `endless_ticket` / `endless_revive` | — | 每次点看激励视频；没拉起来另报 `not_started` |
| `ad_flow` | `completed` / `free` / `dismissed` / `failed` / `unavailable` / `busy` | 奖励位 | — | 视频结束（`free`：已开免广告卡，直接发奖没有播放） |
| `diagnostic` | `save_failed` / `save_recovered` / `save_rebuilt` / `monitor_error` | — | — | 存档写入失败、从备份恢复、损坏重建（每次打开各一次） |

实现：宿主 `assets/scripts/platform/Analytics.ts`（`GameFunnel`，Lua 分类白名单 `ad_flow` / `mode` / `field` / `diagnostic`，
文本 ≤ 40 字单行）↔ `PlatformHost.ts` 注册的 `trackEvent` / `trackMilestone` / `iapSource` ↔ `runtime/shim/analytics.lua`。
原版 `Game/Monitoring.lua` 由 `runtime/lua-patches/baidu-analytics.mjs` 把 `require('sdk.GameAlgo')` 换成
`runtime/shim/baidu_monitor.lua`（实现它用到的 TrackMilestone / Snapshot / TrackLevelStart / TrackLevelEnd /
ExtractAdTrackId / TrackAdPlacement / TrackEvent），并在 `showReward` 里多报一次“请求”；调用时机、去重与返回值不变。

测试：`node tools/test.mjs`（Analytics 与引导脚本）；`python3 -I tools/port/patched_specs.py`（`tools/port/specs/baidu_monitor_233_spec.lua`：
事件名/标签/值、testMode 不报、宿主不可用不报错）。浏览器里可在控制台看 `window._hmt`。
