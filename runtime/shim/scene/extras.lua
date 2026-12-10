-- 拔萝卜用到、fish-pond 没有的渲染侧组件与小类型：
--   CascadeParameters / BiasParameters / FocusParameters（阴影参数，只保存数据）
--   StaticModelGroup（每个实例节点一个宿主渲染对象；组的 drawDistance 按组包围盒中心到相机的距离整体剔除，
--     与 Urho StaticModelGroup 一致；Cocos 侧同模型同材质的实例由渲染管线合批）
--   ProceduralSky（Godot 4 ProceduralSkyMaterial 同款渐变天空 + 太阳，宿主对象类型 "sky"）
local Class = require("shim.core.class")
local CompLib = require("shim.scene.component")
local NodeLib = require("shim.scene.node")
local Events = require("shim.core.events")
local DL = require("shim.scene.drawable")
local Models = require("shim.scene.models")
local H = __host

------------------------------------------------------------------------ 阴影参数
CascadeParameters = function(a, b, c, d, fade, bias)
    return { split1 = a or 10, split2 = b or 50, split3 = c or 200, split4 = d or 0,
        fadeStart = fade or 0.8, biasAutoAdjust = bias or 1,
        GetShadowStart = function() return 0 end }
end
BiasParameters = function(constant, slope, normal)
    return { constantBias = constant or 0, slopeScaledBias = slope or 0, normalOffset = normal or 0 }
end
FocusParameters = function(focus, nonUniform, autoSize, quantize, minView)
    return { focus = focus ~= false, nonUniform = nonUniform ~= false, autoSize = autoSize ~= false,
        quantize = quantize or 0.5, minView = minView or 3 }
end

------------------------------------------------------------------------ StaticModelGroup
local StaticModel = Models.StaticModel
local Drawable = DL.Drawable
local Group = CompLib.define("StaticModelGroup", StaticModel)
-- 实例代理：挂在实例节点上的隐藏 Drawable（类型名不与任何引擎组件重名，GetComponent 找不到它）
local Inst = CompLib.define("StaticModelGroupInstance", StaticModel)

do
    local M = Inst.methods
    M._visible = function(d)
        local n, g = d._node, d._group
        if not (d._enabled and n and n._enabled and g) then return false end
        local gn = g._node
        return g._enabled and gn ~= nil and gn._enabled and gn._scene ~= nil and not g._culled
    end
    -- 实例节点被销毁/离开场景：从组里摘掉
    M._onRemove = function(d)
        d:_free()
        local g = d._group
        if g then g:_forget(d) end
    end
    local baseSceneSet = Drawable.methods._onSceneSet
    M._onSceneSet = function(d, scene)
        local g = d._group
        if scene and g and g._node and g._node._scene == scene then baseSceneSet(d, scene)
        else d:_free() end
    end
end

