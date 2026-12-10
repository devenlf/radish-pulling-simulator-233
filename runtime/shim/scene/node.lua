-- Node / Scene：照 Urho3D Scene/Node.cpp 的变换与层级语义。
-- 变换以数字字段存储：_px.._pz 位置、_qw.._qz 旋转、_sx.._sz 缩放；世界矩阵缓存在 _w（3x4）。
local Class = require("shim.core.class")
local Events = require("shim.core.events")
local X = require("shim.scene.xform")

local Node = Class.define("Node")
local Scene = Class.define("Scene", Node)
local M, G, S = Node.methods, Node.getters, Node.setters

local compose, mul, point, vector, inverse = X.compose, X.mul, X.point, X.vector, X.inverse
local qmul, qrot, qinverse, qnormalize = X.qmul, X.qrot, X.qinverse, X.qnormalize

local Factory -- 组件工厂（components.lua 注入）
local NodeLib = { Node = Node, Scene = Scene }

local function V3(x, y, z) return Vector3(x, y, z) end
local function Q(w, x, y, z) return Quaternion(w, x, y, z) end

------------------------------------------------------------------------ 构造
local function initNode(n)
    n._px, n._py, n._pz = 0.0, 0.0, 0.0
    n._qw, n._qx, n._qy, n._qz = 1.0, 0.0, 0.0, 0.0
    n._sx, n._sy, n._sz = 1.0, 1.0, 1.0
    n._w = { 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0 }
    n._wqw, n._wqx, n._wqy, n._wqz = 1.0, 0.0, 0.0, 0.0
    n._wdirty = true
    n._children = {}
    n._components = {}
    n._name = ""
    n._enabled = true
    n._enabledPrev = true
    n._id = 0
    return n
end

function NodeLib.newNode()
    return initNode(Class.new(Node, {}))
end

------------------------------------------------------------------------ 脏标记
-- 与 Urho 一致：节点脏 ⇒ 子孙都脏，所以遇到已脏节点即可停止。
local function markDirty(n)
    if n._wdirty then return end
    n._wdirty = true
    local comps = n._components
    for i = 1, #comps do
        local c = comps[i]
        if c._onMarkedDirty then c:_onMarkedDirty() end
    end
    local ch = n._children
    for i = 1, #ch do markDirty(ch[i]) end
end

-- 本地变换改了：自己必然要重新算（即使已脏也要通知组件，比如骨骼/灯光重新同步）
local function localChanged(n)
    if n._wdirty then
        local comps = n._components
        for i = 1, #comps do
            local c = comps[i]
            if c._onMarkedDirty then c:_onMarkedDirty() end
        end
        return
    end
    markDirty(n)
end
NodeLib.markDirty = localChanged

local function updateWorld(n)
    local p = n._parent
    local w = n._w
    if p == nil or p == n._scene and p ~= n then
        -- Urho：父节点是场景（或无父节点）时，世界变换 = 本地变换（场景自身的变换不参与）
        compose(w, n._px, n._py, n._pz, n._qw, n._qx, n._qy, n._qz, n._sx, n._sy, n._sz)
        n._wqw, n._wqx, n._wqy, n._wqz = n._qw, n._qx, n._qy, n._qz
    else
        if p._wdirty then updateWorld(p) end
        local tmp = n._tmpm or {}
        n._tmpm = tmp
        compose(tmp, n._px, n._py, n._pz, n._qw, n._qx, n._qy, n._qz, n._sx, n._sy, n._sz)
        mul(w, p._w, tmp)
        n._wqw, n._wqx, n._wqy, n._wqz = qmul(p._wqw, p._wqx, p._wqy, p._wqz, n._qw, n._qx, n._qy, n._qz)
    end
    n._wdirty = false
end

local function world(n)
    if n._wdirty then updateWorld(n) end
    return n._w
end
NodeLib.world = world
local function worldRot(n)
    if n._wdirty then updateWorld(n) end
    return n._wqw, n._wqx, n._wqy, n._wqz
end
NodeLib.worldRot = worldRot

local function parentIsRoot(n)
    local p = n._parent
    return p == nil or p == n._scene
end

------------------------------------------------------------------------ 本地变换
local function setPos(n, x, y, z) n._px, n._py, n._pz = x, y, z; localChanged(n) end
local function setRot(n, w, x, y, z) n._qw, n._qx, n._qy, n._qz = w, x, y, z; localChanged(n) end
local function setScl(n, x, y, z)
    -- Urho：缩放分量为 0 时替换为 M_EPSILON
    if x == 0 then x = 1e-6 end
    if y == 0 then y = 1e-6 end
    if z == 0 then z = 1e-6 end
    n._sx, n._sy, n._sz = x, y, z; localChanged(n)
