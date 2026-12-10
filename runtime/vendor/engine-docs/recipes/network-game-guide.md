# UrhoX 联网游戏开发指南

使用 `VoxelPhysicsWorld` / `VoxelVolume` 的多人玩法，还需阅读 [体素物理联网开发](voxel-networking.md)：体素内容、色板和派生渲染由引擎处理，客户端按体素 Ready 语义接入交互，不必按普通实体的示例重复创建渲染组件。

## 快速开始

**1. 先决定单机还是多人**：读 `.project/settings.json` 的 `@runtime.multiplayer.enabled`。`true` → 写 `scripts/` 下的 `network/Client.lua` + `network/Server.lua`；`false` 或不存在 → 单机：`scripts/` 下已有 `network/Standalone.lua` 就写在那里，否则按脚手架写 `main.lua`。

**2. 文件布局**（`require("network.Server")`，目录名小写 `network`）：

```
scripts/
├── main.lua                 # 入口：只做运行模式分流
└── network/
    ├── Shared.lua           # 双端共用：事件名、变量名、注册函数（见 §4.2）
    ├── Server.lua           # 服务器逻辑（Headless，无渲染）
    ├── Client.lua           # 客户端逻辑（渲染 + 输入）
    └── Standalone.lua       # 单机逻辑
```

**3. 入口分流**（同 `examples/22-third-person-shooter/main.lua`；它的 `Server.lua` 按连接管理角色，玩家状态不要照抄，按 §10 / `examples/28-session-reconnect-skeleton` 用 `PlayerSessions`）：

```lua
---@type table
local Module             -- 标 table：不是每个模块都有 Stop，不标会报 undefined-field

function Start()
    if IsServerMode() then            -- 服务器进程（UrhoXServer）
        Module = require("network.Server")
    elseif IsNetworkMode() then       -- 联网客户端
        Module = require("network.Client")
    else                              -- 单机
        Module = require("network.Standalone")
    end
    Module.Start()
end

function Stop()
    if Module and Module.Stop then Module.Stop() end
end
```

- ⚠️ **不要用 `IsClientMode()` 区分联网客户端**：单机运行时它也返回 `true`（它只表示"不是服务器"）。联网客户端用 `IsNetworkMode()`；`IsServerMode()` 与 `IsNetworkMode()` 都为 `false` 即单机。
- 服务器进程启动时，引擎优先调用全局 `StartServer()`，没有则调用 `Start()`（都没有会告警）。用上面的 `main.lua` 时服务器走 `Start()` 即可；只有单文件、希望把服务端入口与 `Start()` 分开时才定义 `StartServer()`。`PlayerSessions.Server.Setup` 必须在其同步执行流内调用（§10）。

**4. 静默失败的硬规则**（违反时通常没有报错）：

| 规则 | 后果 |
|---|---|
| 远程事件：**接收方**先 `network:RegisterRemoteEvent(name)`，再 `SubscribeToEvent`；服务器在 `Start()` 一开头就注册全部事件，再做读档等耗时初始化 | 事件被静默丢弃（§4.2）；注册前到达的客户端请求（如 `ClientReady`）会丢，玩家要反复刷新才进得去 |
| 服务器权威：逻辑、判定、得分只在服务器算；客户端只发输入/请求 | 作弊、状态分叉 |
| `CreateChild/CreateComponent` 默认是 **REPLICATED**；客户端自建的节点和组件**必须显式 `LOCAL`** | 与服务器节点 ID 冲突、数据混乱（§2） |
| 服务器要同步的实体用 REPLICATED；渲染组件（模型/材质/光/相机）只在客户端以 LOCAL 创建 | 服务器无渲染，同步材质易出问题 |
| 时序：客户端先 `serverConnection.scene = scene_`，再发 `ClientReady`；服务器收到后才 `connection.scene = scene_` | `Can not handle LoadScene message without an assigned scene`（§9.1，推荐直接用 `PlayerSessions`） |
| 即使纯 NanoVG/卡牌游戏也必须创建 `Scene()` 作为同步媒介 | 无法同步（§9.2） |
| 移除网络节点用 `node:Dispose()`，不是 `node:Remove()` | 客户端长时间看不到节点消失（§7） |
| 客户端读节点 Vars 要在 ScriptObject 的 `DelayedStart()` 里，不要在 `NodeAdded` 里 | Vars 为空（§6） |
| 玩家身份：只信引擎认证的 `UserId`（§10），不要信 `connection.identity["user_id"]`、客户端发来的 id、地址端口 | 身份伪造、重连后状态丢失 |
| Variant 必须包装：`eventData["X"] = Variant(1)` | 事件数据为空 |
| 单条消息序列化后 ≤ 65535 字节（约 64KB）：每个远程事件、每个复制节点的创建（含全部 Vars 和组件初始数据）或增量更新各算一条 | 只打日志 `exceeds maximum 65535`，消息被丢弃，脚本无报错；大数据分块发送或只发增量 |

**5. 玩家会话**（加入/掉线/重连/离开）直接用 `urhox-libs/Network/PlayerSessions.lua`，见 §10；可跑骨架 `examples/28-session-reconnect-skeleton`。

---

## 1. 架构与运行模式

UrhoX 联网游戏采用**权威服务器**架构：

```
服务器 (Headless)：运行完整游戏逻辑（移动/碰撞/AI/得分），无渲染，实体用 REPLICATED 创建，
                  从 connection.controls 读取玩家输入
        ↕ Scene Replication（自动同步 REPLICATED 节点的变换、Vars、创建/删除）
客户端：渲染 + 用户输入，通过 connection.controls 发送输入，
        在 ScriptObject:DelayedStart 中为同步来的节点创建本地渲染组件，本地播放音效/粒子
```

### 1.1 运行模式函数

| 函数 | 说明 |
|---|---|
| `IsServerMode()` | 服务器进程 |
| `IsNetworkMode()` | 联网客户端 |
| `IsClientMode()` | "非服务器"，**单机时也为 true**，不要用它判断联网 |

这些全局函数在脚本加载时即可使用。

### 1.2 服务器全局变量

服务器 Lua 启动时注入，**仅服务器可用**，运行期不变：

