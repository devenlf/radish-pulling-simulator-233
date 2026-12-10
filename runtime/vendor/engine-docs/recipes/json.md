# UrhoX Lua JSON API (AI Agent 参考)

## cjson (推荐，唯一推荐方案)

> `cjson` 是引擎内置的**全局变量**，启动时自动注册，无需 `require`，直接使用即可。
>
> **对于所有 JSON 需求（HTTP、配置、序列化、数据存储），统一使用 `cjson`。**

```lua
-- 编解码
local str = cjson.encode({name = "Player", items = {"sword", "shield"}})
local tbl = cjson.decode(str)
print(tbl.name, tbl.items[1])  -- "Player", "sword"（数组为 Lua 1-based）

-- 解析失败会抛错，外部数据必须 pcall
local ok, data = pcall(cjson.decode, jsonStr)
if not ok then print("解析失败: " .. tostring(data)) end
```

引擎的 `cjson` 基于 RapidJSON 实现，只有 `cjson.encode` / `cjson.decode` / `cjson.null` 三个函数（没有标准 lua-cjson 的 `encode_sparse_array`、`empty_array` 等配置）。编码规则：

| 情况 | 结果 |
|------|------|
| 键为连续整数 `1..n` 的表 | JSON 数组 |
| 空表 `{}` | JSON 对象 `{}`（不是 `[]`） |
| 有空洞的数组（如 `{1, nil, 3}`）或混合键 | JSON 对象，数字键变成字符串（`"1"`、`"3"`），解码后要用 `t["1"]` 访问 |
| 对象中的数字键 | 按 `%g` 格式化，超过 6 位有效数字会丢精度（`1234567` → `"1.23457e+06"`）；用户 ID 等作键时先 `tostring()` |
| 整数值的浮点数（`3.0`） | 编码为 `3`，解码得到 Lua 整数 |
| 函数、userdata（`Vector3` 等） | `null`，需先手动转成表 |
| 解码 JSON `null` | `nil`（对象中该键消失，数组中留下空洞）；`cjson.null()` 也返回 `nil` |
| 嵌套深度 | 最大 64 层，超出抛错 |

## JSONFile / JSONValue (底层 C++ API，不推荐)

> ⚠️ **不推荐使用**。`JSONFile`/`JSONValue` 是 Urho3D 引擎的 C++ JSON API，用法繁琐（0-based 索引、手动类型转换）。
>
> **`cjson` 可以完全覆盖游戏开发的 JSON 需求。**
>
> 只有以下引擎接口要求传入 `JSONFile` / `JSONValue` 对象：
> - `AnimationStateMachine:LoadFromJSONFile(jsonFile)` / `LoadFromJSON(jsonValue)` — 加载 FSM 配置
> - `Node:LoadJSON(jsonValue)` — 从 JSON 加载场景节点
> - `Localization:LoadJSON(jsonValue)` — 加载多语言配置（`Localization:LoadJSONFile(资源路径)` 直接传字符串即可）