end
NodeLib.setPos, NodeLib.setRot, NodeLib.setScl = setPos, setRot, setScl

local function vec3Args(a, b, c)
    if type(a) == "number" then return a, b, c end
    return a.x, a.y, a.z
end

G.position = function(n) return V3(n._px, n._py, n._pz) end
S.position = function(n, v) setPos(n, v.x, v.y, v.z) end
M.SetPosition = function(n, v) setPos(n, v.x, v.y, v.z) end
M.GetPosition = G.position
G.rotation = function(n) return Q(n._qw, n._qx, n._qy, n._qz) end
S.rotation = function(n, q) setRot(n, q.w, q.x, q.y, q.z) end
M.SetRotation = function(n, q) setRot(n, q.w, q.x, q.y, q.z) end
M.GetRotation = G.rotation
G.scale = function(n) return V3(n._sx, n._sy, n._sz) end
S.scale = function(n, v)
    if type(v) == "number" then setScl(n, v, v, v) else setScl(n, v.x, v.y, v.z) end
end
M.SetScale = S.scale
M.GetScale = G.scale
G.direction = function(n)
    return V3(qrot(n._qw, n._qx, n._qy, n._qz, 0, 0, 1))
end
M.GetDirection = G.direction
G.up = function(n) return V3(qrot(n._qw, n._qx, n._qy, n._qz, 0, 1, 0)) end
M.GetUp = G.up
G.right = function(n) return V3(qrot(n._qw, n._qx, n._qy, n._qz, 1, 0, 0)) end
M.GetRight = G.right
local function setDirection(n, v)
    setRot(n, X.qFromRotationTo(0, 0, 1, v.x, v.y, v.z))
end
S.direction = setDirection
M.SetDirection = setDirection

M.SetPosition2D = function(n, a, b)
    local x, y = a, b
    if type(a) ~= "number" then x, y = a.x, a.y end
    setPos(n, x, y, 0)
end
G.position2D = function(n) return Vector2(n._px, n._py) end
S.position2D = M.SetPosition2D

M.SetTransform = function(n, a, b, c)
    if b == nil then
        -- Matrix3x4
        local m = a
        local mm = { m.m00, m.m01, m.m02, m.m03, m.m10, m.m11, m.m12, m.m13, m.m20, m.m21, m.m22, m.m23 }
        local sx, sy, sz = X.scale(mm)
        n._px, n._py, n._pz = mm[4], mm[8], mm[12]
        n._qw, n._qx, n._qy, n._qz = X.qFromMatrix(mm[1] / sx, mm[2] / sy, mm[3] / sz, mm[5] / sx, mm[6] / sy, mm[7] / sz, mm[9] / sx, mm[10] / sy, mm[11] / sz)
        n._sx, n._sy, n._sz = sx, sy, sz
        localChanged(n)
        return
    end
    n._px, n._py, n._pz = a.x, a.y, a.z
    n._qw, n._qx, n._qy, n._qz = b.w, b.x, b.y, b.z
    if c ~= nil then
        if type(c) == "number" then n._sx, n._sy, n._sz = c, c, c
        else n._sx, n._sy, n._sz = c.x, c.y, c.z end
    end
    localChanged(n)
end

G.transform = function(n)
    local m = compose({}, n._px, n._py, n._pz, n._qw, n._qx, n._qy, n._qz, n._sx, n._sy, n._sz)
    return Matrix3x4(m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9], m[10], m[11], m[12])
end
M.GetTransform = G.transform

------------------------------------------------------------------------ 世界变换
G.worldPosition = function(n)
    local w = world(n)
    return V3(w[4], w[8], w[12])
end
M.GetWorldPosition = G.worldPosition
G.worldRotation = function(n) return Q(worldRot(n)) end
M.GetWorldRotation = G.worldRotation
G.worldScale = function(n) return V3(X.scale(world(n))) end
M.GetWorldScale = G.worldScale
G.signedWorldScale = G.worldScale
G.worldDirection = function(n)
    local w, x, y, z = worldRot(n)
    return V3(qrot(w, x, y, z, 0, 0, 1))
end
M.GetWorldDirection = G.worldDirection
G.worldUp = function(n) local w, x, y, z = worldRot(n); return V3(qrot(w, x, y, z, 0, 1, 0)) end
M.GetWorldUp = G.worldUp
G.worldRight = function(n) local w, x, y, z = worldRot(n); return V3(qrot(w, x, y, z, 1, 0, 0)) end
M.GetWorldRight = G.worldRight
G.worldTransform = function(n)
    local m = world(n)
    return Matrix3x4(m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9], m[10], m[11], m[12])
