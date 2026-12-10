-- StaticModel / AnimatedModel(+Skeleton/Bone) / CustomGeometry / BillboardSet
local Class = require("shim.core.class")
local CompLib = require("shim.scene.component")
local NodeLib = require("shim.scene.node")
local DL = require("shim.scene.drawable")
local X = require("shim.scene.xform")
local H = __host

local Drawable = DL.Drawable

------------------------------------------------------------------------ 材质槽（StaticModel/CustomGeometry/BillboardSet 共用）
local function pushMaterial(d, index, mat)
    if d._h then H.objMat(d._h, index, mat and mat._hid or 0) end
end

local function setMaterial(d, a, b)
    local mats = d._mats
    if b == nil then
        -- SetMaterial(material)：所有几何
        local n = math.max(d:_numSlots(), 1)
        for i = 0, n - 1 do mats[i] = a end
        if d._h then H.objMat(d._h, -1, a and a._hid or 0) end
        return true
    end
    local index = a
    if index < 0 or index >= math.max(d:_numSlots(), 1) then return false end
    mats[index] = b
    pushMaterial(d, index, b)
    return true
end

local function pushAllMaterials(d)
    for i = 0, math.max(d:_numSlots(), 1) - 1 do
        local m = d._mats[i]
        if m then H.objMat(d._h, i, m._hid) end
    end
end

local function materialMethods(C)
    local M, G, S = C.methods, C.getters, C.setters
    M.SetMaterial = setMaterial
    M.GetMaterial = function(d, index) return d._mats[index or 0] end
    G.material = function(d) return d._mats[0] end
    S.material = function(d, m) setMaterial(d, m) end
end

------------------------------------------------------------------------ StaticModel
local StaticModel = CompLib.define("StaticModel", Drawable)
do
    local M, G, S = StaticModel.methods, StaticModel.getters, StaticModel.setters
    materialMethods(StaticModel)
    StaticModel.methods._kind = "model"
    M._numSlots = function(d) local m = d._model; return m and m._numGeometries or 0 end
    M._localBox = function(d)
        local m = d._model
        if not m or not m._bbox then return nil end
        local b = m._bbox
        return b[1], b[2], b[3], b[4], b[5], b[6]
    end
    M._pushState = function(d)
        local m = d._model
        if m then H.objModel(d._h, m._hid) end
        pushAllMaterials(d)
    end
    M.SetModel = function(d, model)
        if model == d._model then return end
        d._model = model
        if model then model:_ensureHost() end
        if d._h then
            H.objModel(d._h, model and model._hid or 0)
            pushAllMaterials(d)
        end
        if d._hscene then d._hscene._dirty[d] = true end
    end
    M.GetModel = function(d) return d._model end
    G.model = M.GetModel
    S.model = M.SetModel
    G.numGeometries = M._numSlots
    M.GetNumGeometries = M._numSlots
    M.SetOcclusionLodLevel = function() end
    M.ApplyMaterialList = function() end
    M.GetLodLevel = function() return 0 end
    M._copyTo = function(d, o)
        o._castShadows = d._castShadows
        o._enabled = d._enabled
        o:SetModel(d._model)
        for i, m in pairs(d._mats) do o:SetMaterial(i, m) end
    end
    StaticModel.attr["Model"] = function(d, v)
        local path = type(v) == "string" and v:match("^[^;]*;(.*)$") or v
        if path and path ~= "" then d:SetModel(cache:GetResource("Model", path)) end
    end
    StaticModel.attr["Material"] = function(d, v)
        if type(v) ~= "string" then return end
        local list = {}
        for p in (v .. ";"):gmatch("([^;]*);") do list[#list + 1] = p end
        -- 第一个是类型名 "Material"
        for i = 2, #list do
            local p = list[i]
            if p ~= "" then d:SetMaterial(i - 2, cache:GetResource("Material", p)) end
        end
    end
end
local function newStatic()
    return CompLib.construct(StaticModel, function(c) c._mats = {} end)
end
CompLib.register("StaticModel", newStatic)

------------------------------------------------------------------------ Skeleton / Bone
local Bone = Class.define("Bone")
do
    local G, S = Bone.getters, Bone.setters
    G.name = function(b) return b._def.name end
    G.nameHash = function(b) return StringHash(b._def.name) end
    G.parentIndex = function(b) return b._def.parent end
    G.initialPosition = function(b) local d = b._def; return Vector3(d.px, d.py, d.pz) end
    G.initialRotation = function(b) local d = b._def; return Quaternion(d.qw, d.qx, d.qy, d.qz) end
    G.initialScale = function(b) local d = b._def; return Vector3(d.sx, d.sy, d.sz) end
    G.offsetMatrix = function(b)
        local m = b._def.offset
        if not m then return Matrix3x4() end
        return Matrix3x4(m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9], m[10], m[11], m[12])
    end
    G.animated = function(b) return b._animated end
    S.animated = function(b, v) b._animated = v and true or false end
    G.collisionMask = function(b) return b._def.mask or 0 end
    S.collisionMask = function(b, v) b._def.mask = v end
    G.radius = function(b) return b._def.radius or 0 end
    S.radius = function(b, v) b._def.radius = v end
    G.boundingBox = function(b)
        local bb = b._def.bbox
        if not bb then return BoundingBox() end
        return BoundingBox(Vector3(bb[1], bb[2], bb[3]), Vector3(bb[4], bb[5], bb[6]))
    end
    G.node = function(b) return b._node end
    S.node = function(b, n) b._node = n end
