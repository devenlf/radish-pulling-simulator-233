# 原版引擎内验收脚本：浏览器结果基准（2026-12-05）

命令：`node tools/browser/acceptance.mjs [名字…] [--gpu] [--size WxH@dpr]`（先 `npm run build`）。
每个脚本单独打一个测试包（`PACK_ENTRY=Tests/<名字>`，注入 `-validate` 启动参数），在 `.cache/web-test` 起页面跑，
日志在 `.cache/browser/acceptance/`。需要 Maker 校验器全局 `V` 的脚本由 `tools/browser/lua/v_harness.lua` 模拟。

| 脚本 | 结果 | 说明 |
|---|---|---|
| dbg_acceptance（包 acceptance.lua） | 除 161 行外全过 | 161 行“Tripo resource must load”：逐个加载 Assets 表，4 个从不实例化的高模没打包，预期失败。第 130 帧准星下偶尔站着一个随机活萝卜，会先吃掉榴弹器那一发；包装脚本只在那一帧把活萝卜目标屏蔽，之后发射、前进、跳跃、二段跳全过 |
| mobile_acceptance | MOBILE_ALL_PASS | 日志里的错误来自它 require 的 acceptance.lua（同上两条） |
| interaction_acceptance | INTERACTION_ALL_PASS | 同上 |
| tutorial_acceptance | 1280×720 全过（TUTORIAL_ALL_PASS） | 844×390 下 97、146 行失败并连带 103、138：设置页是滚动列表，教程步骤中“查看教程”行落到可视区下方；拥挤布局的紧凑帮助按钮尺寸按视口算。手动在 844×390 打开设置点“查看”能正常进入教程说明 |
| harvest_feel_acceptance | PASS | |
| v_living_acceptance | PASS（LIVING_CAPTURE_V2_ACCEPTANCE_COMPLETE） | 浏览器 navigator.vibrate 未经手势被拦截的控制台提示不计 |
| supplies_acceptance | PASS（含 SUPPLIES_RULES_PASS） | supplies_rules 由它调用，不单独跑 |
| progression_acceptance | 除 147 行外全过（PROGRESSION_ALL_PASS） | 147 行点“保存昵称”：233 版去掉了昵称输入（排行榜本机化），预期失败 |
| classic_rewards_acceptance | PASS | |
| coin_rewards_acceptance | PASS | |
| tutorial_rewards_acceptance | PASS | |
| v_gate_guide_acceptance | PASS | |
| v_player_feedback_acceptance | PASS | |
| v_feedback_fixes | PASS | |

不跑：monitoring_acceptance（GameAlgo 上报，233 版关闭）、`*_visual` / `reward_preview_*` / PublishingCapture（截图夹具）、
performance（Maker 性能面板）。帧率与 draw call 用 `tools/browser/scenarios/perf.mjs` 测。

纯 Lua 规则测试（`tests/*.lua`）的基准见 `lua-test-baseline.md`：打补丁后与原版逐条一致。

## 2026-12-11 复核（移动端主页收紧 + 走进出售站自动出售，shared/patches.mjs 第 7 节）

尺寸 844×390@3，与不带第 7 节的同一份代码逐条对照（基线副本只去掉第 7 节，其余相同）：

| 脚本 | 结果 | 说明 |
|---|---|---|
| mobile_acceptance | MOBILE_ALL_PASS（同基线） | 主页“开始按钮在屏内”“标题不被挤压”照常通过；acceptance.lua 161、171–189 两边一样 |
| tutorial_acceptance | 原版脚本第 70 行按设计失败（连带 96 行） | 原版断言“到达出售站高亮互动按钮、点按钮出售”。现在走进出售站自动出售、提示“自动出售中”、不高亮按钮。Maker 工程 `scripts/Tests/tutorial_acceptance.lua` 已按新行为改写，用它跑到 TUTORIAL_HARVEST_SALE_UPGRADE_PASS；剩下 98/147/104/139 就是上表 97/146/103/138（多一行注释） |
| supplies 95 / progression 73 / coin_rewards 38 | 失败，改动前后一致 | “超时后迟到的回调不发奖”：233 版去掉了 Lua 侧 180 秒广告超时（以宿主 Ads.ts 为准），这类断言不再成立 |
| v_player_feedback 14 | 失败，改动前后一致 | “HUD keeps one quiet welfare entry”，12-11 界面改版之后就如此，与本次无关 |

新增浏览器场景：`scenarios/mobile-menu.mjs`（568×320 / 740×360 / 844×390 / 1024×768 主页不越界）、`scenarios/sell-area.mjs`（出生点不卖、5 米内自动卖、1 秒间隔、教程第 5 步自动完成）。
另修：`acceptance.mjs` 不带 `--size` 时会把第一个脚本名吞掉。