end
M.GetWorldTransform = G.worldTransform

local tmpInv = {}
local function setWorldPosition(n, v)
    local x, y, z = v.x, v.y, v.z
    if not parentIsRoot(n) then
        inverse(tmpInv, world(n._parent))
        x, y, z = point(tmpInv, x, y, z)
    end
    setPos(n, x, y, z)
end
S.worldPosition = setWorldPosition
M.SetWorldPosition = setWorldPosition

local function setWorldRotation(n, q)
    local w, x, y, z = q.w, q.x, q.y, q.z
    if not parentIsRoot(n) then
        local pw, px, py, pz = qinverse(worldRot(n._parent))
        w, x, y, z = qmul(pw, px, py, pz, w, x, y, z)
    end
    setRot(n, w, x, y, z)
end
S.worldRotation = setWorldRotation
M.SetWorldRotation = setWorldRotation

local function setWorldScale(n, v)
    local x, y, z
    if type(v) == "number" then x, y, z = v, v, v else x, y, z = v.x, v.y, v.z end
    if not parentIsRoot(n) then
        local sx, sy, sz = X.scale(world(n._parent))
        x, y, z = x / sx, y / sy, z / sz
    end
    setScl(n, x, y, z)
end
S.worldScale = setWorldScale
M.SetWorldScale = setWorldScale

local function setWorldDirection(n, v)
    local x, y, z = v.x, v.y, v.z
    if not parentIsRoot(n) then
        local pw, px, py, pz = qinverse(worldRot(n._parent))
        x, y, z = qrot(pw, px, py, pz, x, y, z)
    end
    setRot(n, X.qFromRotationTo(0, 0, 1, x, y, z))
end
S.worldDirection = setWorldDirection
M.SetWorldDirection = setWorldDirection

M.SetWorldTransform = function(n, pos, rot, scl)
    setWorldPosition(n, pos)
    setWorldRotation(n, rot)
    if scl ~= nil then setWorldScale(n, scl) end
end

M.LocalToWorld = function(n, v)
    local m = world(n)
    if v.w ~= nil and v.z ~= nil and Class.nameOf(v) == "Vector4" then
        local x, y, z = vector(m, v.x, v.y, v.z)
        return V3(x + m[4] * v.w, y + m[8] * v.w, z + m[12] * v.w)
    end
    return V3(point(m, v.x, v.y, v.z))
end
M.LocalToWorld2D = function(n, v)
    local x, y = point(world(n), v.x, v.y, 0)
    return Vector2(x, y)
end
M.WorldToLocal = function(n, v)
    inverse(tmpInv, world(n))
    if Class.nameOf(v) == "Vector4" then
        local x, y, z = vector(tmpInv, v.x, v.y, v.z)
        return V3(x + tmpInv[4] * v.w, y + tmpInv[8] * v.w, z + tmpInv[12] * v.w)
    end
    return V3(point(tmpInv, v.x, v.y, v.z))
end
M.WorldToLocal2D = function(n, v)
    inverse(tmpInv, world(n))
    local x, y = point(tmpInv, v.x, v.y, 0)
    return Vector2(x, y)
end

------------------------------------------------------------------------ 相对运动
M.Translate = function(n, d, space)
    space = space or TS_LOCAL
    local x, y, z = d.x, d.y, d.z
    if space == TS_LOCAL then
        x, y, z = qrot(n._qw, n._qx, n._qy, n._qz, x, y, z)
    elseif space == TS_WORLD and not parentIsRoot(n) then
        inverse(tmpInv, world(n._parent))
        x, y, z = vector(tmpInv, x, y, z)
    end
    setPos(n, n._px + x, n._py + y, n._pz + z)
end
M.Translate2D = function(n, d, space) M.Translate(n, V3(d.x, d.y, 0), space) end

local function rotate(n, dw, dx, dy, dz, space)
    space = space or TS_LOCAL
    local w, x, y, z
    if space == TS_LOCAL then
        w, x, y, z = qnormalize(qmul(n._qw, n._qx, n._qy, n._qz, dw, dx, dy, dz))
    elseif space == TS_PARENT or parentIsRoot(n) then
        w, x, y, z = qnormalize(qmul(dw, dx, dy, dz, n._qw, n._qx, n._qy, n._qz))
    else
        local ww, wx, wy, wz = worldRot(n)
        local iw, ix, iy, iz = qinverse(ww, wx, wy, wz)
        w, x, y, z = qmul(n._qw, n._qx, n._qy, n._qz, iw, ix, iy, iz)
        w, x, y, z = qmul(w, x, y, z, dw, dx, dy, dz)
        w, x, y, z = qmul(w, x, y, z, ww, wx, wy, wz)
    end
    setRot(n, w, x, y, z)
