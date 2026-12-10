-- Drawable 基类与渲染宿主同步。
-- 每个可见组件在节点进入场景时向宿主申请一个对象句柄（_h），离开场景即释放；
-- 节点变换变化时登记到场景的脏表，帧末统一把世界 TRS（Urho 坐标）推给宿主。
local Class = require("shim.core.class")
local CompLib = require("shim.scene.component")
local NodeLib = require("shim.scene.node")
local X = require("shim.scene.xform")
local H = __host

local Drawable = CompLib.define("Drawable")
local M, G, S = Drawable.methods, Drawable.getters, Drawable.setters
local Lib = { Drawable = Drawable }

------------------------------------------------------------------------ 宿主场景
local hostScenes = setmetatable({}, { __mode = "k" }) -- scene -> true（有宿主对象的场景）

local function sceneHostId(scene)
    local id = scene._hid
    if not id then
        id = H.scnNew()
        scene._hid = id
        scene._dirty = {}
        scene._always = {}
        hostScenes[scene] = true
    end
    return id
end
Lib.sceneHostId = sceneHostId

NodeLib.Scene.mt.__gc = function(s)
    if s._hid then H.scnFree(s._hid) end
end

------------------------------------------------------------------------ 包围盒
-- 局部包围盒：子类提供 _localBox() -> minx,miny,minz,maxx,maxy,maxz（无则 nil）
local function boxObject(minx, miny, minz, maxx, maxy, maxz)
    if minx == nil then return BoundingBox() end
    return BoundingBox(Vector3(minx, miny, minz), Vector3(maxx, maxy, maxz))
end
Lib.boxObject = boxObject

local function transformBox(m, minx, miny, minz, maxx, maxy, maxz)
    -- Urho BoundingBox::Transformed：中心变换 + 半尺寸按绝对值矩阵展开
    local cx, cy, cz = (minx + maxx) * 0.5, (miny + maxy) * 0.5, (minz + maxz) * 0.5
    local ex, ey, ez = (maxx - minx) * 0.5, (maxy - miny) * 0.5, (maxz - minz) * 0.5
    local ncx, ncy, ncz = X.point(m, cx, cy, cz)
    local abs = math.abs
    local nx = abs(m[1]) * ex + abs(m[2]) * ey + abs(m[3]) * ez
    local ny = abs(m[5]) * ex + abs(m[6]) * ey + abs(m[7]) * ez
    local nz = abs(m[9]) * ex + abs(m[10]) * ey + abs(m[11]) * ez
    return ncx - nx, ncy - ny, ncz - nz, ncx + nx, ncy + ny, ncz + nz
end
Lib.transformBox = transformBox

G.boundingBox = function(d)
    if d._localBox then return boxObject(d:_localBox()) end
    return BoundingBox()
end
M.GetBoundingBox = G.boundingBox
G.worldBoundingBox = function(d)
    local n = d._node
    if not n or not d._localBox then return BoundingBox() end
    local minx, miny, minz, maxx, maxy, maxz = d:_localBox()
    if minx == nil then return BoundingBox() end
    return boxObject(transformBox(NodeLib.world(n), minx, miny, minz, maxx, maxy, maxz))
end
M.GetWorldBoundingBox = G.worldBoundingBox

------------------------------------------------------------------------ 通用属性
local function flagProp(name, field, default, onChange)
    G[name] = function(d) local v = d[field]; if v == nil then return default end return v end
    S[name] = function(d, v)
        d[field] = v
        if onChange and d._h then onChange(d) end
    end
end
Lib.flagProp = flagProp

flagProp("castShadows", "_castShadows", false, function(d) H.objShadow(d._h, d._castShadows and true or false) end)
M.SetCastShadows = S.castShadows
M.GetCastShadows = G.castShadows
flagProp("occluder", "_occluder", false)
flagProp("occludee", "_occludee", true)
flagProp("drawDistance", "_drawDistance", 0)
flagProp("shadowDistance", "_shadowDistance", 0)
flagProp("lodBias", "_lodBias", 1)
flagProp("viewMask", "_viewMask", 0xffffffff, function(d) H.objMask(d._h, d._viewMask) end)
flagProp("lightMask", "_lightMask", 0xffffffff)
flagProp("shadowMask", "_shadowMask", 0xffffffff)
flagProp("zoneMask", "_zoneMask", 0xffffffff)
flagProp("maxLights", "_maxLights", 0)
M.SetDrawDistance = S.drawDistance
M.SetShadowDistance = S.shadowDistance
M.SetViewMask = S.viewMask
M.SetLightMask = S.lightMask
M.SetShadowMask = S.shadowMask
M.SetZoneMask = S.zoneMask
M.SetOccluder = S.occluder
M.SetOccludee = S.occludee
M.SetLodBias = S.lodBias
M.SetMaxLights = S.maxLights
M.IsInView = function(d) return d._h ~= nil and d._enabled end
M.IsInside = function(d, p)
    local bb = G.worldBoundingBox(d)
    return bb:IsInside(p) ~= 0
