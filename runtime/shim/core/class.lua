-- tolua++ 风格的类：方法、属性 getter/setter、单继承；实例是普通 Lua 表。
-- 属性读写走 __index/__newindex，未知字段直接存在实例上（tolua++ 的 peer 表语义）。
local Class = {}
local registry = {}
Class.registry = registry

local function readonly(name, key)
    return function() error(string.format("property '%s' of %s is read-only", key, name), 2) end
end

function Class.define(name, base)
    local C = { name = name, base = base, methods = {}, getters = {}, setters = {} }
    if base then
        setmetatable(C.methods, { __index = base.methods })
        setmetatable(C.getters, { __index = base.getters })
        setmetatable(C.setters, { __index = base.setters })
    end
    local methods, getters, setters = C.methods, C.getters, C.setters
    C.mt = {
        __name = name,
        __index = function(self, k)
            local m = methods[k]
            if m ~= nil then return m end
            local g = getters[k]
            if g ~= nil then return g(self) end
            return nil
        end,
        __newindex = function(self, k, v)
            local s = setters[k]
            if s ~= nil then return s(self, v) end
            if getters[k] ~= nil then return readonly(name, k)() end
            rawset(self, k, v)
        end,
        __tostring = function(self)
            return name .. ": " .. string.format("%p", self)
        end,
    }
    C.mt.__class = C
    methods.GetTypeName = function() return name end
    methods.GetType = function() return StringHash(name) end
    methods.GetBaseTypeName = function() return base and base.name or "" end
    getters.typeName = function() return name end
    getters.type = function() return StringHash(name) end
    registry[name] = C
    return C
end

--- 定义同名的 getX/setX 方法和 x 属性。
function Class.property(C, prop, getter, setter)
    C.getters[prop] = getter
    if setter then C.setters[prop] = setter end
end

function Class.new(C, fields)
    return setmetatable(fields or {}, C.mt)
end

function Class.isa(obj, name)
    local mt = getmetatable(obj)
    local C = mt and rawget(mt, "__class")
    while C do
        if C.name == name then return true end
        C = C.base
    end
    return false
end

function Class.nameOf(obj)
    local mt = getmetatable(obj)
    if type(mt) ~= "table" then return nil end
    local C = rawget(mt, "__class")
    if C then return C.name end
    -- 数学类型（shim.math：Color / Vector3 / Quaternion …）只在元表上带 __name
    local n = rawget(mt, "__name")
    if type(n) == "string" then return n end
    return nil
end

--- 在 _G 上放一个可调用的“类表”：Foo() / Foo:new() / Foo.new() 都能构造，静态成员挂在表上。
function Class.expose(C, ctor, statics)
    local G = statics or {}
    G.new = function(first, ...)
        if first == G then return ctor(...) end
        return ctor(first, ...)
    end
    setmetatable(G, {
        __call = function(_, ...) return ctor(...) end,
        __index = C.methods,
    })
    _G[C.name] = G
    C.global = G
    return G
end

return Class