end
M.Rotate = function(n, q, space) rotate(n, q.w, q.x, q.y, q.z, space) end
M.Rotate2D = function(n, angle, space) rotate(n, X.qAngleAxis(angle, 0, 0, 1)) end
M.Yaw = function(n, angle, space) rotate(n, X.qAngleAxis(angle, 0, 1, 0), space) end
M.Pitch = function(n, angle, space) rotate(n, X.qAngleAxis(angle, 1, 0, 0), space) end
M.Roll = function(n, angle, space) rotate(n, X.qAngleAxis(angle, 0, 0, 1), space) end

M.RotateAround = function(n, pt, q, space)
    space = space or TS_LOCAL
    local dw, dx, dy, dz = q.w, q.x, q.y, q.z
    local px, py, pz = pt.x, pt.y, pt.z
    local parentSpacePoint_x, parentSpacePoint_y, parentSpacePoint_z
    local oldW, oldX, oldY, oldZ = n._qw, n._qx, n._qy, n._qz
    if space == TS_LOCAL then
        parentSpacePoint_x, parentSpacePoint_y, parentSpacePoint_z =
            point(compose({}, n._px, n._py, n._pz, n._qw, n._qx, n._qy, n._qz, n._sx, n._sy, n._sz), px, py, pz)
        n._qw, n._qx, n._qy, n._qz = qnormalize(qmul(n._qw, n._qx, n._qy, n._qz, dw, dx, dy, dz))
    elseif space == TS_PARENT then
        parentSpacePoint_x, parentSpacePoint_y, parentSpacePoint_z = px, py, pz
        n._qw, n._qx, n._qy, n._qz = qnormalize(qmul(dw, dx, dy, dz, n._qw, n._qx, n._qy, n._qz))
    else
        if parentIsRoot(n) then
            parentSpacePoint_x, parentSpacePoint_y, parentSpacePoint_z = px, py, pz
            n._qw, n._qx, n._qy, n._qz = qnormalize(qmul(dw, dx, dy, dz, n._qw, n._qx, n._qy, n._qz))
        else
            inverse(tmpInv, world(n._parent))
            parentSpacePoint_x, parentSpacePoint_y, parentSpacePoint_z = point(tmpInv, px, py, pz)
            local ww, wx, wy, wz = worldRot(n)
            local iw, ix, iy, iz = qinverse(ww, wx, wy, wz)
            local w, x, y, z = qmul(n._qw, n._qx, n._qy, n._qz, iw, ix, iy, iz)
            w, x, y, z = qmul(w, x, y, z, dw, dx, dy, dz)
            n._qw, n._qx, n._qy, n._qz = qmul(w, x, y, z, ww, wx, wy, wz)
        end
    end
    -- oldRelativePos = oldRotation.Inverse() * (position_ - parentSpacePoint)
    local iw, ix, iy, iz = qinverse(oldW, oldX, oldY, oldZ)
    local rx, ry, rz = qrot(iw, ix, iy, iz, n._px - parentSpacePoint_x, n._py - parentSpacePoint_y, n._pz - parentSpacePoint_z)
    rx, ry, rz = qrot(n._qw, n._qx, n._qy, n._qz, rx, ry, rz)
    setPos(n, parentSpacePoint_x + rx, parentSpacePoint_y + ry, parentSpacePoint_z + rz)
end

M.LookAt = function(n, target, up, space)
    space = space or TS_WORLD
    local tx, ty, tz = target.x, target.y, target.z
    if space == TS_LOCAL then
        tx, ty, tz = point(world(n), tx, ty, tz)
    elseif space == TS_PARENT and not parentIsRoot(n) then
        tx, ty, tz = point(world(n._parent), tx, ty, tz)
    end
    local w = world(n)
    local dx, dy, dz = tx - w[4], ty - w[8], tz - w[12]
    if dx == 0 and dy == 0 and dz == 0 then return false end
    local ux, uy, uz = 0, 1, 0
    if up then ux, uy, uz = up.x, up.y, up.z end
    local qw, qx, qy, qz = X.qLookRotation(dx, dy, dz, ux, uy, uz)
    if not qw then return false end
    setWorldRotation(n, { w = qw, x = qx, y = qy, z = qz })
    return true
end

M.Scale = function(n, s)
    if type(s) == "number" then setScl(n, n._sx * s, n._sy * s, n._sz * s)
    else setScl(n, n._sx * s.x, n._sy * s.y, n._sz * s.z) end