| 变量 | 类型 | 说明 |
|---|---|---|
| `SERVER_MAX_PLAYERS` | int | 服务器连接人数上限，未配置时为 4（§1.3） |
| `SERVER_TICK_RATE` | int | 启动时确定的目标 Tick 频率，默认 60（§1.3） |
| `SERVER_MODE` | string | 多人模式（如 `"server_authoritative"`） |
| `SERVER_REGISTERED_PLAYERS` | int | 本局开始时实际参与的玩家数（如 8 人局匹配到 6 人，值为 6；补 AI 的人数见 §1.3） |
| `PERSISTENT_WORLD_KEY` | string | 常驻服房间标识，非空表示常驻服（§9.4） |

`SERVER_REGISTERED_PLAYERS` 是开局快照，不是在线人数；实时在线人数用 `network:GetClientConnections()`。本地直连 / 开发模式没有玩家配置，它恒为 **0**：按 §1.3 的公式补 AI 会补满全部席位，本地测试时要考虑这种情况。

### 1.3 联机与匹配配置

联机参数写在项目源配置 `.project/settings.json` 的 **`@runtime.multiplayer`** 里；构建后 `@runtime` 的内容提升到运行时 `settings.json` 顶层，运行时读的是 `multiplayer.*`。不要把这些字段放到源配置根级。下例开启 4 人联机，等待真人，60 秒未满员时以 AI 席位开局：

```json
{
  "@runtime": {
    "multiplayer": {
      "enabled": true,
      "max_players": 4,
      "background_match": false,
      "server_fps": 60,
      "match_info": {
        "desc_name": "free_match_with_ai",
        "player_number": 4,
        "immediately_start": false,
        "match_timeout": 60
      }
    }
  }
}
```

| 字段（相对 `@runtime.multiplayer`） | 默认 | 用途与约束 |
|---|---|---|
| `max_players` | `4` | 服务器连接人数上限，整数 **1–100**；快速匹配设为 `1` 时每位玩家独占一个游戏服实例，仍是联网玩法 |
| `background_match` | `false` | `true` 时先加载游戏脚本，后台匹配、连服；客户端必须等 `ServerReady`（§9.3） |
| `match_info.desc_name` | `"free_match_with_ai"` | `free_match` 等满员；`free_match_with_ai` 允许超时后以 AI 补位 |
| `match_info.player_number` | `max_players` | 目标开局人数，正整数且 **≤ `max_players`**；与服务器容量不同时要显式配置 |
| `match_info.immediately_start` | `false` | `true` 时不等满员即开局 |
| `match_info.match_timeout` | `60` 秒 | **仅 `free_match_with_ai` 生效**：到时真人不足也开局 |
| `server_fps` | `60` | 服务器目标 Tick 频率；旧项目的 `server_tick_rate` 仍可用，两者都有时 `server_fps` 优先 |

