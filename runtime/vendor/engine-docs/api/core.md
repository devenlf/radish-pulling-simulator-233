# Core：Scene / Node / Component

完整签名见 `.emmylua/Scene.d.lua`、`Node.d.lua`、`Component.d.lua`。完整启动流程（场景、相机、视口、UI、事件）以 `templates/` 下的 `scaffold-*.lua` 为准。

## 创建场景

```lua
function Start()
    scene_ = Scene()                      -- 必须由模块级变量持有，否则会被 GC 回收
    scene_:CreateComponent("Octree")      -- 3D 渲染必需
    local cameraNode = scene_:CreateChild("Camera")
    local camera = cameraNode:CreateComponent("Camera")
    renderer:SetViewport(0, Viewport:new(scene_, camera))
    SubscribeToEvent("Update", "HandleUpdate")
end

-- 按名字订阅会当场查找全局函数：处理函数写在文件顶层，加载脚本时就已定义
function HandleUpdate(eventType, eventData)
    local dt = eventData["TimeStep"]:GetFloat()
end
```

`Scene` 生命周期陷阱和 `eventData` 取值方式见 [lua-scripting-guide.md](../lua-scripting-guide.md)。

## 节点（Node）

- 创建 / 删除：`node:CreateChild(name)`、`node:Clone()`、`node:Remove()`、`node:RemoveAllChildren()`
- 查找：`node:GetChild(name, recursive)`、`node:GetChildren(recursive)`、`node:GetChildrenWithTag(tag, recursive)`、`node:GetChildrenWithComponent(type, recursive)`、`scene_:GetNode(id)`
- 变换属性：本地 `position` / `rotation` / `scale`，世界 `worldPosition` / `worldRotation` / `worldScale`，朝向 `direction` / `up` / `right`。读出的是副本，改完要写回（见 [math.md](math.md)）
- 变换方法：`Translate(delta)`、`Rotate(quat)`、`Yaw(deg)` / `Pitch(deg)` / `Roll(deg)` 默认在 `TS_LOCAL` 空间；`LookAt(target, up)` 默认 `TS_WORLD`；`SetScale(number)` 等比缩放
- 启用：`node.enabled = false` 只停用该节点自身的组件，**子节点不受影响**；连同子节点一起隐藏用 `node:SetDeepEnabled(false)`（之后 `ResetDeepEnabled()` 恢复各自原状态）
- 标签：`AddTag(tag)`、`HasTag(tag)`、`RemoveTag(tag)`
- 变量：`node:SetVar("Hp", Variant(100))`，读取 `node:GetVar("Hp"):GetInt()`（联网时会随节点同步，见 [network-game-guide.md](../recipes/network-game-guide.md)）

## 组件（Component）

```lua
local model = node:CreateComponent("StaticModel")
local body = node:GetComponent("RigidBody")               -- 没有时返回 nil
local anim = node:GetComponent("AnimatedModel", true)     -- true：在子节点中递归查找
local listener = node:GetOrCreateComponent("SoundListener")
model.enabled = false
model:Remove()
```

- 组件类型名就是 `.emmylua/` 里的类名，返回值带类型，LSP 可直接补全
- `component:GetNode()` / `component.node` 取所属节点
- 联网游戏：`CreateChild(name, LOCAL)` / `CreateComponent(type, LOCAL)` 只在本端创建，不同步（见 [enums.md](enums.md)）
- 自定义脚本组件写法见 [lua-scripting-guide.md](../lua-scripting-guide.md) 的「脚本组件模板」