end

M.MarkDirty = function(n) n._wdirty = false; markDirty(n) end
G.dirty = function(n) return n._wdirty end
M.IsDirty = G.dirty

------------------------------------------------------------------------ 名称、ID、变量、标签
G.name = function(n) return n._name end
S.name = function(n, v) n._name = tostring(v or "") end
M.GetName = G.name
M.SetName = S.name
G.nameHash = function(n) return StringHash(n._name) end
G.ID = function(n) return n._id end
M.GetID = G.ID
G.parent = function(n) return n._parent end
M.GetParent = G.parent
S.parent = function(n, p) n:SetParent(p) end
G.scene = function(n) return n._scene end
M.GetScene = G.scene
G.numChildren = function(n) return #n._children end
G.numComponents = function(n) return #n._components end
M.GetNumComponents = G.numComponents
G.replicated = function(n) return n._id ~= 0 and n._id < 0x1000000 end
M.IsReplicated = G.replicated
G.owner = function() return nil end
M.GetOwner = G.owner

M.SetVar = function(n, key, value)
    local vars = n._vars
    if not vars then vars = VariantMap(); n._vars = vars end
    vars[key] = value
end
M.GetVar = function(n, key)
    local vars = n._vars
    if not vars then return Variant() end
    return vars[key]
end
M.GetVars = function(n)
    if not n._vars then n._vars = VariantMap() end
    return n._vars
