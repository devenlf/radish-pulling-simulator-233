-- Light / Zone / Camera / Octree / Skybox + Viewport / Renderer / RenderPath / RenderSurface
local Class = require("shim.core.class")
local CompLib = require("shim.scene.component")
local NodeLib = require("shim.scene.node")
local DL = require("shim.scene.drawable")
local X = require("shim.scene.xform")
local H = __host

local Drawable = DL.Drawable
local Lib = {}

local function colorTuple(c) return { c.r, c.g, c.b, c.a } end
local function colorProp(C, name, field, default, push)
    C.getters[name] = function(d) local c = d[field] or default; return Color(c[1], c[2], c[3], c[4]) end
    C.setters[name] = function(d, v) d[field] = colorTuple(v); if push and d._h then push(d) end end
end
local function numProp(C, name, field, default, push, clampMin)
    C.getters[name] = function(d) local v = d[field]; if v == nil then return default end return v end
    C.setters[name] = function(d, v)
        if clampMin and v < clampMin then v = clampMin end
        d[field] = v
        if push and d._h then push(d) end
    end
end
local function boolProp(C, name, field, default, push)
    C.getters[name] = function(d) local v = d[field]; if v == nil then return default end return v end
    C.setters[name] = function(d, v) d[field] = v and true or false; if push and d._h then push(d) end end
end
local function setter(C, method, prop) C.methods[method] = C.setters[prop] end
local function getter(C, method, prop) C.methods[method] = C.getters[prop] end

------------------------------------------------------------------------ Light
local Light = CompLib.define("Light", Drawable)
do
    local M = Light.methods
    M._kind = "light"
    local function push(d)
        local c = d._color or { 1, 1, 1, 1 }
        H.lightSet(d._h, d._type or LIGHT_POINT, c[1], c[2], c[3], d._brightness or 1, d._range or 10,
            d._fov or 30, d._aspect or 1, d._castShadows and true or false, d._specular or 1, d._length or 0, d._radius or 0)
    end
    M._pushState = push
    numProp(Light, "lightType", "_type", LIGHT_POINT, push)
    colorProp(Light, "color", "_color", { 1, 1, 1, 1 }, push)
    numProp(Light, "brightness", "_brightness", 1, push)
    numProp(Light, "range", "_range", 10, push, 0)
    numProp(Light, "fov", "_fov", 30, push)
    numProp(Light, "aspectRatio", "_aspect", 1, push)
    numProp(Light, "specularIntensity", "_specular", 1, push)
    numProp(Light, "length", "_length", 0, push)
    numProp(Light, "radius", "_radius", 0, push)
    numProp(Light, "temperature", "_temperature", 6590)
    boolProp(Light, "usePhysicalValues", "_physical", false)
    numProp(Light, "fadeDistance", "_fadeDistance", 0)
    numProp(Light, "shadowFadeDistance", "_shadowFadeDistance", 0)
    numProp(Light, "shadowIntensity", "_shadowIntensity", 0)
    numProp(Light, "shadowResolution", "_shadowResolution", 1)
    numProp(Light, "shadowNearFarRatio", "_shadowNearFar", 0.002)
    numProp(Light, "shadowMaxExtrusion", "_shadowMaxExtrusion", 1000)
    boolProp(Light, "perVertex", "_perVertex", false)
    M.SetShadowBias = function(d, v) d._shadowBias = v end
    M.SetShadowCascade = function(d, v) d._shadowCascade = v end
    M.SetShadowFocus = function(d, v) d._shadowFocus = v end
    Light.getters.shadowBias = function(d) return d._shadowBias or BiasParameters(0.0002, 0.5) end
    Light.setters.shadowBias = M.SetShadowBias
    Light.getters.shadowCascade = function(d) return d._shadowCascade or CascadeParameters(10, 50, 200, 0, 0.8) end
    Light.setters.shadowCascade = M.SetShadowCascade
    Light.getters.shadowFocus = function(d) return d._shadowFocus end
    Light.setters.shadowFocus = M.SetShadowFocus
    Light.setters.castShadows = function(d, v)
        d._castShadows = v and true or false
        if d._h then H.objShadow(d._h, d._castShadows); push(d) end
    end
    setter(Light, "SetLightType", "lightType"); getter(Light, "GetLightType", "lightType")
    setter(Light, "SetColor", "color"); getter(Light, "GetColor", "color")
    setter(Light, "SetBrightness", "brightness"); getter(Light, "GetBrightness", "brightness")
    setter(Light, "SetRange", "range"); getter(Light, "GetRange", "range")
    setter(Light, "SetFov", "fov"); getter(Light, "GetFov", "fov")
    setter(Light, "SetAspectRatio", "aspectRatio"); getter(Light, "GetAspectRatio", "aspectRatio")
    setter(Light, "SetSpecularIntensity", "specularIntensity")
    setter(Light, "SetLength", "length"); getter(Light, "GetLength", "length")
    setter(Light, "SetRadius", "radius"); getter(Light, "GetRadius", "radius")
    setter(Light, "SetCastShadows", "castShadows")
    setter(Light, "SetPerVertex", "perVertex")
    setter(Light, "SetShadowIntensity", "shadowIntensity")
    setter(Light, "SetShadowResolution", "shadowResolution")
    setter(Light, "SetFadeDistance", "fadeDistance")
    setter(Light, "SetShadowFadeDistance", "shadowFadeDistance")
    M.GetEffectiveColor = function(d)
        local c = d._color or { 1, 1, 1, 1 }
        local b = d._brightness or 1
        return Color(c[1] * b, c[2] * b, c[3] * b, 1)
    end
    M.SetRampTexture = function() end
    M.SetShapeTexture = function() end
    M._localBox = function(d)
        if (d._type or LIGHT_POINT) == LIGHT_DIRECTIONAL then return nil end
        local r = d._range or 10
        return -r, -r, -r, r, r, r
    end
    M._copyTo = function(d, o)
        for _, k in ipairs({ "_type", "_color", "_brightness", "_range", "_fov", "_aspect", "_specular", "_length", "_radius", "_castShadows" }) do
            o[k] = d[k]
        end
        if o._h then push(o) end
    end
    -- XML 属性（LightGroup 预设与 prefab）
    local A = Light.attr
    A["Light Type"] = function(d, v)
        local t = ({ Directional = LIGHT_DIRECTIONAL, Spot = LIGHT_SPOT, Point = LIGHT_POINT })[v]
        d.lightType = t or tonumber(v) or LIGHT_POINT
    end
    A["Color"] = function(d, v) d.color = Lib.parseColor(v) end
    A["Brightness Multiplier"] = function(d, v) d.brightness = tonumber(v) end
    A["Specular Intensity"] = function(d, v) d.specularIntensity = tonumber(v) end
    A["Range"] = function(d, v) d.range = tonumber(v) end
    A["Spot FOV"] = function(d, v) d.fov = tonumber(v) end
    A["Spot Aspect Ratio"] = function(d, v) d.aspectRatio = tonumber(v) end
    A["Cast Shadows"] = function(d, v) d.castShadows = (v == true or v == "true") end
