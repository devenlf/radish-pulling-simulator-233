# UrhoX Lua 5.4 开发指南 - 补充文档

参考: [Lua 5.4 手册](https://www.lua.org/manual/5.4/)
---

## 📖 本文档内容

| 章节 | 说明 |
|------|------|
| Lua 5.4 速记 | 与旧版 Lua / 其他语言的常见差异、Vector3 归一化 |
| eventData 访问方式详解 | tolua++ 绑定的详细示例、SendEvent、全局订阅互相覆盖、字符串处理函数只找全局函数 |
| NanoVG API 映射规则 | C API 与 Lua API 对照 |
| Box2D 脚底传感器 | 2D 平台跳跃常见问题 |
| 脚本组件模板 | `ScriptObject` 标准结构 |
| LSP 诊断相关 | OOP 字段、integer 目标、自赋值、无类型变量索引 |
| Vector2 / Vector3 值语义 | 原生值类型、整体写回与归一化写法 |
| 常见错误信息速查 | 错误速查表 |
| 对象生命周期 | Scene 没有强引用被 GC（局部变量、文件顶层创建、弱引用属性） |
| Unicode 转义语法 | AI 生成代码高频错误 |

---

## ⚡ Lua 5.4 速记

- **`Vector3:Normalize()` / `Vector2:Normalize()` 已废弃，不会原地修改**：用 `v = v:Normalized()`（详见下方「Vector2 / Vector3 是 Lua 原生值类型」）。
- 没有复合赋值：`x += 1` 是语法错误，写 `x = x + 1`。
- `unpack` 全局不存在，用 `table.unpack`（打包用 `table.pack`）。
- `//` 是整除、`/` 永远是浮点除；整数/浮点区分见下方 integer 一节。
- Unicode 转义是 `"\u{2605}"`（见文末）。

---

## ✅ eventData 访问方式详解

**正确格式**：`eventData["字段名"]:Get类型()`

```lua
-- 各类型的访问示例
function HandleMouseMove(eventType, eventData)
    local x = eventData["X"]:GetInt()
    local y = eventData["Y"]:GetInt()
    local dx = eventData["DX"]:GetFloat()
end

function HandleUpdate(eventType, eventData)
    local dt = eventData["TimeStep"]:GetFloat()
end

function HandleKeyDown(eventType, eventData)
    local key = eventData["Key"]:GetInt()
    local scancode = eventData["Scancode"]:GetInt()
end

function HandleCollision(eventType, eventData)
    local nodeA = eventData["NodeA"]:GetPtr("Node")
    local nodeB = eventData["NodeB"]:GetPtr("Node")
end
```

**另一种合法写法**（UrhoX 便捷绑定，少一次中间对象，更高效）：

```lua
local dt = eventData:GetFloat("TimeStep")   -- 等价于 eventData["TimeStep"]:GetFloat()
local x  = eventData:GetInt("X")
```

**⚠️ 常见错误**：
- ❌ `eventData.X` - 不能用点语法（tolua++ 对象不支持点访问字段）

**原理**：`eventData` 是 VariantMap（C++ 对象），通过 tolua++ 绑定到 Lua。经典写法 `eventData["字段名"]:Get类型()` 先索引得到 Variant 对象再转类型；便捷写法 `eventData:Get类型("字段名")` 由引擎直接绑定，二者等价。

### 发送自定义事件：`SendEvent`

全局 `SendEvent(eventName, eventData)` 和对象方法 `obj:SendEvent(eventName, eventData)` 的第二参**都可省略**（省略等价于传一个空的 `VariantMap()`）：

```lua
SendEvent("BombExploded")                    -- 无 payload
SendEvent("BombExploded", nil)               -- 同上
local data = VariantMap()
data["Damage"] = 10
SendEvent("BombExploded", data)              -- 带 payload；handler 里 eventData["Damage"]:GetInt()
scene:SendEvent("BombExploded")              -- 以某个 Object 为 sender
```

第二参只能是 `VariantMap`（或省略 / `nil`）——传 Lua table 会报 tolua 类型错误，不会自动转换。

### 同一事件的全局订阅会互相覆盖

全局 `SubscribeToEvent("Update", ...)` 不管写在哪个文件里，对同一个事件**只保留最后一次订阅的处理函数**，之前的被直接替换，不报错。典型后果：某个模块在运行中途订阅 `Update`（做超时、轮询、动画），主循环的 `HandleUpdate` 就再也不被调用，画面还在渲染但游戏逻辑停了；反过来主循环后订阅，模块的处理函数就从不执行。带 sender 的订阅（`SubscribeToEvent(vg, "NanoVGRender", ...)`）按 sender 区分，不受影响。

多个模块都需要每帧更新时，二选一：

- 入口文件只订阅一次 `Update`，在处理函数里依次调用各模块的 `update(dt)`。
- 模块用自己的接收者订阅（`urhox-libs/UI` 就是这样做的），和全局订阅互不影响：

```lua
local M = {}
---@type Node
local eventNode_            -- 存成模块级变量，否则会被 GC

function M.Init()
    eventNode_ = Node()
    local receiver = eventNode_:CreateScriptObject("LuaScriptObject")
    receiver:SubscribeToEvent("Update", function(self, eventType, eventData)
        local dt = eventData["TimeStep"]:GetFloat()
        -- 模块自己的每帧逻辑
    end)
end

return M
```

`UnsubscribeFromEvent("Update")` 同样作用于全局唯一的那个处理函数，不能用来「只退订自己那个」。

新版引擎在跨文件替换时会在日志里打一条 WARNING：`SubscribeToEvent("Update") in "<新文件>" replaced the handler from "<旧文件>"`。确实要替换（比如菜单切到游戏），先 `UnsubscribeFromEvent("Update")` 再订阅，就不会出现这条警告。

### 字符串形式的处理函数只找全局函数

`SubscribeToEvent("Update", "HandleUpdate")` 在订阅时按名字查找**全局**函数。处理函数如果写成 `local function HandleUpdate`，或者定义语句在订阅之后才执行，就找不到：日志里报 `Could not find Lua function`，处理函数从不执行，之后再定义也不会补上订阅。处理函数写在文件顶层、订阅放在 `Start()` 里即可；local 函数要先声明，再直接传函数本身：`SubscribeToEvent("Update", HandleUpdate)`；声明写在 `Start()` 下面时，`Start()` 里传进去的是 nil，日志报 `Could not subscribe Lua handler to event 'Update': handler is nil`，后面的调用栈指向订阅的那一行。

---

## ✨ NanoVG API 映射规则

> NanoVG Lua API 与 C API **函数名、参数顺序相同**，例外见 [api/nanovg.md](api/nanovg.md)：C 的输出参数变成返回值（`nvgTextBounds`、`nvgTextBoxBounds`、`nvgImageSize`、`nvgTextMetrics`）；`nvgCreateImageRGBA`、`nvgUpdateImage`、`nvgTextBreakLines` 等没有绑定；图片只能来自资源路径或 `Texture2D`。
>
> C 中 `vg` 是 `NVGcontext*` 指针，Lua 中是 Object（`nvgCreate(1)` 返回值），**不是 integer**。

```lua
local vg = nvgCreate(1)  -- 返回 NVGContextWrapper (Object)

-- C API: nvgBeginPath(vg)
nvgBeginPath(vg)

-- C API: nvgRect(vg, x, y, w, h)
nvgRect(vg, 100, 100, 200, 150)

-- C API: nvgFillColor(vg, nvgRGBA(255, 0, 0, 255))
nvgFillColor(vg, nvgRGBA(255, 0, 0, 255))
nvgFill(vg)
```

**签名**：`.emmylua/NanoVG.d.lua`；与上游 [NanoVG C API](https://github.com/memononen/nanovg) 的差异见 [api/nanovg.md](api/nanovg.md)。

### UrhoX 扩展（上游 C API 没有，别去 github 找；完整列表见 [api/nanovg.md](api/nanovg.md)）

**`nvgImagePatternTinted`** — 给图片叠色。上游 `nvgImagePattern` 第 8 参是 `alpha`（数字），只能控透明度、无法染色；UrhoX 版把第 8 参换成 `NVGcolor`，对图片做乘法叠色（texture × color）。

```lua
-- 签名：nvgImagePatternTinted(ctx, ox,oy, ex,ey, angle, image, color)
--       前 7 参与 nvgImagePattern 相同，第 8 参 alpha → NVGcolor
local img = nvgCreateImage(vg, "Images/icon.png", 0)   -- img 是 integer 句柄，Start() 里建一次复用
nvgBeginPath(vg)
nvgRect(vg, x, y, w, h)
nvgFillPaint(vg, nvgImagePatternTinted(vg, x, y, w, h, 0, img, nvgRGBA(255, 60, 60, 255)))
nvgFill(vg)
```

`nvgRGBA(255,255,255,255)`（白）= 不染色；色值越低越压暗；color 的 alpha 分量控整体透明度。

**图片句柄按「路径 + flags」共享**：同一张图用相同 flags 再 `nvgCreateImage` 拿到的是同一个句柄，`nvgDeleteImage` 没有引用计数，会让所有持有者的图一起失效（变白或不显示）。图片在初始化时建一次、各模块共用，不要在某个界面退出时删掉别人也在用的图。

> ⚠️ 这是**乘法叠色**（压暗/染色），**不是去饱和**：乘灰色只会变暗、不会变黑白。"置灰禁用"若要的是真·灰度（黑白），tint 做不到，需灰度 shader 或预烘一张灰度图。

---

## ❌ Box2D 脚底传感器不触发碰撞事件

**场景**: 2D 平台跳跃游戏
**症状**: 按空格无法跳跃，地面检测失败，`onGround` 始终为 `false`

**✅ 正确方案：使用 `center` 属性偏移碰撞形状**

```lua
function CreatePlayer()
    playerNode_ = scene_:CreateChild("Player")
    playerNode_:SetPosition2D(0, 2)
    
    -- 创建刚体
    playerBody_ = playerNode_:CreateComponent("RigidBody2D")
    playerBody_.bodyType = BT_DYNAMIC
    playerBody_.fixedRotation = true
    
    -- 碰撞形状 #1: 玩家身体（位于中心）
    local bodyShape = playerNode_:CreateComponent("CollisionCircle2D")
    bodyShape.radius = 0.5
    bodyShape.friction = 0.0
    bodyShape.categoryBits = 2
    
    -- 碰撞形状 #2: 脚底传感器（使用 center 偏移）
    local footSensorShape = playerNode_:CreateComponent("CollisionCircle2D")
    footSensorShape.radius = 0.35
    footSensorShape.center = Vector2(0, -0.45)  -- ✅ 关键：用 center 偏移
    footSensorShape.trigger = true
    footSensorShape.categoryBits = 4
    footSensorShape.maskBits = 1
end
```

**关键要点**:
- ✅ 一个刚体可以有**多个碰撞形状**
- ✅ 使用 `center` 属性调整相对位置（不是子节点！）
- ✅ 碰撞分组 `categoryBits` 和 `maskBits` 用于过滤

**诊断方法**:
1. 在碰撞回调中添加 `print()` 检查事件是否触发
2. 按 Z 键启用物理调试显示
3. 确认传感器使用了 `center` 偏移

**完整示例**: `examples/04-box2d-platformer.lua`

---

## 📄 脚本组件模板

附着在节点上的逻辑用 `ScriptObject`：全局表 `X = ScriptObject()`，生命周期写成 `X:Start()` / `X:Update(timeStep)` 等方法，`self.node` 是所属节点。不要写全局 `function Start()` 再用 `self`（全局 `Start` 是脚本入口，没有 `self`）。

```lua
PlayerController = ScriptObject()

function PlayerController:Start()
    self.speed = 5.0
    self.body = self.node:GetComponent("RigidBody")   -- 缓存组件
    -- 3D 物理的碰撞事件；2D（RigidBody2D）要订阅 NodeBeginContact2D / NodeEndContact2D
    self:SubscribeToEvent(self.node, "NodeCollision", "PlayerController:HandleCollision")
end

function PlayerController:Update(timeStep)
    -- 游戏逻辑，直接给的是 timeStep，不用从 eventData 取
end

function PlayerController:HandleCollision(eventType, eventData)
end

function PlayerController:Stop()
    -- 清理（订阅会随对象销毁自动解除）
end

-- 使用（Start() 中）：
-- node:CreateScriptObject("PlayerController")
```

其他可用回调：`DelayedStart`、`PostUpdate`、`FixedUpdate`、`FixedPostUpdate`。完整示例：`examples/18-physics-collision-3d.lua`（`Player = ScriptObject()`）。

---

## ⚠️ OOP 类字段误报 undefined-field

用 `local M = {}` + `setmetatable` + `return M` 定义的类，导出后 `M` 成为闭合类型，`undefined-field` 生效。此时**只在 `.new`/`.create` 静态工厂的 `local self = setmetatable({}, M)` 上赋值**的字段，在成员方法中读取会误报 `undefined-field`——静态工厂里对 `local self` 的赋值不会并入导出类型。

**最佳实践**：把字段初始化放进一个**冒号方法**（如 `:init`），由静态工厂调用。冒号方法里 `self` 类型即 `M`，赋值会并入类型 → 消除误报；且字段是 per-instance 初始化，可变默认值（table）各实例独立，不会共享，也无需任何标注。

```lua
-- ❌ 字段只在静态工厂里赋值 → 方法内读报 undefined-field
local Player = {}
Player.__index = Player
function Player.New()
    local self = setmetatable({}, Player)
    self.w, self.h = 14, 14            -- 字段只藏在 .New 里
    return self
end
function Player:CheckCollision()
    return self.w * 0.4, self.h * 0.4  -- 方法内读 → undefined-field: w / h
end
return Player

-- ✅ 同样的字段，改在冒号方法里初始化，静态工厂调用它
local Player = {}
Player.__index = Player
function Player.New()
    local self = setmetatable({}, Player)
    self:init()
    return self
end
function Player:init()                 -- 冒号方法：self 即 Player，赋值并入类型
    self.w, self.h = 14, 14
end
function Player:CheckCollision()
    return self.w * 0.4, self.h * 0.4  -- OK；字段名写错仍会报 undefined-field
end
return Player
```

> 其次：也可用 `---@class`/`---@field` 标注声明字段类型来消除误报。

---

## ⚠️ integer 目标必须配 integer 来源

目标声明为 `integer`（`table<integer,V>` 键、`@field/@param integer`）时，
来源静态类型必须也是 integer——`number` 声明、真除法 `/`、`math.fmod/abs(number)`
等会扩大为 number，赋值/传参/索引处报诊断（undefined-field / type-mismatch）。

```lua
---@field chunkData table<integer, table>
---@param key number
self.chunkData[key]        -- ❌ number 来源 × integer 目标 → 诊断报错
---@param key integer
self.chunkData[key]        -- ✅
```

规避（按序）：
1. 数组用 `V[]`，稀疏数字键 map 用 `table<number, V>`——都不触发键类型检查，默认选这个
2. 确需 integer 目标时来源从头标 `integer`；浮点先 `math.floor(...)`（floor/ceil/tointeger、`math.random(m[,n])` 返回 integer；无参 `math.random()` 返回 number，`/` 和 fmod 返回 number）

---

## 自赋值会丢类型（仅旧版分析器）

早于 0.25.1 的 emmylua_check 会让 `pos = pos + v * dt`、`i = i - 1` 这类 `x = x <运算> ...` 自赋值丢失原类型，之后 `pos.x` 报 undefined-field，或 integer 键索引报错。0.25.1 实测已不报。若遇到这类报错，把结果放进新变量（`local newPos = pos + v * dt`），或直接写属性（`node.position = node.position + v * dt`）。

---

## ⚠️ 对无类型变量取索引值，再访问字段/方法会报 undefined-field

变量没有类型来源（裸声明未初始化、`= nil` 起手）时，对它 `[key]` 索引取出的值，
再访问字段或调方法，必报 undefined-field——即使运行时完全合法：

```lua
local map                       -- 裸声明，无类型
local a = map["k"].field        -- ❌ Undefined field `field`
local b = map["k"]:method()     -- ❌ Undefined field `method`
```

变量已初始化为 table（`= {}` 或 `---@type table`）时，直接一级索引不受影响；
但经过一次字段访问再索引（`t.field[key]`）取出的值，若先存入中间变量再访问，
同样会报——直接链式使用则不报：

```lua
local ctx_  ---@type table

ctx_.connKeyToConn[connKey]:SendRemoteEvent(evt, true, data)   -- ✅ 直链不报

local conn = ctx_.connKeyToConn[connKey]
if conn then
    conn:SendRemoteEvent(evt, true, data)   -- ❌ 存中间变量后报 undefined-field
end
```

**规避**：

1. 变量声明即初始化（`= {}`），不留裸声明/`= nil` 起手
2. 共享上下文 / 存引擎对象的容器，用 `@class` + `@field` 声明 value 类型，
   不依赖上述不一致的索引推断行为：

```lua
---@class ServerCtx
---@field connKeyToConn table<string, Connection>
local ctx_  ---@type ServerCtx?
```

**没标类型的函数参数做算术，结果会被当成 number**。直接调参数的方法（`p:Normalized()`）不报，但 `a - b`、`dir * len` 之后再调向量方法就报 undefined-field。向量参数一律标 `---@param`：

```lua
local function Dir(from, to)
    return (to - from):Normalized()      -- ❌ Undefined field `Normalized`
end

---@param from Vector3
---@param to Vector3
local function Dir2(from, to)
    return (to - from):Normalized()      -- ✅
end
```

---

## ⚠️ Vector2 / Vector3 是 Lua 原生值类型

只有 `Vector2` 和 `Vector3` 使用 Lua 原生值优化。它们不是 tolua userdata，赋值和函数传参都会复制值：

```lua
local a = Vector3(1, 2, 3)
local b = a
b.x = 10
-- a.x 仍为 1
```

对象属性、table 元素和全局变量中的向量也要取出后整体写回：

```lua
-- ❌ node.position 返回副本，修改会丢失
node.position.x = 10

-- ✅
local position = node.position
position.x = 10
node.position = position
```

`Vector2:Normalize()` / `Vector3:Normalize()` **已废弃**。它们无法原地修改值，归一化必须接收新值：

```lua
v:Normalize()             -- ❌ 已废弃
v = v:Normalized()        -- ✅
```

`Vector2(IntVector2)` 和 `Vector3(IntVector3)` **已废弃**。需要显式复制 `x/y/z` 分量。

---

## 🔍 常见错误信息速查

| 错误信息 | 可能原因 | 解决方案 |
|---------|---------|---------|
| `Null pointer access` | 对象是 nil | 添加 nil 检查 |
| `Stack index X out of range` | 参数数量/类型错误 | 检查函数签名 |
| `attempt to index a nil value` | 对象未初始化 | 检查对象创建代码 |
| `Component not found` | 组件不存在 | 检查组件类型名称 |
| `Resource not found` | 资源路径错误 | 检查 asset_dirs 配置 |
| `missing '{' near '"\u...'` | Unicode 转义语法错误 | `\uXXXX` → `\u{XXXX}`，见下方说明 |
| `error in function 'GetSystemTime'` 这类 `error in function 'X'` | 参数类型不对；或把静态方法当成实例方法调用（LSP 查不出来） | 静态方法用类名调用：`Time:GetSystemTime()`、`Time:GetTimeStamp()`、`Graphics:GetRGBAFormat()`，不要写 `time:` / `graphics:` |
| `error in function 'X'. argument #N is 'nil'; 'number' expected` | 用 `nil` 占位跳过中间的可选参数（`.d.lua` 里标了 `?` 的参数）：绑定只接受「不传」，不接受显式 `nil` | 要传后面的参数时，前面的可选参数写出默认值，如 `world:RaycastGridSingle(ray, dist, M_MAX_UNSIGNED, ignoreVolume)` |
| `Could not set attribute X: expected type Float but got Double` | Lua 数字转成 Variant 一律是 Double，`SetAttribute` 要求类型完全一致；只打日志，不报错 | 有同名属性就直接赋值；否则 `SetAttribute("X", Variant("Float", tostring(v)))`：第二个参数必须是字符串，传数字会报 `error in function 'new'`（整数属性用 `"Int"`） |

---

## ⚠️ 对象生命周期陷阱：局部 Scene

`Scene` 构造后必须由 **Lua 变量明确持有**，否则函数返回后 GC 会回收它，引发随机闪退。

**规则**：自己 `new` 出来的 `Scene`，必须一直有强引用：全局变量、**`self.xxx`**，或被某个存活函数（全局 `Start()`、事件处理函数）引用的**模块级 local 变量**。生命周期要覆盖你期望它存活的整段时间。

---

**错误模式 1：只保子产物，顶层对象无人持有**

```lua
-- ❌ audioScene 是 local，函数返回后无人持有
local function setupAudio()
    local audioScene = Scene()
    sfx.node = audioScene:CreateChild("SFX")
end

-- ✅ 把 Scene 自身也存起来
local _audioScene  -- 模块级

local function setupAudio()
    _audioScene = Scene()
    sfx.node = _audioScene:CreateChild("SFX")
end
```

---

**错误模式 2：在文件顶层创建，没有存活的函数引用它**

模块级 local 只有在被存活的函数（全局 `Start()`、已订阅的事件处理函数）引用时才保活。文件顶层直接调用初始化、又不写 `Start()`，文件执行完后就没有任何东西引用这个 local，场景会在下一次 GC 时被回收，模型和组件静默消失。

```lua
-- ❌ 顶层直接初始化：文件执行完后 scene_ 不再被任何存活的函数引用
local scene_ = Scene()
scene_:CreateComponent("Octree")

-- ✅ 在全局 Start() 里初始化；Start 引用了 scene_，它就一直存活
local scene_ ---@type Scene

function Start()
    scene_ = Scene()
    scene_:CreateComponent("Octree")
end
```

---

**错误模式 3：把 Scene 赋给引擎对象的属性，误以为"交给引擎管了"**

引擎某些属性（如 `connection.scene`、`viewport.scene`）内部是**弱引用**，赋值不增加 Lua 的引用计数，不能阻止 GC 回收。

```lua
-- ❌ local scene 函数返回后失效，connection.scene 是弱引用不保活
local function connect()
    local scene = Scene()
    scene:CreateComponent("Octree")
    serverConn.scene = scene   -- 赋给了弱引用属性，场景仍会被 GC
end

-- ✅ 用模块级变量持有，生命周期与连接一致
local _connScene

local function connect()
    if not _connScene then
        _connScene = Scene()
        _connScene:CreateComponent("Octree")
    end
    serverConn.scene = _connScene
end
```

---

崩溃不在出错的那一帧，而在几秒到几分钟后引擎内部的某次帧更新，位置随机，难以定位。

子节点/子组件由父对象强引用，不需要单独持有。

---

## ⚠️ Unicode 转义语法（AI 生成代码高频错误）

**错误信息**：`missing '{' near '"\u2'`

**原因**：Lua 5.4 的 Unicode 转义语法是 `\u{XXXX}`（花括号），**不是** JavaScript/JSON 风格的 `\uXXXX`。AI（LLM）生成代码时经常混淆这两种语法。

```lua
-- ❌ 错误：JavaScript/JSON 风格（Lua 不支持）
local star = "\u2605"
local heart = "\u2764"

-- ✅ 正确：Lua 5.4 花括号语法
local star = "\u{2605}"
local heart = "\u{2764}"

-- ✅ 也可以直接写 UTF-8 字符（文件须为 UTF-8 编码）
local star = "★"
local heart = "❤"
```

**建议**：遇到 Unicode 字符，优先直接写字符本身（如 `"★"`），避免转义语法问题。

---

## 📖 参考资料

1. **Urho3D Lua API**: https://urho3d.github.io/documentation/HEAD/_lua_scripting.html
2. **NanoVG C API**: https://github.com/memononen/nanovg
3. **Lua 5.4 手册**: https://www.lua.org/manual/5.4/

---