end

local Skeleton = Class.define("Skeleton")
do
    local M, G = Skeleton.methods, Skeleton.getters
    M.GetNumBones = function(s) return #s._bones end
    G.numBones = M.GetNumBones
    M.GetBone = function(s, key)
        if type(key) == "number" then return s._bones[key + 1] end
        if type(key) == "table" and key.__shname then key = key.__shname end
        return s._byName[key]
    end
    M.GetRootBone = function(s) return s._bones[(s._root or 0) + 1] end
    G.rootBone = M.GetRootBone
    M.GetBones = function(s)
        local out = {}
        for i, b in ipairs(s._bones) do out[i] = b end
        return out
    end
    G.bones = M.GetBones
    M.Reset = function(s)
        for _, b in ipairs(s._bones) do
            local n, d = b._node, b._def
            if n and b._animated then
                n:SetTransform(Vector3(d.px, d.py, d.pz), Quaternion(d.qw, d.qx, d.qy, d.qz), Vector3(d.sx, d.sy, d.sz))
            end
        end
    end
    M.ResetSilent = M.Reset
end
local emptySkeleton = Class.new(Skeleton, { _bones = {}, _byName = {} })

local function newSkeleton(defs)
    if not defs or #defs == 0 then return emptySkeleton end
    local s = Class.new(Skeleton, { _bones = {}, _byName = {} })
    for i, d in ipairs(defs) do
        local b = Class.new(Bone, { _def = d, _animated = true })
        s._bones[i] = b
        if s._byName[d.name] == nil then s._byName[d.name] = b end
        if d.parent == i - 1 and s._root == nil then s._root = i - 1 end
    end
    return s
end
Skeleton.new = newSkeleton