end
CompLib.register("Light", function() return CompLib.construct(Light) end)

------------------------------------------------------------------------ Zone
local Zone = CompLib.define("Zone", Drawable)
do
    local M = Zone.methods
    M._kind = "zone"
    local function push(d)
        local a = d._ambient or { 0.1, 0.1, 0.1, 1 }
        local f = d._fogColor or { 0, 0, 0, 1 }
        local b = d._box or { -1000, -1000, -1000, 1000, 1000, 1000 }
        H.zoneSet(d._h, a[1], a[2], a[3], d._ambientIntensity or 1, f[1], f[2], f[3],
            d._fogStart or 250, d._fogEnd or 1000, d._priority or 0, d._heightFog and true or false,
            d._fogHeight or 0, d._fogHeightScale or 0.5, b[1], b[2], b[3], b[4], b[5], b[6])
    end
    M._pushState = push
    colorProp(Zone, "ambientColor", "_ambient", { 0.1, 0.1, 0.1, 1 }, push)
    numProp(Zone, "ambientIntensity", "_ambientIntensity", 1, push)
    colorProp(Zone, "fogColor", "_fogColor", { 0, 0, 0, 1 }, push)
    numProp(Zone, "fogStart", "_fogStart", 250, push)
    numProp(Zone, "fogEnd", "_fogEnd", 1000, push)
    numProp(Zone, "fogHeight", "_fogHeight", 0, push)
    numProp(Zone, "fogHeightScale", "_fogHeightScale", 0.5, push)
    boolProp(Zone, "heightFog", "_heightFog", false, push)
    numProp(Zone, "priority", "_priority", 0, push)
    -- UrhoX 新名字
    Zone.getters.depthFogStart = Zone.getters.fogStart; Zone.setters.depthFogStart = Zone.setters.fogStart
    Zone.getters.depthFogEnd = Zone.getters.fogEnd; Zone.setters.depthFogEnd = Zone.setters.fogEnd
    Zone.getters.heightFogEnable = Zone.getters.heightFog; Zone.setters.heightFogEnable = Zone.setters.heightFog
    Zone.getters.heightFogHeight = Zone.getters.fogHeight; Zone.setters.heightFogHeight = Zone.setters.fogHeight
    numProp(Zone, "depthFogDensity", "_depthFogDensity", 1)
    boolProp(Zone, "depthFogEnable", "_depthFogEnable", true)
    numProp(Zone, "heightFogDensity", "_heightFogDensity", 1)
    numProp(Zone, "heightFogFalloff", "_heightFogFalloff", 0.12)
    boolProp(Zone, "override", "_override", false)
    boolProp(Zone, "ambientGradient", "_ambientGradient", false)
    boolProp(Zone, "autoExposureEnabled", "_autoExposure", false)
    boolProp(Zone, "vignetteEnabled", "_vignette", false)
    boolProp(Zone, "bloomEnabled", "_bloom", false)
    numProp(Zone, "envTextureDiffIntensity", "_envDiff", 1)
    numProp(Zone, "envTextureSpecIntensity", "_envSpec", 1)
    numProp(Zone, "envCubeAngle", "_envAngle", 0)
    Zone.getters.zoneTexture = function(d) return d._zoneTexture end
    Zone.setters.zoneTexture = function(d, t) d._zoneTexture = t end
    Zone.getters.boundingBox = function(d)
        local b = d._box or { -1000, -1000, -1000, 1000, 1000, 1000 }
        return BoundingBox(Vector3(b[1], b[2], b[3]), Vector3(b[4], b[5], b[6]))
    end
    Zone.setters.boundingBox = function(d, bb)
        d._box = { bb.min.x, bb.min.y, bb.min.z, bb.max.x, bb.max.y, bb.max.z }
        if d._h then push(d) end
    end
    M.SetBoundingBox = Zone.setters.boundingBox
    M.GetBoundingBox = Zone.getters.boundingBox
    M._localBox = function(d)
        local b = d._box or { -1000, -1000, -1000, 1000, 1000, 1000 }
        return b[1], b[2], b[3], b[4], b[5], b[6]
    end
    setter(Zone, "SetAmbientColor", "ambientColor"); getter(Zone, "GetAmbientColor", "ambientColor")
    setter(Zone, "SetFogColor", "fogColor"); getter(Zone, "GetFogColor", "fogColor")
    setter(Zone, "SetFogStart", "fogStart"); getter(Zone, "GetFogStart", "fogStart")
    setter(Zone, "SetFogEnd", "fogEnd"); getter(Zone, "GetFogEnd", "fogEnd")
    setter(Zone, "SetPriority", "priority"); getter(Zone, "GetPriority", "priority")
    setter(Zone, "SetAmbientIntensity", "ambientIntensity")
    setter(Zone, "SetHeightFog", "heightFog")
    setter(Zone, "SetFogHeight", "fogHeight")
    setter(Zone, "SetFogHeightScale", "fogHeightScale")
    M.SetZoneTexture = Zone.setters.zoneTexture
    M._copyTo = function(d, o)
        for _, k in ipairs({ "_ambient", "_ambientIntensity", "_fogColor", "_fogStart", "_fogEnd", "_priority", "_box", "_heightFog", "_fogHeight", "_fogHeightScale" }) do o[k] = d[k] end
        if o._h then push(o) end
    end
    local A = Zone.attr
    A["Bounding Box Min"] = function(d, v)
        local x, y, z = Lib.parseNums(v)
        d._box = d._box or { -1000, -1000, -1000, 1000, 1000, 1000 }
        d._box[1], d._box[2], d._box[3] = x, y, z
    end
    A["Bounding Box Max"] = function(d, v)
        local x, y, z = Lib.parseNums(v)
        d._box = d._box or { -1000, -1000, -1000, 1000, 1000, 1000 }
        d._box[4], d._box[5], d._box[6] = x, y, z
    end
    A["Ambient Color"] = function(d, v) d.ambientColor = Lib.parseColor(v) end
    A["Fog Color"] = function(d, v) d.fogColor = Lib.parseColor(v) end
    A["Fog Start"] = function(d, v) d.fogStart = tonumber(v) end
    A["Fog End"] = function(d, v) d.fogEnd = tonumber(v) end
    A["Depth Fog Start"] = A["Fog Start"]
    A["Depth Fog End"] = A["Fog End"]
    A["Priority"] = function(d, v) d.priority = tonumber(v) end
