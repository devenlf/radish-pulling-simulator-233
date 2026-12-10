# 原版 Lua 规则测试基准

由 `tools/port/lua_baseline.py` 生成；解释器 `Lua 5.4.5  Copyright (C) 1994-2023 Lua.org, PUC-Rio`（与 UrhoX 运行时一致）。

| 结果 | 数量 |
|---|---:|
| 通过 | 11 |
| 失败（断言/数据） | 5 |
| 缺引擎桩 | 0 |
| 超时 | 0 |

## 未通过明细

| 测试 | 结果 | 首行错误 |
|---|---|---|
| `inventory_ads_spec.lua` | 失败（断言/数据） | tests/inventory_ads_spec.lua:94: assertion failed! |
| `monitoring.lua` | 失败（断言/数据） | tests/monitoring.lua:8: eligible supply accepted |
| `performance2_spec.lua` | 失败（断言/数据） | scripts/Game/World.lua:271: attempt to index a nil value (field 'livingGame') |
| `progression_spec.lua` | 失败（断言/数据） | tests/progression_spec.lua:17: assertion failed! |
| `start_flow_spec.lua` | 失败（断言/数据） | tests/start_flow_spec.lua:34: assertion failed! |

## 通过

`carrot_length_spec.lua`, `classic_rewards_spec.lua`, `domain_spec.lua`, `harvest_feel_spec.lua`, `harvest_spec.lua`, `interaction_range_spec.lua`, `mobile_layout_spec.lua`, `performance2_bench.lua`, `performance_bench.lua`, `performance_spec.lua`, `tutorial_spec.lua`
