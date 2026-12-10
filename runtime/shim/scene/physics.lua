-- 3D 物理：PhysicsWorld / RigidBody / CollisionShape / KinematicCharacterController / CharacterComponent
-- + PhysicsRaycastResult 与碰撞层常量。
--
-- 碰撞与角色控制器由 Bullet 2.86（Urho3D 1.8 同版本，编成独立 wasm，宿主 host/PhysicsHost.ts）完成，
-- 这里只做 Urho 组件语义：
--   * 物理在 Scene 的 SceneUpdate 与 ScenePostUpdate 之间推进（Urho 的 SceneSubsystemUpdate），
--     PhysicsWorld:SetUpdateEnabled(false) 时不推进；固定步长 1/fps（默认 60），
--     每帧最多 (int)(dt*fps)+1 步，与 Urho PhysicsWorld::Update 相同。
--   * 每个固定步：PhysicsPreStep（CharacterComponent 把 controls 换成 KCC 的每步位移/起跳）
--     → Bullet stepSimulation（KCC 是 Bullet action）→ PhysicsPostStep（CharacterComponent 写回 node）。
--   * 坐标保持 Urho 左手系原样交给 Bullet（Bullet 不关心手性）；渲染侧的翻转与物理无关。
--   * 只用到的形状：Box / Sphere / Capsule / Cylinder / CustomGeometry 三角网格。
--   * 动态刚体（mass>0 且不锁轴）本工程原版没有用到：按运动学刚体跟随 node 处理并告警一次。
-- 宿主函数见 docs/port/workstreams/physics.md。
local Class = require("shim.core.class")
local CompLib = require("shim.scene.component")
local Events = require("shim.core.events")
local H = __host

------------------------------------------------------------------------ 常量（UrhoX GamePlay/CollisionLayer）
-- 已由原版实机日志确认：Static=1、Character=4、Kinematic=128、CollisionMaskKinematic=65467。
-- 其余按同一枚举顺序推定（None, Static, Unused, Character, Projectile, Platform, Trigger, Ragdoll, Kinematic）。
CollisionLayerNone = 0
CollisionLayerStatic = 1
CollisionLayerUnused = 2
CollisionLayerCharacter = 4
CollisionLayerProjectile = 8
CollisionLayerPlatform = 16
CollisionLayerTrigger = 32
CollisionLayerRagdoll = 64
CollisionLayerKinematic = 128
CollisionLayerAll = 0xFFFF
CollisionMaskStatic = 0xFFFF & ~CollisionLayerStatic
CollisionMaskCharacter = 0xFFFF & ~(CollisionLayerCharacter | CollisionLayerKinematic | CollisionLayerTrigger)
CollisionMaskKinematic = 0xFFFF & ~(CollisionLayerCharacter | CollisionLayerRagdoll) -- 65467
CollisionMaskProjectile = 0xFFFF & ~(CollisionLayerProjectile | CollisionLayerTrigger)
CollisionMaskPlatform = 0xFFFF & ~(CollisionLayerStatic | CollisionLayerPlatform)
CollisionMaskTrigger = CollisionLayerCharacter | CollisionLayerKinematic | CollisionLayerProjectile
CollisionMaskRagdoll = 0xFFFF & ~(CollisionLayerCharacter | CollisionLayerKinematic)
CollisionMaskCamera = CollisionLayerStatic

SHAPE_BOX, SHAPE_SPHERE, SHAPE_STATICPLANE, SHAPE_CYLINDER, SHAPE_CAPSULE, SHAPE_CONE,
SHAPE_TRIANGLEMESH, SHAPE_CONVEXHULL, SHAPE_TERRAIN, SHAPE_GIMPACTMESH = 0, 1, 2, 3, 4, 5, 6, 7, 8, 9
COLLISION_NEVER, COLLISION_ACTIVE, COLLISION_ALWAYS = 0, 1, 2

local DEFAULT_GRAVITY = { 0, -9.81, 0 }
local DEFAULT_MARGIN = 0.04
local M_INF = math.huge

local warned = {}
local function warnOnce(key, msg)
    if warned[key] then return end
    warned[key] = true
    print("[physics] " .. msg)
end

local function v3(t) return Vector3(t[1], t[2], t[3]) end
local function tuple(v) return { v.x, v.y, v.z } end

-- 宿主是否提供物理（无头测试的桩宿主没有）
local function hostReady()
    return type(H.physWorldNew) == "function"
end

local function findWorld(scene, create)
    if not scene then return nil end
    local w = scene._physicsWorld
    if not w and create then
        w = scene:CreateComponent("PhysicsWorld")
    end
    return w
end

------------------------------------------------------------------------ PhysicsRaycastResult
local function emptyResult()
    return { position = Vector3(0, 0, 0), normal = Vector3(0, 0, 0), distance = M_INF, hitFraction = 0, body = nil }
end
PhysicsRaycastResult = function() return emptyResult() end