end
CompLib.register("Zone", function() return CompLib.construct(Zone) end)

------------------------------------------------------------------------ Camera
local Camera = CompLib.define("Camera")
do
    local M, G, S = Camera.methods, Camera.getters, Camera.setters
    M._kind = "camera"
    -- 相机不是 Drawable，但同样需要宿主对象（变换 + 投影参数）
    for _, k in ipairs({ "_visible", "_onSceneSet", "_free", "_onRemove", "_onMarkedDirty", "_onEnabledChanged", "_sync" }) do
        M[k] = Drawable.methods[k]
    end
    local function push(d)
        H.camSet(d._h, d._fov or 45, d._near or 0.1, d._far or 1000, d._ortho and true or false,
            d._orthoSize or 20, d._zoom or 1, d._aspect or 1, d._autoAspect ~= false, d._viewMask or 0xffffffff)
    end
    M._pushState = push
    numProp(Camera, "fov", "_fov", 45, push)
    numProp(Camera, "nearClip", "_near", 0.1, push)
    numProp(Camera, "farClip", "_far", 1000, push)
    boolProp(Camera, "orthographic", "_ortho", false, push)
    numProp(Camera, "orthoSize", "_orthoSize", 20, push)
    numProp(Camera, "zoom", "_zoom", 1, push)
    S.aspectRatio = function(d, v) d._aspect = v; d._autoAspect = false; if d._h then push(d) end end
    G.aspectRatio = function(d)
        if d._autoAspect ~= false then return Lib.autoAspect(d) end
        return d._aspect or 1
    end
    boolProp(Camera, "autoAspectRatio", "_autoAspect", true, push)
    numProp(Camera, "viewMask", "_viewMask", 0xffffffff, push)
    numProp(Camera, "fillMode", "_fillMode", 0)
    numProp(Camera, "lodBias", "_lodBias", 1)
    numProp(Camera, "viewOverrideFlags", "_vof", 0)
    boolProp(Camera, "useReflection", "_useReflection", false)
    boolProp(Camera, "useClipping", "_useClipping", false)
    boolProp(Camera, "flipVertical", "_flipVertical", false)
    G.projectionOffset = function(d) return Vector2(0, 0) end
    S.projectionOffset = function() end
    setter(Camera, "SetFov", "fov"); getter(Camera, "GetFov", "fov")
    setter(Camera, "SetNearClip", "nearClip"); getter(Camera, "GetNearClip", "nearClip")
    setter(Camera, "SetFarClip", "farClip"); getter(Camera, "GetFarClip", "farClip")
    setter(Camera, "SetOrthographic", "orthographic"); M.IsOrthographic = G.orthographic
    setter(Camera, "SetOrthoSize", "orthoSize"); getter(Camera, "GetOrthoSize", "orthoSize")
    setter(Camera, "SetZoom", "zoom"); getter(Camera, "GetZoom", "zoom")
    setter(Camera, "SetAspectRatio", "aspectRatio"); getter(Camera, "GetAspectRatio", "aspectRatio")
    setter(Camera, "SetAutoAspectRatio", "autoAspectRatio")
    setter(Camera, "SetViewMask", "viewMask"); getter(Camera, "GetViewMask", "viewMask")
    setter(Camera, "SetFillMode", "fillMode")
    setter(Camera, "SetLodBias", "lodBias")

    -- 视图：节点世界位置+旋转（忽略缩放）的逆
    local function viewParts(d)
        local n = d._node
        local m = NodeLib.world(n)
        local qw, qx, qy, qz = NodeLib.worldRot(n)
        return m[4], m[8], m[12], qw, qx, qy, qz
    end
    local function toEye(d, x, y, z)
        local px, py, pz, qw, qx, qy, qz = viewParts(d)
        local iw, ix, iy, iz = X.qinverse(qw, qx, qy, qz)
        return X.qrot(iw, ix, iy, iz, x - px, y - py, z - pz)
    end
    local function fromEye(d, x, y, z)
        local px, py, pz, qw, qx, qy, qz = viewParts(d)
        local wx, wy, wz = X.qrot(qw, qx, qy, qz, x, y, z)
        return wx + px, wy + py, wz + pz
    end
    local function projScale(d)
        local aspect = G.aspectRatio(d)
        local zoom = d._zoom or 1
        local h
        if d._ortho then
            h = (1 / ((d._orthoSize or 20) * 0.5)) * zoom
        else
            h = (1 / math.tan((d._fov or 45) * math.pi / 360)) * zoom
        end
        return h / aspect, h
    end
    M.WorldToScreenPoint = function(d, p)
        if not d._node then return Vector2(0.5, 0.5) end
        local ex, ey, ez = toEye(d, p.x, p.y, p.z)
        local w, h = projScale(d)
        local rx, ry
        if d._ortho then
            rx, ry = ex * w, ey * h
        elseif ez > 0 then
            rx, ry = ex * w / ez, ey * h / ez
        else
            rx = (-ex > 0) and -1 or 1
            ry = (-ey > 0) and -1 or 1
        end
        return Vector2(rx / 2 + 0.5, 1 - (ry / 2 + 0.5))
    end
    M.ScreenToWorldPoint = function(d, p)
        -- Urho：rayDistance = max(z - near, 0) / (视空间方向的 z)
        local ray = M.GetScreenRay(d, p.x, p.y)
        local near = d._near or 0.1
        local o, dir = ray.origin, ray.direction
        local _, _, vz = toEye(d, o.x + dir.x, o.y + dir.y, o.z + dir.z)
        local _, _, oz = toEye(d, o.x, o.y, o.z)
        local dz = vz - oz
        local dist = dz ~= 0 and math.max(p.z - near, 0) / dz or 0
        return Vector3(o.x + dir.x * dist, o.y + dir.y * dist, o.z + dir.z * dist)
    end
    M.GetScreenRay = function(d, x, y)
        if not d._node then return Ray(Vector3(0, 0, 0), Vector3(0, 0, 1)) end
        local w, h = projScale(d)
        local nx, ny = 2 * x - 1, 1 - 2 * y
        local near, far = d._near or 0.1, d._far or 1000
        local ax, ay, az, bx, by, bz
        if d._ortho then
            ax, ay, az = nx / w, ny / h, near
            bx, by, bz = nx / w, ny / h, far
        else
            ax, ay, az = nx * near / w, ny * near / h, near
            bx, by, bz = nx * far / w, ny * far / h, far
        end
        local ox, oy, oz = fromEye(d, ax, ay, az)
        local fx, fy, fz = fromEye(d, bx, by, bz)
        local dx, dy, dz = fx - ox, fy - oy, fz - oz
        local l = math.sqrt(dx * dx + dy * dy + dz * dz)
        if l > 0 then dx, dy, dz = dx / l, dy / l, dz / l end
        return Ray(Vector3(ox, oy, oz), Vector3(dx, dy, dz))
    end
    M.GetView = function(d)
        local px, py, pz, qw, qx, qy, qz = viewParts(d)
        local m = X.compose({}, px, py, pz, qw, qx, qy, qz, 1, 1, 1)
        local inv = X.inverse({}, m)
        return Matrix3x4(inv[1], inv[2], inv[3], inv[4], inv[5], inv[6], inv[7], inv[8], inv[9], inv[10], inv[11], inv[12])
    end
    G.view = M.GetView
    M.GetDistance = function(d, p)
        local ex, ey, ez = toEye(d, p.x, p.y, p.z)
        if d._ortho then return math.abs(ez) end
        return math.sqrt(ex * ex + ey * ey + ez * ez)
    end
    M.GetHalfViewSize = function(d)
        local w, h = projScale(d)
        return 1 / h
    end
    M._copyTo = function(d, o)
        for _, k in ipairs({ "_fov", "_near", "_far", "_ortho", "_orthoSize", "_zoom", "_aspect", "_autoAspect", "_viewMask" }) do o[k] = d[k] end
    end
