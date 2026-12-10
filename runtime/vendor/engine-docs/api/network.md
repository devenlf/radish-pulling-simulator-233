# Network 模块

联网开发流程、时序和规则见 [recipes/network-game-guide.md](../recipes/network-game-guide.md)（多人项目必读）。完整签名见 `.emmylua/Network.d.lua`、`Connection.d.lua`、`NetworkPriority.d.lua`。

## 全局对象与函数

| 名称 | 说明 |
|---|---|
| `network` | `Network` 单例 |
| `IsServerMode()` / `IsNetworkMode()` | 服务器进程 / 联网客户端；两者皆 `false` 为单机。`IsClientMode()` 在单机时也为 `true`，不要用来判断联网 |
| `GetUserNickname({ userIds, onSuccess, onError })` | 批量查询昵称，服务端/客户端通用；本地直连 / 开发模式下服务端返回空串（指南 §11） |
| `CheckText(text)` | 客户端文本审核，用法见 [客户端文本审核](../recipes/text-moderation.md) |

## Network（`network`）

| 成员 | 说明 |
|---|---|
| `RegisterRemoteEvent(eventType)` / `UnregisterRemoteEvent(eventType)` | 接收方必须先注册远程事件，否则静默丢弃 |
| `BroadcastRemoteEvent(eventType, inOrder, eventData)` | 服务器向所有客户端广播 |
| `GetServerConnection()` / `serverConnection` | 客户端到服务器的连接 |
| `GetClientConnections()` | 服务器当前所有客户端连接 |
| `IsReconnectSession()` / `GetSessionId()` | Lobby 会话信息（仅 UI 提示，权威在服务端，见指南 §10） |
| `Disconnect(waitMSec)` | 客户端断开 |
| `simulatedLatency` / `simulatedPacketLoss` | 调试弱网（也可用 `SetSimulatedLatency(ms)` / `SetSimulatedPacketLoss(loss)`） |

## Connection

| 成员 | 说明 |
|---|---|
| `SendRemoteEvent(eventType, inOrder, eventData)` | 向对端发远程事件；单条序列化后 ≤ 65535 字节，超限只打日志 `exceeds maximum 65535` 后丢弃 |
| `scene` | 服务器端收到 `ClientReady` 后才设置；客户端须先于 `ClientReady` 设置 |
| `controls`（`yaw` / `pitch` / `buttons`） | 玩家输入同步 |
| `SetPulseButtonMask(mask)` | 指定走 reliable 通道的脉冲按键位 |
| `position` / `rotation` | 客户端上报的观察者位姿（兴趣管理） |
| `roundTripTime` / `bytesInPerSec` / `bytesOutPerSec` | 连接统计。`bytes*PerSec` 是字节/秒，约每秒刷新；`roundTripTime` 在 KCP（原生默认）和 WebSocket（Web）下恒为 0，延迟用远程事件自测（指南 §8.3） |
| `address` / `GetAddress()` / `GetPort()` | 对端地址 |
| `Disconnect(waitMSec)` | 断开（踢出）连接 |
| `identity` | 客户端上报的 VariantMap。生产环境引擎校验 auth_key、失败即断开，但脚本的 `ClientIdentity` 回调对失败连接也会执行，开发模式自动分配 id：**不能当玩家身份**，用 `PlayerSession*` 事件的 `UserId`（指南 §10.2） |

## 其他

- `NetworkPriority` 组件：`basePriority`、`distanceFactor`、`minPriority`、`alwaysUpdateOwner`。优先级累计满 100 才发一次增量更新，`minPriority` 是下限（默认 0 时远处节点冻结），`alwaysUpdateOwner` 需服务器 `node:SetOwner(connection)`；见指南 §8。
- 玩家会话事件（服务端）：`PlayerSessionJoined` / `PlayerSessionDisconnected` / `PlayerSessionReconnected` / `PlayerSessionLeft`，认证后的 id 在 `eventData["UserId"]`；推荐用 `urhox-libs/Network/PlayerSessions.lua`。
- HTTP：`HttpClient`、`HttpManager`、`HttpRequest`、`HttpResponse`，用法见 [recipes/http.md](../recipes/http.md)。
- 云变量：[recipes/server-cloud-score.md](../recipes/server-cloud-score.md)、[recipes/client-cloud-score.md](../recipes/client-cloud-score.md)。