------------------------------------------------------------------------ PhysicsWorld
local PhysicsWorld = CompLib.define("PhysicsWorld")
do
    local M, G, S = PhysicsWorld.methods, PhysicsWorld.getters, PhysicsWorld.setters

    local function ensure(w)
        if w._wid ~= nil then return w._wid end
        if not hostReady() then w._wid = false; return false end
        local id = H.physWorldNew()
        w._wid = id or false
        if id then H.physSetGravity(id, w._gravity[1], w._gravity[2], w._gravity[3]) end
        return w._wid
    end
    M._ensure = ensure

    M._onSceneSet = function(w, scene)
        local node = w._node
        if scene and node == scene then
            if scene._physicsWorld and scene._physicsWorld ~= w then
                warnOnce("dup", "scene already has a PhysicsWorld")
            end
            scene._physicsWorld = w
        end
    end
    M._onRemove = function(w)
        local node = w._node
        if node and node._physicsWorld == w then node._physicsWorld = nil end
        for b in pairs(w._bodies) do b:_releaseBody() end
        for k in pairs(w._kccs) do k:_release() end
        if w._wid then H.physWorldFree(w._wid) end
        w._wid = nil
    end

    G.gravity = function(w) return v3(w._gravity) end
    S.gravity = function(w, v)
        w._gravity = tuple(v)
        if w._wid then H.physSetGravity(w._wid, v.x, v.y, v.z) end
        for k in pairs(w._kccs) do k:_pushParams() end
    end
    M.SetGravity = S.gravity
    M.GetGravity = G.gravity
    G.fps = function(w) return w._fps end
    S.fps = function(w, v) w._fps = math.max(1, math.floor(v)) end
    M.SetFps = S.fps
    M.GetFps = G.fps
    G.maxSubSteps = function(w) return w._maxSubSteps end
    S.maxSubSteps = function(w, v) w._maxSubSteps = math.floor(v) end
    M.SetMaxSubSteps = S.maxSubSteps
    M.GetMaxSubSteps = G.maxSubSteps
    G.interpolation = function(w) return w._interpolation end
    S.interpolation = function(w, v) w._interpolation = v and true or false end
    M.SetInterpolation = S.interpolation
    M.GetInterpolation = G.interpolation
    G.updateEnabled = function(w) return w._updateEnabled end
    S.updateEnabled = function(w, v) w._updateEnabled = v and true or false end
    M.SetUpdateEnabled = S.updateEnabled
    M.IsUpdateEnabled = G.updateEnabled
    G.numIterations = function(w) return w._iterations or 10 end
    S.numIterations = function(w, v) w._iterations = v end
    M.SetNumIterations = S.numIterations
    M.GetNumIterations = G.numIterations
    for _, name in ipairs({ "SetSplitImpulse", "SetMaxNetworkAngularVelocity", "SetDebugRenderer", "SetDebugDepthTest",
        "SetInternalEdge", "RemoveCachedGeometry", "CleanupGeometryCache", "DrawDebugGeometry" }) do
        M[name] = function() end
    end
    M.IsApplyingTransforms = function(w) return w._applying == true end
    M.IsSimulating = function(w) return w._simulating == true end

    function M._flush(w)
        local dirty = w._dirty
        if next(dirty) == nil then return end
        w._dirty = {}
        for b in pairs(dirty) do
            if b._bid then b:_pushTransform() end
        end
    end

    local stepData
    local function sendStep(w, name, dt)
        if not (Events.hasReceivers(w, name) or Events.hasReceivers(nil, name)) then return end
        stepData = stepData or VariantMap()
        stepData:SetPtr("World", w)
        stepData:SetFloat("TimeStep", dt)
        Events.send(w, name, stepData)
    end

    -- 一个固定步
    local function fixedStep(w, step)
        for c in pairs(w._chars) do c:_preStep(step) end
        sendStep(w, "PhysicsPreStep", step)
        w._flush(w)
        w._simulating = true
        H.physStep(w._wid, step)
        w._simulating = false
        w._applying = true
        for c in pairs(w._chars) do c:_postStep(step) end
        w._applying = false
        sendStep(w, "PhysicsPostStep", step)
    end

    -- Urho PhysicsWorld::Update(timeStep)
    M.Update = function(w, dt)
        local wid = ensure(w)
        if not wid then return end
        if type(dt) ~= "number" or dt ~= dt or dt <= 0 then return end
        local fixed = 1 / w._fps
        local maxSub = math.floor(dt * w._fps) + 1
        if w._maxSubSteps > 0 then maxSub = math.min(maxSub, w._maxSubSteps) end
        if w._maxSubSteps < 0 then
            fixedStep(w, dt)
            w._acc = 0
        else
            w._acc = w._acc + dt
            local n = 0
            while w._acc >= fixed - 1e-7 and n < maxSub do
                fixedStep(w, fixed)
                w._acc = w._acc - fixed
                n = n + 1
            end
            -- Bullet 插值模式丢弃追不上的时间
            if w._acc > fixed then w._acc = fixed end
            if w._acc < 0 then w._acc = 0 end
        end
        local alpha = w._interpolation and w._acc / fixed or 1
        w._applying = true
        for c in pairs(w._chars) do c:_interpolate(alpha) end
        w._applying = false
    end
    -- Scene 推进时调用（SceneUpdate 与 ScenePostUpdate 之间）
    M._sceneStep = function(w, dt)
        if w._updateEnabled and w._enabled then M.Update(w, dt) end
    end

    local function hitToResult(w, r)
        local res = emptyResult()
        if type(r) ~= "table" or not r[1] or r[1] == 0 then return res end
        res.body = w._byId[r[1]]
        res.position = Vector3(r[2], r[3], r[4])
        res.normal = Vector3(r[5], r[6], r[7])
        res.distance = r[8]
        res.hitFraction = r[9]
        return res
    end

    M.RaycastSingle = function(w, ray, maxDistance, mask)
        local wid = ensure(w)
        if not wid then return emptyResult() end
        w._flush(w)
        local o, d = ray.origin, ray.direction
        if maxDistance == nil or maxDistance ~= maxDistance then maxDistance = M_INF end
        if maxDistance > 1e6 then maxDistance = 1e6 end
        -- 宿主数组 = Lua 多返回值
        return hitToResult(w, { H.physRaycastSingle(wid, o.x, o.y, o.z, d.x, d.y, d.z, maxDistance, mask or 0xFFFF) })
    end
    M.Raycast = function(w, ray, maxDistance, mask)
        local wid = ensure(w)
        if not wid then return {} end
        w._flush(w)
        local o, d = ray.origin, ray.direction
        if maxDistance == nil or maxDistance ~= maxDistance then maxDistance = M_INF end
        if maxDistance > 1e6 then maxDistance = 1e6 end
        -- 宿主一次最多回 32 个值：先取命中数，再逐个取 9 元组
        local n = H.physRaycastAllN(wid, o.x, o.y, o.z, d.x, d.y, d.z, maxDistance, mask or 0xFFFF) or 0
        local out = {}
        for i = 1, math.min(n, 256) do
            local r = { H.physRaycastHit(i) }
            if r[1] then out[#out + 1] = hitToResult(w, r) end
        end
        return out
    end
    M.RaycastSingleSegmented = function(w, ray, maxDistance, segmentDistance, mask)
        return M.RaycastSingle(w, ray, maxDistance, mask)
    end
    M.SphereCast = function(w, ray, radius, maxDistance, mask)
        warnOnce("spherecast", "SphereCast approximated by RaycastSingle")
        return M.RaycastSingle(w, ray, maxDistance, mask)
    end
    M.GetRigidBodies = function() return {} end
end
CompLib.register("PhysicsWorld", function()
    return CompLib.construct(PhysicsWorld, function(w)
        w._gravity = { DEFAULT_GRAVITY[1], DEFAULT_GRAVITY[2], DEFAULT_GRAVITY[3] }
        w._fps = 60
        w._maxSubSteps = 0
        w._interpolation = true
        w._updateEnabled = true
        w._acc = 0
        w._bodies = {}
        w._kccs = {}
        w._chars = {}
        w._dirty = {}
        w._byId = setmetatable({}, { __mode = "v" })
    end)
end)

------------------------------------------------------------------------ CollisionShape
local CollisionShape = CompLib.define("CollisionShape")
local RigidBody = CompLib.define("RigidBody")
local KCC = CompLib.define("KinematicCharacterController")
do
    local M, G, S = CollisionShape.methods, CollisionShape.getters, CollisionShape.setters

    local function changed(s)
        local n = s._node
        if not n then return end
        local b = n:GetComponent("RigidBody")
        if b then b:_shapesChanged() end
        local k = n:GetComponent("KinematicCharacterController")
        if k then k:_shapeChanged() end
    end
    M._changed = changed
    M._onSceneSet = function(s) changed(s) end
    M._onRemove = function(s)
        if s._mesh then H.physMeshFree(s._mesh); s._mesh = nil end
        local n = s._node
        if n then
            -- 先从节点摘掉再通知（node.lua 在 _onRemove 之后才清 _node）
            s._removed = true
            changed(s)
        end
    end
    M._onEnabledChanged = changed

    local function setGeom(s, kind, size, pos, rot)
        if s._mesh then H.physMeshFree(s._mesh); s._mesh = nil end
        s._kind = kind
        s._size = size
        s._pos = pos and tuple(pos) or { 0, 0, 0 }
        s._rot = rot and { rot.x, rot.y, rot.z, rot.w } or { 0, 0, 0, 1 }
        changed(s)
    end

    M.SetBox = function(s, size, pos, rot) setGeom(s, SHAPE_BOX, tuple(size), pos, rot) end
    M.SetSphere = function(s, diameter, pos, rot) setGeom(s, SHAPE_SPHERE, { diameter, diameter, diameter }, pos, rot) end
    M.SetCylinder = function(s, diameter, height, pos, rot) setGeom(s, SHAPE_CYLINDER, { diameter, height, diameter }, pos, rot) end
    M.SetCapsule = function(s, diameter, height, pos, rot) setGeom(s, SHAPE_CAPSULE, { diameter, height, diameter }, pos, rot) end
    M.SetCone = function(s, diameter, height, pos, rot)
        warnOnce("cone", "cone shape approximated by cylinder")
        setGeom(s, SHAPE_CYLINDER, { diameter, height, diameter }, pos, rot)
        s._kind = SHAPE_CONE
    end
    M.SetStaticPlane = function(s, pos, rot)
        warnOnce("plane", "static plane approximated by a large thin box")
        setGeom(s, SHAPE_BOX, { 2000, 0.02, 2000 }, pos, rot)
        s._kind = SHAPE_STATICPLANE
        s._pos[2] = s._pos[2] - 0.01
    end

    -- 从 CustomGeometry 的三角形列表建网格（顶点为几何体本地坐标）
    local function buildMesh(geo)
        if not hostReady() or not geo or not geo._geoms then return nil, 0 end
        local mid = H.physMeshBegin()
        if not mid then return nil, 0 end
        for _, g in ipairs(geo._geoms) do
            if g.prim == TRIANGLE_LIST then
                local p = g.pos
                for t = 0, g.n // 3 - 1 do
                    local i = t * 9
                    H.physMeshTri(mid, p[i + 1], p[i + 2], p[i + 3], p[i + 4], p[i + 5], p[i + 6], p[i + 7], p[i + 8], p[i + 9])
                end
            elseif g.prim == TRIANGLE_STRIP and g.n >= 3 then
                local p = g.pos
                for t = 0, g.n - 3 do
                    local a, b, c = t, t + 1, t + 2
                    if t % 2 == 1 then a, b = b, a end
                    H.physMeshTri(mid, p[a * 3 + 1], p[a * 3 + 2], p[a * 3 + 3], p[b * 3 + 1], p[b * 3 + 2], p[b * 3 + 3],
                        p[c * 3 + 1], p[c * 3 + 2], p[c * 3 + 3])
                end
            end
        end
        local count = H.physMeshEnd(mid) or 0
        return mid, count
    end
    M.SetCustomTriangleMesh = function(s, geo, scale, pos, rot)
        setGeom(s, SHAPE_TRIANGLEMESH, scale and tuple(scale) or { 1, 1, 1 }, pos, rot)
        local mid, count = buildMesh(geo)
        s._mesh = mid
        s._triCount = count
        changed(s)
    end
    M.SetCustomGImpactMesh = M.SetCustomTriangleMesh
    M.SetCustomConvexHull = function(s, geo, scale, pos, rot)
        warnOnce("hull", "convex hull approximated by triangle mesh")
        M.SetCustomTriangleMesh(s, geo, scale, pos, rot)
    end
    M.SetTriangleMesh = function(s, model, lod, scale, pos, rot)
        warnOnce("trimesh-model", "model triangle mesh not supported; using bounding box")
        local bb = model and model.boundingBox
        local size = bb and Vector3(bb.max.x - bb.min.x, bb.max.y - bb.min.y, bb.max.z - bb.min.z) or Vector3.ONE
        local center = bb and Vector3((bb.max.x + bb.min.x) / 2, (bb.max.y + bb.min.y) / 2, (bb.max.z + bb.min.z) / 2) or Vector3.ZERO
        local sc = scale or Vector3.ONE
        setGeom(s, SHAPE_BOX, { size.x * sc.x, size.y * sc.y, size.z * sc.z },
            (pos or Vector3.ZERO) + Vector3(center.x * sc.x, center.y * sc.y, center.z * sc.z), rot)
    end
    M.SetConvexHull = M.SetTriangleMesh
    M.SetGImpactMesh = M.SetTriangleMesh
    M.SetTerrain = function(s)
        warnOnce("terrain", "terrain collision shape not supported")
    end

    G.shapeType = function(s) return s._kind or SHAPE_BOX end
    S.shapeType = function(s, v) s._kind = v; changed(s) end
    M.SetShapeType = S.shapeType
    M.GetShapeType = G.shapeType
    G.size = function(s) return v3(s._size or { 1, 1, 1 }) end
    S.size = function(s, v) s._size = tuple(v); changed(s) end
    M.SetSize = S.size
    M.GetSize = G.size
    G.position = function(s) return v3(s._pos or { 0, 0, 0 }) end
    S.position = function(s, v) s._pos = tuple(v); changed(s) end
    M.SetPosition = S.position
    M.GetPosition = G.position
    G.rotation = function(s) local r = s._rot or { 0, 0, 0, 1 }; return Quaternion(r[4], r[1], r[2], r[3]) end
    S.rotation = function(s, q) s._rot = { q.x, q.y, q.z, q.w }; changed(s) end
    M.SetRotation = S.rotation
    M.GetRotation = G.rotation
    M.SetTransform = function(s, pos, rot) s._pos = tuple(pos); s._rot = { rot.x, rot.y, rot.z, rot.w }; changed(s) end
    G.margin = function(s) return s._margin or DEFAULT_MARGIN end
    S.margin = function(s, v) s._margin = math.max(v, 0); changed(s) end
    M.SetMargin = S.margin
    M.GetMargin = G.margin
    M.SetModel = function() end
    M.SetLodLevel = function() end
    M.GetWorldBoundingBox = function(s)
        local n = s._node
        local p = n and n.worldPosition or Vector3.ZERO
        local sz = s._size or { 1, 1, 1 }
        local h = Vector3(sz[1] / 2, sz[2] / 2, sz[3] / 2)
        return BoundingBox(p - h, p + h)
    end
    M.NotifyRigidBody = function(s) changed(s) end

    -- 加到刚体（复合形状的一个子形状）。sx/sy/sz 为节点世界缩放。
    function M._addTo(s, bid, sx, sy, sz)
        if s._removed or not s._enabled or not s._kind then return end
        local size, p, r = s._size or { 1, 1, 1 }, s._pos, s._rot
        local px, py, pz = p[1] * sx, p[2] * sy, p[3] * sz
        local margin = s._margin or DEFAULT_MARGIN
        local k = s._kind
        if k == SHAPE_BOX or k == SHAPE_STATICPLANE then
            H.physBodyAddBox(bid, size[1] * sx, size[2] * sy, size[3] * sz, px, py, pz, r[1], r[2], r[3], r[4], margin)
        elseif k == SHAPE_SPHERE then
            H.physBodyAddSphere(bid, size[1] * 0.5 * math.max(sx, sy, sz), px, py, pz, r[1], r[2], r[3], r[4])
        elseif k == SHAPE_CAPSULE then
            local radius = size[1] * 0.5 * math.max(sx, sz)
            local cyl = math.max(0, size[2] * sy - size[1] * math.max(sx, sz))
            H.physBodyAddCapsule(bid, radius, cyl, px, py, pz, r[1], r[2], r[3], r[4])
        elseif k == SHAPE_CYLINDER or k == SHAPE_CONE then
            -- Urho: btCylinderShape(size*0.5) → 半径取 x，高度取 y
            H.physBodyAddCylinder(bid, size[1] * 0.5 * math.max(sx, sz), size[2] * sy, px, py, pz, r[1], r[2], r[3], r[4], margin)
        elseif k == SHAPE_TRIANGLEMESH then
            if s._mesh and (s._triCount or 0) > 0 then
                H.physBodyAddTriMesh(bid, s._mesh, size[1] * sx, size[2] * sy, size[3] * sz, px, py, pz, r[1], r[2], r[3], r[4], margin)
            end
        end
    end
end
CompLib.register("CollisionShape", function()
    return CompLib.construct(CollisionShape, function(s)
        s._kind = SHAPE_BOX
        s._size = { 1, 1, 1 }
        s._pos = { 0, 0, 0 }
        s._rot = { 0, 0, 0, 1 }
    end)
end)

------------------------------------------------------------------------ RigidBody
do
    local M, G, S = RigidBody.methods, RigidBody.getters, RigidBody.setters

    local function worldOf(b) local n = b._node; return n and findWorld(n._scene, true) end

    local function isStatic(b) return (b._mass or 0) <= 0 end

    function M._releaseBody(b)
        if b._bid then
            local w = b._world
            if w then
                w._byId[b._bid] = nil
                w._dirty[b] = nil
            end
            H.physBodyFree(b._bid)
        end
        if b._world then b._world._bodies[b] = nil end
        b._bid = nil
        b._world = nil
    end

    function M._pushTransform(b)
        local n = b._node
        if not n or not b._bid then return end
        local p, q = n.worldPosition, n.worldRotation
        H.physBodySetTransform(b._bid, p.x, p.y, p.z, q.x, q.y, q.z, q.w)
    end

    function M._rebuildShapes(b)
        local n = b._node
        if not n or not b._bid then return end
        H.physBodyClearShapes(b._bid)
        local sc = n.worldScale
        for _, s in ipairs(n:GetComponents("CollisionShape")) do s:_addTo(b._bid, sc.x, sc.y, sc.z) end
        b._scale = { sc.x, sc.y, sc.z }
        b:_pushTransform()
    end

    function M._create(b)
        b:_releaseBody()
        local n = b._node
        if not n or not n._scene or not b._enabled or not n._enabled then return end
        local w = worldOf(b)
        if not w then return end
        local wid = w:_ensure()
        if not wid then return end
        local kinematic = b._kinematic or not isStatic(b)
        if not isStatic(b) and not b._kinematic and not b._lockedAll then
            warnOnce("dynamic", "dynamic rigid bodies are simulated as kinematic (node-driven)")
        end
        local bid = H.physBodyNew(wid, isStatic(b) and 0 or b._mass, b._layer, b._mask, kinematic and 1 or 0)
        if not bid then return end
        b._bid, b._world = bid, w
        w._bodies[b] = true
        w._byId[bid] = b
        b:_rebuildShapes()
    end

    function M._shapesChanged(b)
        if b._bid then b:_rebuildShapes() else b:_create() end
    end

    M._onSceneSet = function(b, scene)
        if scene then b:_create() else b:_releaseBody() end
    end
    M._onRemove = function(b) b:_releaseBody() end
    M._onEnabledChanged = function(b)
        local n = b._node
        if b._enabled and n and n._enabled then b:_create() else b:_releaseBody() end
    end
    M._onMarkedDirty = function(b)
        local w = b._world
        if not w or not b._bid then return end
        local n = b._node
        local sc = n.worldScale
        local old = b._scale
        if old and (math.abs(old[1] - sc.x) > 1e-6 or math.abs(old[2] - sc.y) > 1e-6 or math.abs(old[3] - sc.z) > 1e-6) then
            b:_rebuildShapes()
            return
        end
        w._dirty[b] = true
    end

    local function pushLayer(b)
        if b._bid then H.physBodySetLayerMask(b._bid, b._layer, b._mask) end
    end
    G.collisionLayer = function(b) return b._layer end
    S.collisionLayer = function(b, v) b._layer = math.floor(v); pushLayer(b) end
    G.collisionMask = function(b) return b._mask end
    S.collisionMask = function(b, v) b._mask = math.floor(v); pushLayer(b) end
    M.SetCollisionLayer = S.collisionLayer
    M.GetCollisionLayer = G.collisionLayer
    M.SetCollisionMask = S.collisionMask
    M.GetCollisionMask = G.collisionMask
    M.SetCollisionLayerAndMask = function(b, layer, mask)
        b._layer, b._mask = math.floor(layer), math.floor(mask)
        pushLayer(b)
    end

    G.mass = function(b) return b._mass or 0 end
    S.mass = function(b, v)
        v = math.max(0, v)
        local wasStatic = isStatic(b)
        b._mass = v
        if b._bid and wasStatic ~= isStatic(b) then b:_create() end
    end
    M.SetMass = S.mass
    M.GetMass = G.mass
    G.kinematic = function(b) return b._kinematic == true end
    S.kinematic = function(b, v) b._kinematic = v and true or false; if b._bid then b:_create() end end
    M.SetKinematic = S.kinematic
    M.IsKinematic = G.kinematic
    G.trigger = function(b) return b._trigger == true end
    S.trigger = function(b, v) b._trigger = v and true or false end
    M.SetTrigger = S.trigger
    M.IsTrigger = G.trigger

    local function factorProp(name, field)
        G[name] = function(b) return v3(b[field] or { 1, 1, 1 }) end
        S[name] = function(b, v)
            b[field] = tuple(v)
            local lf, af = b._linearFactor or { 1, 1, 1 }, b._angularFactor or { 1, 1, 1 }
            b._lockedAll = lf[1] == 0 and lf[2] == 0 and lf[3] == 0 and af[1] == 0 and af[2] == 0 and af[3] == 0
        end
    end
    factorProp("linearFactor", "_linearFactor")
    factorProp("angularFactor", "_angularFactor")
    M.SetLinearFactor = S.linearFactor
    M.GetLinearFactor = G.linearFactor
    M.SetAngularFactor = S.angularFactor
    M.GetAngularFactor = G.angularFactor

    -- 只保存数值的属性（本工程没有动态刚体）
    local function plain(name, field, default, setName, getName)
        G[name] = function(b) local v = b[field]; if v == nil then return default end return v end
        S[name] = function(b, v) b[field] = v end
        M[setName] = S[name]
        M[getName] = G[name]
    end
    plain("friction", "_friction", 0.5, "SetFriction", "GetFriction")
    plain("rollingFriction", "_rollingFriction", 0, "SetRollingFriction", "GetRollingFriction")
    plain("restitution", "_restitution", 0, "SetRestitution", "GetRestitution")
    plain("linearDamping", "_linearDamping", 0, "SetLinearDamping", "GetLinearDamping")
    plain("angularDamping", "_angularDamping", 0, "SetAngularDamping", "GetAngularDamping")
    plain("linearRestThreshold", "_linRest", 0.8, "SetLinearRestThreshold", "GetLinearRestThreshold")
    plain("angularRestThreshold", "_angRest", 1, "SetAngularRestThreshold", "GetAngularRestThreshold")
    plain("ccdRadius", "_ccdRadius", 0, "SetCcdRadius", "GetCcdRadius")
    plain("ccdMotionThreshold", "_ccdMotion", 0, "SetCcdMotionThreshold", "GetCcdMotionThreshold")
    plain("useGravity", "_useGravity", true, "SetUseGravity", "GetUseGravity")
    plain("collisionEventMode", "_eventMode", COLLISION_ACTIVE, "SetCollisionEventMode", "GetCollisionEventMode")
    plain("contactProcessingThreshold", "_cpt", 1e18, "SetContactProcessingThreshold", "GetContactProcessingThreshold")
    G.linearVelocity = function(b) return v3(b._linVel or { 0, 0, 0 }) end
    S.linearVelocity = function(b, v) b._linVel = tuple(v) end
    M.SetLinearVelocity = S.linearVelocity
    M.GetLinearVelocity = G.linearVelocity
    G.angularVelocity = function(b) return v3(b._angVel or { 0, 0, 0 }) end
    S.angularVelocity = function(b, v) b._angVel = tuple(v) end
    M.SetAngularVelocity = S.angularVelocity
    M.GetAngularVelocity = G.angularVelocity
    G.gravityOverride = function(b) return v3(b._gravOverride or { 0, 0, 0 }) end
    S.gravityOverride = function(b, v) b._gravOverride = tuple(v) end
    M.SetGravityOverride = S.gravityOverride
    M.GetGravityOverride = G.gravityOverride
    for _, name in ipairs({ "ApplyForce", "ApplyTorque", "ApplyImpulse", "ApplyTorqueImpulse", "ResetForces",
        "ReAddBodyToWorld", "DisableMassUpdate", "EnableMassUpdate" }) do
        M[name] = function() end
    end
    M.Activate = function() end
    M.IsActive = function(b) return b._bid ~= nil end
    M.GetVelocityAtPoint = function() return Vector3(0, 0, 0) end
    M.GetCollidingBodies = function() return {} end
    M.IsInWorld = function(b) return b._bid ~= nil end
    G.position = function(b) local n = b._node; return n and n.worldPosition or Vector3.ZERO end
    S.position = function(b, v) local n = b._node; if n then n.worldPosition = v end end
    M.SetPosition = S.position
    M.GetPosition = G.position
    G.rotation = function(b) local n = b._node; return n and n.worldRotation or Quaternion.IDENTITY end
    S.rotation = function(b, q) local n = b._node; if n then n.worldRotation = q end end
    M.SetRotation = S.rotation
    M.GetRotation = G.rotation
    M.SetTransform = function(b, p, q) local n = b._node; if n then n.worldPosition = p; n.worldRotation = q end end
    M.GetCenterOfMass = function() return Vector3(0, 0, 0) end
    G.physicsWorld = function(b) return b._world end
    M.GetPhysicsWorld = G.physicsWorld
end
CompLib.register("RigidBody", function()
    return CompLib.construct(RigidBody, function(b)
        b._mass = 0
        b._layer = 1
        b._mask = 0xFFFF
    end)
end)

------------------------------------------------------------------------ KinematicCharacterController
do
    local M, G, S = KCC.methods, KCC.getters, KCC.setters

    local function convexShape(k)
        local n = k._node
        if not n then return nil end
        for _, s in ipairs(n:GetComponents("CollisionShape")) do
            if not s._removed and s._enabled and s._kind == SHAPE_CAPSULE then return s end
        end
        return nil
    end

    function M._release(k)
        if k._kid then H.physKccFree(k._kid) end
        if k._world then k._world._kccs[k] = nil end
        k._kid, k._world = nil, nil
    end

    function M._gravity(k)
        if k._gravityOverride then return k._gravityOverride end
        local w = k._world
        local g = w and w._gravity or DEFAULT_GRAVITY
        local f = k._gravityFactor
        return { g[1] * f, g[2] * f, g[3] * f }
    end

    function M._pushParams(k)
        if not k._kid then return end
        local g = k:_gravity()
        H.physKccSetParams(k._kid, g[1], g[2], g[3], k._stepHeight, k._maxJumpHeight, k._jumpSpeed, k._fallSpeed,
            k._maxSlope, k._linearDamping, k._angularDamping)
    end

    function M._create(k)
        local keepPos = k._kid and k:_nodePosition()
        k:_release()
        local n = k._node
        if not n or not n._scene or not k._enabled then return end
        local s = convexShape(k)
        if not s then
            warnOnce("kcc-shape", "KinematicCharacterController needs a capsule CollisionShape created before it")
            return
        end
        local w = findWorld(n._scene, true)
        local wid = w and w:_ensure()
        if not wid then return end
        local sc = n.worldScale
        local size, p = s._size, s._pos
        local radius = size[1] * 0.5 * math.max(sc.x, sc.z)
        local cyl = math.max(0, size[2] * sc.y - size[1] * math.max(sc.x, sc.z))
        k._offset = { p[1] * sc.x, p[2] * sc.y, p[3] * sc.z }
        local kid = H.physKccNew(wid, radius, cyl, k._offset[1], k._offset[2], k._offset[3], k._layer, k._mask)
        if not kid then return end
        k._kid, k._world = kid, w
        w._kccs[k] = true
        k:_pushParams()
        local wp = n.worldPosition
        -- physKccWarp / physKccGetPosition 用 node 位置；胶囊偏移由宿主加减（physKccNew 传入）
        if keepPos then
            H.physKccWarp(kid, keepPos[1], keepPos[2], keepPos[3])
        else
            H.physKccWarp(kid, wp.x, wp.y, wp.z)
        end
    end
    function M._shapeChanged(k) k:_create() end

    -- 控制器对应的 node 世界位置（宿主返回 ghost 原点 − 胶囊偏移）
    function M._nodePosition(k)
        if not k._kid then return nil end
        local x, y, z = H.physKccGetPosition(k._kid)
        if x == nil then return nil end
        return { x, y, z }
    end

    M._onSceneSet = function(k, scene) if scene then k:_create() else k:_release() end end
    M._onRemove = function(k) k:_release() end
    M._onEnabledChanged = function(k) if k._enabled then k:_create() else k:_release() end end

    local function pushLayer(k) if k._kid then H.physKccSetLayerMask(k._kid, k._layer, k._mask) end end
    G.collisionLayer = function(k) return k._layer end
    S.collisionLayer = function(k, v) k._layer = math.floor(v); pushLayer(k) end
    G.collisionMask = function(k) return k._mask end
    S.collisionMask = function(k, v) k._mask = math.floor(v); pushLayer(k) end
    M.SetCollisionLayer = S.collisionLayer
    M.GetCollisionLayer = G.collisionLayer
    M.SetCollisionMask = S.collisionMask
    M.GetCollisionMask = G.collisionMask
    M.SetCollisionLayerAndMask = function(k, layer, mask)
        k._layer, k._mask = math.floor(layer), math.floor(mask)
        pushLayer(k)
    end

    local function param(name, field, setName, getName)
        G[name] = function(k) return k[field] end
        S[name] = function(k, v) k[field] = v; k:_pushParams() end
        M[setName] = S[name]
        M[getName] = G[name]
    end
    param("gravityFactor", "_gravityFactor", "SetGravityFactor", "GetGravityFactor")
    param("stepHeight", "_stepHeight", "SetStepHeight", "GetStepHeight")
    param("maxJumpHeight", "_maxJumpHeight", "SetMaxJumpHeight", "GetMaxJumpHeight")
    param("jumpSpeed", "_jumpSpeed", "SetJumpSpeed", "GetJumpSpeed")
    param("fallSpeed", "_fallSpeed", "SetFallSpeed", "GetFallSpeed")
    param("maxSlope", "_maxSlope", "SetMaxSlope", "GetMaxSlope")
    param("linearDamping", "_linearDamping", "SetLinearDamping", "GetLinearDamping")
    param("angularDamping", "_angularDamping", "SetAngularDamping", "GetAngularDamping")
    G.gravity = function(k) return v3(k:_gravity()) end
    S.gravity = function(k, v) k._gravityOverride = tuple(v); k:_pushParams() end
    M.SetGravity = S.gravity
    M.GetGravity = G.gravity
    G.physicsWorld = function(k) local n = k._node; return n and findWorld(n._scene, false) end
    M.GetPhysicsWorld = G.physicsWorld

    M.SetWalkDirection = function(k, v)
        if k._kid then H.physKccSetWalk(k._kid, v.x, v.y, v.z) end
    end
    M.OnGround = function(k) return k._kid ~= nil and H.physKccOnGround(k._kid) == true end
    M.CanJump = function(k) return k._kid ~= nil and H.physKccCanJump(k._kid) == true end
    M.Jump = function(k, v)
        if not k._kid then return end
        if v then H.physKccJump(k._kid, v.x, v.y, v.z) else H.physKccJump(k._kid, 0, 0, 0) end
    end
    M.ApplyImpulse = function(k, v) if k._kid then H.physKccApplyImpulse(k._kid, v.x, v.y, v.z) end end
    M.SetLinearVelocity = function(k, v) if k._kid then H.physKccSetLinearVelocity(k._kid, v.x, v.y, v.z) end end
    M.GetLinearVelocity = function(k)
        if not k._kid then return Vector3(0, 0, 0) end
        local x, y, z = H.physKccGetLinearVelocity(k._kid)
        return Vector3(x or 0, y or 0, z or 0)
    end
    M.SetAngularVelocity = function(k, v) if k._kid then H.physKccSetAngularVelocity(k._kid, v.x, v.y, v.z) end end
    M.GetAngularVelocity = function(k)
        if not k._kid then return Vector3(0, 0, 0) end
        local x, y, z = H.physKccGetAngularVelocity(k._kid)
        return Vector3(x or 0, y or 0, z or 0)
    end
    -- position 是 node 位置（胶囊偏移由控制器加上）。node 也立即挪过去，避免暂停时读到旧位置。
    M.Warp = function(k, pos)
        local n = k._node
        if k._kid then H.physKccWarp(k._kid, pos.x, pos.y, pos.z) end
        if n then
            local ch = n:GetComponent("CharacterComponent")
            if ch then ch:_snap(pos.x, pos.y, pos.z) end
            local w = k._world
            if w then w._applying = true end
            n.worldPosition = Vector3(pos.x, pos.y, pos.z)
            if w then w._applying = false end
        end
    end
end
CompLib.register("KinematicCharacterController", function()
    return CompLib.construct(KCC, function(k)
        k._layer = 1
        k._mask = 0xFFFF
        k._gravityFactor = 1
        k._stepHeight = 0.4
        k._maxJumpHeight = 2
        k._jumpSpeed = 6
        k._fallSpeed = 55
        k._maxSlope = 45
        k._linearDamping = 0.2
        k._angularDamping = 0.2
    end)
end)

------------------------------------------------------------------------ CharacterComponent
-- UrhoX 高层角色组件：每个物理步把 controls 换成 KCC 的每步位移（速度 × 步长）与起跳，并把物理位置写回 node。
-- 引擎实现未公开；这里按文档行为实现：
--   方向 = Quaternion(0, controls.yaw, 0) × (CTRL_FORWARD=+Z, BACK=-Z, RIGHT=+X, LEFT=-X)，归一化；
--   速度 = enableWalkMode 且未按 CTRL_RUN 时 walkSpeed，否则 runSpeed；
--   空中：水平速度按 airControlFactor 向目标靠拢（默认 1 = 与地面相同的操控）；
--   CTRL_JUMP 在着地时触发 KCC:Jump()；按下后锁存到下一个物理步，避免高刷新率下丢跳。
local Character = CompLib.define("CharacterComponent")
do
    local M, G, S = Character.methods, Character.getters, Character.setters

    local function kccOf(c) local n = c._node; return n and n:GetComponent("KinematicCharacterController") end

    function M._register(c)
        local n = c._node
        local w = n and n._scene and findWorld(n._scene, true)
        if c._world and c._world ~= w then c._world._chars[c] = nil end
        c._world = w
        if w then w._chars[c] = true end
    end
    function M._unregister(c)
        if c._world then c._world._chars[c] = nil end
        c._world = nil
    end
    M._onSceneSet = function(c, scene) if scene then c:_register() else c:_unregister() end end
    M._onRemove = function(c) c:_unregister() end

    function M._snap(c, x, y, z)
        c._prev = { x, y, z }
        c._cur = { x, y, z }
        c._velY = 0
    end

    function M._preStep(c, step)
        if not c._enabled then return end
        local k = kccOf(c)
        if not k or not k._kid then return end
        local ctl = c.controls
        local b = ctl._buttons
        if (b & CTRL_JUMP) ~= 0 then c._jumpLatch = true end
        local lx, lz = 0, 0
        if (b & CTRL_FORWARD) ~= 0 then lz = lz + 1 end
        if (b & CTRL_BACK) ~= 0 then lz = lz - 1 end
        if (b & CTRL_RIGHT) ~= 0 then lx = lx + 1 end
        if (b & CTRL_LEFT) ~= 0 then lx = lx - 1 end
        local len = math.sqrt(lx * lx + lz * lz)
        if len > 0 then lx, lz = lx / len, lz / len end
        local yaw = math.rad(ctl._yaw or 0)
        local s, co = math.sin(yaw), math.cos(yaw)
        local dx, dz = lx * co + lz * s, -lx * s + lz * co
        local speed = (c._walkMode and (b & CTRL_RUN) == 0) and c._walkSpeed or c._runSpeed
        local tx, tz = dx * speed, dz * speed
        local onGround = c._onGround
        if not onGround then
            local f = math.max(0, math.min(1, c._airControl))
            local vx, vz = c._vel[1], c._vel[3]
            local ax, az = tx * c._airSpeedRatio, tz * c._airSpeedRatio
            tx, tz = vx + (ax - vx) * f, vz + (az - vz) * f
        end
        c._vel[1], c._vel[3] = tx, tz
        c._moving = len > 0
        H.physKccSetWalk(k._kid, tx * step, 0, tz * step)
        if c._jumpLatch then
            c._jumpLatch = false
            if onGround or H.physKccCanJump(k._kid) == true then
                H.physKccJump(k._kid, 0, 0, 0)
                c._jumping = true
                c._jumpStarted = true
            end
        end
        if c._autoRotate and len > 0 then
            local n = c._node
            if n then
                local target = Quaternion(math.deg(math.atan(dx, dz)), Vector3.UP)
                n.worldRotation = n.worldRotation:Slerp(target, math.min(1, (c._rotationSpeed or 10) * step))
            end
        end
    end

    function M._postStep(c, step)
        local k = kccOf(c)
        if not k or not k._kid then return end
        local p = k:_nodePosition()
        if not p then return end
        local was = c._onGround
        c._onGround = H.physKccOnGround(k._kid) == true
        if c._onGround and not was then c._jumping = false end
        if c._onGround then c._jumpStarted = false end
        c._prev = c._cur or p
        c._cur = p
    end

    function M._interpolate(c, alpha)
        local n = c._node
        local p, q = c._prev, c._cur
        if not n or not q then return end
        if not p then p = q end
        local a = alpha or 1
        n.worldPosition = Vector3(p[1] + (q[1] - p[1]) * a, p[2] + (q[2] - p[2]) * a, p[3] + (q[3] - p[3]) * a)
    end

    local function prop(name, field, setName, getName)
        G[name] = function(c) return c[field] end
        S[name] = function(c, v) c[field] = v end
        if setName then M[setName] = S[name] end
        if getName then M[getName] = G[name] end
    end
    prop("rotationSpeed", "_rotationSpeed", "SetRotationSpeed", "GetRotationSpeed")
    prop("autoRotateToMoveDir", "_autoRotate", "SetAutoRotateToMoveDir", "GetAutoRotateToMoveDir")
    prop("airControlFactor", "_airControl", "SetAirControlFactor", "GetAirControlFactor")
    prop("airFriction", "_airFriction", "SetAirFriction", "GetAirFriction")
    prop("airSpeedRatio", "_airSpeedRatio", "SetAirSpeedRatio", "GetAirSpeedRatio")
    prop("walkSpeed", "_walkSpeed", "SetWalkSpeed", "GetWalkSpeed")
    prop("runSpeed", "_runSpeed", "SetRunSpeed", "GetRunSpeed")
    prop("enableWalkMode", "_walkMode", "SetEnableWalkMode", "GetEnableWalkMode")
    prop("applyRootMotion", "_rootMotion", "SetApplyRootMotion", "GetApplyRootMotion")
    prop("applyRootMotionChannels", "_rootMotionChannels", "SetApplyRootMotionChannels", "GetApplyRootMotionChannels")
    G.controls = function(c) return c._controls end
    S.controls = function(c, v) c._controls = v end
    G.onGround = function(c) return c._onGround == true end
    M.IsOnGround = G.onGround
    M.OnGround = G.onGround
    G.moving = function(c) return c._moving == true end
    M.IsMoving = G.moving
    G.jumping = function(c) return c._jumping == true end
    M.IsJumping = G.jumping
    G.jumpStarted = function(c) return c._jumpStarted == true end
    M.IsJumpStarted = G.jumpStarted
    G.moveSpeed = function(c) local v = c._vel; return math.sqrt(v[1] * v[1] + v[3] * v[3]) end
    M.GetMoveSpeed = G.moveSpeed
    G.smoothMoveSpeed = G.moveSpeed
    M.GetSmoothMoveSpeed = G.moveSpeed
    G.localVelocityX = function(c) return c._vel[1] end
    G.localVelocityY = function(c) return c._vel[3] end
    M.GetLocalVelocityX = G.localVelocityX
    M.GetLocalVelocityY = G.localVelocityY
    G.moveDirection = function(c) local v = c._vel; return math.deg(math.atan(v[1], v[3])) end
    M.GetMoveDirection = G.moveDirection
end
CompLib.register("CharacterComponent", function()
    return CompLib.construct(Character, function(c)
        c._controls = Controls()
        c._rotationSpeed = 10
        c._autoRotate = true
        c._airControl = 1
        c._airFriction = 0
        c._airSpeedRatio = 1
        c._walkSpeed = 1.5
        c._runSpeed = 6
        c._walkMode = false
        c._rootMotion = false
        c._rootMotionChannels = 0
        c._vel = { 0, 0, 0 }
        c._onGround = false
    end)
end)

return { PhysicsWorld = PhysicsWorld, RigidBody = RigidBody, CollisionShape = CollisionShape,
    KinematicCharacterController = KCC, CharacterComponent = Character }
