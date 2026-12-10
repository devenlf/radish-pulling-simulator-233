# 物理系统 (Physics) - 已验证问题

> ⚠️ 本文档用于 AI Coding，只记录实际验证过的问题

---

## ⚠️ Rolling Friction + Cylinder 不兼容（硬币类物体）

**适用范围**：硬币、圆盘等**圆面朝上**的扁平圆柱体（不适用于轮子等侧面滚动）

**问题**：使用 `rollingFriction` 时，硬币倾斜后会"卡住"不倒或弹飞。

**原因**：Rolling Friction 设计用于轮子侧面滚动（接触点稳定）。硬币倾斜时边缘接触，曲率极小，力矩计算异常。

**解决方案**：

```lua
local body = node:CreateComponent("RigidBody")
body.friction = 0.7
body.angularDamping = 0.5
-- 不设置 rollingFriction（保持默认 0）

local shape = node:CreateComponent("CollisionShape")
shape:SetCylinder(1, 1) -- 这里不缩放，因为node的缩放会乘碰撞缩放，往往都会使用node缩放，所以一旦有node缩放这里就给默认值，否则可以设置缩放跟node视觉尺寸对齐
```

**测试数据**：

| rollingFriction | 结果 |
|-----------------|------|
| 0 | ✅ 正常 |
| 0.05 | ⚠️ 偶尔卡住 |
| 0.25+ | ❌ 斜着不倒 / 💥 弹飞 |

---

## ⚠️ Collision Margin 对小物体过大

**适用范围**：硬币、棋子等小型物体（直径 < 0.5m）

**问题**：Bullet 默认 margin (0.04m) 对小物体过大，碰撞体比视觉模型大很多，硬币"漂浮"。

**原因**：默认 margin 设计用于米级物体（人物 1.8m）。对于硬币厚度 0.03m，margin 会让厚度翻倍。

**解决方案**：

```lua
local shape = node:CreateComponent("CollisionShape")
shape:SetCylinder(diameter, height)
shape:SetMargin(0.01)  -- 缩小 margin
```

**数据对比**：

```
硬币厚度 0.03m：
- 默认 margin (0.04m)：碰撞厚度 0.11m (+267%)
- 调整后 (0.01m)：碰撞厚度 0.05m (+67%) ✅
```

---

## ✅ 硬币类小物体最佳实践

```lua
-- 黄金组合（两个关键点）
local body = node:CreateComponent("RigidBody")
body.mass = 0.05
body.friction = 0.7
body.angularDamping = 0.3-0.5
-- ❌ 不设置 rollingFriction

local shape = node:CreateComponent("CollisionShape")
shape:SetCylinder(1, 1)
shape:SetMargin(0.01)  -- ✅ 关键
```

---

## 🔴 3D 角色控制器必须使用 KinematicCharacterController

**问题**：使用动态 RigidBody + SetLinearVelocity 实现角色移动会导致"挂墙"（角色碰到墙壁侧面卡住不掉落）

**禁止的模式** ❌：

```lua
-- ❌ 模式 1：动态刚体 + 每帧设置速度 = 挂墙
local body = node:CreateComponent("RigidBody")
body.mass = 1.0
-- Update 中
body:SetLinearVelocity(Vector3(moveDir.x * speed, vel.y, moveDir.z * speed))

-- ❌ 模式 2：只挂 KCC（缺 CollisionShape）= 完全静默失效
local kcc = node:CreateComponent("KinematicCharacterController")
-- Update 中
kcc:SetWalkDirection(dir * speed * dt)  -- no-op！内部 controller 从未创建，
                                        -- 不走、不受重力，连报错都没有

-- ❌ 模式 3：KCC + CollisionShape，但没有 CharacterComponent
--    物理 ghost 在动，但 KCC 从不写回 node，node.position 永远不变（Z=2.0→2.0）

-- ❌ 模式 4：把速度(m/s)直接传给 SetWalkDirection
kcc:SetWalkDirection(Vector3(0, 0, 10))
--    SetWalkDirection 的参数是"每个物理步的位移"（米/步），不是速度！
--    每个物理步（默认 60Hz）都位移 10 米 → 一帧冲出 10+ 米、穿过墙壁
```