do
    local M, G, S = Group.methods, Group.getters, Group.setters
    M._kind = nil

    local function newInst(g, node)
        local d = CompLib.construct(Inst, function(c) c._mats = {} end)
        d._group = g
        d._node = node
        d._castShadows = g._castShadows
        d._model = g._model
        for i, m in pairs(g._mats) do d._mats[i] = m end
        return d
    end

    local function attach(g, d)
        local node = d._node
        node._components[#node._components + 1] = d
        if node._scene and g._node and g._node._scene == node._scene then d:_onSceneSet(node._scene) end
    end

    local function detach(d)
        local node = d._node
        if node then
            local list = node._components
            for i = #list, 1, -1 do
                if list[i] == d then table.remove(list, i) break end
            end
        end
        d:_free()
        d._group = nil
    end

    function M._forget(g, d)
        local list = g._inst
        for i = #list, 1, -1 do
            if list[i] == d then table.remove(list, i) break end
        end
        g._bboxDirty = true
    end

    -- 组自己不渲染（Urho 的 StaticModelGroup 只画实例）
    M._onSceneSet = function(g, scene)
        for _, d in ipairs(g._inst) do
            local n = d._node
            if scene and n and n._scene == scene then d:_onSceneSet(scene) else d:_free() end
        end
        g:_watch(scene)
    end
    M._onRemove = function(g)
        for _, d in ipairs(g._inst) do detach(d) end
        g._inst = {}
        g:_watch(nil)
    end
    M._onMarkedDirty = function() end
    M._onEnabledChanged = function(g)
        for _, d in ipairs(g._inst) do if d._h then H.objVisible(d._h, d:_visible()) end end
    end
    M._free = function() end
    M._sync = function() end

    M.AddInstanceNode = function(g, node)
        if not node then return end
        for _, d in ipairs(g._inst) do if d._node == node then return end end
        local d = newInst(g, node)
        g._inst[#g._inst + 1] = d
        g._bboxDirty = true
        attach(g, d)
    end
    M.RemoveInstanceNode = function(g, node)
        local list = g._inst
        for i = #list, 1, -1 do
            local d = list[i]
            if d._node == node then
                table.remove(list, i)
                detach(d)
                g._bboxDirty = true
                return
            end
        end
    end
    M.RemoveAllInstanceNodes = function(g)
        for _, d in ipairs(g._inst) do detach(d) end
        g._inst = {}
        g._bboxDirty = true
    end
    M.GetNumInstanceNodes = function(g) return #g._inst end
    G.numInstanceNodes = M.GetNumInstanceNodes
    M.GetInstanceNode = function(g, index)
        local d = g._inst[(index or 0) + 1]
        return d and d._node or nil
    end
    M.SetNumInstanceNodes = function(g, n)
        while #g._inst > n do
            local d = table.remove(g._inst)
            detach(d)
        end
    end

    -- 模型 / 材质 / 阴影：同步到所有实例
    M.SetModel = function(g, model)
        if model == g._model then return end
        g._model = model
        if model then model:_ensureHost() end
        for _, d in ipairs(g._inst) do StaticModel.methods.SetModel(d, model) end
        g._bboxDirty = true
    end
    S.model = M.SetModel
    M.SetMaterial = function(g, a, b)
        if b == nil then
            g._mats = {}
            local n = math.max(g:_numSlots(), 1)
            for i = 0, n - 1 do g._mats[i] = a end
        else
            g._mats[a] = b
        end
        for _, d in ipairs(g._inst) do StaticModel.methods.SetMaterial(d, a, b) end
        return true
    end
    S.material = function(g, m) M.SetMaterial(g, m) end
    S.castShadows = function(g, v)
        g._castShadows = v and true or false
        for _, d in ipairs(g._inst) do
            d._castShadows = g._castShadows
            if d._h then H.objShadow(d._h, d._castShadows) end
        end
    end
    M.SetCastShadows = S.castShadows

    M._localBox = function() return nil end
    local function groupBox(g)
        if not g._bboxDirty and g._bbox then return g._bbox end
        local minx, miny, minz, maxx, maxy, maxz
        for _, d in ipairs(g._inst) do
            local n = d._node
            if n and d._localBox then
                local a, b, c, e, f, h = d:_localBox()
                if a ~= nil then
                    a, b, c, e, f, h = DL.transformBox(NodeLib.world(n), a, b, c, e, f, h)
                    if not minx then minx, miny, minz, maxx, maxy, maxz = a, b, c, e, f, h
                    else
                        minx, miny, minz = math.min(minx, a), math.min(miny, b), math.min(minz, c)
                        maxx, maxy, maxz = math.max(maxx, e), math.max(maxy, f), math.max(maxz, h)
                    end
                end
            end
        end
        g._bbox = minx and { minx, miny, minz, maxx, maxy, maxz } or nil
        g._bboxDirty = false
        return g._bbox
    end
    G.worldBoundingBox = function(g)
        local b = groupBox(g)
        if not b then return BoundingBox() end
        return BoundingBox(Vector3(b[1], b[2], b[3]), Vector3(b[4], b[5], b[6]))
    end
    M.GetWorldBoundingBox = G.worldBoundingBox

    -- drawDistance：每帧（ScenePostUpdate）按组包围盒中心到主相机的距离整体显隐
    local function mainCameraPos()
        local vp = renderer and renderer:GetViewport(0)
        local cam = vp and vp.camera
        local n = cam and cam._node
        if not n then return nil end
        return n.worldPosition
    end
    function M._cull(g)
        local dd = g._drawDistance or 0
        local culled = false
        if dd > 0 then
            local b = groupBox(g)
            local p = mainCameraPos()
            if b and p then
                local cx, cy, cz = (b[1] + b[4]) * 0.5, (b[2] + b[5]) * 0.5, (b[3] + b[6]) * 0.5
                local dx, dy, dz = cx - p.x, cy - p.y, cz - p.z
                culled = dx * dx + dy * dy + dz * dz > dd * dd
            end
        end
        if culled ~= (g._culled == true) then
            g._culled = culled
            M._onEnabledChanged(g)
        end
    end
    function M._watch(g, scene)
        if g._watchScene == scene then return end
        if g._watchScene then Events.unsubscribe(g, g._watchScene, "ScenePostUpdate") end
        g._watchScene = scene
        if scene then
            Events.subscribe(g, scene, "ScenePostUpdate", function() g:_cull() end)
        end
    end
end
CompLib.register("StaticModelGroup", function()
    return CompLib.construct(Group, function(c)
        c._mats = {}
        c._inst = {}
        c._bboxDirty = true
    end)
end)

------------------------------------------------------------------------ ProceduralSky
-- 参数与默认值同 Godot 4 ProceduralSkyMaterial（UrhoX 文档 recipes/sky-and-environment-lighting.md）。
-- 颜色按 sRGB 给出，宿主转线性。sunLight 的方向/颜色/亮度每帧跟随。
local Sky = CompLib.define("ProceduralSky", Drawable)
do
    local M, G, S = Sky.methods, Sky.getters, Sky.setters
    M._kind = "sky"
    M._alwaysSync = true

    local function colorProp(name, field, setName, getName)
        G[name] = function(s) local c = s[field]; return Color(c[1], c[2], c[3], 1) end
        S[name] = function(s, c) s[field] = { c.r, c.g, c.b }; s._paramsDirty = true end
        M[setName] = S[name]
        M[getName] = G[name]
    end
    local function numProp(name, field, setName, getName)
        G[name] = function(s) return s[field] end
        S[name] = function(s, v) s[field] = v; s._paramsDirty = true end
        M[setName] = S[name]
        M[getName] = G[name]
    end
    colorProp("skyTopColor", "_top", "SetSkyTopColor", "GetSkyTopColor")
    colorProp("skyHorizonColor", "_hor", "SetSkyHorizonColor", "GetSkyHorizonColor")
    colorProp("groundBottomColor", "_gbot", "SetGroundBottomColor", "GetGroundBottomColor")
    colorProp("groundHorizonColor", "_ghor", "SetGroundHorizonColor", "GetGroundHorizonColor")
    numProp("skyCurve", "_skyCurve", "SetSkyCurve", "GetSkyCurve")
    numProp("skyEnergy", "_skyEnergy", "SetSkyEnergy", "GetSkyEnergy")
    numProp("groundCurve", "_groundCurve", "SetGroundCurve", "GetGroundCurve")
    numProp("groundEnergy", "_groundEnergy", "SetGroundEnergy", "GetGroundEnergy")
    numProp("sunAngleMax", "_sunAngleMax", "SetSunAngleMax", "GetSunAngleMax")
    numProp("sunCurve", "_sunCurve", "SetSunCurve", "GetSunCurve")
    numProp("sunDiskSize", "_sunDisk", "SetSunDiskSize", "GetSunDiskSize")
    numProp("sunEnergy", "_sunEnergy", "SetSunEnergy", "GetSunEnergy")
    numProp("exposure", "_exposure", "SetExposure", "GetExposure")
    G.sunLight = function(s) return s._sun end
    S.sunLight = function(s, l) s._sun = l; s._paramsDirty = true end
    M.SetSunLight = S.sunLight
    M.GetSunLight = G.sunLight
    G.skybox = function() return nil end
    M.GetSkybox = G.skybox
    G.material = function() return nil end
    M.GetMaterial = G.material

    M._localBox = function() return nil end
    M._pushState = function(s) s._paramsDirty = true; s:_syncAlways() end
    M._sync = function() end
    function M._syncAlways(s)
        if not s._h then return end
        -- 太阳：方向光的世界方向（光线前进方向）取反 = 指向太阳
        local sx, sy, sz, sr, sg, sb, se = 0, -1, 0, 0, 0, 0, 0
        local l = s._sun
        local n = l and l._node
        if n and l._enabled and n._enabled then
            local d = n.worldDirection
            sx, sy, sz = -d.x, -d.y, -d.z
            local c = l._color or { 1, 1, 1, 1 }
            sr, sg, sb, se = c[1], c[2], c[3], (l._brightness or 1)
        end
        local key = string.format("%.4f %.4f %.4f %.4f %.4f %.4f %.4f", sx, sy, sz, sr, sg, sb, se)
        if not s._paramsDirty and key == s._sunKey then return end
        s._sunKey = key
        s._paramsDirty = false
        local t, h, gb, gh = s._top, s._hor, s._gbot, s._ghor
        H.skySet(s._h, t[1], t[2], t[3], h[1], h[2], h[3], s._skyCurve, s._skyEnergy,
            gb[1], gb[2], gb[3], gh[1], gh[2], gh[3], s._groundCurve, s._groundEnergy,
            sx, sy, sz, sr, sg, sb, se * s._sunEnergy, s._sunDisk, s._sunAngleMax, s._sunCurve, s._exposure)
    end
end
CompLib.register("ProceduralSky", function()
    return CompLib.construct(Sky, function(s)
        s._top = { 0.385, 0.454, 0.55 }
        s._hor = { 0.646, 0.656, 0.671 }
        s._gbot = { 0.2, 0.169, 0.133 }
        s._ghor = { 0.646, 0.656, 0.671 }
        s._skyCurve = 0.15
        s._skyEnergy = 1
        s._groundCurve = 0.02
        s._groundEnergy = 1
        s._sunAngleMax = 30
        s._sunCurve = 0.15
        s._sunDisk = 0.5
        s._sunEnergy = 1
        s._exposure = 1
        s._paramsDirty = true
    end)
end)

return {}
