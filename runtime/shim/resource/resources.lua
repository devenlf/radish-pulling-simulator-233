-- ResourceCache 与资源类型：Material / Technique / Texture2D / TextureCube / Model / Image / Sound / Font / XMLFile / JSONFile
-- 以及 Geometry / VertexBuffer / IndexBuffer / VertexElement（手工建模型）。
local Class = require("shim.core.class")
local XML = require("shim.resource.xml")
local Files = require("shim.resource.files")
local cjson = require("shim.cjson")
local H = __host

local Lib = {}
local normPath = Files.normPath

------------------------------------------------------------------------ Resource 基类
local Resource = Class.define("Resource")
do
    local M, G, S = Resource.methods, Resource.getters, Resource.setters
    M.GetName = function(r) return r._name or "" end
    G.name = M.GetName
    M.SetName = function(r, n) r._name = n end
    S.name = M.SetName
    M.GetNameHash = function(r) return StringHash(r._name or "") end
    M.GetMemoryUse = function() return 0 end
    G.memoryUse = M.GetMemoryUse
    M.GetUseTimer = function() return 0 end
    M.GetAsyncLoadState = function() return 0 end
    M.Dispose = function() end
    M.Release = function() end
end
local function define(name, base) return Class.define(name, base or Resource) end

------------------------------------------------------------------------ Technique
local Technique = define("Technique")
do
    local M, G, S = Technique.methods, Technique.getters, Technique.setters
    M.Clone = function(t, name) return Class.new(Technique, { _name = name or t._name, _path = t._path, _desktop = t._desktop }) end
    M.IsDesktop = function(t) return t._desktop == true end
    G.desktop = M.IsDesktop
    S.desktop = function(t, v) t._desktop = v end
    M.SetIsDesktop = S.desktop
    M.GetNumPasses = function() return 1 end
    M.HasPass = function(t, name) return name == "base" or name == "litbase" or name == "light" or name == "shadow" end
    M.GetPass = function() return nil end
end
Class.expose(Technique, function() return Class.new(Technique, {}) end)

------------------------------------------------------------------------ Texture
local Texture = define("Texture")
local function texMethods(C)
    local M, G, S = C.methods, C.getters, C.setters
    M.GetWidth = function(t) return t._w or 0 end
    M.GetHeight = function(t) return t._h or 0 end
    G.width = M.GetWidth
    G.height = M.GetHeight
    M.GetFormat = function(t) return t._format or 0 end
    G.format = M.GetFormat
    M.GetUsage = function(t) return t._usage or 0 end
    G.usage = M.GetUsage
    M.GetLevels = function(t) return t._levels or 1 end
    G.levels = M.GetLevels
    M.GetComponents = function(t) return 4 end
    G.components = M.GetComponents
    local function param(key, field)
        return function(t, a, b, c, d)
            t[field] = { a, b, c, d }
            if t._hid then H.texParam(t._hid, key, a, b, c, d) end
        end
    end
    M.SetAddressMode = function(t, coord, mode)
        t._address = t._address or {}
        t._address[coord] = mode
        if t._hid then H.texParam(t._hid, "address", coord, mode) end
    end
    M.GetAddressMode = function(t, coord) return t._address and t._address[coord] or ADDRESS_WRAP end
    M.SetFilterMode = function(t, mode) t._filter = mode; if t._hid then H.texParam(t._hid, "filter", mode) end end
    M.GetFilterMode = function(t) return t._filter or FILTER_DEFAULT end
    G.filterMode = M.GetFilterMode
    S.filterMode = M.SetFilterMode
    M.SetNumLevels = function(t, n) t._levels = n; if t._hid then H.texParam(t._hid, "levels", n) end end
    M.SetAnisotropy = function(t, n) t._aniso = n; if t._hid then H.texParam(t._hid, "aniso", n) end end
    M.SetSRGB = function(t, v) t._srgb = v; if t._hid then H.texParam(t._hid, "srgb", v and 1 or 0) end end
    M.GetSRGB = function(t) return t._srgb == true end
    G.sRGB = M.GetSRGB
    S.sRGB = M.SetSRGB
    M.SetBorderColor = function(t, c)
        t._border = c
        if t._hid then H.texParam(t._hid, "border", c.r, c.g, c.b, c.a) end
    end
    G.borderColor = function(t) return t._border or Color(0, 0, 0, 0) end
    S.borderColor = M.SetBorderColor
    M.SetMipsToSkip = function() end
    M.SetShadowCompare = function() end
    M.SetBackupTexture = function() end
    M.IsCompressed = function() return false end
    M.Dispose = function(t)
        if t._hid then H.texFree(t._hid); t._hid = nil end
    end
end
texMethods(Texture)

local Texture2D = define("Texture2D", Texture)
local RenderLib -- 延迟 require（避免循环）
do
    local M = Texture2D.methods
    M.SetSize = function(t, w, h, format, usage, multiSample)
        t._w, t._h, t._format, t._usage = w, h, format or 0, usage or TEXTURE_STATIC
        if t._hid then H.texFree(t._hid) end
        t._hid = H.texNew(w, h, t._usage, t._levels or 0)
        return true
    end
    M.SetData = function(t, img, useAlpha)
        if type(img) ~= "table" or not img._isImage then return false end
        t._w, t._h = img._w, img._h
        if not t._hid then t._hid = H.texNew(img._w, img._h, TEXTURE_DYNAMIC, t._levels or 0) end
        H.texImage(t._hid, img._w, img._h, img._c, img:_bytes())
        return true
    end
    M.GetRenderSurface = function(t)
        if not t._surface then
            RenderLib = RenderLib or require("shim.scene.render")
            t._surface = RenderLib.newRenderSurface(t)
        end
        return t._surface
    end
    Texture2D.getters.renderSurface = M.GetRenderSurface
    M.GetImage = function(t) return nil end
    M.GetData = function() return false end
