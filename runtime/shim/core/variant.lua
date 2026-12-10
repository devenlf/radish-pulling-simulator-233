-- Variant / VariantMap / StringHash：只做游戏和 urhox-libs 用到的语义。
local Class = require("shim.core.class")

local function trunc(x)
    if x >= 0 then return math.floor(x) else return math.ceil(x) end
end

---------------------------------------------------------------- StringHash
local StringHashC = Class.define("StringHash")
local function sdbm(s)
    local h = 0
    s = string.lower(s)
    for i = 1, #s do
        h = (string.byte(s, i) + (h << 6) + (h << 16) - h) & 0xffffffff
    end
    return h
end
local hashCache = setmetatable({}, { __mode = "v" })
local function newHash(s)
    if type(s) == "table" and s.__shname then return s end
    s = s or ""
    local h = hashCache[s]
    if h then return h end
    h = Class.new(StringHashC, { __shname = s, __shvalue = sdbm(s) })
    hashCache[s] = h
    return h
end
StringHashC.getters.value = function(self) return self.__shvalue end
StringHashC.methods.Value = function(self) return self.__shvalue end
StringHashC.methods.ToString = function(self) return string.format("%08X", self.__shvalue) end
StringHashC.methods.Reverse = function(self) return self.__shname end
StringHashC.mt.__eq = function(a, b) return a.__shvalue == b.__shvalue end
StringHashC.mt.__tostring = function(self) return self.__shname end
Class.expose(StringHashC, newHash)

---------------------------------------------------------------- Variant
local VariantC = Class.define("Variant")
local VAR = {
    none = "None", int = "Int", bool = "Bool", float = "Float", string = "String",
    table = "VariantMap", object = "Ptr",
}

local function newVariant(v, hint)
    return Class.new(VariantC, { __v = v, __hint = hint })
end

local function typeNameOf(var)
    local v = var.__v
    if var.__hint then return var.__hint end
    local t = type(v)
    if v == nil then return "None" end
    if t == "number" then return math.type(v) == "integer" and "Int" or "Float" end
    if t == "boolean" then return "Bool" end
    if t == "string" then return "String" end
    if t == "table" then
        local name = Class.nameOf(v)
        if name then
            if name == "VariantMap" then return "VariantMap" end
            if name == "Vector2" or name == "Vector3" or name == "Vector4" or name == "Quaternion"
                or name == "Color" or name == "IntVector2" or name == "IntRect" or name == "Matrix3x4" then
                return name
            end
            return "Ptr"
        end
        local mt = getmetatable(v)
        if mt and mt.__name then return mt.__name end
        return "VariantVector"
    end
    return "VoidPtr"
end
VariantC.methods.GetTypeName = typeNameOf
VariantC.methods.IsEmpty = function(self) return self.__v == nil end
VariantC.methods.GetInt = function(self)
    local v = self.__v
    if type(v) == "number" then return trunc(v) end
    if type(v) == "boolean" then return v and 1 or 0 end
    return 0
end
VariantC.methods.GetUInt = VariantC.methods.GetInt
VariantC.methods.GetInt64 = VariantC.methods.GetInt
VariantC.methods.GetUInt64 = VariantC.methods.GetInt
VariantC.methods.GetFloat = function(self)
    local v = self.__v
    if type(v) == "number" then return v + 0.0 end
    if type(v) == "boolean" then return v and 1.0 or 0.0 end
    return 0.0
end
VariantC.methods.GetDouble = VariantC.methods.GetFloat
VariantC.methods.GetBool = function(self)
    local v = self.__v
    if type(v) == "boolean" then return v end
    if type(v) == "number" then return v ~= 0 end
    return false
end
VariantC.methods.GetString = function(self)
    local v = self.__v
    if type(v) == "string" then return v end
    return ""
end
local function getAs(kind, default)
    return function(self)
        local v = self.__v
        if type(v) == "table" and Class.nameOf(v) == kind then return v end
        return default()
    end
end
VariantC.methods.GetVector2 = getAs("Vector2", function() return Vector2(0, 0) end)
VariantC.methods.GetVector3 = getAs("Vector3", function() return Vector3(0, 0, 0) end)
VariantC.methods.GetVector4 = getAs("Vector4", function() return Vector4(0, 0, 0, 0) end)
VariantC.methods.GetQuaternion = getAs("Quaternion", function() return Quaternion(1, 0, 0, 0) end)
VariantC.methods.GetColor = getAs("Color", function() return Color(0, 0, 0, 0) end)
VariantC.methods.GetIntVector2 = getAs("IntVector2", function() return IntVector2(0, 0) end)
VariantC.methods.GetVariantMap = function(self)
    local v = self.__v
    if type(v) == "table" and Class.nameOf(v) == "VariantMap" then return v end
    return VariantMap()