end
G.vars = M.GetVars
M.HasTag = function(n, tag) return n._tags ~= nil and n._tags[tag] == true end
M.AddTag = function(n, tag)
    n._tags = n._tags or {}
    if not n._tags[tag] then
        n._tags[tag] = true
        n._tagList = n._tagList or {}
        n._tagList[#n._tagList + 1] = tag
    end
end
M.AddTags = function(n, tags, sep)
    if type(tags) == "string" then
        for t in tags:gmatch("[^" .. (sep or ";") .. "]+") do M.AddTag(n, t) end
    else
        for _, t in ipairs(tags) do M.AddTag(n, t) end
    end
end
M.RemoveTag = function(n, tag)
    if not (n._tags and n._tags[tag]) then return false end
    n._tags[tag] = nil
    for i, t in ipairs(n._tagList) do if t == tag then table.remove(n._tagList, i) break end end
    return true
end
M.RemoveAllTags = function(n) n._tags, n._tagList = nil, nil end
M.GetTags = function(n)
    local out = {}
    for i, t in ipairs(n._tagList or {}) do out[i] = t end
    return out
end
G.tags = M.GetTags

------------------------------------------------------------------------ 启用状态
G.enabled = function(n) return n._enabled end
M.IsEnabled = G.enabled
G.enabledSelf = function(n) return n._enabledPrev end
M.IsEnabledSelf = G.enabledSelf

local function notifyEnabled(n)
    local comps = n._components
    for i = 1, #comps do
        local c = comps[i]
        if c._onEnabledChanged then c:_onEnabledChanged() end
    end
end

local function setEnabled(n, enable, recursive, storeSelf)
    if n._isScene then
        log:Write(LOG_ERROR, "Can not change enabled state of the Scene")
        return
    end
    if storeSelf then n._enabledPrev = enable end
    if enable ~= n._enabled then
        n._enabled = enable
        notifyEnabled(n)
    end
    if recursive then
        local ch = n._children
        for i = 1, #ch do setEnabled(ch[i], enable, recursive, storeSelf) end
    end
end
S.enabled = function(n, v) setEnabled(n, v and true or false, false, true) end
M.SetEnabled = S.enabled
M.SetDeepEnabled = function(n, v) setEnabled(n, v and true or false, true, false) end
M.SetEnabledRecursive = function(n, v) setEnabled(n, v and true or false, true, true) end
M.ResetDeepEnabled = function(n)
    setEnabled(n, n._enabledPrev, false, false)
    for _, c in ipairs(n._children) do M.ResetDeepEnabled(c) end
end

------------------------------------------------------------------------ 层级
local function setSceneRecursive(n, scene)
    local old = n._scene
    if old == scene then return end
    if old and n._id ~= 0 and not n._isScene then old:_nodeRemoved(n) end
    n._scene = scene
    if scene and not n._isScene then scene:_nodeAdded(n) end
    local comps = n._components
    for i = 1, #comps do
        local c = comps[i]
        if c._onSceneSet then c:_onSceneSet(scene) end
    end
    local ch = n._children
    for i = 1, #ch do setSceneRecursive(ch[i], scene) end
end
NodeLib.setSceneRecursive = setSceneRecursive

local function isAncestor(a, n)
    local p = n
    while p do
        if p == a then return true end
        p = p._parent
    end
    return false
end

local function detach(child)
    local p = child._parent
    if not p then return end
    local ch = p._children
    for i = 1, #ch do
        if ch[i] == child then table.remove(ch, i) break end
    end
    child._parent = nil
end

M.AddChild = function(n, child, index)
    if child == nil or child == n or child._parent == n then return end
    -- 不能把祖先加为子节点
    if isAncestor(child, n) then return end
    local oldScene = child._scene
    detach(child)
    local ch = n._children
    if index == nil or index >= #ch or index < 0 or index == M_MAX_UNSIGNED then
        ch[#ch + 1] = child
    else
        table.insert(ch, index + 1, child)
    end
    child._parent = n
    if n._scene ~= oldScene then setSceneRecursive(child, n._scene) end
    child._wdirty = false
    markDirty(child)
end

M.CreateChild = function(n, name, mode, id, temporary)
    if type(name) ~= "string" then name = "" end
    local child = NodeLib.newNode()
    child._name = name
    M.AddChild(n, child)
    return child
end
M.CreateTemporaryChild = function(n, name) return M.CreateChild(n, name) end

local function destroyComponents(n)
    local comps = n._components
    for i = #comps, 1, -1 do
        local c = comps[i]
        if c._onRemove then c:_onRemove() end
        c._node = nil
    end
    n._components = {}
end

local function removeChildAt(n, i)
    local child = n._children[i]
    table.remove(n._children, i)
    child._parent = nil
    setSceneRecursive(child, nil)
    child._wdirty = false
    markDirty(child)
end

M.RemoveChild = function(n, child)
    if child == nil then return end
    local ch = n._children
    for i = 1, #ch do
        if ch[i] == child then removeChildAt(n, i) return end
    end
end
M.RemoveAllChildren = function(n)
    local ch = n._children
    for i = #ch, 1, -1 do removeChildAt(n, i) end
end
M.RemoveChildren = function(n, removeReplicated, removeLocal, recursive)
    local ch = n._children
    for i = #ch, 1, -1 do
        local c = ch[i]
        if recursive then M.RemoveChildren(c, removeReplicated, removeLocal, true) end
        local repl = c._id < 0x1000000
        if (repl and removeReplicated) or (not repl and removeLocal) then removeChildAt(n, i) end
    end
end
M.Remove = function(n)
    if n._parent then M.RemoveChild(n._parent, n) end
end
M.SetParent = function(n, parent)
    if not parent then return end
    -- Urho：保持世界变换
    local w = world(n)
    local pos = V3(w[4], w[8], w[12])
    local rot = Q(worldRot(n))
    local scl = V3(X.scale(w))
    M.AddChild(parent, n)
    setWorldPosition(n, pos); setWorldRotation(n, rot); setWorldScale(n, scl)
end
M.IsChildOf = function(n, node)
    local p = n._parent
    while p do
        if p == node then return true end
        p = p._parent
    end
    return false
end

M.GetNumChildren = function(n, recursive)
    if not recursive then return #n._children end
    local count = #n._children
    for _, c in ipairs(n._children) do count = count + M.GetNumChildren(c, true) end
    return count
end

local function collectChildren(n, out, recursive)
    for _, c in ipairs(n._children) do
        out[#out + 1] = c
        if recursive then collectChildren(c, out, true) end
    end
    return out
end
M.GetChildren = function(n, recursive) return collectChildren(n, {}, recursive) end

M.GetChild = function(n, key, recursive)
    if type(key) == "number" then
        return n._children[key + 1]
    end
    if type(key) == "table" and key.__shname then key = key.__shname end
    for _, c in ipairs(n._children) do
        if c._name == key then return c end
        if recursive then
            local r = M.GetChild(c, key, true)
            if r then return r end
        end
    end
    return nil
end

M.GetChildrenWithTag = function(n, tag, recursive)
    local out = {}
    local function walk(p)
        for _, c in ipairs(p._children) do
            if c._tags and c._tags[tag] then out[#out + 1] = c end
            if recursive then walk(c) end
        end
    end
    walk(n)
    return out
end

M.GetChildrenWithComponent = function(n, typeName, recursive)
    local out = {}
    local function walk(p)
        for _, c in ipairs(p._children) do
            for _, comp in ipairs(c._components) do
                if comp._typeName == typeName then out[#out + 1] = c break end
            end
            if recursive then walk(c) end
        end
    end
    walk(n)
    return out
end

------------------------------------------------------------------------ 组件
local function typeKey(t)
    if type(t) == "table" and t.__shname then return t.__shname end
    return t
end

M.CreateComponent = function(n, typeName, mode, id)
    typeName = typeKey(typeName)
    local c = Factory.create(typeName)
    if not c then return nil end
    n._components[#n._components + 1] = c
    c._node = n
    if c._onNodeSet then c:_onNodeSet(n) end
    if n._scene and c._onSceneSet then c:_onSceneSet(n._scene) end
    return c
end
M.GetOrCreateComponent = function(n, typeName, mode, id)
    return M.GetComponent(n, typeName) or M.CreateComponent(n, typeName, mode, id)
end
M.CloneComponent = function(n, src)
    local c = M.CreateComponent(n, src._typeName)
    if c and src._copyTo then src:_copyTo(c) end
    return c
end

M.GetComponent = function(n, typeName, recursive)
    typeName = typeKey(typeName)
    for _, c in ipairs(n._components) do
        if c._typeName == typeName then return c end
    end
    if recursive then
        for _, ch in ipairs(n._children) do
            local r = M.GetComponent(ch, typeName, true)
            if r then return r end
        end
    end
    return nil
end
M.GetDerivedComponent = function(n, typeName, recursive)
    typeName = typeKey(typeName)
    for _, c in ipairs(n._components) do
        if Class.isa(c, typeName) then return c end
    end
    if recursive then
        for _, ch in ipairs(n._children) do
            local r = M.GetDerivedComponent(ch, typeName, true)
            if r then return r end
        end
    end
    return nil
end
M.GetComponents = function(n, typeName, recursive)
    local out = {}
    if typeName == nil then
        for i, c in ipairs(n._components) do out[i] = c end
        return out
    end
    typeName = typeKey(typeName)
    local function walk(p)
        for _, c in ipairs(p._components) do
            if c._typeName == typeName then out[#out + 1] = c end
        end
        if recursive then
            for _, ch in ipairs(p._children) do walk(ch) end
        end
    end
    walk(n)
    return out
end
M.HasComponent = function(n, typeName) return M.GetComponent(n, typeName) ~= nil end
M.GetParentComponent = function(n, typeName, fullTraversal)
    local p = n._parent
    while p do
        local c = M.GetComponent(p, typeName)
        if c then return c end
        if not fullTraversal then break end
        p = p._parent
    end
    return nil
end

local function removeComponentAt(n, i)
    local c = n._components[i]
    table.remove(n._components, i)
    if c._onRemove then c:_onRemove() end
    c._node = nil
end
M.RemoveComponent = function(n, c)
    if type(c) == "string" or (type(c) == "table" and c.__shname) then
        local tn = typeKey(c)
        for i, comp in ipairs(n._components) do
            if comp._typeName == tn then removeComponentAt(n, i) return end
        end
        return
    end
    for i, comp in ipairs(n._components) do
        if comp == c then removeComponentAt(n, i) return end
    end
end
M.RemoveComponents = function(n, typeName)
    typeName = typeKey(typeName)
    for i = #n._components, 1, -1 do
        if n._components[i]._typeName == typeName then removeComponentAt(n, i) end
    end
end
M.RemoveAllComponents = function(n) destroyComponents(n) end

------------------------------------------------------------------------ 克隆
local function cloneInto(src, dst)
    dst._name = src._name
    dst._px, dst._py, dst._pz = src._px, src._py, src._pz
    dst._qw, dst._qx, dst._qy, dst._qz = src._qw, src._qx, src._qy, src._qz
    dst._sx, dst._sy, dst._sz = src._sx, src._sy, src._sz
    dst._enabled, dst._enabledPrev = src._enabled, src._enabledPrev
    if src._vars then
        dst._vars = VariantMap()
        for _, k in ipairs(src._vars:Keys()) do dst._vars[k] = src._vars:Get(k) end
    end
    if src._tagList then for _, t in ipairs(src._tagList) do M.AddTag(dst, t) end end
    dst._wdirty = false
    markDirty(dst)
    for _, c in ipairs(src._components) do
        if not c._temporary then M.CloneComponent(dst, c) end
    end
    for _, ch in ipairs(src._children) do
        local nc = M.CreateChild(dst, ch._name)
        cloneInto(ch, nc)
    end
end
M.Clone = function(n, mode)
    if not n._parent then return nil end
    local c = M.CreateChild(n._parent, n._name)
    cloneInto(n, c)
    return c
end

------------------------------------------------------------------------ 其他
M.SendEvent = function(n, name, data) Events.send(n, name, data) end
M.GetNode = function(n) return n end
M.Dispose = function(n) M.Remove(n) end

M.IsTemporary = function() return false end
M.SetTemporary = function() end
M.GetChildrenWithName = function(n, name, recursive)
    local out = {}
    local function walk(p)
        for _, c in ipairs(p._children) do
            if c._name == name then out[#out + 1] = c end
            if recursive then walk(c) end
        end
    end
    walk(n)
    return out
end

-- 原生 Node 构造（Node() / Node:new()）
Class.expose(Node, function() return NodeLib.newNode() end)

------------------------------------------------------------------------ Scene
local SM, SG, SS = Scene.methods, Scene.getters, Scene.setters
local sceneList = setmetatable({}, { __mode = "k" })
NodeLib.scenes = sceneList
local sceneSeq = 0
local sceneReceiver

function NodeLib.newScene()
    local s = initNode(Class.new(Scene, {}))
    s._isScene = true
    s._scene = s
    s._nodeIds = setmetatable({}, { __mode = "v" })
    s._nextId = 1
    s._elapsed = 0
    s._timeScale = 1
    s._updateEnabled = true
    s._smoothing = 1
    sceneSeq = sceneSeq + 1
    s._seq = sceneSeq
    s._name = ""
    s._id = s._nextId; s._nextId = s._nextId + 1
    s._nodeIds[s._id] = s
    sceneList[s] = true
    if not sceneReceiver then
        -- 所有场景共用一个 Update 接收者（场景按创建顺序更新）；场景没有引用后随 GC 消失。
        sceneReceiver = { __name = "Scene" }
        Events.subscribe(sceneReceiver, nil, "Update", function(_, data)
            local list = {}
            for sc in pairs(sceneList) do list[#list + 1] = sc end
            table.sort(list, function(a, b) return a._seq < b._seq end)
            local dt = data:GetFloat("TimeStep")
            for i = 1, #list do
                local sc = list[i]
                if sc._updateEnabled then sc:_update(dt) end
            end
        end)
    end
    return s
end

function SM._nodeAdded(s, n)
    if n._id == 0 or s._nodeIds[n._id] ~= nil then
        n._id = s._nextId
        s._nextId = s._nextId + 1
    end
    s._nodeIds[n._id] = n
end
function SM._nodeRemoved(s, n)
    if s._nodeIds[n._id] == n then s._nodeIds[n._id] = nil end
end
SM.GetNode = function(s, id) return s._nodeIds[id] end
SM.GetComponentById = function(s, id) return nil end

function SM._update(s, dt)
    dt = dt * s._timeScale
    local data
    if Events.hasReceivers(s, "SceneUpdate") or Events.hasReceivers(s, "ScenePostUpdate") then
        data = VariantMap()
        data:SetPtr("Scene", s)
        data:SetFloat("TimeStep", dt)
        Events.send(s, "SceneUpdate", data)
    end
    -- Urho SceneSubsystemUpdate：物理在 SceneUpdate 与 ScenePostUpdate 之间推进（shim/scene/physics.lua）
    local pw = s._physicsWorld
    if pw then pw:_sceneStep(dt) end
    if data then Events.send(s, "ScenePostUpdate", data) end
    s._elapsed = s._elapsed + dt
end
SM.Update = function(s, dt) s:_update(dt) end

SG.elapsedTime = function(s) return s._elapsed end
SS.elapsedTime = function(s, v) s._elapsed = v end
SM.GetElapsedTime = SG.elapsedTime
SM.SetElapsedTime = SS.elapsedTime
SG.timeScale = function(s) return s._timeScale end
SS.timeScale = function(s, v) s._timeScale = math.max(v, 1e-6) end
SM.GetTimeScale = SG.timeScale
SM.SetTimeScale = SS.timeScale
SG.updateEnabled = function(s) return s._updateEnabled end
SS.updateEnabled = function(s, v) s._updateEnabled = v and true or false end
SM.SetUpdateEnabled = SS.updateEnabled
SM.IsUpdateEnabled = SG.updateEnabled
SG.smoothingConstant = function(s) return s._smoothing end
SS.smoothingConstant = function(s, v) s._smoothing = v end
SG.checksum = function() return 0 end
SM.Clear = function(s, clearReplicated, clearLocal)
    M.RemoveAllChildren(s)
    destroyComponents(s)
end
SM.Save = function() return false end
SM.IsAsyncLoading = function() return false end
SM.GetAsyncProgress = function() return 1 end

Class.expose(Scene, function() return NodeLib.newScene() end)

function NodeLib.setFactory(f) Factory = f end
NodeLib.Node, NodeLib.Scene = Node, Scene
return NodeLib