end
CompLib.register("Camera", function() return CompLib.construct(Camera) end)

------------------------------------------------------------------------ Octree / Skybox / 其他场景组件
local Octree = CompLib.define("Octree")
do
    local M = Octree.methods
    M.SetSize = function(d, box, levels) d._box, d._levels = box, levels end
    M.QueueUpdate = function() end
    M.Raycast = function() return {} end
    M.RaycastSingle = function() return {} end
    M.GetDrawables = function() return {} end
    Octree.getters.numLevels = function(d) return d._levels or 8 end
end
CompLib.register("Octree", function() return CompLib.construct(Octree) end)

local Skybox = CompLib.define("Skybox", require("shim.scene.models").StaticModel)
Skybox.methods._kind = "skybox"
CompLib.register("Skybox", function() return CompLib.construct(Skybox, function(c) c._mats = {} end) end)

for _, name in ipairs({ "DebugRenderer", "PhysicsWorld2D", "AnimationController",
    "AnimationStateMachine", "AimOffset", "SmoothedTransform" }) do
    local C = CompLib.define(name)
    CompLib.register(name, function() return CompLib.construct(C) end)
end
CompLib.classes.AnimationController.methods.Play = function() return false end
CompLib.classes.AnimationController.methods.PlayExclusive = function() return false end
CompLib.classes.AnimationController.methods.Stop = function() return false end
CompLib.classes.AnimationController.methods.StopAll = function() end
CompLib.classes.AnimationController.methods.IsPlaying = function() return false end

