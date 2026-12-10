# 常见陷阱与注意事项 (Gotchas)

本目录记录 UrhoX/Urho3D 开发中**实际遇到并验证过**的坑。

## 模块索引

| 模块 | 文件 | 内容 |
|------|------|------|
| **物理系统** | [physics.md](physics.md) | 4 条：Rolling Friction + Cylinder、Collision Margin、硬币类物体、3D 角色必须用 KCC 四件套 |
| **相机系统** | [camera.md](camera.md) | `orthoSize` 是全高度；屏幕到世界坐标换算、缩放补偿 |
| **云服务（客户端专用）** | [client-cloud-score.md](../recipes/client-cloud-score.md) | 排行榜项用 `userId`（integer，`player` 已废弃），拼字符串前 `tostring()` |
| **节点系统 / Lua 绑定** | 本文档 | 见下方 2 条 |

> 相机使用指南见 [recipes/camera.md](../recipes/camera.md)。

---

## 物理系统速览

1. **Rolling Friction + Cylinder 不兼容**：硬币、圆盘等圆面朝上的物体，保持 `rollingFriction = 0`（不设置）。
2. **Collision Margin 对小物体过大**：小于 0.5m 的物体用 `shape:SetMargin(0.01)`。
3. **3D 角色必须用 KinematicCharacterController**：RigidBody + SetLinearVelocity 会挂墙。
4. **KCC 必须配齐四件套**（RigidBody、凸形 CollisionShape、KCC、CharacterComponent），且由 CharacterComponent 驱动；缺一或自己调 `SetWalkDirection`（参数是每步位移而非速度）会静默失效或穿墙。完整写法见 [physics.md](physics.md)。

### 节点系统 (Node)

**SetEnabled 不能隐藏子节点的渲染组件**：`Component:IsEnabledEffective()` 只检查直接父节点的 enabled 状态。需要隐藏整个子树时用 `node:SetDeepEnabled(false)`。

```lua
-- ❌ 只禁用父节点，子节点组件仍然渲染
employee.node:SetEnabled(false)

-- ✅ 递归禁用所有子节点
employee.node:SetDeepEnabled(false)
```

### Lua 绑定

**引擎对象的属性名写错不报错，也不生效**：tolua 把未知字段当成普通 Lua 字段存在对象上，不校验是否是引擎属性。例如 `zone.depthFogEnabled = false`（正确是 `depthFogEnable`）不报错，读回还是刚写的值，看起来"设上了"，真实属性却没变。属性名以 `.emmylua/*.d.lua` 为准，写完用 LSP 诊断检查（未知字段会报 `undefined-field`）。

```lua
-- ❌ 拼错：静默无效
zone.depthFogEnabled = false
-- ✅ 正确（见 .emmylua/Zone.d.lua）
zone.depthFogEnable = false
zone.heightFogEnable = true
```

Zone 雾属性的旧名字 `fogStart` / `fogEnd` / `fogDensity` / `fogHeight` / `heightFog` / `fogHeightScale` 已弃用但仍可用，新代码用 `depthFog*` / `heightFog*`，对照见 [rendering.md](../recipes/rendering.md)"雾属性新旧名字对照"。
