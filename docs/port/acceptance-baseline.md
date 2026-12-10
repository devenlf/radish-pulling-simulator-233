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