end
VariantC.methods.GetPtr = function(self) local v = self.__v; if type(v) == "table" then return v end return nil end
VariantC.methods.GetVoidPtr = VariantC.methods.GetPtr
VariantC.methods.GetBuffer = function(self) return self.__v end
VariantC.methods.GetStringVector = function(self) return type(self.__v) == "table" and self.__v or {} end
VariantC.methods.GetVariantVector = VariantC.methods.GetStringVector
VariantC.methods.Get = function(self) return self.__v end
VariantC.methods.ToString = function(self)
    local v = self.__v
    if v == nil then return "" end
    if type(v) == "boolean" then return v and "true" or "false" end
    return tostring(v)
end
VariantC.mt.__eq = function(a, b) return a.__v == b.__v end
VariantC.mt.__tostring = function(self) return VariantC.methods.ToString(self) end

local function toVariant(v)
    if type(v) == "table" and Class.nameOf(v) == "Variant" then return v end
    return newVariant(v)
end
local function variantCtor(v, b)
    if v == nil then return newVariant(nil) end
    if type(v) == "table" and Class.nameOf(v) == "Variant" then return newVariant(v.__v, v.__hint) end
    -- Variant(type, value) 形式：Variant("Int", "3") 这类用法在游戏里不存在，这里只兼容单参数。
    return newVariant(v)
end
Class.expose(VariantC, variantCtor)
Variant.EMPTY = newVariant(nil)

---------------------------------------------------------------- VariantMap
local VariantMapC = Class.define("VariantMap")
local mapMethods = VariantMapC.methods
local function keyOf(k)
    if type(k) == "table" and k.__shname then return k.__shname end
    return k
end
VariantMapC.mt.__index = function(self, k)
    local m = mapMethods[k]
    if m ~= nil then return m end
    local store = rawget(self, "__store")
    local v = store[keyOf(k)]
    if v == nil then return newVariant(nil) end
    return v
end
VariantMapC.mt.__newindex = function(self, k, v)
    rawget(self, "__store")[keyOf(k)] = toVariant(v)
end
local function newMap() return Class.new(VariantMapC, { __store = {} }) end
local function rawGet(self, key) return rawget(self, "__store")[keyOf(key)] end
for _, name in ipairs({ "Int", "UInt", "Int64", "UInt64", "Float", "Double", "Bool", "String",
    "Vector2", "Vector3", "Vector4", "Quaternion", "Color", "IntVector2", "VariantMap", "Ptr", "VoidPtr", "Buffer" }) do
    local getter = VariantC.methods["Get" .. name]
    mapMethods["Get" .. name] = function(self, key, ...)
        local v = rawGet(self, key)
        if v == nil then v = Variant.EMPTY end
        return getter(v, ...)
    end
    mapMethods["Set" .. name] = function(self, key, value)
        rawget(self, "__store")[keyOf(key)] = newVariant(value)
    end
end
mapMethods.Contains = function(self, key) return rawGet(self, key) ~= nil end
mapMethods.Has = mapMethods.Contains
mapMethods.Erase = function(self, key) rawget(self, "__store")[keyOf(key)] = nil end
mapMethods.Clear = function(self) rawset(self, "__store", {}) end
mapMethods.Size = function(self) local n = 0 for _ in pairs(rawget(self, "__store")) do n = n + 1 end return n end
mapMethods.Keys = function(self)
    local keys = {}
    for k in pairs(rawget(self, "__store")) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
end
mapMethods.GetKeys = mapMethods.Keys
mapMethods.Get = function(self, key) return rawGet(self, key) or Variant.EMPTY end
mapMethods.Set = function(self, key, value) rawget(self, "__store")[keyOf(key)] = toVariant(value) end
Class.expose(VariantMapC, newMap)

--- 引擎内部：用 Lua 表快速构造事件数据（值原样包成 Variant）。
local function fromTable(t)
    local m = newMap()
    local store = rawget(m, "__store")
    for k, v in pairs(t) do store[k] = newVariant(v) end
    return m
end

return { toVariant = toVariant, newVariant = newVariant, fromTable = fromTable, StringHash = newHash, trunc = trunc }