- `background_match` 与 `persistent_world.enabled` 互斥，同时开启时常驻服优先（§9.4）。`match_info` 只描述快速匹配；手动建房由房主 `StartGame` 开局，不按这里的超时补人。
- 按玩法选择：真人满员再开用 `free_match`（`match_timeout` 不会让它补 AI 或转单机）；等真人、超时补 AI 用 `free_match_with_ai`；不等其他玩家用 `immediately_start = true`（仍要匹配服务分配游戏服并连服，不是本地游玩）；私有单人游戏服用 `max_players = 1`、`player_number = 1`。不连服的本地游玩分支由 [自定义大厅](custom-lobby.md#在入口中运行本地游戏) 实现。
- **AI 由游戏脚本创建和驱动**，匹配平台只确定真人名单。普通匹配局的补位数是 `math.max(0, player_number - SERVER_REGISTERED_PLAYERS)`，`player_number` 取项目配置（脚本里写成与配置一致的常量）；只有它等于 `max_players` 时才能用 `SERVER_MAX_PLAYERS` 代替。常驻服不要套这个开局公式，按当前连接管理角色。
- 匹配超时不等于服务故障：超时补 AI 后仍要连接真实游戏服；匹配服务或游戏服不可用时不会靠 AI 补位，也不会自动回落本地（§9.5）。

**Tick 频率**：优先级 **UrhoXServer 命令行 `-fps` > `server_fps` > `server_tick_rate` > 默认 60**；平台托管的服务器命令行由平台控制，游戏脚本不能加参数。结果在脚本加载时注入 `SERVER_TICK_RATE`，是目标帧率，**不是实测 FPS**；运行中不可变，给这个全局变量赋值不会改引擎帧率，改配置后要构建并启动新实例。调高 Tick 不能解决卡顿，只会增加每秒的逻辑和同步量：先用 §8.3 的连接统计定位延迟、丢包、同步量和逻辑耗时，移动抖动查 §7.1 的插值与相机。

---

## 2. 节点创建模式

| 模式 | 常量 | 说明 |
|---|---|---|
| REPLICATED | `REPLICATED` | 同步到所有客户端（**默认值**） |
| LOCAL | `LOCAL` | 只存在于当前端 |

```lua
-- 服务器：游戏实体 REPLICATED，Vars 随节点同步
local node = scene_:CreateChild("Player", REPLICATED)
node.position = Vector3(x, y, z)
node:SetVar("EntityType", Variant("player"))

-- 客户端：所有节点和组件都显式 LOCAL
local cameraNode = scene_:CreateChild("Camera", LOCAL)
local model = node:CreateComponent("StaticModel", LOCAL)
local light = lightNode:CreateComponent("Light", LOCAL)
```

| 内容 | 服务器 | 客户端 |
|---|---|---|
| 游戏实体节点 | REPLICATED | 自动同步 |
| StaticModel / 材质 | 不创建 | LOCAL，根据节点 Vars 创建 |
| 地面/墙壁等环境 | LOCAL | LOCAL（各端独立创建） |
| 光照 / 相机 | 不创建 | LOCAL |
| 音效 / 粒子 | 不创建 | LOCAL，由远程事件触发（§12） |

---

## 3. 节点变量同步（Node Vars）

Vars 随 REPLICATED 节点自动同步，更新时也会同步。

```lua
-- 服务器
node:SetVar("EntityType", Variant("enemy"))
node:SetVar("Health", Variant(100.0))
node:SetVar("Color", Variant(Vector3(1.0, 0.5, 0.0)))

-- 客户端：读取前检查非空
local typeVar = node:GetVar("EntityType")
if typeVar and not typeVar:IsEmpty() then
    local entityType = typeVar:GetString()
end
local health = node:GetVar("Health"):GetFloat()
```

支持的类型：`Variant(123)`→`GetInt()`，`Variant(1.5)`→`GetFloat()`，`Variant(true)`→`GetBool()`，`Variant("s")`→`GetString()`，`Vector2/Vector3/Quaternion/Color`→`GetVector2()/GetVector3()/GetQuaternion()/GetColor()`。变量名建议在 `Shared.VARS` 中统一定义（§4.2）。

---

## 4. 远程事件（Remote Events）

### 4.1 事件注册（重要！）

**远程事件必须由接收方先注册才会被处理**（安全机制），漏注册没有任何报错。服务器接收客户端事件 → 服务器注册；客户端接收服务器事件 → 客户端注册；两端事件名必须一致。

### 4.2 推荐：Shared.lua 统一定义

事件名、变量名、注册函数集中在一个文件（本指南唯一的 Shared.lua 示例）：

```lua
-- scripts/network/Shared.lua
local Shared = {}

Shared.EVENTS = {
    CLIENT_READY  = "ClientReady",     -- 客户端 -> 服务器
    ASSIGN_PLAYER = "AssignPlayer",    -- 服务器 -> 客户端
    PLAYER_DIED   = "PlayerDied",
    PLAY_SOUND    = "PlaySound",
    PLAY_PARTICLE = "PlayParticle",
}

Shared.VARS = {
    ENTITY_TYPE = "EntityType", ENTITY_ID = "EntityId",
    PLAYER_ID = "PlayerId", PLAYER_NAME = "PlayerName", PLAYER_COLOR = "PlayerColor",
}

-- 服务器接收的事件（客户端发送）
Shared.SERVER_EVENTS = { Shared.EVENTS.CLIENT_READY }
-- 客户端接收的事件（服务器发送）
Shared.CLIENT_EVENTS = {
    Shared.EVENTS.ASSIGN_PLAYER, Shared.EVENTS.PLAYER_DIED,
    Shared.EVENTS.PLAY_SOUND, Shared.EVENTS.PLAY_PARTICLE,
}

function Shared.RegisterServerEvents()
    for _, name in ipairs(Shared.SERVER_EVENTS) do network:RegisterRemoteEvent(name) end
end

function Shared.RegisterClientEvents()
    for _, name in ipairs(Shared.CLIENT_EVENTS) do network:RegisterRemoteEvent(name) end
end

return Shared
```

服务器 `Start()` 调用 `Shared.RegisterServerEvents()`，客户端 `Start()` 调用 `Shared.RegisterClientEvents()`，然后再 `SubscribeToEvent`。

### 4.3 发送与订阅

```lua
-- 客户端 -> 服务器（第二个参数 true = inOrder/有序）
local serverConnection = network:GetServerConnection()
local data = VariantMap()
data["PlayerName"] = Variant("Player1")
serverConnection:SendRemoteEvent(Shared.EVENTS.CLIENT_READY, true, data)

-- 服务器 -> 单个客户端
connection:SendRemoteEvent(Shared.EVENTS.ASSIGN_PLAYER, true, data)

-- 服务器 -> 所有客户端
network:BroadcastRemoteEvent(Shared.EVENTS.PLAY_SOUND, true, data)

-- 接收（两端写法相同；服务器端用 eventData["Connection"] 得到发送者）
function HandleAssignPlayer(eventType, eventData)
    local playerId = eventData["PlayerId"]:GetInt()
end
SubscribeToEvent(Shared.EVENTS.ASSIGN_PLAYER, "HandleAssignPlayer")   -- 按名字订阅：处理函数要先定义（通常放在 Start() 里）
```

服务器处理客户端事件时，发送者连接来自 `eventData["Connection"]:GetPtr("Connection")`。**客户端发来的数据一律视为不可信**，在服务器校验后再用。

---

## 5. 玩家输入同步

`connection.controls` 在客户端与服务器之间同步输入：`yaw`、`pitch`（float）、`buttons`（uint 位标志）。

```lua
-- 客户端：每帧写入（unreliable 通道）
function HandleUpdate(eventType, eventData)
    local conn = network:GetServerConnection()
    if not conn then return end
    conn.controls.yaw = targetYaw_
    local buttons = 0
    if input:GetKeyDown(KEY_SPACE) then buttons = buttons | 1 end   -- bit 0: 跳跃
    if input:GetKeyDown(KEY_SHIFT) then buttons = buttons | 2 end   -- bit 1: 加速
    conn.controls.buttons = buttons
end
```

```lua
-- 服务器：读取。玩家表由 PlayerSessions 维护（§10）；
-- 用 ForEachOnline 而非 ForEach：宽限期内玩家的 connection 是 nil
local PlayerSessions = require("urhox-libs.Network.PlayerSessions")

function HandleUpdate(eventType, eventData)
    local dt = eventData["TimeStep"]:GetFloat()
    PlayerSessions.Server.ForEachOnline(function(entry, conn)
        local isJumping = (conn.controls.buttons & 1) ~= 0
        entry.state.targetAngle = math.rad(conn.controls.yaw)
        -- 更新玩家状态...
    end)
end
```

### 5.1 脉冲按键（SetPulseButtonMask）

`controls.buttons` 走 unreliable 通道：持续按键（加速）丢一帧无妨，但**脉冲按键**（跳跃、技能）只持续一帧，丢包或服务器低帧率下多帧输入被合并覆盖就会丢失。服务器对连接调用 `connection:SetPulseButtonMask(mask)`，指定哪些 bit 走 reliable 通道并保证至少被服务器逻辑看到一个 tick：

```lua
local CTRL = { JUMP = 1, BOOST = 2 }

-- 在 PlayerSessionJoined / PlayerSessionReconnected（或 ClientIdentity）里对该连接调用一次
connection:SetPulseButtonMask(CTRL.JUMP)   -- 只放脉冲位，不要放持续按键
```

只需服务端调用一次，引擎自动同步给客户端；只有 Web（WASM）构建的客户端忽略该掩码（走 WebSocket/TCP，脉冲位随普通 `controls` 发送）。

---

## 6. 客户端渲染组件创建

### 6.1 问题：NodeAdded 时 Vars 尚未同步

客户端 `NodeAdded` 触发时，节点 Vars **还没同步过来**，此时 `GetVar` 返回空。

### 6.2 方案：ScriptObject + DelayedStart

`DelayedStart()` 在节点完全初始化（Vars 已同步）后触发，无需自己维护队列。服务器创建节点时附加 ScriptObject（会复制到客户端）：

```lua
-- 服务器
function CreatePlayerEntity(playerId, color, spawnPos)
    local node = scene_:CreateChild("Player", REPLICATED)
    node.position = spawnPos
    node:SetVar("EntityType", Variant("player"))
    node:SetVar("PlayerId", Variant(playerId))
    node:SetVar("Color", Variant(color))            -- Vector3
    node:CreateScriptObject("network/EntityRenderer.lua", "EntityRenderer")
    return node
end
```

文件路径相对资源根 `scripts/`（这里即 `scripts/network/EntityRenderer.lua`），要带 `.lua` 后缀；路径写错时只打日志 `Could not find resource`、返回 nil，不报 Lua 错误，客户端也就没有渲染。

```lua
-- scripts/network/EntityRenderer.lua（客户端渲染）
---@class EntityRenderer : LuaScriptObject
EntityRenderer = ScriptObject()

function EntityRenderer:DelayedStart()
    if IsServerMode() then return end            -- 服务器 Headless，跳过渲染

    local node = self.node
    local typeVar = node:GetVar("EntityType")
    if not typeVar or typeVar:IsEmpty() then return end

    if typeVar:GetString() == "player" then
        local colorVar = node:GetVar("Color")
        local c = (colorVar and not colorVar:IsEmpty()) and colorVar:GetVector3() or Vector3(1, 1, 1)

        local model = node:CreateComponent("StaticModel", LOCAL)   -- LOCAL：不同步回服务器
        model:SetModel(cache:GetResource("Model", "Models/Sphere.mdl"))
        local mat = Material:new()
        mat:SetTechnique(0, cache:GetResource("Technique", "Techniques/PBR/PBRNoTexture.xml"))
        mat:SetShaderParameter("MatDiffColor", Variant(Color(c.x, c.y, c.z, 1.0)))
        model:SetMaterial(mat)
        model.castShadows = true
    end
    -- elseif "enemy" / "item" ...：同理按类型创建
end
```

回调：`Start()`（Vars 可能未同步）、`DelayedStart()`（Vars 已同步，**用于创建渲染组件**）、`Update(timeStep)`、`FixedUpdate(timeStep)`、`Stop()`。

⚠️ **只定义需要的回调**：引擎检测到 ScriptObject 定义了 `Update`/`FixedUpdate` 就每帧调用，空函数也有开销。

---

## 7. 网络节点生命周期

**移除网络节点必须用 `node:Dispose()`，不要用 `node:Remove()`**。`Remove()` 后 Lua 变量仍持有引用，节点要等 Lua GC 回收才真正删除并通知客户端（可能延迟数秒以上）；`Dispose()` 立即断开 Lua 引用、立即从场景删除并向客户端发送删除。

```lua
node:Dispose()   -- 服务器移除 REPLICATED 节点
```

另一种做法是双端都设 `network.replicateRemovalOnDetach = true`：节点一离开场景就向客户端发删除，`Remove()` 也能及时生效。默认关闭，未开启时仍用 `Dispose()`。

客户端可监听 `NodeRemoved` 做本地清理：

```lua
function Start()
    SubscribeToEvent(scene_, "NodeRemoved", "HandleNodeRemoved")
end

function HandleNodeRemoved(eventType, eventData)
    local node = eventData["Node"]:GetPtr("Node")
    local id = node:GetVar(Shared.VARS.ENTITY_ID)
    if id and not id:IsEmpty() then localEntityCache_[id:GetInt()] = nil end
end
```

### 7.1 位置插值与相机跟随

引擎自动为客户端上的 REPLICATED 节点做位置插值（平滑网络包之间的移动）。客户端可调 `scene_.smoothingConstant`（默认 50，越大跟得越紧）和 `scene_.snapThreshold`（默认 5 米，单次跳变超过它直接瞬移，传送不会被拉成滑动）。**相机跟随不要再加自己的 lerp**：两套插值速度不同，相机与目标的相对位置每帧变化，表现为抖动。直接跟随插值后的位置：

```lua
-- ✅ 直接跟随，保持相对位置恒定
cameraNode_.position = Vector3(targetPos.x, currentPos.y, targetPos.z)
-- ❌ cameraPos = cameraPos + (targetPos - cameraPos) * smoothSpeed * dt
```

---

## 8. 兴趣管理与连接统计

### 8.1 NetworkPriority

`NetworkPriority` 组件按距离降低节点**增量更新**（变换、Vars、组件属性）的频率以省带宽；节点创建和删除照常发送。服务器每次网络更新对每个连接算 `max(basePriority - distance * distanceFactor, minPriority)` 并累加，累计满 100 才发一次该节点的更新（期间的变化合并发送）：100 = 每次都发，50 = 隔一次发。`minPriority` 是**下限**，不是"低于就不发"的阈值；保持默认 0 时，足够远的节点会一直停在旧状态。

```lua
local node = scene_:CreateChild("Enemy", REPLICATED)   -- 服务器上的同步实体
local p = node:CreateComponent("NetworkPriority", REPLICATED)
p.basePriority = 100.0        -- 默认 100：每次网络更新都发
p.distanceFactor = 0.5        -- 每米降低的优先级，默认 0（不按距离衰减）
p.minPriority = 20.0          -- 下限：再远也至少每 5 次更新发一次；0 = 远处节点冻结
p.alwaysUpdateOwner = true    -- 默认 true：对拥有者连接不节流（需设置 owner，见下）
```

`alwaysUpdateOwner` 只认 `node.owner`：服务器要对玩家实体调用 `node:SetOwner(connection)`，重连换了新连接要重设（用 `PlayerSessions` 时在 `onActivated = function(entry) entry.state.node:SetOwner(entry.connection) end` 里设，首次和重连都会调用）。没设 owner 时玩家自己的实体也按距离节流。

### 8.2 观察者位置

距离按节点世界坐标到 `connection.position` 算。这个值由客户端上报，客户端从没设置时是原点：

```lua
local conn = network:GetServerConnection()
conn.position = cameraNode_.worldPosition
conn.rotation = cameraNode_.worldRotation   -- 可选
```

### 8.3 连接统计

`connection.bytesInPerSec` / `bytesOutPerSec` 是字节/秒，约每秒刷新一次，可以直接显示（连上后第一秒读数为 0）。`roundTripTime` 不能直接显示：只有 SLikeNet 传输会填，原生默认的 KCP 和 Web 端的 WebSocket 下**恒为 0**。显示延迟要用远程事件自己测往返（服务器原样回传序号）：

```lua
-- 服务器（Start() 里先 network:RegisterRemoteEvent("Ping")，再 SubscribeToEvent("Ping", "HandlePing")）
function HandlePing(eventType, eventData)
    local reply = VariantMap()
    reply["Seq"] = eventData["Seq"]
    eventData["Connection"]:GetPtr("Connection"):SendRemoteEvent("Pong", true, reply)
end
```

```lua
-- 客户端（Start() 里先注册并订阅 "Pong"）；Update 里每秒调一次 SendPing()，rttMs_ 为往返毫秒数
local pingSeq_, pingSentAt_, rttMs_ = 0, 0, 0
function SendPing()
    local conn = network:GetServerConnection()
    if not conn then return end
    pingSeq_ = pingSeq_ + 1
    pingSentAt_ = time.elapsedTime
    local data = VariantMap()
    data["Seq"] = Variant(pingSeq_)
    conn:SendRemoteEvent("Ping", true, data)
end

function HandlePong(eventType, eventData)
    if eventData["Seq"]:GetInt() == pingSeq_ then   -- 只认最新一次
        rttMs_ = (time.elapsedTime - pingSentAt_) * 1000
    end
end
```

踢出连接用 `connection:Disconnect()`（`Connection:Disconnect(waitMSec)`）。引擎脚本接口没有 IP 封禁（`Ban`）。

---

## 9. 连接管理

### 9.1 场景关联时序（重要！）

服务器设置 `connection.scene` 会立刻触发全量场景同步（之后只发增量）。若此时客户端还没设置 `serverConnection.scene`，报：

```
ERROR: Can not handle LoadScene message without an assigned scene
```

正确时序：

1. **客户端**先 `serverConnection.scene = scene_`
2. **客户端**发 `ClientReady` 远程事件
3. **服务器**收到 `ClientReady` 后才 `connection.scene = scene_`

**不要在 `ClientConnected` 里设 `connection.scene`**（客户端还没准备好）。使用 `PlayerSessions` helper（§10）时，双端各把 `scene` 传给 `Setup`，这套握手由它代办。手写时：

```lua
-- 服务器（连接层；玩家状态的创建/销毁不要放在这里，见 §10）
function Start()
    Shared.RegisterServerEvents()
    SubscribeToEvent(Shared.EVENTS.CLIENT_READY, "HandleClientReady")
end

function HandleClientReady(eventType, eventData)
    local connection = eventData["Connection"]:GetPtr("Connection")
    connection.scene = scene_      -- 触发全量同步
end
```

`ClientConnected` / `ClientDisconnected` 是 transport 级信号，断线重连时同一玩家会反复产生：用它们创建或销毁玩家状态，玩家一掉线状态就没了。

### 9.2 Scene 是同步的必要媒介

纯 2D、卡牌、NanoVG 游戏**也必须创建 `Scene()`**，否则 `connection.scene` 无处可设，无法同步 REPLICATED 节点，并报 LoadScene 错误：

```lua
scene_ = Scene()
scene_:CreateComponent("Octree", LOCAL)   -- 有渲染需求时
```

### 9.3 客户端连接处理

用 `PlayerSessions.Client.Setup`（§10.3）时握手由它代办：连接建立前每 `retrySec` 秒重试上报就绪，但只持续 `timeoutSec`（默认 30 秒），之后停止重试并调用 `onRestoreTimeout`。后台匹配可能比这更久，所以仍要订阅 `ServerReady`，在回调里 `if PlayerSessions.Client.IsWaiting() then PlayerSessions.Client.RequestSnapshot() end`（重新上报就绪并重新计时）。手写时看 `Start()` 里有没有连接：

- **普通匹配、常驻服**（§9.4）：Lobby 收到 `ServerReady` 后才加载游戏脚本，`Start()` 时连接已建立，直接握手；**不要再等 `ServerReady`**（已经触发过，等它会一直卡在"连接中"）。
- **后台匹配**（TapCode 配置了 background match）：游戏脚本先运行、匹配在后台进行，`Start()` 时 `GetServerConnection()` 为 nil。订阅 `ServerReady`（无数据字段，仅信号；表示服务器已连接且脚本已加载），在回调里握手。`ServerReady` 首次进入和 Lobby 级重连都会触发，不能用来判断是否重连。

```lua
local serverConnection_ = nil

function Start()
    Shared.RegisterClientEvents()                       -- 1. 注册要接收的远程事件
    SubscribeToEvent(Shared.EVENTS.ASSIGN_PLAYER, "HandleAssignPlayer")
    SubscribeToEvent("ServerDisconnected", "HandleServerDisconnected")
    if network:GetServerConnection() then
        HandleServerReady()                             -- 普通匹配 / 常驻服：连接已就绪
    else
        SubscribeToEvent("ServerReady", "HandleServerReady")   -- 后台匹配
    end
end

function HandleServerReady()
    serverConnection_ = network:GetServerConnection()
    serverConnection_.scene = scene_                    -- 2. 先设场景
    serverConnection_:SendRemoteEvent(Shared.EVENTS.CLIENT_READY, true)  -- 3. 再通知服务器
end

function HandleServerDisconnected()
    serverConnection_ = nil   -- 显示断线提示
end
```

### 9.4 常驻服（Persistent World）

TapCode 配置 `persistent_world` 后，服务器持续运行，玩家随时加入/离开（沙盒、公共社交、IO 类游戏）。房间发现、空闲超时（最后一人离开后计时关闭）由引擎和 Lobby 处理。

**客户端**：Lobby 收到 `ServerReady` 后才加载游戏脚本，`Start()` 里 `network:GetServerConnection()` 已可用，直接握手（§9.3，或用 `PlayerSessions`）。**不要等 `ServerReady`**：它已经触发过，等它会一直卡在"连接中"。

**服务端**：

- 与 `background_match` 互斥，同时启用时 `persistent_world` 优先（后台匹配被强制关闭）
- 同一个游戏可能同时运行多个服务器实例：Lobby 先找可加入的实例，加入失败（如已满）就新建一个。不要假设只有一个实例，"全服唯一"的状态不要只存在某个实例的内存里
- `Start()` 时可能没有任何玩家，初始化不能依赖玩家数量
- 不要用 `SERVER_REGISTERED_PLAYERS`（开局快照），用 `network:GetClientConnections()` 取实时人数
- 玩家离开再加入是新会话（可能进到另一个实例），不会自动恢复状态；要保留进度用云变量（serverCloud）

### 9.5 匹配失败、取消与本地回落

自定义 `lobby_runtime` 里通过 `ctx.client` 接收匹配失败与取消；动作回调与全局 `client:OnError` 怎么分工、怎么避免同一次失败处理两遍，见 [自定义大厅 §9.3](custom-lobby.md#93-全局订阅cbnil-注销)。

- `StartMatch` 的 `opts.onError` 只覆盖**请求被拒**，同一次拒绝还会以 `errorType == "START_GAME"` 广播到 `client:OnError`。`onStarted()` 只表示请求已受理，不表示已匹配成功。
- 受理后的失败 / 取消走 `client:OnError`，`errorType == "MATCH_STATUS_CHANGED"`：它不区分失败与取消，也不能凭 `errorCode == 0` 判断成功，项目要自己记住是否主动取消，免得把主动取消当成服务故障。
- 开局通知失败是 `GAME_START`（不同于请求失败的 `START_GAME`）；连服失败走系统通知（`SystemNotification.Id.ConnectInitiateFailed` / `ConnectFailedRetry`，见 [自定义大厅 §10](custom-lobby.md#10-生命周期--错误--系统弹窗--关键约定)）。只监听 `StartMatch` 的 `onError` 覆盖不了整个进局流程。
- `client:IsMatching()` 是大厅控制层（引擎内置、负责匹配状态、连服和切换游戏脚本的部分，项目脚本无法直接访问）推送的状态缓存，异步失败 / 取消后可能还暂时是 `true`。不要拿它判断流程结束，界面由回调和项目自己的状态机驱动。

快速匹配常见的 `MatchErrorCode`（只用于匹配操作，房间 / 连服操作里数值相同的错误码含义不同）：

| 错误码 | 名称 | 含义与处理 |
|---|---|---|
| `0` | `M_SUCCESS` | 请求成功；异步状态通知不带错误码时也给 `0`，要结合事件来源判断 |
| `1` | `M_INVALID_TEAM` | 房间 / 队伍无效；回大厅重新整理房间状态 |
| `2` | `M_ALREADY_MATCHING` | 已在匹配；不要重复发起 |
| `3` | `M_AMS_TIMEOUT` | 匹配服务响应超时；与 §1.3 等真人的 `match_timeout` 无关 |
| `4` | `M_NOT_GAME_CHANNEL` | 不是允许进游戏的连接 |
| `5` | `M_USER_IN_GAMING` | 当前玩家已在游戏中；先处理已有会话 / 重连 |
| `6`–`9` | `M_SELF_NOT_IN_USER_LIST` / `M_OTHER_USER_NOT_IDLE` / `M_OTHER_USER_NOT_IN_TEAM` / `M_USE_USER_LIST_WITHOUT_TEAM` | 玩家列表与队伍或空闲状态不一致；按大厅流程重新整理成员 |
| `10` | `M_TOO_FREQUENT` | 请求太频繁；延后重试、合并重复操作 |
| `11` | `M_PLAYER_BANNED` | 玩家被该游戏封禁；展示原因，停止自动重试 |

项目 ID 缺失等本地校验还可能返回负数（如 `-3`）。未知错误保留原始 `errorType`、错误码和文案用于排查，不要都解释成“人数不足”。

**引擎不会在匹配或游戏服不可用时自动回落本地**：默认流程会提示错误或重连，后台匹配有有限次重试，但不会替项目启动单人玩法。

- 还没发起联机时，可以在大厅里直接运行本地玩法，见 [在入口中运行本地游戏](custom-lobby.md#在入口中运行本地游戏)。
- 已经发起联机后，`CancelMatch()` 返回、`IsMatching() == false`、项目状态机标记已取消、`LeaveRoom` 的 `onLeft`，都**不能**证明大厅控制层已经停下：迟到的开局通知仍可能让它连服，并在 `ServerReady` 时切换游戏脚本，打断已启动的本地玩法。目前公共接口没有可验证的终止信号，所以“取消 / 离房后立即启动本地玩法”不能当通用回落方案；失败时更新项目的失败界面，沿用平台的重试、返回大厅或重连流程。改 `multiplayer.enabled`、设 `immediately_start` 或建 1 人房间，也不会把在途的联机流程变成本地分支。
- 本地游玩时云变量、广告、成就等平台能力仍要求登录、配置和网络，见 [本地游玩的平台能力](custom-lobby.md#本地游玩的平台能力)。

---

## 10. 玩家会话与断线重连

### 10.1 客户端会话状态

Lobby 级重连会重建 LuaScript 子系统，客户端 `Start()` 在首次进入和重连后都会执行。在 `Start()` 内同步查询：

| API | 首次进入 | Lobby 级重连 |
|---|---|---|
| `network:IsReconnectSession()` | `false` | `true` |
| `network:GetSessionId()` | 同一局的稳定字符串 ID | 与首次进入相同 |

`GameSessionStarted` 事件携带 `IsReconnect` / `SessionId`，**非必需路径**：必须在 `Start()` 内订阅（事件在 `Start()` 返回后立刻触发且只触发一次）；后台匹配下 `SessionId` 可能为空，判断重连用 `IsReconnect`，不要看 `SessionId` 是否为空。transport 级 `NetworkReconnecting` / `NetworkReconnected` 保留原 Connection 和 Lua 状态，不会重新触发会话事件。

> **⚠️ 客户端与服务端的重连判定可能不一致，权威在服务端。** `IsReconnectSession()` 是 Lobby 的本地推断，只用于 UI 提示（如"正在恢复对局"）；例如客户端以为在重连，但服务端宽限期已过，服务端发的就是 `PlayerSessionJoined`。状态是恢复还是重建，一律以服务端事件/快照为准。

直连测试（不经大厅）下 `IsReconnectSession()` 恒为 `false`、`GetSessionId()` 恒为空串，这是路径差异。

### 10.2 服务端会话事件与可信身份

> **可信身份只有一个：引擎认证后的 `UserId`**——即 `PlayerSessionJoined` / `PlayerSessionReconnected` 事件的 `eventData["UserId"]:GetInt64()`，或 `PlayerSessions.Server.FromConnection(connection).userId`。serverCloud 数据、排行榜、扣费都按认证 `UserId` 记账。以下都**不可作为玩家身份**：
> - 客户端远程事件里带的 id：客户端可以随便填。
> - `connection.identity["user_id"]`：生产环境引擎会校验 auth_key、失败即断开，但游戏脚本自己订阅的 `ClientIdentity` 回调对认证失败的连接也会执行（所有回调返回后才断开）；开发模式不校验，缺 id 时自动分配。
> - Connection 对象、地址端口：重连后是新连接，按它存的状态会丢。

四个本地事件互斥地描述玩家会话（服务端；`Connection` 参数仅在前三个中提供）：

| 事件 | 语义 |
|---|---|
| `PlayerSessionJoined` | 玩家首次进入，创建业务状态 |
| `PlayerSessionDisconnected` | 暂时掉线，进入宽限期（`ReconnectTimeout` 秒）；不要销毁业务状态 |
| `PlayerSessionReconnected` | 宽限期内回来或顶号替换活跃连接，重绑连接并发全量快照 |
| `PlayerSessionLeft` | 宽限超时、主动退出或被踢；最终清理。无 `Connection`；`Reason` 如 `ReconnectTimeout`、`ClientLeaving`、`GiveUpReconnect` 或踢出原因 |

脚本启动前已发生的会话事件由引擎在脚本就绪后一次性回放，所以订阅必须在启动流程的同步执行流里完成。引擎只提供生命周期信号，不自动保存/恢复业务状态，快照内容和序列化由游戏决定。

### 10.3 PlayerSessions helper（推荐）

`urhox-libs/Network/PlayerSessions.lua` 封装了这套编排，游戏只提供"建玩家 / 填快照 / 销毁玩家"。完整回调清单见文件头。

**必填回调**：服务端 `Setup` 必须给 `onCreatePlayer` 和 `onBuildSnapshot`，客户端 `Setup` 必须给 `onApplySnapshot`；没有要恢复的状态也要写成空函数。缺了 `Setup` 直接报错（`config.onBuildSnapshot 必填` / `config.onApplySnapshot 必填`），后面的握手、复制都不会发生。

**服务端**：

```lua
local PlayerSessions = require("urhox-libs.Network.PlayerSessions")
local nextTeam_ = 0

function Start()   -- 或 StartServer()
    scene_ = Scene()
    scene_:CreateComponent("Octree", LOCAL)

    -- ⚠️ Setup 必须在启动的同步执行流里调用
    PlayerSessions.Server.Setup({
        scene = scene_,    -- 客户端就绪后 helper 自动赋 connection.scene

        -- 首次加入：只建业务状态（含队伍等首次分配），此刻不要碰 connection.scene
        onCreatePlayer = function(userId, connection)
            nextTeam_ = 1 - nextTeam_
            return { node = scene_:CreateChild("Player", REPLICATED), score = 0, teamId = nextTeam_ }
        end,

        -- 首次激活与重连恢复共用；往传入的 snapshot 里填，不是返回新 map
        onBuildSnapshot = function(entry, isRestore, snapshot)
            snapshot["TeamId"] = Variant(entry.state.teamId)   -- 客户端两个回调都会读
            snapshot["Score"] = Variant(entry.state.score)
            snapshot["PosX"] = Variant(entry.state.node.position.x)
            -- helper 会自动在快照里带上 user_id，客户端用 PlayerSessions.Client.GetUserId() 取
        end,

        -- 掉线只暂存；timeout 仅供展示，到期由引擎判定
        onDisconnected = function(entry, timeout) end,

        -- 终态：宽限超时 / 主动退出 / 被踢
        onDisposePlayer = function(entry, reason)
            if entry.state.node then entry.state.node:Dispose() end
        end,
    })

    network:RegisterRemoteEvent("PlayerAction")
    SubscribeToEvent("PlayerAction", "HandlePlayerAction")
end

-- 用连接反查玩家；查不到就忽略（未认证连接，或玩家已离开）
function HandlePlayerAction(eventType, eventData)
    local entry = PlayerSessions.Server.FromConnection(eventData["Connection"]:GetPtr("Connection"))
    if not entry then return end
    entry.state.score = entry.state.score + 1

    local payload = VariantMap()
    payload["UserId"] = Variant(tostring(entry.userId))   -- userId 上 wire 用字符串
    payload["Score"] = Variant(entry.state.score)
    PlayerSessions.Server.ForEachOnline(function(_, conn)  -- 广播用 ForEachOnline，ForEach 会遇到 nil connection
        conn:SendRemoteEvent("ScoreChanged", true, payload)
    end)
end
```

**客户端**：

```lua
local PlayerSessions = require("urhox-libs.Network.PlayerSessions")
local myTeam_, myScore_ = 0, 0
local restoring_, showRetry_ = false, false   -- UI 据此显示"正在恢复" / "重试"按钮

local function ApplyState(data)   -- 首次与恢复收到同一种快照
    myTeam_ = data["TeamId"]:GetInt()
    myScore_ = data["Score"]:GetInt()
    restoring_, showRetry_ = false, false
end

function Start()
    scene_ = Scene()
    network:RegisterRemoteEvent("ScoreChanged")
    SubscribeToEvent("ScoreChanged", "HandleScoreChanged")

    PlayerSessions.Client.Setup({
        scene = scene_,   -- helper 在上报就绪之前完成 serverConnection.scene 赋值
        onRestoreBegin = function() restoring_ = true end,       -- 仅 UI，来自 IsReconnectSession()
        onFreshStart = function(data) ApplyState(data) end,      -- 服务端判定首次：在这里做首次初始化
        onApplySnapshot = function(data) ApplyState(data) end,   -- 服务端判定恢复
        -- 等快照超时：显示重试按钮，点击时调 PlayerSessions.Client.RequestSnapshot()（重新上报就绪、重新计时）
        onRestoreTimeout = function(elapsed) showRetry_ = true end,
    })
end

function HandleScoreChanged(eventType, eventData)
    if PlayerSessions.Client.IsWaiting() then return end   -- 等权威快照时忽略增量
    -- 广播事件必须按 UserId 过滤，否则别人的分数会写进自己的显示
    if eventData["UserId"]:GetString() ~= PlayerSessions.Client.GetUserId() then return end
    myScore_ = eventData["Score"]:GetInt()
end
```

`onFreshStart` 与 `onApplySnapshot` 收到的是同一种快照（服务端首次激活时也跑 `onBuildSnapshot`），首次才需要的权威分配（队伍、出生点、随机种子）直接从 `onFreshStart(data)` 取。二者只会调用一个，这是判断状态该恢复还是重建的唯一权威来源。

**手写时必须守住的三点**（helper 已代办）：

1. **单表，不要双表**：顶号（新连接替换同一用户的活跃连接）**也**触发 `PlayerSessionReconnected`，且被顶号的旧连接断开时不再发 `PlayerSessionDisconnected`，没有事件会清掉陈旧的 `Connection`。判据是"表里有没有这个 userId"，不是"在不在断线集合里"。
2. 不能在收到 start 事件时就设 `connection.scene` / 推快照（§9.1）。
3. 首次/重连的权威判定在服务端。

可跑骨架：`examples/28-session-reconnect-skeleton`。

---

## 11. 获取玩家昵称

全局函数 `GetUserNickname` 批量查询昵称，**服务端和客户端通用**：

```lua
GetUserNickname({
    userIds = { 12345, 67890 },    -- number 或 string
    onSuccess = function(nicknames)   -- 每项 { userId = number, nickname = string }
        for _, info in ipairs(nicknames) do print(info.userId, info.nickname) end
    end,
    onError = function(errorCode) end,   -- -1 内部错误, -2 超时
})
```

| | 服务端 | 客户端 |
|---|---|---|
| 数据来源 | `SERVER_PLAYER_AUTH_INFOS`（仅配置中注册的玩家） | Lobby 服务器批量查询（任意用户） |
| 回调 | 同步，立即执行 | 异步（网络请求） |

服务端在 `PlayerSessionJoined`（认证后）里取 `eventData["UserId"]:GetInt64()` 再查询，不要在 `ClientConnected` 里查（尚未认证）。本地直连 / 开发模式没有玩家配置，服务端查到的昵称都是空串；本地显示名可退回 `connection.identity["nick_name"]:GetString()`（客户端没带时为 `Player_<userId>`）。昵称由 TapTap 账号系统管理，排行榜数据本身不含昵称。

---

## 12. 常见问题

| 现象 | 原因与解决 |
|---|---|
| `Can not handle LoadScene message without an assigned scene` | 服务器过早设置 `connection.scene`。按 §9.1 时序，或用 `PlayerSessions` |
| 客户端看不到服务器创建的实体 | ① 时序（§9.1）② 实体是否 REPLICATED 且在被同步的 scene 里 ③ 是否附加了渲染用 ScriptObject、设置了 `EntityType` 等 Vars ④ 客户端是否误用默认 REPLICATED 创建了节点（应显式 `LOCAL`） |
| 客户端节点与服务器冲突/数据混乱 | `CreateChild()` 默认 REPLICATED。客户端所有节点和组件都显式 `LOCAL` |
| 实体移动时相机抖动 | 相机跟随里多了自己的 lerp，直接跟随目标位置（§7.1） |
| 节点删除后客户端还能看到 | 用了 `Remove()`，改 `Dispose()`（§7） |
| 音效/粒子没有 | 服务器 Headless。服务器发远程事件，客户端本地创建（见下） |
| 远程事件数据为空 | 数据没用 `Variant()` 包装：`eventData["Value"] = Variant(123)` |
| 远程事件收不到；日志 `Discarding not allowed remote event ...` | ① 接收方没 `RegisterRemoteEvent`，或事件名拼写不一致（§4.1）② 服务器 `Start()` 在注册前抛了 Lua 错误：默认宽松模式下服务器照常开服并广播 `ServerReady`，看起来一切正常。先在服务器日志里找 Lua 错误和 `Game script failed to start` |
| `NodeAdded` 中 `GetVar` 为空 | Vars 尚未同步，用 `DelayedStart`（§6） |
| `GetVar` 返回空值 | 使用前检查 `var and not var:IsEmpty()` |

音效/粒子示例（服务器发事件，客户端 LOCAL 创建）：

```lua
-- 服务器
local data = VariantMap()
data["SoundName"] = Variant("explosion.wav")
data["Position"] = Variant(position)
network:BroadcastRemoteEvent("PlaySound", true, data)

-- 客户端（需先 RegisterRemoteEvent("PlaySound")）
function HandlePlaySound(eventType, eventData)
    local soundNode = scene_:CreateChild("Sound", LOCAL)
    soundNode.position = eventData["Position"]:GetVector3()
    local source = soundNode:CreateComponent("SoundSource3D", LOCAL)
    source:Play(cache:GetResource("Sound", "Sounds/" .. eventData["SoundName"]:GetString()))
    source.autoRemoveMode = REMOVE_NODE
end
-- 粒子同理：CreateComponent("ParticleEmitter", LOCAL)，emitter.effect = cache:GetResource("ParticleEffect", ...)，emitter.autoRemoveMode = REMOVE_NODE
```

---

## 13. 返回大厅（ReturnToLobby）

玩家需要从游戏回到大厅（死亡后退出、观战退出、结算后退出）时，客户端发送**本地事件**（`SendEvent`，不是 `SendRemoteEvent`，无需注册远程事件）：

```lua
SendEvent("ReturnToLobby", VariantMap())
```

引擎大厅自动完成：通知服务器离开、断开连接（不会触发意外重连）、卸载游戏脚本、恢复大厅界面（普通模式）或自动开始下一局匹配（后台匹配模式）。游戏脚本不需要手动断开连接；建议设置标志位（如 `returningToLobby_`）显示"正在返回大厅..."，避免等待期间重复点击。