end
local function newTexture2D() return Class.new(Texture2D, {}) end
Class.expose(Texture2D, newTexture2D)

local TextureCube = define("TextureCube", Texture)
do
    local M = TextureCube.methods
    M.SetSize = function(t, size, format, usage) t._w, t._h = size, size; return true end
    M.SetData = function() return true end
    M.GetRenderSurface = function() return nil end
    M.GetImage = function() return nil end
end
Class.expose(TextureCube, function() return Class.new(TextureCube, {}) end)

------------------------------------------------------------------------ Image（CPU 图像）
local Image = define("Image")
do
    local M, G = Image.methods, Image.getters
    M.SetSize = function(img, w, h, a, b)
        local depth, comps = 1, a
        if b ~= nil then depth, comps = a, b end
        img._w, img._h, img._d, img._c = w, h, depth or 1, comps or 4
        img._px = {}
        return true
    end
    M.GetWidth = function(img) return img._w or 0 end
    M.GetHeight = function(img) return img._h or 0 end
    M.GetDepth = function(img) return img._d or 1 end
    M.GetComponents = function(img) return img._c or 4 end
    G.width = M.GetWidth; G.height = M.GetHeight; G.depth = M.GetDepth; G.components = M.GetComponents
    local function clamp8(v)
        v = math.floor(v * 255 + 0.5)
        if v < 0 then return 0 elseif v > 255 then return 255 end
        return v
    end
    M.SetPixel = function(img, x, y, a, b)
        local c = b or a
        if b ~= nil and type(a) == "number" and type(b) == "table" then c = b end
        if x < 0 or y < 0 or x >= img._w or y >= img._h then return end
        local i = (y * img._w + x) * 4
        local px = img._px
        px[i + 1], px[i + 2], px[i + 3], px[i + 4] = clamp8(c.r), clamp8(c.g), clamp8(c.b), clamp8(c.a)
    end
    M.SetPixelInt = function(img, x, y, a, b)
        local v = b or a
        if x < 0 or y < 0 or x >= img._w or y >= img._h then return end
        local i = (y * img._w + x) * 4
        local px = img._px
        px[i + 1], px[i + 2], px[i + 3], px[i + 4] = v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255
    end
    M.GetPixel = function(img, x, y)
        local i = (y * img._w + x) * 4
        local px = img._px
        return Color((px[i + 1] or 0) / 255, (px[i + 2] or 0) / 255, (px[i + 3] or 0) / 255, (px[i + 4] or 0) / 255)
    end
    M.GetPixelInt = function(img, x, y)
        local i = (y * img._w + x) * 4
        local px = img._px
        return (px[i + 1] or 0) | ((px[i + 2] or 0) << 8) | ((px[i + 3] or 0) << 16) | ((px[i + 4] or 0) << 24)
    end
    M.Clear = function(img, c)
        local n = img._w * img._h
        local r, g, b, a = clamp8(c.r), clamp8(c.g), clamp8(c.b), clamp8(c.a)
        local px = img._px
        for i = 0, n - 1 do
            px[i * 4 + 1], px[i * 4 + 2], px[i * 4 + 3], px[i * 4 + 4] = r, g, b, a
        end
    end
    M.Resize = function(img, w, h) M.SetSize(img, w, h, img._c); return true end
    M._bytes = function(img)
        local n = img._w * img._h * 4
        local px = img._px
        local parts = {}
        local CH = 4096
        for i = 1, n, CH do
            local j = math.min(n, i + CH - 1)
            local chunk = {}
            for k = i, j do chunk[#chunk + 1] = px[k] or 0 end
            parts[#parts + 1] = string.char(table.unpack(chunk))
        end
        return table.concat(parts)
    end
    M.SavePNG = function(img, path)
        return H.imageSavePNG(Files.normPath(path), img._w, img._h, img:_bytes()) ~= false
    end
    M.SaveJPG = function(img, path) return M.SavePNG(img, path) end
    M.FlipVertical = function() end
end
Class.expose(Image, function() return Class.new(Image, { _w = 0, _h = 0, _c = 4, _px = {}, _isImage = true }) end)

------------------------------------------------------------------------ Material
local Material = define("Material")
local TU_NAMES = { diffuse = 0, albedo = 0, normal = 1, specular = 2, emissive = 3, environment = 4, volume = 5,
    custom1 = 6, custom2 = 7, lightramp = 8, lightshape = 9, shadowmap = 10, faceselect = 11, indirection = 12,
    depth = 13, light = 14, zone = 15 }
local CULL_NAMES = { none = CULL_NONE, ccw = CULL_CCW, cw = CULL_CW }
local FILL_NAMES = { solid = FILL_SOLID, wireframe = FILL_WIREFRAME, point = FILL_POINT }
do
    local M, G, S = Material.methods, Material.getters, Material.setters
    local function pushParam(m, name, v)
        local t = type(v)
        if t == "table" and Class.nameOf(v) == "Variant" then v = v.__v; t = type(v) end
        if t == "number" then H.matParam(m._hid, name, 1, v, 0, 0, 0)
        elseif t == "boolean" then H.matParam(m._hid, name, 1, v and 1 or 0, 0, 0, 0)
        elseif t == "table" then
            local cn = Class.nameOf(v)
            if cn == "Color" then H.matParam(m._hid, name, 4, v.r, v.g, v.b, v.a)
            elseif cn == "Vector4" or cn == "Quaternion" then
                if cn == "Quaternion" then H.matParam(m._hid, name, 4, v.w, v.x, v.y, v.z)
                else H.matParam(m._hid, name, 4, v.x, v.y, v.z, v.w) end
            elseif cn == "Vector3" then H.matParam(m._hid, name, 3, v.x, v.y, v.z, 0)
            elseif cn == "Vector2" then H.matParam(m._hid, name, 2, v.x, v.y, 0, 0)
            end
        end
        return v
    end
    M.SetShaderParameter = function(m, name, value)
        local raw = value
        if type(value) == "table" and Class.nameOf(value) == "Variant" then raw = value.__v end
        m._params[name] = raw
        pushParam(m, name, raw)
    end
    M.GetShaderParameter = function(m, name)
        local v = m._params[name]
        if v == nil then return Variant() end
        return Variant(v)
    end
    M.RemoveShaderParameter = function(m, name)
        m._params[name] = nil
        H.matParam(m._hid, name, 0, 0, 0, 0, 0)
    end
    M.SetTechnique = function(m, index, tech, quality, lodDistance)
        m._techs[index + 1] = tech
        if index == 0 then H.matTech(m._hid, tech and (tech._path or tech._name) or "") end
    end
    M.GetTechnique = function(m, index) return m._techs[(index or 0) + 1] end
    M.GetNumTechniques = function(m) return #m._techs end
    G.numTechniques = M.GetNumTechniques
    M.SetNumTechniques = function(m, n) for i = #m._techs, n + 1, -1 do m._techs[i] = nil end end
    S.numTechniques = M.SetNumTechniques
    M.SetTexture = function(m, unit, tex)
        m._textures[unit] = tex
        if tex then tex = Lib.ensureTexture(tex) end
        H.matTex(m._hid, unit, tex and tex._hid or 0)
    end
    M.GetTexture = function(m, unit) return m._textures[unit] end
    M.SetSurfaceShader = function(m, path)
        m._surface = path
        local ok = H.matShader(m._hid, path or "")
        return ok ~= false
    end
    M.GetSurfaceShader = function(m) return m._surface end
    M.SetSurfaceTexture = function(m, name, tex)
        m._surfaceTex[name] = tex
        if tex then tex = Lib.ensureTexture(tex) end
        H.matSurfTex(m._hid, name, tex and tex._hid or 0)
        return true
    end
    M.GetSurfaceTexture = function(m, name) return m._surfaceTex[name] end
    local function stateProp(name, field, default, hostKey)
        G[name] = function(m) local v = m[field]; if v == nil then return default end return v end
        S[name] = function(m, v)
            m[field] = v
            if hostKey then H.matState(m._hid, hostKey, type(v) == "boolean" and (v and 1 or 0) or v) end
        end
        M["Set" .. name:sub(1, 1):upper() .. name:sub(2)] = S[name]
        M["Get" .. name:sub(1, 1):upper() .. name:sub(2)] = G[name]
    end
    stateProp("cullMode", "_cull", CULL_CCW, "cull")
    stateProp("shadowCullMode", "_shadowCull", CULL_CCW, "shadowCull")
    stateProp("fillMode", "_fill", FILL_SOLID, "fill")
    stateProp("renderOrder", "_renderOrder", 128, "renderOrder")
    stateProp("occlusion", "_occlusion", true)
    stateProp("alphaToCoverage", "_a2c", false, "alphaToCoverage")
    stateProp("lineAntiAlias", "_lineAA", false)
    M.SetDepthBias = function(m, bias) m._depthBias = bias end
    M.GetDepthBias = function(m) return m._depthBias or BiasParameters(0, 0) end
    G.depthBias = M.GetDepthBias; S.depthBias = M.SetDepthBias
    G.scene = function(m) return m._scene end
    S.scene = function(m, s) m._scene = s end
    M.SetScene = S.scene
    M.SetShaderParameterAnimation = function() end
    M.SetUVTransform = function(m, offset, rotation, repeat_)
        -- Urho：写入 UOffset / VOffset
        local rx, ry = 1, 1
        if type(repeat_) == "number" then rx, ry = repeat_, repeat_ elseif repeat_ then rx, ry = repeat_.x, repeat_.y end
        local rad = (rotation or 0) * math.pi / 180
        local c, s = math.cos(rad), math.sin(rad)
        M.SetShaderParameter(m, "UOffset", Vector4(c * rx, -s * rx, offset.x, 0))
        M.SetShaderParameter(m, "VOffset", Vector4(s * ry, c * ry, offset.y, 0))
    end
    M.SetVertexShaderDefines = function(m, d) m._vsdefines = d; H.matState(m._hid, "vsdefines", d or "") end
    M.SetPixelShaderDefines = function(m, d) m._psdefines = d; H.matState(m._hid, "psdefines", d or "") end
    M.GetVertexShaderDefines = function(m) return m._vsdefines or "" end
    M.GetPixelShaderDefines = function(m) return m._psdefines or "" end
    G.vertexShaderDefines = M.GetVertexShaderDefines; S.vertexShaderDefines = M.SetVertexShaderDefines
    G.pixelShaderDefines = M.GetPixelShaderDefines; S.pixelShaderDefines = M.SetPixelShaderDefines
    M.Clone = function(m, name)
        local c = Lib.newMaterial()
        H.matFree(c._hid)
        c._hid = H.matClone(m._hid)
        c._name = name or m._name
        for k, v in pairs(m._params) do c._params[k] = v end
        for i, t in ipairs(m._techs) do c._techs[i] = t end
        for k, v in pairs(m._textures) do c._textures[k] = v end
        for k, v in pairs(m._surfaceTex) do c._surfaceTex[k] = v end
        for _, k in ipairs({ "_surface", "_cull", "_shadowCull", "_fill", "_renderOrder", "_occlusion", "_a2c",
            "_depthBias", "_vsdefines", "_psdefines" }) do c[k] = m[k] end
        return c
    end
    M.Load = function(m, src) return Lib.loadMaterialXML(m, src) end
    M.LoadXML = function(m, el) return Lib.loadMaterialElement(m, el) end
    M.LoadJSON = function() return false end
    M.Save = function() return false end
    M.ReleaseShaders = function() end
end
Material.mt.__gc = function(m) if m._hid then H.matFree(m._hid) end end

function Lib.newMaterial()
    return Class.new(Material, { _hid = H.matNew(), _params = {}, _techs = {}, _textures = {}, _surfaceTex = {} })
end
Class.expose(Material, Lib.newMaterial)

local function parseValueForParam(s)
    local t = {}
    for v in tostring(s):gmatch("[^%s]+") do t[#t + 1] = tonumber(v) or 0 end
    if #t == 1 then return t[1] + 0.0 end
    if #t == 2 then return Vector2(t[1], t[2]) end
    if #t == 3 then return Vector3(t[1], t[2], t[3]) end
    if #t >= 4 then return Vector4(t[1], t[2], t[3], t[4]) end
    return 0.0
end

function Lib.loadMaterialElement(m, root)
    if not root or root:IsNull() then return false end
    local techs = {}
    local e = root:GetChild("technique")
    local index = 0
    while e:NotNull() do
        local path = e:GetAttribute("name")
        local tech = cache:GetResource("Technique", path)
        if tech then
            m:SetTechnique(index, tech, e:GetInt("quality"), e:GetFloat("loddistance"))
            index = index + 1
        end
        e = e:GetNext("technique")
    end
    e = root:GetChild("texture")
    while e:NotNull() do
        local unitName = e:GetAttribute("unit"):lower()
        local unit = TU_NAMES[unitName] or tonumber(unitName) or 0
        local name = e:GetAttribute("name")
        local ext = name:match("%.(%w+)$")
        local tex
        if ext and ext:lower() == "xml" then
            tex = cache:GetResource("TextureCube", name)
        else
            tex = cache:GetResource("Texture2D", name)
        end
        if tex then m:SetTexture(unit, tex) end
        e = e:GetNext("texture")
    end
    e = root:GetChild("parameter")
    while e:NotNull() do
        local name = e:GetAttribute("name")
        local raw = e:GetAttribute("value")
        local v = parseValueForParam(raw)
        if name == "MatDiffColor" or name == "MatSpecColor" or name == "MatEmissiveColor" or name == "MatEnvMapColor" then
            if Class.nameOf(v) == "Vector4" then v = Color(v.x, v.y, v.z, v.w)
            elseif Class.nameOf(v) == "Vector3" then v = Color(v.x, v.y, v.z, 1) end
        end
        m:SetShaderParameter(name, v)
        e = e:GetNext("parameter")
    end
    e = root:GetChild("cull")
    if e:NotNull() then m.cullMode = CULL_NAMES[e:GetAttribute("value"):lower()] or CULL_CCW end
    e = root:GetChild("shadowcull")
    if e:NotNull() then m.shadowCullMode = CULL_NAMES[e:GetAttribute("value"):lower()] or CULL_CCW end
    e = root:GetChild("fill")
    if e:NotNull() then m.fillMode = FILL_NAMES[e:GetAttribute("value"):lower()] or FILL_SOLID end
    e = root:GetChild("renderorder")
    if e:NotNull() then m.renderOrder = e:GetInt("value") end
    e = root:GetChild("alphatocoverage")
    if e:NotNull() then m.alphaToCoverage = e:GetBool("enable") end
    e = root:GetChild("shader")
    if e:NotNull() then
        if e:HasAttribute("vsdefines") then m:SetVertexShaderDefines(e:GetAttribute("vsdefines")) end
        if e:HasAttribute("psdefines") then m:SetPixelShaderDefines(e:GetAttribute("psdefines")) end
    end
    e = root:GetChild("surfaceshader")
    if e:NotNull() then
        m:SetSurfaceShader(e:GetAttribute("name"))
        -- <surfacetexture name="sampler" texture="path" [type="TextureCube|Texture2DArray|Texture3D"]/>
        -- 只在同一文件有 <surfaceshader> 时生效（UrhoX surface-shader.md）
        local t = root:GetChild("surfacetexture")
        while t:NotNull() do
            local name, path = t:GetAttribute("name"), t:GetAttribute("texture")
            local ty = t:HasAttribute("type") and t:GetAttribute("type") or "Texture2D"
            if name ~= "" and path ~= "" then
                local tex = cache:GetResource(ty ~= "" and ty or "Texture2D", path)
                if tex then m:SetSurfaceTexture(name, tex) end
            end
            t = t:GetNext("surfacetexture")
        end
    end
    return true
end

function Lib.loadMaterialXML(m, text)
    local f = XML.newFile("", text)
    if not f then return false end
    return Lib.loadMaterialElement(m, f:GetRoot())
end

------------------------------------------------------------------------ Model
local Model = define("Model")
do
    local M, G, S = Model.methods, Model.getters, Model.setters
    M._ensureHost = function(m) end
    M.GetNumGeometries = function(m) return m._numGeometries or 0 end
    G.numGeometries = M.GetNumGeometries
    M.SetNumGeometries = function(m, n)
        m._numGeometries = n
        H.mdlNumGeoms(m._hid, n)
        return true
    end
    S.numGeometries = M.SetNumGeometries
    M.GetNumGeometryLodLevels = function() return 1 end
    M.SetNumGeometryLodLevels = function() return true end
    M.GetBoundingBox = function(m)
        local b = m._bbox
        if not b then return BoundingBox() end
        return BoundingBox(Vector3(b[1], b[2], b[3]), Vector3(b[4], b[5], b[6]))
    end
    G.boundingBox = M.GetBoundingBox
    M.SetBoundingBox = function(m, bb)
        m._bbox = { bb.min.x, bb.min.y, bb.min.z, bb.max.x, bb.max.y, bb.max.z }
    end
    S.boundingBox = M.SetBoundingBox
    M.SetGeometry = function(m, index, lod, geom)
        if lod ~= 0 then return true end
        m._geoms = m._geoms or {}
        m._geoms[index + 1] = geom
        H.mdlGeom(m._hid, index, geom and geom._hid or 0)
        return true
    end
    M.GetGeometry = function(m, index, lod) return m._geoms and m._geoms[index + 1] or nil end
    M.GetSkeleton = function(m)
        local Models = require("shim.scene.models")
        if not m._skeletonObj then m._skeletonObj = Models.Skeleton.new(m._bones) end
        return m._skeletonObj
    end
    G.skeleton = M.GetSkeleton
    M.Clone = function(m, name)
        local c = Class.new(Model, { _name = name or m._name, _hid = H.mdlClone(m._hid), _numGeometries = m._numGeometries,
            _bbox = m._bbox, _bones = m._bones })
        return c
    end
    M.GetGeometryCenter = function() return Vector3(0, 0, 0) end
    M.SetGeometryCenter = function() return true end
    M.GetNumMorphs = function() return 0 end
    M.GetVertexBuffers = function() return {} end
end
function Lib.newModel()
    return Class.new(Model, { _hid = H.mdlNew(), _numGeometries = 0 })
end
Class.expose(Model, Lib.newModel)

------------------------------------------------------------------------ 手工几何：VertexElement / VertexBuffer / IndexBuffer / Geometry
local VertexElement = Class.define("VertexElement")
Class.expose(VertexElement, function(t, sem, index, perInstance)
    return Class.new(VertexElement, { type = t, semantic = sem, index = index or 0, perInstance = perInstance or false })
end)

local ELEMENT_SIZE = { [TYPE_INT] = 4, [TYPE_FLOAT] = 4, [TYPE_VECTOR2] = 8, [TYPE_VECTOR3] = 12, [TYPE_VECTOR4] = 16,
    [TYPE_UBYTE4] = 4, [TYPE_UBYTE4_NORM] = 4 }
-- 旧式掩码 -> 元素列表
local LEGACY = {
    { 1, TYPE_VECTOR3, SEM_POSITION }, { 2, TYPE_VECTOR3, SEM_NORMAL }, { 4, TYPE_UBYTE4_NORM, SEM_COLOR },
    { 8, TYPE_VECTOR2, SEM_TEXCOORD, 0 }, { 16, TYPE_VECTOR2, SEM_TEXCOORD, 1 }, { 32, TYPE_VECTOR3, SEM_TEXCOORD, 0 },
    { 64, TYPE_VECTOR3, SEM_TEXCOORD, 1 }, { 128, TYPE_VECTOR4, SEM_TANGENT },
}

local VertexBuffer = define("VertexBuffer")
do
    local M, G, S = VertexBuffer.methods, VertexBuffer.getters, VertexBuffer.setters
    M.SetSize = function(vb, count, elements, dynamic)
        local list = {}
        if type(elements) == "number" then
            for _, l in ipairs(LEGACY) do
                if elements & l[1] ~= 0 then list[#list + 1] = { type = l[2], semantic = l[3], index = l[4] or 0 } end
            end
        else
            for i, e in ipairs(elements) do list[i] = { type = e.type, semantic = e.semantic, index = e.index or 0 } end
        end
        local layout, size = {}, 0
        for _, e in ipairs(list) do
            layout[#layout + 1] = e.semantic .. ":" .. e.type .. ":" .. e.index
            size = size + (ELEMENT_SIZE[e.type] or 0)
        end
        vb._count, vb._layout, vb._vsize, vb._dynamic = count, table.concat(layout, ","), size, dynamic
        return true
    end
    M.SetData = function(vb, data)
        if type(data) == "table" and data._isBuffer then data = Files.flatten(data) end
        if type(data) ~= "string" then return false end
        vb._data = data
        H.vbData(vb._hid, vb._count or 0, vb._layout or "", data)
        return true
    end
    M.SetDataRange = function(vb, data, start, count)
        if type(data) == "table" and data._isBuffer then data = Files.flatten(data) end
        local old = vb._data or string.rep("\0", (vb._count or 0) * (vb._vsize or 0))
        local s = vb._vsize or 0
        vb._data = old:sub(1, start * s) .. data:sub(1, count * s) .. old:sub((start + count) * s + 1)
        H.vbData(vb._hid, vb._count or 0, vb._layout or "", vb._data)
        return true
    end
    M.GetVertexCount = function(vb) return vb._count or 0 end
    G.vertexCount = M.GetVertexCount
    M.GetVertexSize = function(vb) return vb._vsize or 0 end
    G.vertexSize = M.GetVertexSize
    G.shadowed = function(vb) return vb._shadowed ~= false end
    S.shadowed = function(vb, v) vb._shadowed = v end
    M.SetShadowed = S.shadowed
    M.IsDynamic = function(vb) return vb._dynamic == true end
    M.GetData = function(vb) return vb._data end
end
Class.expose(VertexBuffer, function() return Class.new(VertexBuffer, { _hid = H.vbNew() }) end)

local IndexBuffer = define("IndexBuffer")
do
    local M, G, S = IndexBuffer.methods, IndexBuffer.getters, IndexBuffer.setters
    M.SetSize = function(ib, count, large, dynamic)
        ib._count, ib._large, ib._dynamic = count, large and true or false, dynamic
        return true
    end
    M.SetData = function(ib, data)
        if type(data) == "table" and data._isBuffer then data = Files.flatten(data) end
        if type(data) ~= "string" then return false end
        ib._data = data
        H.ibData(ib._hid, ib._count or 0, ib._large and 4 or 2, data)
        return true
    end
    M.GetIndexCount = function(ib) return ib._count or 0 end
    G.indexCount = M.GetIndexCount
    M.GetIndexSize = function(ib) return ib._large and 4 or 2 end
    G.indexSize = M.GetIndexSize
    G.shadowed = function(ib) return ib._shadowed ~= false end
    S.shadowed = function(ib, v) ib._shadowed = v end
    M.SetShadowed = S.shadowed
    M.GetData = function(ib) return ib._data end
end
Class.expose(IndexBuffer, function() return Class.new(IndexBuffer, { _hid = H.ibNew() }) end)

local Geometry = define("Geometry")
do
    local M, G = Geometry.methods, Geometry.getters
    M.SetNumVertexBuffers = function() return true end
    M.SetVertexBuffer = function(g, index, vb)
        g._vb = vb
        H.geoBuffers(g._hid, vb and vb._hid or 0, g._ib and g._ib._hid or 0)
        return true
    end
    M.SetIndexBuffer = function(g, ib)
        g._ib = ib
        H.geoBuffers(g._hid, g._vb and g._vb._hid or 0, ib and ib._hid or 0)
    end
    M.SetDrawRange = function(g, prim, indexStart, indexCount, vertexStart, vertexCount)
        g._prim, g._is, g._ic = prim, indexStart, indexCount
        g._vs, g._vc = vertexStart or 0, vertexCount or 0
        H.geoRange(g._hid, prim, indexStart, indexCount, g._vs, g._vc)
        return true
    end
    M.GetVertexBuffer = function(g) return g._vb end
    M.GetIndexBuffer = function(g) return g._ib end
    M.GetPrimitiveType = function(g) return g._prim or TRIANGLE_LIST end
    M.GetIndexStart = function(g) return g._is or 0 end
    M.GetIndexCount = function(g) return g._ic or 0 end
    M.GetVertexStart = function(g) return g._vs or 0 end
    M.GetVertexCount = function(g) return g._vc or 0 end
    M.IsEmpty = function(g) return (g._ic or 0) == 0 and (g._vc or 0) == 0 end
    G.empty = M.IsEmpty
    M.SetLodDistance = function() end
end
Class.expose(Geometry, function() return Class.new(Geometry, { _hid = H.geoNew() }) end)

------------------------------------------------------------------------ Sound / Font / JSONFile
local Sound = define("Sound")
do
    local M, G = Sound.methods, Sound.getters
    M.SetLooped = function(s, v) s._looped = v and true or false; if s._hid then H.sndParam(s._hid, s._looped) end end
    M.IsLooped = function(s) return s._looped == true end
    G.looped = M.IsLooped
    Sound.setters.looped = M.SetLooped
    M.GetLength = function(s) return s._length or 0 end
    G.length = M.GetLength
    M.GetFrequency = function(s) return s._freq or 44100 end
    G.frequency = M.GetFrequency
    M.SetSize = function() end
    M.SetData = function() end
    M.IsCompressed = function() return true end
    M.IsStereo = function() return false end
end
Class.expose(Sound, function() return Class.new(Sound, {}) end)

local Font = define("Font")
Class.expose(Font, function() return Class.new(Font, {}) end)

local JSONFile = define("JSONFile")
do
    local M = JSONFile.methods
    M.GetRoot = function(j) return j._value end
    M.FromString = function(j, s) local ok, v = pcall(cjson.decode, s); j._value = ok and v or nil; return ok end
    M.ToString = function(j) return cjson.encode(j._value) end
end
Class.expose(JSONFile, function() return Class.new(JSONFile, {}) end)

------------------------------------------------------------------------ 内置虚拟资源
-- UrhoX 引擎自带的数据（LightGroup 预设、RenderPaths），这里按文档给出等价内容。
local LIGHTGROUPS = {
    Daytime = { light = "1 0.96 0.88 1", brightness = 3, fog = "0.75 0.84 0.92 1", ambient = "0.55 0.58 0.62 1", dir = "-0.4 -0.8 0.45" },
    Dusk = { light = "1 0.62 0.35 1", brightness = 5, fog = "0.85 0.6 0.45 1", ambient = "0.5 0.4 0.35 1", dir = "-0.8 -0.35 0.4" },
    Sandstorm = { light = "1 0.85 0.55 1", brightness = 6, fog = "0.85 0.7 0.45 1", ambient = "0.55 0.48 0.35 1", dir = "-0.5 -0.6 0.5" },
    Night = { light = "0.6 0.7 1 1", brightness = 0.8, fog = "0.06 0.1 0.18 1", ambient = "0.2 0.25 0.35 1", dir = "-0.3 -0.8 0.5" },
    Midnight = { light = "0.55 0.65 1 1", brightness = 1.1, fog = "0.04 0.06 0.12 1", ambient = "0.15 0.18 0.28 1", dir = "-0.3 -0.8 0.5" },
    DarkNight = { light = "0.65 0.55 1 1", brightness = 1.3, fog = "0.05 0.04 0.1 1", ambient = "0.15 0.12 0.25 1", dir = "-0.3 -0.8 0.5" },
    BloodNight = { light = "0.9 0.92 1 1", brightness = 0.55, fog = "0.15 0.03 0.04 1", ambient = "0.2 0.1 0.1 1", dir = "-0.3 -0.8 0.5" },
}
local function lightGroupXML(p)
    return string.format([[<?xml version="1.0"?>
<node>
  <attribute name="Name" value="LightGroup" />
  <component type="Zone">
    <attribute name="Bounding Box Min" value="-100000 -100000 -100000" />
    <attribute name="Bounding Box Max" value="100000 100000 100000" />
    <attribute name="Ambient Color" value="%s" />
    <attribute name="Fog Color" value="%s" />
    <attribute name="Fog Start" value="300" />
    <attribute name="Fog End" value="1000" />
    <attribute name="Priority" value="-1" />
  </component>
  <node>
    <attribute name="Name" value="DirectionalLight" />
    <attribute name="Direction" value="%s" />
    <component type="Light">
      <attribute name="Light Type" value="Directional" />
      <attribute name="Color" value="%s" />
      <attribute name="Brightness Multiplier" value="%s" />
      <attribute name="Cast Shadows" value="true" />
    </component>
  </node>
</node>
]], p.ambient, p.fog, p.dir, p.light, tostring(p.brightness))
end

local function builtinText(path)
    local lg = path:match("^LightGroup/(%w+)%.xml$")
    if lg and LIGHTGROUPS[lg] then return lightGroupXML(LIGHTGROUPS[lg]) end
    if path == "UI/DefaultStyle.xml" then return "<elements />" end
    if path:match("^RenderPaths/.+%.xml$") then
        return [[<renderpath><command type="clear" color="fog" depth="1.0" stencil="0" /><command type="scenepass" pass="base" /></renderpath>]]
    end
    return nil
end

------------------------------------------------------------------------ ResourceCache
local ResourceCache = Class.define("ResourceCache")
local store = {} -- type -> path -> resource
local function typeKey(t) if type(t) == "table" and t.__shname then return t.__shname end return t end

local function readText(path)
    local s = H.fileRead(path)
    if s == nil then s = builtinText(path) end
    return s
end
Lib.readText = readText

local warnedMissing = {}
local function missing(t, path)
    if not warnedMissing[path] then
        warnedMissing[path] = true
        log:Write(LOG_ERROR, "Could not find resource " .. tostring(path))
    end
    return nil
end

local loaders = {}
loaders.Technique = function(path)
    return Class.new(Technique, { _name = path, _path = path })
end
-- Urho：贴图同名 .xml 里的参数（srgb / filter / address / mipmap）
local FILTER_NAMES = { nearest = FILTER_NEAREST, bilinear = FILTER_BILINEAR, trilinear = FILTER_TRILINEAR,
    anisotropic = FILTER_ANISOTROPIC, nearestanisotropic = FILTER_NEAREST_ANISOTROPIC, default = FILTER_DEFAULT }
local ADDRESS_NAMES = { wrap = ADDRESS_WRAP, mirror = ADDRESS_MIRROR, clamp = ADDRESS_CLAMP, border = ADDRESS_BORDER }
local COORD_NAMES = { u = COORD_U, v = COORD_V, w = COORD_W }
local function applyTextureParams(t, path)
    local text = H.fileRead((path:gsub("%.[^./]*$", "")) .. ".xml")
    if not text then return end
    local ok, file = pcall(XML.newFile, path, text)
    if not ok or not file then return end
    local root = file:GetRoot()
    if root:IsNull() then return end
    local e = root:GetChild("srgb")
    if e:NotNull() then t:SetSRGB(e:GetBool("enable")) end
    e = root:GetChild("filter")
    if e:NotNull() then
        local mode = FILTER_NAMES[(e:GetAttribute("mode") or ""):lower()]
        if mode then t:SetFilterMode(mode) end
    end
    e = root:GetChild("address")
    while e:NotNull() do
        local coord = COORD_NAMES[(e:GetAttribute("coord") or ""):lower()]
        local mode = ADDRESS_NAMES[(e:GetAttribute("mode") or ""):lower()]
        if coord and mode then t:SetAddressMode(coord, mode) end
        e = e:GetNext("address")
    end
    e = root:GetChild("mipmap")
    if e:NotNull() and e:HasAttribute("enable") and not e:GetBool("enable") then t:SetNumLevels(1) end
end
Lib.applyTextureParams = applyTextureParams

loaders.Texture2D = function(path)
    local id, w, h = H.texLoad(path)
    if not id or id == 0 then return nil end
    local t = Class.new(Texture2D, { _name = path, _hid = id, _w = w or 0, _h = h or 0 })
    applyTextureParams(t, path)
    return t
end
loaders.TextureCube = function(path)
    local id, w = H.texLoad(path)
    if not id or id == 0 then return nil end
    return Class.new(TextureCube, { _name = path, _hid = id, _w = w or 0, _h = w or 0 })
end
loaders.Texture = loaders.Texture2D
loaders.Image = function(path)
    local w, h, bytes = H.imageLoad(path)
    if not w and path == "Textures/icon.png" then
        -- 引擎自带图标：Web 上无窗口图标，给 1x1 占位
        w, h, bytes = 1, 1, "\255\255\255\255"
    end
    if not w then return nil end
    local img = Class.new(Image, { _name = path, _w = w, _h = h, _c = 4, _d = 1, _px = {}, _isImage = true })
    if bytes then
        local px = img._px
        for i = 1, #bytes do px[i] = string.byte(bytes, i) end
    end
    return img
end
loaders.Material = function(path)
    local text = readText(path)
    if not text then return nil end
    local m = Lib.newMaterial()
    m._name = path
    if not Lib.loadMaterialXML(m, text) then return nil end
    return m
end
-- 引擎自带模型（CoreData/Models）不随包，用等价的程序化几何体生成
local BUILTIN_MODELS = {
    ["Models/Box.mdl"] = function() return BoxGeometry(1, 1, 1) end,
    ["Models/Sphere.mdl"] = function() return SphereGeometry(0.5, 32, 16) end,
    ["Models/Cylinder.mdl"] = function() return CylinderGeometry(0.5, 0.5, 1, 32) end,
    ["Models/Cone.mdl"] = function() return ConeGeometry(0.5, 1, 32) end,
    ["Models/Torus.mdl"] = function() return TorusGeometry(0.5, 0.15, 16, 48) end,
    -- 1×1 square base (corners at ±0.5), apex 1 above it: a 4-sided cone rotated 45°
    ["Models/Pyramid.mdl"] = function() return ConeGeometry(math.sqrt(0.5), 1, 4, 1, false, math.pi / 4) end,
}
loaders.Model = function(path)
    local info = H.mdlInfo(path)
    if not info and BUILTIN_MODELS[path] then
        local m = BUILTIN_MODELS[path]():ToModel()
        m._name = path
        return m
    end
    if not info then return nil end
    local ok, meta = pcall(cjson.decode, info)
    if not ok or type(meta) ~= "table" then return nil end
    local id = H.mdlLoad(path)
    local bones
    if meta.bones then
        bones = {}
        for i, b in ipairs(meta.bones) do
            local t, r, s = b.t or { 0, 0, 0 }, b.r or { 1, 0, 0, 0 }, b.s or { 1, 1, 1 }
            bones[i] = { name = b.n, parent = b.p or (i - 1), px = t[1], py = t[2], pz = t[3],
                qw = r[1], qx = r[2], qy = r[3], qz = r[4], sx = s[1], sy = s[2], sz = s[3],
                mask = b.m or 0, radius = b.rad or 0, bbox = b.bb, offset = b.o }
        end
    end
    return Class.new(Model, { _name = path, _hid = id, _numGeometries = meta.g or 1, _bbox = meta.b, _bones = bones })
end
loaders.XMLFile = function(path)
    local text = readText(path)
    if not text then return nil end
    return XML.newFile(path, text)
end
loaders.JSONFile = function(path)
    local text = readText(path)
    if not text then return nil end
    local j = Class.new(JSONFile, { _name = path })
    j:FromString(text)
    return j
end
loaders.Sound = function(path)
    local id, len, freq = H.sndLoad(path)
    if not id or id == 0 then return nil end
    return Class.new(Sound, { _name = path, _hid = id, _length = len or 0, _freq = freq or 44100 })
end
loaders.Font = function(path)
    if not (H.fileExists(path) or H.fontExists and H.fontExists(path)) then return nil end
    return Class.new(Font, { _name = path })
end

do
    local M = ResourceCache.methods
    M.GetResource = function(c, t, path, sendEventOnFailure)
        t = typeKey(t)
        path = normPath(path)
        if path == "" then return nil end
        local bucket = store[t]
        if not bucket then bucket = {}; store[t] = bucket end
        local r = bucket[path]
        if r ~= nil then return r or nil end
        local loader = loaders[t]
        if not loader then
            log:Write(LOG_ERROR, "Unsupported resource type " .. tostring(t))
            return nil
        end
        r = loader(path)
        bucket[path] = r or false
        if not r then return missing(t, path) end
        return r
    end
    M.GetExistingResource = function(c, t, path)
        local bucket = store[typeKey(t)]
        local r = bucket and bucket[normPath(path)]
        return r or nil
    end
    M.GetTempResource = function(c, t, path)
        local loader = loaders[typeKey(t)]
        return loader and loader(normPath(path)) or nil
    end
    -- UrhoX：异步获取（下一帧回调）
    M.GetResourceAsync = function(c, t, path, callback)
        local r = M.GetResource(c, t, path)
        Lib.defer(function() if callback then callback(r) end end)
        return true
    end
    M.BackgroundLoadResource = function(c, t, path) M.GetResource(c, t, path); return true end
    M.Exists = function(c, path)
        path = normPath(path)
        return H.fileExists(path) == true or builtinText(path) ~= nil
    end
    M.GetFile = function(c, path)
        path = normPath(path)
        local data = H.fileRead(path)
        if data == nil then data = builtinText(path) end
        if data == nil then
            log:Write(LOG_ERROR, "Could not find resource " .. path)
            return nil
        end
        return Files.packagedFile(path, data)
    end
    M.ReleaseResource = function(c, t, path)
        local bucket = store[typeKey(t)]
        if bucket then bucket[normPath(path)] = nil end
    end
    M.ReleaseResources = function() end
    M.ReleaseAllResources = function() end
    M.ReloadResource = function() return true end
    M.AddManualResource = function(c, r)
        local t = Class.nameOf(r)
        store[t] = store[t] or {}
        store[t][r._name or ""] = r
        return true
    end
    M.SetAutoReloadResources = function() end
    M.GetNumBackgroundLoadResources = function() return 0 end
    M.GetMemoryUse = function() return 0 end
    M.GetTotalMemoryUse = function() return 0 end
    M.GetResourceFileName = function(c, path) return normPath(path) end
    M.GetResourceDirs = function() return {} end
    M.AddResourceDir = function() return true end
    M.SetReturnFailedResources = function() end
    M.PrecacheResources = function() end
    ResourceCache.getters.autoReloadResources = function() return false end
    ResourceCache.setters.autoReloadResources = function() end
end

-- 纹理对象确保在宿主有句柄（Texture2D:new() 未 SetSize 的也给一个空句柄）
function Lib.ensureTexture(t)
    if not t._hid then t._hid = H.texNew(t._w or 1, t._h or 1, t._usage or TEXTURE_STATIC, t._levels or 0) end
    return t
end

-- 延迟回调（下一帧开头执行）
local deferred = {}
function Lib.defer(fn) deferred[#deferred + 1] = fn end
function Lib.runDeferred()
    if #deferred == 0 then return end
    local list = deferred
    deferred = {}
    for _, fn in ipairs(list) do
        local ok, err = xpcall(fn, debug.traceback)
        if not ok then require("shim.core.events").reportError(err) end
    end
end

Lib.cache = Class.new(ResourceCache, {})
Lib.Material, Lib.Model, Lib.Texture2D = Material, Model, Texture2D
return Lib