------------------------------------------------------------------------ 解析工具
function Lib.parseNums(s)
    local out = {}
    for v in tostring(s):gmatch("[^%s]+") do out[#out + 1] = tonumber(v) or 0 end
    return table.unpack(out)
end
function Lib.parseColor(s)
    if type(s) == "table" then return s end
    local r, g, b, a = Lib.parseNums(s)
    return Color(r or 0, g or 0, b or 0, a or 1)
end

------------------------------------------------------------------------ Viewport / RenderPath / RenderSurface / Renderer
-- RenderPath：只保留结构（命令列表、标签开关、着色器参数），宿主按固定的前向管线渲染。
local RenderPathCommand = Class.define("RenderPathCommand")
do
    local G, S = RenderPathCommand.getters, RenderPathCommand.setters
    for _, k in ipairs({ "type", "tag", "pass", "enabled", "useFogColor", "clearFlags", "clearDepth", "clearStencil", "metadata" }) do
        G[k] = function(c) return c["_" .. k] end
        S[k] = function(c, v) c["_" .. k] = v; if c._path then c._path._dirty = true end end
    end
    G.clearColor = function(c) local v = c._clearColor or { 0, 0, 0, 1 }; return Color(v[1], v[2], v[3], v[4]) end
    S.clearColor = function(c, v) c._clearColor = { v.r, v.g, v.b, v.a }; if c._path then c._path._dirty = true end end
end

local RenderPath = Class.define("RenderPath")
do
    local M = RenderPath.methods
    M.GetNumCommands = function(p) return #p._commands end
    RenderPath.getters.numCommands = M.GetNumCommands
    M.GetCommand = function(p, i) return p._commands[i + 1] end
    M.SetEnabled = function(p, tag, enabled)
        for _, c in ipairs(p._commands) do if c._tag == tag then c._enabled = enabled end end
        p._tags[tag] = enabled
    end
    M.IsEnabled = function(p, tag)
        if p._tags[tag] ~= nil then return p._tags[tag] end
        return false
    end
    M.IsAdded = function(p, tag) return p._tags[tag] ~= nil end
    M.ToggleEnabled = function(p, tag) M.SetEnabled(p, tag, not M.IsEnabled(p, tag)) end
    M.SetShaderParameter = function(p, name, v) p._params[name] = v end
    M.GetShaderParameter = function(p, name) return p._params[name] or Variant() end
    M.Append = function(p, xml)
        p._tags[xml and xml._tag or "postprocess"] = true
        return true
    end
    M.Load = function(p, xml) return true end
    M.Clone = function(p)
        local c = Lib.newRenderPath()
        for i, cmd in ipairs(p._commands) do
            local n = Class.new(RenderPathCommand, {})
            for k, v in pairs(cmd) do n[k] = v end
            n._path = c
            c._commands[i] = n
        end
        for k, v in pairs(p._tags) do c._tags[k] = v end
        for k, v in pairs(p._params) do c._params[k] = v end
        return c
    end
    M.RemoveCommands = function(p, tag)
        for i = #p._commands, 1, -1 do if p._commands[i]._tag == tag then table.remove(p._commands, i) end end
        p._tags[tag] = nil
    end
end
function Lib.newRenderPath()
    local p = Class.new(RenderPath, { _commands = {}, _tags = {}, _params = {} })
    -- Forward.xml：clear + 场景 pass
    local clear = Class.new(RenderPathCommand, { _type = CMD_CLEAR, _enabled = true, _useFogColor = true,
        _clearColor = { 0, 0, 0, 1 }, _path = p })
    local scene = Class.new(RenderPathCommand, { _type = CMD_SCENEPASS, _enabled = true, _pass = "base", _path = p })
    p._commands = { clear, scene }
    return p
end
Class.expose(RenderPath, function() return Lib.newRenderPath() end)

local Viewport = Class.define("Viewport")
do
    local M, G, S = Viewport.methods, Viewport.getters, Viewport.setters
    G.scene = function(v) return v._scene end
    S.scene = function(v, s) v._scene = s; Lib.viewportChanged(v) end
    G.camera = function(v) return v._camera end
    S.camera = function(v, c) v._camera = c; Lib.viewportChanged(v) end
    G.rect = function(v) return v._rect or IntRect(0, 0, 0, 0) end
    S.rect = function(v, r) v._rect = r end
    G.renderPath = function(v)
        if not v._renderPath then v._renderPath = Lib.newRenderPath() end
        return v._renderPath
    end
    S.renderPath = function(v, p)
        if Class.nameOf(p) == "XMLFile" then p = Lib.newRenderPath() end
        v._renderPath = p
        Lib.viewportChanged(v)
    end
    M.GetScene = G.scene; M.SetScene = S.scene
    M.GetCamera = G.camera; M.SetCamera = S.camera
    M.GetRect = G.rect; M.SetRect = S.rect
    M.GetRenderPath = G.renderPath; M.SetRenderPath = S.renderPath
    G.drawDebug = function() return false end
    S.drawDebug = function() end
    M.SetDrawDebug = function() end
    M.WorldToScreenPoint = function(v, p)
        local c = v._camera
        if not c then return IntVector2(0, 0) end
        local s = c:WorldToScreenPoint(p)
        local w, h = Lib.viewportSize(v)
        return IntVector2(math.floor(s.x * w), math.floor(s.y * h))
    end
    M.ScreenToWorldPoint = function(v, x, y, depth)
        local c = v._camera
        if not c then return Vector3(0, 0, 0) end
        local w, h = Lib.viewportSize(v)
        return c:ScreenToWorldPoint(Vector3(x / w, y / h, depth))
    end
    M.GetScreenRay = function(v, x, y)
        local c = v._camera
        local w, h = Lib.viewportSize(v)
        return c:GetScreenRay(x / w, y / h)
    end
end
local function newViewport(scene, camera, a, b)
    local v = Class.new(Viewport, { _scene = scene, _camera = camera })
    if a ~= nil then
        if Class.nameOf(a) == "IntRect" then v._rect = a; v._renderPath = b
        else v._renderPath = a end
    end
    return v
end
Class.expose(Viewport, newViewport)

local RenderSurface = Class.define("RenderSurface")
do
    local M, G = RenderSurface.methods, RenderSurface.getters
    M.SetNumViewports = function(s, n)
        for i = n + 1, #s._viewports do s._viewports[i] = nil end
        s._count = n
        Lib.surfaceChanged(s)
    end
    M.GetNumViewports = function(s) return s._count or 0 end
    G.numViewports = M.GetNumViewports
    M.SetViewport = function(s, index, vp)
        s._viewports[index + 1] = vp
        if (s._count or 0) < index + 1 then s._count = index + 1 end
        if vp then vp._surface = s end
        Lib.surfaceChanged(s)
    end
    M.GetViewport = function(s, index) return s._viewports[index + 1] end
    M.SetUpdateMode = function(s, mode) s._mode = mode; Lib.surfaceChanged(s) end
    M.GetUpdateMode = function(s) return s._mode or SURFACE_UPDATEVISIBLE end
    G.updateMode = M.GetUpdateMode
    M.QueueUpdate = function(s) s._queued = true end
    M.GetWidth = function(s) return s._texture._w end
    M.GetHeight = function(s) return s._texture._h end
    G.width = M.GetWidth
    G.height = M.GetHeight
    M.GetParentTexture = function(s) return s._texture end
    M.Release = function(s) M.SetNumViewports(s, 0) end
    M.SetLinkedRenderTarget = function() end
    M.SetLinkedDepthStencil = function() end
end
function Lib.newRenderSurface(texture)
    return Class.new(RenderSurface, { _texture = texture, _viewports = {}, _count = 0, _mode = SURFACE_UPDATEVISIBLE })
end

-- 视口提交给宿主
local surfaces = setmetatable({}, { __mode = "k" })
-- Urho 允许相机节点不挂在任何场景里（如 ThirdPersonCamera 用 Node() 建相机）：
-- 这种相机借用视口所在场景建宿主对象，变换照常按世界矩阵同步。
local function camHandle(cam, scene)
    if not cam then return 0 end
    local n = cam._node
    if not n then return 0 end
    if n._scene then
        if not cam._h then cam:_onSceneSet(n._scene) end
    elseif scene then
        if cam._h and cam._hscene ~= scene then cam:_free() end
        if not cam._h then cam:_onSceneSet(scene) end
    end
    return cam._h or 0
end
local function sceneHandle(scene)
    if not scene then return 0 end
    return DL.sceneHostId(scene)
end
local function pushViewport(target, index, v)
    local cam = v and v._camera
    local rp = v and v._renderPath
    local clear = rp and rp._commands[1]
    local useFog, cc = true, { 0, 0, 0, 1 }
    if clear and clear._type == CMD_CLEAR then
        useFog = clear._useFogColor ~= false
        cc = clear._clearColor or cc
    end
    local scene = v and v._scene
    H.vpSet(target, index, scene and sceneHandle(scene) or 0, camHandle(cam, scene), useFog, cc[1], cc[2], cc[3], cc[4])
end
Lib.pushViewport = pushViewport

function Lib.viewportChanged(v)
    if v._screenIndex then pushViewport(0, v._screenIndex, v) end
    local s = v._surface
    if s then Lib.surfaceChanged(s) end
end

function Lib.surfaceChanged(s)
    local tex = s._texture
    if not tex or not tex._hid then return end
    surfaces[s] = true
    for i = 1, math.max(s._count or 0, 1) do
        pushViewport(tex._hid, i - 1, s._viewports[i])
    end
    H.rtMode(tex._hid, s._mode or SURFACE_UPDATEVISIBLE)
end

function Lib.flushSurfaces()
    for s in pairs(surfaces) do
        if s._queued and s._texture and s._texture._hid then
            s._queued = false
            H.rtUpdate(s._texture._hid)
        end
    end
end

function Lib.viewportSize(v)
    local s = v._surface
    if s and s._texture then return s._texture._w, s._texture._h end
    return graphics:GetWidth(), graphics:GetHeight()
end

function Lib.autoAspect(cam)
    local h = Lib._camViewports and Lib._camViewports[cam]
    local w, hh = graphics:GetWidth(), graphics:GetHeight()
    if h then w, hh = Lib.viewportSize(h) end
    if hh <= 0 then return 1 end
    return w / hh
end

-- Renderer 子系统
local Renderer = Class.define("Renderer")
do
    local M, G, S = Renderer.methods, Renderer.getters, Renderer.setters
    M.SetViewport = function(r, index, v)
        local old = r._viewports[index + 1]
        if old then old._screenIndex = nil end
        r._viewports[index + 1] = v
        if v then v._screenIndex = index end
        Lib._camViewports = Lib._camViewports or setmetatable({}, { __mode = "k" })
        if v and v._camera then Lib._camViewports[v._camera] = v end
        pushViewport(0, index, v)
    end
    M.GetViewport = function(r, index) return r._viewports[index + 1] end
    M.SetNumViewports = function(r, n)
        for i = n + 1, #r._viewports do
            r._viewports[i] = nil
            pushViewport(0, i - 1, nil)
        end
        r._num = n
    end
    M.GetNumViewports = function(r) return math.max(r._num or 0, #r._viewports) end
    G.numViewports = M.GetNumViewports
    S.numViewports = M.SetNumViewports
    M.GetViewportForScene = function(r, scene, index)
        for _, v in ipairs(r._viewports) do if v and v._scene == scene then return v end end
        return nil
    end
    local function flag(name, default)
        G[name] = function(r) local v = r["_" .. name]; if v == nil then return default end return v end
        S[name] = function(r, v) r["_" .. name] = v end
        M["Set" .. name:sub(1, 1):upper() .. name:sub(2)] = S[name]
        M["Get" .. name:sub(1, 1):upper() .. name:sub(2)] = G[name]
    end
    flag("hdrRendering", false); flag("specularLighting", true); flag("drawShadows", true)
    flag("shadowMapSize", 1024); flag("shadowQuality", 2); flag("textureQuality", 2); flag("materialQuality", 2)
    flag("dynamicInstancing", true); flag("maxOccluderTriangles", 5000); flag("minInstances", 2)
    flag("textureAnisotropy", 4); flag("textureFilterMode", 2); flag("reuseShadowMaps", true)
    flag("maxShadowMaps", 1); flag("occlusionBufferSize", 256)
    G.defaultZone = function(r)
        if not r._defaultZone then r._defaultZone = CompLib.Factory.create("Zone") end
        return r._defaultZone
    end
    M.GetDefaultZone = G.defaultZone
    M.GetDefaultRenderPath = function(r) return Lib.newRenderPath() end
    M.SetDefaultRenderPath = function() end
    M.GetNumGeometries = function() return 0 end
    M.GetNumBatches = function() return 0 end
    M.GetNumLights = function() return 0 end
    M.GetNumPrimitives = function() return 0 end
    M.DrawDebugGeometry = function() end
    M.ReloadShaders = function() end
end
Lib.renderer = Class.new(Renderer, { _viewports = {} })

Lib.Light, Lib.Zone, Lib.Camera, Lib.Viewport, Lib.RenderPath = Light, Zone, Camera, Viewport, RenderPath
return Lib
