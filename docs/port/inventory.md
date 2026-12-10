# 原版拔萝卜：在用代码与资源清单

由 `tools/port/inventory.py` 生成，来源 `../TapTap/原版`。资源判定是静态推断，场景移植时逐个核对。

## Lua 模块

- 入口 `main.lua` 可达（含动态 require）：42 个文件，8059 行
- 其中涉及引擎/界面：23 个，6033 行；纯规则：19 个，2026 行
- 旧存档迁移（233 版不搬）：0 个，0 行
- 不可达：36 个（Build/export_ui.lua, Tests/acceptance.lua, Tests/classic_rewards_acceptance.lua, Tests/coin_rewards_acceptance.lua, Tests/coin_rewards_sale_visual.lua, Tests/feedback_fixes.lua, Tests/gate_guide_acceptance.lua, Tests/gate_guide_visual.lua, Tests/harvest_feel_acceptance.lua, Tests/harvest_feel_visual.lua, Tests/interaction_acceptance.lua, Tests/interaction_visual.lua, Tests/length_visual.lua, Tests/living_acceptance.lua, Tests/living_held_visual.lua, Tests/living_stunned_visual.lua, Tests/living_visual.lua, Tests/mobile_acceptance.lua, Tests/monitoring_acceptance.lua, Tests/performance.lua, Tests/player_feedback_acceptance.lua, Tests/progression_acceptance.lua, Tests/reward_preview_boom.lua, Tests/reward_preview_coins.lua, Tests/reward_preview_hud.lua, Tests/supplies_acceptance.lua, Tests/supplies_rules.lua, Tests/tutorial_acceptance.lua, Tests/tutorial_rewards_acceptance.lua, Tests/tutorial_visual.lua, Tests/visual.lua, sdk/DDA.lua, sdk/HttpTransport.lua, sdk/LuaScriptRuntime.lua, sdk/MakerAutoStorage.lua, sdk/Sha256.lua）
- 引擎库依赖：`cjson`, `urhox-libs/Platform/PlatformUtils`, `urhox-libs/UI`

## 资源（已排除 Maker 构建忽略目录）

| 判定 | 文件数 | 体积 |
|---|---:|---:|
| exact | 49 | 6.1 MB |
| linked | 38 | 34.1 MB |
| composite | 0 | 0.0 MB |
| **在用合计** | 87 | 40.1 MB |
| 未引用 | 82 | 3.6 MB |

### 在用资源按类型

| 类型 | 文件数 | 体积 |
|---|---:|---:|
| .png | 39 | 35.7 MB |
| .mdl | 26 | 4.4 MB |
| .wav | 2 | 0.0 MB |
| .xml | 20 | 0.0 MB |

### 未引用的大目录（前 15）

| 目录 | 体积 |
|---|---:|
| `audio/farm_loop.wav` | 0.7 MB |
| `models/M15_carrot_short/Textures` | 0.6 MB |
| `models/M15_carrot_long/Textures` | 0.6 MB |
| `models/M15_carrot/Textures` | 0.6 MB |
| `models/M15_carrot_short/Meshes` | 0.4 MB |
| `models/M15_carrot_long/Meshes` | 0.4 MB |
| `models/M15_carrot/Meshes` | 0.4 MB |
| `audio/sale.wav` | 0.0 MB |
| `ui/map.ui.json` | 0.0 MB |
| `ui/hud.ui.json` | 0.0 MB |
| `audio/pickup.wav` | 0.0 MB |
| `ui/upgrade.ui.json` | 0.0 MB |
| `ui/tools.ui.json` | 0.0 MB |
| `audio/jump.wav` | 0.0 MB |
| `audio/pull.wav` | 0.0 MB |

### 模块清单

| 模块 | 行数 | 涉及引擎 |
|---|---:|:---:|
| `sdk/GameAlgo.lua` | 2229 | 是 |
| `Game/World.lua` | 759 | 是 |
| `Game/Domain.lua` | 538 |  |
| `Game/Views.lua` | 514 | 是 |
| `main.lua` | 371 | 是 |
| `Game/RewardAds.lua` | 291 |  |
| `Game/LivingWorld.lua` | 282 | 是 |
| `Game/MobileHUD.lua` | 280 | 是 |
| `Game/Leaderboard.lua` | 259 |  |
| `Game/SupplyWorld.lua` | 236 | 是 |
| `Game/Supplies.lua` | 234 |  |
| `Game/Monitoring.lua` | 181 | 是 |
| `Game/ProgressView.lua` | 162 | 是 |
| `Game/GateGuide.lua` | 149 | 是 |
| `Game/Tutorial.lua` | 145 |  |
| `Game/TutorialView.lua` | 130 | 是 |
| `Game/RewardUI.lua` | 123 | 是 |
| `Game/Player.lua` | 104 | 是 |
| `Game/CoinRewardView.lua` | 92 | 是 |
| `Game/CropQuery.lua` | 87 |  |
| `Game/Environment.lua` | 82 | 是 |
| `Game/FarmUI.lua` | 73 | 是 |
| `Game/ControlLayout.lua` | 72 | 是 |
| `Game/LooseIndex.lua` | 72 |  |
| `Game/Profile.lua` | 63 |  |
| `Game/LivingHUD.lua` | 51 | 是 |
| `Game/Save.lua` | 51 |  |
| `Game/Modes.lua` | 47 |  |
| `Game/EconomyMigration.lua` | 46 |  |
| `Game/TutorialRuntime.lua` | 43 |  |
| `Game/Audio.lua` | 39 | 是 |
| `Game/SupplyHUD.lua` | 36 | 是 |
| `Game/HarvestFeel.lua` | 34 |  |
| `Game/HarvestInput.lua` | 32 |  |
| `Game/Store.lua` | 26 |  |
| `Game/Assets.lua` | 24 | 是 |
| `Game/HarvestTarget.lua` | 24 |  |
| `Game/Performance.lua` | 24 | 是 |
| `Game/InteractionRange.lua` | 20 | 是 |
| `Game/CarrotTraits.lua` | 16 |  |
| `Game/MonitoringConfig.lua` | 15 |  |
| `Game/Config.lua` | 3 |  |