------------------------------------------------------------------------ AnimatedModel
local AnimatedModel = CompLib.define("AnimatedModel", StaticModel)
do
    local M, G, S = AnimatedModel.methods, AnimatedModel.getters, AnimatedModel.setters
    M._kind = "skinned"
    M.GetSkeleton = function(d) return d._skeleton or emptySkeleton end
    G.skeleton = M.GetSkeleton

    local function assignBones(d, createBones)
        local skel = d._skeleton
        local node = d._node
        if not node or skel == emptySkeleton then return end
        local found = false
        for _, b in ipairs(skel._bones) do
            local bn = node:GetChild(b._def.name, true)
            b._node = bn
            if bn then found = true end
        end
        if found or not createBones then return end
        -- 建骨骼节点（Urho AnimatedModel::SetSkeleton(createBones=true)）
        for _, b in ipairs(skel._bones) do
            local dd = b._def
            local bn = NodeLib.newNode()
            bn._name = dd.name
            node:AddChild(bn)
            bn._px, bn._py, bn._pz = dd.px, dd.py, dd.pz
            bn._qw, bn._qx, bn._qy, bn._qz = dd.qw, dd.qx, dd.qy, dd.qz
            bn._sx, bn._sy, bn._sz = dd.sx, dd.sy, dd.sz
            NodeLib.markDirty(bn)
            b._node = bn
        end
        for i, b in ipairs(skel._bones) do
            local p = b._def.parent
            if p ~= i - 1 and p >= 0 and p < #skel._bones then
                skel._bones[p + 1]._node:AddChild(b._node)
            end
        end
    end

    M.SetModel = function(d, model, createBones)
        if createBones == nil then createBones = true end
        if model == d._model then return end
        -- 删掉旧骨架的根节点
        local old = d._skeleton
        if old and old ~= emptySkeleton then
            local root = old:GetRootBone()
            if root and root._node then root._node:Remove() end
        end
        StaticModel.methods.SetModel(d, model)
        d._skeleton = model and newSkeleton(model._bones) or emptySkeleton
        assignBones(d, createBones)
        if d._h then H.objModel(d._h, model and model._hid or 0) end
    end
    S.model = M.SetModel
    M._onNodeSet = function(d, node) if d._skeleton then assignBones(d, true) end end
    M.RemoveAllAnimationStates = function() end
    M.RemoveAnimationState = function() end
    M.AddAnimationState = function() return nil end
    M.GetAnimationState = function() return nil end
    M.GetNumAnimationStates = function() return 0 end
    G.numAnimationStates = M.GetNumAnimationStates
    M.UpdateBoneBoundingBox = function() end
    M.SetUpdateInvisible = function(d, v) d._updateInvisible = v end
    G.updateInvisible = function(d) return d._updateInvisible or false end
    S.updateInvisible = M.SetUpdateInvisible
    G.animationLodBias = function() return 1 end
    S.animationLodBias = function() end
    M.SetAnimationLodBias = function() end
    M._alwaysSync = true
    M._syncAlways = function(d)
        -- 骨骼：每帧推送世界 TRS（骨骼数很少）
        local skel = d._skeleton
        if not skel or skel == emptySkeleton or not d:_visible() then return end
        local h = d._h
        local world, worldRot = NodeLib.world, NodeLib.worldRot
        for i, b in ipairs(skel._bones) do
            local n = b._node
            if n then
                local m = world(n)
                local qw, qx, qy, qz = worldRot(n)
                local sx, sy, sz = X.scale(m)
                H.objBone(h, i - 1, m[4], m[8], m[12], qw, qx, qy, qz, sx, sy, sz)
            end
        end
    end
    M._copyTo = function(d, o)
        o._castShadows = d._castShadows
        o:SetModel(d._model, false)
        for i, m in pairs(d._mats) do o:SetMaterial(i, m) end
    end
    AnimatedModel.attr["Model"] = function(d, v)
        local path = type(v) == "string" and v:match("^[^;]*;(.*)$") or v
        -- 载入 XML 时先不建骨骼：子节点（可能含骨骼）读完后在 _afterLoad 里分配
        if path and path ~= "" then d:SetModel(cache:GetResource("Model", path), false) end
    end
    M._afterLoad = function(d) assignBones(d, true) end
end
CompLib.register("AnimatedModel", function()
    return CompLib.construct(AnimatedModel, function(c) c._mats = {} end)
end)

------------------------------------------------------------------------ CustomGeometry
-- 顶点数据按属性存平铺数组：pos(3) nrm(3) col(4) uv(2) tan(4)
local MASK_POSITION, MASK_NORMAL, MASK_COLOR, MASK_TEXCOORD1, MASK_TANGENT = 1, 2, 4, 8, 128