end

Drawable.attr["Cast Shadows"] = function(d, v) S.castShadows(d, v == true or v == "true") end
Drawable.attr["Is Enabled"] = function(d, v) d:SetEnabled(v == true or v == "true") end

------------------------------------------------------------------------ 生命周期
-- 子类实现：_kind（宿主对象类型）、_pushState()（把全部状态推给宿主）
function M._visible(d)
    local n = d._node
    return d._enabled and n ~= nil and n._enabled
end

function M._onSceneSet(d, scene)
    if scene then
        if d._h then return end
        local sid = sceneHostId(scene)
        d._h = H.objNew(sid, d._kind)
        d._hscene = scene
        if d._castShadows then H.objShadow(d._h, true) end
        if d._viewMask and d._viewMask ~= 0xffffffff then H.objMask(d._h, d._viewMask) end
        if d._pushState then d:_pushState() end
        H.objVisible(d._h, d:_visible())
        scene._dirty[d] = true
        if d._alwaysSync then scene._always[d] = true end
    else
        d:_free()
    end
end

function M._free(d)
    local h = d._h
    if not h then return end
    local sc = d._hscene
    if sc then sc._dirty[d] = nil; sc._always[d] = nil end
    d._h, d._hscene = nil, nil
    H.objFree(h)
end

function M._onRemove(d) d:_free() end

function M._onMarkedDirty(d)
    local sc = d._hscene
    if sc then sc._dirty[d] = true end
end

function M._onEnabledChanged(d)
    if d._h then H.objVisible(d._h, d:_visible()) end
end

local worldRot, world = NodeLib.worldRot, NodeLib.world
function M._sync(d)
    local n = d._node
    local m = world(n)
    local qw, qx, qy, qz = worldRot(n)
    local sx, sy, sz = X.scale(m)
    H.objXform(d._h, m[4], m[8], m[12], qw, qx, qy, qz, sx, sy, sz)
end

--- 帧末：把所有脏对象的变换推给宿主
function Lib.syncAll()
    for scene in pairs(hostScenes) do
        local dirty = scene._dirty
        if next(dirty) ~= nil then
            for d in pairs(dirty) do
                if d._h then d:_sync() end
                dirty[d] = nil
            end
        end
        for d in pairs(scene._always) do
            if d._h and d._syncAlways then d:_syncAlways() end
        end
    end
end

------------------------------------------------------------------------ 批量数据
-- 把数字数组打包成 float32 二进制串（一次宿主调用传完）
local spack, concat, unpack = string.pack, table.concat, table.unpack
local CHUNK = 2048
local fmtCache = {}
local function floats(arr, n)
    n = n or #arr
    local parts = {}
    local i = 1
    while i <= n do
        local j = math.min(n, i + CHUNK - 1)
        local count = j - i + 1
        local fmt = fmtCache[count]
        if not fmt then fmt = "<" .. string.rep("f", count); fmtCache[count] = fmt end
        parts[#parts + 1] = spack(fmt, unpack(arr, i, j))
        i = j + 1
    end
    return concat(parts)
end
local function uints(arr, n)
    n = n or #arr
    local parts = {}
    local i = 1
    while i <= n do
        local j = math.min(n, i + CHUNK - 1)
        local count = j - i + 1
        local key = -count
        local fmt = fmtCache[key]
        if not fmt then fmt = "<" .. string.rep("I4", count); fmtCache[key] = fmt end
        parts[#parts + 1] = spack(fmt, unpack(arr, i, j))
        i = j + 1
    end
    return concat(parts)
end
Lib.floats, Lib.uints = floats, uints

return Lib