**正确做法** ✅：用四件套，**由 CharacterComponent 驱动移动**（不要自己调 `SetWalkDirection`）。完整脚手架见 `templates/scaffold-3d-character.lua`。

```lua
local node = scene_:CreateChild("Character")
node.position = Vector3(0, 0, 2)

-- 1. 刚体：只用于碰撞事件，不自己移动
local body = node:CreateComponent("RigidBody")
body:SetMass(1)
body:SetLinearFactor(Vector3.ZERO)
body:SetAngularFactor(Vector3.ZERO)
body:SetCollisionEventMode(COLLISION_ALWAYS)

-- 2. 凸形碰撞体（必须在 KCC 之前创建）
local shape = node:CreateComponent("CollisionShape")
shape:SetCapsule(0.7, 1.8, Vector3(0, 0.86, 0))

-- 3. 运动学控制器
local kcc = node:CreateComponent("KinematicCharacterController")
kcc.stepHeight = 0.4
kcc.jumpSpeed = 8.0

-- 4. 角色组件：每个物理步读取 controls、驱动 KCC，并把结果写回 node
local character = node:CreateComponent("CharacterComponent")
character.runSpeed = 6.0     -- 米/秒（默认 6.0；walkSpeed 默认 1.5，仅 enableWalkMode=true 时生效）

-- 每帧只需设置输入（Update 事件中）
character.controls:Set(CTRL_FORWARD, input:GetKeyDown(KEY_W))
character.controls:Set(CTRL_BACK,    input:GetKeyDown(KEY_S))
character.controls:Set(CTRL_LEFT,    input:GetKeyDown(KEY_A))
character.controls:Set(CTRL_RIGHT,   input:GetKeyDown(KEY_D))
character.controls:Set(CTRL_JUMP,    input:GetKeyDown(KEY_SPACE))
-- 移动方向 = controls.yaw 旋转后的 +Z（CTRL_FORWARD）；yaw=0 时前进即世界 +Z
```

**四个组件的职责（缺一不可）**：

| 组件 | 职责 |
|------|------|
| `RigidBody` | 碰撞事件检测（LinearFactor=ZERO 禁用移动） |
| `CollisionShape`（凸形，如胶囊） | KCC 内部 controller 的碰撞体来源——**没有它 KCC 根本不会创建 controller** |
| `KinematicCharacterController` | 与世界碰撞：移动、台阶爬升、跳跃、重力 |
| `CharacterComponent` | 高层封装：把 `controls` 转为移动（速度单位 m/s，内部乘以物理步长）、空中控制，**并负责把物理位置写回 node** |

**⚠️ KCC 单独使用是静默失效（引擎 issue #1907）**：

1. **必须先创建凸形 `CollisionShape` 再创建 KCC**。没有 shape 时内部 controller 不会创建，`SetWalkDirection` / `Jump` / KCC 重力**全部静默 no-op**（新版引擎会打一条一次性 WARNING 日志）。
2. **KCC 不会自己移动 node**，只有 `CharacterComponent`（每个物理步）写回 node 位置。
3. **Lua 读不到 KCC 内部位置**（`GetPosition` 未绑定）。`kcc.position` 返回 nil，赋给 `node.position` 会**段错误**。不要试图绕过 CharacterComponent 手动同步。
4. **有 `CharacterComponent` 时不要再调 `kcc:SetWalkDirection`**：它每个物理步都会覆盖该值。需要自定义速度时改 `character.runSpeed` / `walkSpeed`，或设置 `controls`。
5. `SetWalkDirection(v)` 的 `v` 是**每物理步位移**（= 速度 × 物理步长，默认 1/60 s），不是速度；速度换算错误会直接穿墙。
6. `KinematicCharacterController` 不能用于含 `VoxelPhysicsWorld` 的场景（见 `recipes/voxel-physics.md`）。

**CharacterComponent 关键属性**：

| 属性/方法 | 说明 |
|----------|------|
| `controls` | 输入控制（yaw, pitch, buttons） |
| `SetAirControlFactor(0-1)` | 空中控制系数 |
| `OnGround()` | 是否着地 |
| `IsJumping()` | 是否在跳跃 |
| `GetMoveSpeed()` | 获取移动速度（用于动画） |

**完整示例**：`templates/scaffold-3d-character.lua`

---

[返回索引](index.md)