local CGVertex = Class.define("CustomGeometryVertex")
do
    local G, S = CGVertex.getters, CGVertex.setters
    G.position = function(v) local g, i = v._g, v._i * 3; return Vector3(g.pos[i + 1], g.pos[i + 2], g.pos[i + 3]) end
    S.position = function(v, p) local g, i = v._g, v._i * 3; g.pos[i + 1], g.pos[i + 2], g.pos[i + 3] = p.x, p.y, p.z end
    G.normal = function(v) local g, i = v._g, v._i * 3; return Vector3(g.nrm[i + 1] or 0, g.nrm[i + 2] or 0, g.nrm[i + 3] or 0) end
    S.normal = function(v, p) local g, i = v._g, v._i * 3; g.nrm[i + 1], g.nrm[i + 2], g.nrm[i + 3] = p.x, p.y, p.z end
    G.color = function(v)
        local g, i = v._g, v._i * 4
        return Color(g.col[i + 1] or 0, g.col[i + 2] or 0, g.col[i + 3] or 0, g.col[i + 4] or 0)
    end
    S.color = function(v, c)
        local g, i = v._g, v._i * 4
        if type(c) == "number" then
            -- uint 颜色（ABGR）
            g.col[i + 1], g.col[i + 2], g.col[i + 3], g.col[i + 4] =
                (c & 255) / 255, ((c >> 8) & 255) / 255, ((c >> 16) & 255) / 255, ((c >> 24) & 255) / 255
        else
            g.col[i + 1], g.col[i + 2], g.col[i + 3], g.col[i + 4] = c.r, c.g, c.b, c.a
        end
    end
    G.texCoord = function(v) local g, i = v._g, v._i * 2; return Vector2(g.uv[i + 1] or 0, g.uv[i + 2] or 0) end
    S.texCoord = function(v, p) local g, i = v._g, v._i * 2; g.uv[i + 1], g.uv[i + 2] = p.x, p.y end
    G.tangent = function(v)
        local g, i = v._g, v._i * 4
        return Vector4(g.tan[i + 1] or 0, g.tan[i + 2] or 0, g.tan[i + 3] or 0, g.tan[i + 4] or 0)
    end
    S.tangent = function(v, p) local g, i = v._g, v._i * 4; g.tan[i + 1], g.tan[i + 2], g.tan[i + 3], g.tan[i + 4] = p.x, p.y, p.z, p.w end
end

local function newGeom(prim)
    return { prim = prim or TRIANGLE_LIST, n = 0, pos = {}, nrm = {}, col = {}, uv = {}, tan = {} }
end

local CustomGeometry = CompLib.define("CustomGeometry", Drawable)
do
    local M, G, S = CustomGeometry.methods, CustomGeometry.getters, CustomGeometry.setters
    materialMethods(CustomGeometry)
    M._kind = "custom"
    M._numSlots = function(d) return #d._geoms end
    M.SetNumGeometries = function(d, num)
        local g = d._geoms
        for i = #g + 1, num do g[i] = newGeom() end
        for i = #g, num + 1, -1 do g[i] = nil end
    end
    G.numGeometries = M._numSlots
    S.numGeometries = M.SetNumGeometries
    M.GetNumGeometries = M._numSlots
    M.BeginGeometry = function(d, index, prim)
        if index > #d._geoms then
            log:Write(LOG_ERROR, "Geometry index out of bounds")
            return
        end
        d._geoms[index + 1] = newGeom(prim)
        d._cur = d._geoms[index + 1]
        -- Urho：开始第 0 个几何时重置顶点格式
        if index == 0 then d._mask = MASK_POSITION end
    end
    M.DefineVertex = function(d, p)
        local g = d._cur
        if not g then return end
        local n = g.n
        local pos = g.pos
        local i = n * 3
        pos[i + 1], pos[i + 2], pos[i + 3] = p.x, p.y, p.z
        g.n = n + 1
        d._mask = d._mask | MASK_POSITION
    end
    M.DefineNormal = function(d, v)
        local g = d._cur
        if not g or g.n == 0 then return end
        local i = (g.n - 1) * 3
        g.nrm[i + 1], g.nrm[i + 2], g.nrm[i + 3] = v.x, v.y, v.z
        d._mask = d._mask | MASK_NORMAL
    end
    M.DefineColor = function(d, c)
        local g = d._cur
        if not g or g.n == 0 then return end
        local i = (g.n - 1) * 4
        g.col[i + 1], g.col[i + 2], g.col[i + 3], g.col[i + 4] = c.r, c.g, c.b, c.a
        d._mask = d._mask | MASK_COLOR
    end
    M.DefineTexCoord = function(d, v)
        local g = d._cur
        if not g or g.n == 0 then return end
        local i = (g.n - 1) * 2
        g.uv[i + 1], g.uv[i + 2] = v.x, v.y
        d._mask = d._mask | MASK_TEXCOORD1
    end
    M.DefineTangent = function(d, v)
        local g = d._cur
        if not g or g.n == 0 then return end
        local i = (g.n - 1) * 4
        g.tan[i + 1], g.tan[i + 2], g.tan[i + 3], g.tan[i + 4] = v.x, v.y, v.z, v.w
        d._mask = d._mask | MASK_TANGENT
    end
    M.DefineGeometry = function(d, index, prim, numVertices, hasNormals, hasColors, hasTexCoords, hasTangents)
        M.SetNumGeometries(d, math.max(#d._geoms, index + 1))
        M.BeginGeometry(d, index, prim)
        local g = d._cur
        for i = 0, numVertices - 1 do
            g.pos[i * 3 + 1], g.pos[i * 3 + 2], g.pos[i * 3 + 3] = 0, 0, 0
        end
        g.n = numVertices
        if hasNormals then d._mask = d._mask | MASK_NORMAL end
        if hasColors then d._mask = d._mask | MASK_COLOR end
        if hasTexCoords then d._mask = d._mask | MASK_TEXCOORD1 end
        if hasTangents then d._mask = d._mask | MASK_TANGENT end
    end
    M.Clear = function(d)
        d._geoms = {}
        d._cur = nil
        d._mask = 0
        d._bbox = nil
        if d._h then H.cgClear(d._h) end
    end
    M.GetVertex = function(d, gi, vi)
        local g = d._geoms[gi + 1]
        if not g or vi >= g.n then return nil end
        return Class.new(CGVertex, { _g = g, _i = vi })
    end
    M.GetVertices = function(d, gi)
        local g = d._geoms[gi + 1]
        local out = {}
        if g then for i = 0, g.n - 1 do out[i + 1] = Class.new(CGVertex, { _g = g, _i = i }) end end
        return out
    end
    M.GetNumVertices = function(d, gi) local g = d._geoms[gi + 1]; return g and g.n or 0 end
    M.SetDynamic = function(d, v) d._dynamic = v and true or false end
    M.IsDynamic = function(d) return d._dynamic end
    G.dynamic = M.IsDynamic
    S.dynamic = M.SetDynamic

    -- UrhoX GenerateTangents：按三角形 UV 计算切线（与 Urho GenerateTangents 同算法），只对三角形列表
    M.GenerateTangents = function(d)
        for _, g in ipairs(d._geoms) do
            if g.prim == TRIANGLE_LIST and g.n >= 3 then
                local n = g.n
                local pos, nrm, uv = g.pos, g.nrm, g.uv
                local t1, t2 = {}, {}
                for i = 1, n * 3 do t1[i] = 0; t2[i] = 0 end
                for tri = 0, n // 3 - 1 do
                    local i1, i2, i3 = tri * 3, tri * 3 + 1, tri * 3 + 2
                    local v1x, v1y, v1z = pos[i1 * 3 + 1], pos[i1 * 3 + 2], pos[i1 * 3 + 3]
                    local v2x, v2y, v2z = pos[i2 * 3 + 1], pos[i2 * 3 + 2], pos[i2 * 3 + 3]
                    local v3x, v3y, v3z = pos[i3 * 3 + 1], pos[i3 * 3 + 2], pos[i3 * 3 + 3]
                    local w1x, w1y = uv[i1 * 2 + 1] or 0, uv[i1 * 2 + 2] or 0
                    local w2x, w2y = uv[i2 * 2 + 1] or 0, uv[i2 * 2 + 2] or 0
                    local w3x, w3y = uv[i3 * 2 + 1] or 0, uv[i3 * 2 + 2] or 0
                    local x1, x2 = v2x - v1x, v3x - v1x
                    local y1, y2 = v2y - v1y, v3y - v1y
                    local z1, z2 = v2z - v1z, v3z - v1z
                    local s1, s2 = w2x - w1x, w3x - w1x
                    local tt1, tt2 = w2y - w1y, w3y - w1y
                    local denom = s1 * tt2 - s2 * tt1
                    local r = denom ~= 0 and 1 / denom or 0
                    local sx, sy, sz = (tt2 * x1 - tt1 * x2) * r, (tt2 * y1 - tt1 * y2) * r, (tt2 * z1 - tt1 * z2) * r
                    local tx, ty, tz = (s1 * x2 - s2 * x1) * r, (s1 * y2 - s2 * y1) * r, (s1 * z2 - s2 * z1) * r
                    for _, vi in ipairs({ i1, i2, i3 }) do
                        t1[vi * 3 + 1] = t1[vi * 3 + 1] + sx; t1[vi * 3 + 2] = t1[vi * 3 + 2] + sy; t1[vi * 3 + 3] = t1[vi * 3 + 3] + sz
                        t2[vi * 3 + 1] = t2[vi * 3 + 1] + tx; t2[vi * 3 + 2] = t2[vi * 3 + 2] + ty; t2[vi * 3 + 3] = t2[vi * 3 + 3] + tz
                    end
                end
                local tan = g.tan
                for i = 0, n - 1 do
                    local nx, ny, nz = nrm[i * 3 + 1] or 0, nrm[i * 3 + 2] or 0, nrm[i * 3 + 3] or 0
                    local tx, ty, tz = t1[i * 3 + 1], t1[i * 3 + 2], t1[i * 3 + 3]
                    -- Gram-Schmidt
                    local dt = nx * tx + ny * ty + nz * tz
                    local ox, oy, oz = tx - nx * dt, ty - ny * dt, tz - nz * dt
                    local l = math.sqrt(ox * ox + oy * oy + oz * oz)
                    if l > 0 then ox, oy, oz = ox / l, oy / l, oz / l end
                    -- 手性
                    local cx, cy, cz = ny * tz - nz * ty, nz * tx - nx * tz, nx * ty - ny * tx
                    local w = (cx * t2[i * 3 + 1] + cy * t2[i * 3 + 2] + cz * t2[i * 3 + 3]) < 0 and -1 or 1
                    tan[i * 4 + 1], tan[i * 4 + 2], tan[i * 4 + 3], tan[i * 4 + 4] = ox, oy, oz, w
                end
            end
        end
        d._mask = d._mask | MASK_TANGENT
    end

    local function upload(d)
        local h = d._h
        if not h then return end
        local mask = d._mask
        H.cgCount(h, #d._geoms)
        for gi, g in ipairs(d._geoms) do
            local n = g.n
            local out, k = {}, 0
            local pos, nrm, col, uv, tan = g.pos, g.nrm, g.col, g.uv, g.tan
            for i = 0, n - 1 do
                out[k + 1], out[k + 2], out[k + 3] = pos[i * 3 + 1], pos[i * 3 + 2], pos[i * 3 + 3]; k = k + 3
                if mask & MASK_NORMAL ~= 0 then
                    out[k + 1], out[k + 2], out[k + 3] = nrm[i * 3 + 1] or 0, nrm[i * 3 + 2] or 0, nrm[i * 3 + 3] or 0; k = k + 3
                end
                if mask & MASK_COLOR ~= 0 then
                    out[k + 1], out[k + 2], out[k + 3], out[k + 4] = col[i * 4 + 1] or 0, col[i * 4 + 2] or 0, col[i * 4 + 3] or 0, col[i * 4 + 4] or 0; k = k + 4
                end
                if mask & MASK_TEXCOORD1 ~= 0 then
                    out[k + 1], out[k + 2] = uv[i * 2 + 1] or 0, uv[i * 2 + 2] or 0; k = k + 2
                end
                if mask & MASK_TANGENT ~= 0 then
                    out[k + 1], out[k + 2], out[k + 3], out[k + 4] = tan[i * 4 + 1] or 0, tan[i * 4 + 2] or 0, tan[i * 4 + 3] or 0, tan[i * 4 + 4] or 0; k = k + 4
                end
            end
            H.cgGeom(h, gi - 1, g.prim, n, mask, DL.floats(out, k))
        end
    end

    M.Commit = function(d)
        -- 包围盒
        local minx, miny, minz = math.huge, math.huge, math.huge
        local maxx, maxy, maxz = -math.huge, -math.huge, -math.huge
        for _, g in ipairs(d._geoms) do
            local pos = g.pos
            for i = 0, g.n - 1 do
                local x, y, z = pos[i * 3 + 1], pos[i * 3 + 2], pos[i * 3 + 3]
                if x < minx then minx = x end
                if x > maxx then maxx = x end
                if y < miny then miny = y end
                if y > maxy then maxy = y end
                if z < minz then minz = z end
                if z > maxz then maxz = z end
            end
        end
        if minx <= maxx then d._bbox = { minx, miny, minz, maxx, maxy, maxz } else d._bbox = nil end
        d._committed = true
        upload(d)
    end
    M._localBox = function(d)
        local b = d._bbox
        if not b then return nil end
        return b[1], b[2], b[3], b[4], b[5], b[6]
    end
    M._pushState = function(d)
        if d._committed then upload(d) end
        pushAllMaterials(d)
    end
    M._copyTo = function(d, o)
        o._castShadows = d._castShadows
        o._mask = d._mask
        for i, g in ipairs(d._geoms) do
            local c = newGeom(g.prim)
            c.n = g.n
            for k, v in pairs(g.pos) do c.pos[k] = v end
            for k, v in pairs(g.nrm) do c.nrm[k] = v end
            for k, v in pairs(g.col) do c.col[k] = v end
            for k, v in pairs(g.uv) do c.uv[k] = v end
            for k, v in pairs(g.tan) do c.tan[k] = v end
            o._geoms[i] = c
        end
        if d._committed then o:Commit() end
        for i, m in pairs(d._mats) do o:SetMaterial(i, m) end
    end
end
CompLib.register("CustomGeometry", function()
    return CompLib.construct(CustomGeometry, function(c)
        c._mats = {}; c._geoms = { newGeom() }; c._mask = 0
    end)
end)

------------------------------------------------------------------------ BillboardSet
local Billboard = Class.define("Billboard")
do
    local G, S = Billboard.getters, Billboard.setters
    local function v3(field)
        G[field] = function(b) local v = b[field .. "_"]; return Vector3(v[1], v[2], v[3]) end
        S[field] = function(b, p) b[field .. "_"] = { p.x, p.y, p.z } end
    end
    v3("position"); v3("direction")
    G.size = function(b) return Vector2(b.size_[1], b.size_[2]) end
    S.size = function(b, v) b.size_ = { v.x, v.y } end
    G.uv = function(b) local u = b.uv_; return Rect(u[1], u[2], u[3], u[4]) end
    S.uv = function(b, r) b.uv_ = { r.min.x, r.min.y, r.max.x, r.max.y } end
    G.color = function(b) local c = b.color_; return Color(c[1], c[2], c[3], c[4]) end
    S.color = function(b, c) b.color_ = { c.r, c.g, c.b, c.a } end
    G.rotation = function(b) return b.rotation_ end
    S.rotation = function(b, v) b.rotation_ = v end
    G.enabled = function(b) return b.enabled_ end
    S.enabled = function(b, v) b.enabled_ = v and true or false end
end
local function newBillboard()
    return Class.new(Billboard, { position_ = { 0, 0, 0 }, direction_ = { 0, 1, 0 }, size_ = { 1, 1 },
        uv_ = { 0, 0, 1, 1 }, color_ = { 1, 1, 1, 1 }, rotation_ = 0, enabled_ = false })
end

local BillboardSet = CompLib.define("BillboardSet", Drawable)
do
    local M, G, S = BillboardSet.methods, BillboardSet.getters, BillboardSet.setters
    materialMethods(BillboardSet)
    M._kind = "billboard"
    M._numSlots = function() return 1 end
    M.SetNumBillboards = function(d, n)
        local list = d._list
        for i = #list + 1, n do list[i] = newBillboard() end
        for i = #list, n + 1, -1 do list[i] = nil end
    end
    G.numBillboards = function(d) return #d._list end
    S.numBillboards = M.SetNumBillboards
    M.GetNumBillboards = G.numBillboards
    M.GetBillboard = function(d, i) return d._list[i + 1] end
    local function flag(name, field, default)
        G[name] = function(d) local v = d[field]; if v == nil then return default end return v end
        S[name] = function(d, v) d[field] = v end
        M["Set" .. name:sub(1, 1):upper() .. name:sub(2)] = S[name]
    end
    flag("relative", "_relative", true)
    flag("scaled", "_scaled", true)
    flag("sorted", "_sorted", false)
    flag("fixedScreenSize", "_fixedScreenSize", false)
    flag("faceCameraMode", "_faceCameraMode", 1)
    flag("minAngle", "_minAngle", 0)
    flag("animationLodBias", "_animationLodBias", 1)
    local function upload(d)
        if not d._h then return end
        local out, k = {}, 0
        for _, b in ipairs(d._list) do
            local p, s, u, c = b.position_, b.size_, b.uv_, b.color_
            out[k + 1], out[k + 2], out[k + 3] = p[1], p[2], p[3]
            out[k + 4], out[k + 5] = s[1], s[2]
            out[k + 6], out[k + 7], out[k + 8], out[k + 9] = u[1], u[2], u[3], u[4]
            out[k + 10], out[k + 11], out[k + 12], out[k + 13] = c[1], c[2], c[3], c[4]
            out[k + 14], out[k + 15] = b.rotation_, b.enabled_ and 1 or 0
            k = k + 15
        end
        H.bbSet(d._h, #d._list, d._relative ~= false, d._scaled ~= false, d._faceCameraMode or 1, DL.floats(out, k))
    end
    M.Commit = function(d) d._committed = true; upload(d) end
    M._pushState = function(d)
        if d._committed then upload(d) end
        pushAllMaterials(d)
    end
    M._localBox = function(d)
        local minx, miny, minz = math.huge, math.huge, math.huge
        local maxx, maxy, maxz = -math.huge, -math.huge, -math.huge
        for _, b in ipairs(d._list) do
            if b.enabled_ then
                local p, s = b.position_, b.size_
                local r = math.max(s[1], s[2])
                minx = math.min(minx, p[1] - r); maxx = math.max(maxx, p[1] + r)
                miny = math.min(miny, p[2] - r); maxy = math.max(maxy, p[2] + r)
                minz = math.min(minz, p[3] - r); maxz = math.max(maxz, p[3] + r)
            end
        end
        if minx > maxx then return nil end
        return minx, miny, minz, maxx, maxy, maxz
    end
end
CompLib.register("BillboardSet", function()
    return CompLib.construct(BillboardSet, function(c) c._mats = {}; c._list = {} end)
end)

return { StaticModel = StaticModel, AnimatedModel = AnimatedModel, CustomGeometry = CustomGeometry,
    BillboardSet = BillboardSet, Skeleton = Skeleton, Bone = Bone }
