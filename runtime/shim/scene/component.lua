-- Component 基类、组件工厂、ScriptObject（LuaScriptInstance）。
local Class = require("shim.core.class")
local Events = require("shim.core.events")
local NodeLib = require("shim.scene.node")

local Component = Class.define("Component")
local M, G, S = Component.methods, Component.getters, Component.setters

local Lib = { Component = Component, classes = {} }

G.node = function(c) return c._node end
M.GetNode = G.node
G.scene = function(c) local n = c._node; return n and n._scene or nil end
M.GetScene = G.scene
G.enabled = function(c) return c._enabled end
M.IsEnabled = G.enabled
G.enabledEffective = function(c) local n = c._node; return c._enabled and n ~= nil and n._enabled end
M.IsEnabledEffective = G.enabledEffective
S.enabled = function(c, v)
    v = v and true or false
    if v == c._enabled then return end
    c._enabled = v
    if c._onEnabledChanged then c:_onEnabledChanged() end
end
M.SetEnabled = S.enabled
G.ID = function(c) return c._id or 0 end
M.GetID = G.ID
G.temporary = function() return false end
M.Remove = function(c) local n = c._node; if n then n:RemoveComponent(c) end end
M.GetComponent = function(c, t, recursive) local n = c._node; return n and n:GetComponent(t, recursive) end
M.GetComponents = function(c, t, recursive) local n = c._node; return n and n:GetComponents(t, recursive) or {} end
M.DrawDebugGeometry = function() end
M.MarkNetworkUpdate = function() end
M.SetAttribute = function(c, name, value)
    local f = c._attr and c._attr[name]
    if f then f(c, value) return true end
    return false
end
M.GetAttribute = function(c, name) return nil end
M.SendEvent = function(c, name, data) Events.send(c, name, data) end
M.Dispose = function(c) M.Remove(c) end
M.SetTemporary = function() end

--- 定义组件类型。base 默认 Component。
function Lib.define(name, base)
    local C = Class.define(name, base or Component)
    C.attr = setmetatable({}, { __index = (base or Component).attr })
    Lib.classes[name] = C
    return C
end
Component.attr = {}

function Lib.construct(C, init)
    local c = Class.new(C, {})
    c._typeName = C.name
    c._enabled = true
    c._attr = C.attr
    if init then init(c) end
    return c
end

local ctors = {}
--- 注册构造函数：ctor() 返回新组件实例
function Lib.register(name, ctor) ctors[name] = ctor end

local warned = {}
local Factory = {}
function Factory.create(typeName)
    local ctor = ctors[typeName]
    if ctor then return ctor() end
    -- 未实现的组件：建一个宽松的占位组件（读写任意字段不报错），只告警一次。
    local C = Lib.classes[typeName]
    if not C then
        C = Lib.define(typeName)
    end
    if not warned[typeName] then
        warned[typeName] = true
        print("[shim] component '" .. tostring(typeName) .. "' is a placeholder")
    end
    return Lib.construct(C)
end
Lib.Factory = Factory
NodeLib.setFactory(Factory)

------------------------------------------------------------------------ ScriptObject
-- Urho 的 LuaScriptInstance：ScriptObject() 返回一个类表；node:CreateScriptObject("类名") 建实例。
LuaScriptObject = {}
LuaScriptObject.__index = LuaScriptObject
function LuaScriptObject:SubscribeToEvent(a, b, c) Events.instanceSubscribe(self, a, b, c) end
function LuaScriptObject:UnsubscribeFromEvent(a, b)
    if b ~= nil then
        Events.unsubscribe(self, a, b)
    elseif type(a) == "string" or (type(a) == "table" and a.__shname) then
        Events.unsubscribe(self, nil, a)
    else
        Events.unsubscribeSender(self, a)
    end
end
function LuaScriptObject:UnsubscribeFromAllEvents() Events.unsubscribeAll(self) end
function LuaScriptObject:HasSubscribedToEvent(a, b)
    if b ~= nil then return Events.hasSubscribed(self, a, b) end
    return Events.hasSubscribed(self, nil, a)
end
function LuaScriptObject:SendEvent(name, data) Events.send(self, name, data) end
function LuaScriptObject:GetNode() return self.node end

function ScriptObject()
    local cls = {}
    cls.__index = cls
    return setmetatable(cls, { __index = LuaScriptObject })
end

local LuaScriptInstance = Lib.define("LuaScriptInstance")
local SM = LuaScriptInstance.methods
SM.GetScriptObject = function(c) return c._object end
SM.GetScriptObjectType = function(c) return c._className end
LuaScriptInstance.getters.scriptObject = SM.GetScriptObject
LuaScriptInstance.getters.scriptObjectType = SM.GetScriptObjectType
function LuaScriptInstance.methods._onRemove(c)
    local o = c._object
    if o then
        if type(o.Stop) == "function" then pcall(o.Stop, o) end
        Events.unsubscribeAll(o)
    end
end

local SceneUpdateHook = {}
local function autoSubscribe(inst, obj)
    -- 定义了 Update/PostUpdate 的脚本对象，节点在场景里时自动收场景更新
    local node = obj.node
    local scene = node and node._scene
    if not scene then return end
    if type(obj.Update) == "function" then
        Events.subscribe(obj, scene, "SceneUpdate", function(_, d) obj:Update(d:GetFloat("TimeStep")) end)
    end
    if type(obj.PostUpdate) == "function" then
        Events.subscribe(obj, scene, "ScenePostUpdate", function(_, d) obj:PostUpdate(d:GetFloat("TimeStep")) end)
    end
end

local NodeM = NodeLib.Node.methods
NodeM.CreateScriptObject = function(n, className, extra)
    if extra ~= nil then className = extra end -- CreateScriptObject(scriptFile, className)
    local cls = _G[className]
    if className == "LuaScriptObject" then cls = LuaScriptObject end
    if type(cls) ~= "table" then
        Events.reportError("CreateScriptObject: class not found: " .. tostring(className))
        return nil
    end
    local inst = Lib.construct(LuaScriptInstance)
    n._components[#n._components + 1] = inst
    inst._node = n
    local obj = setmetatable({}, { __index = cls })
    obj.node = n
    obj.instance = inst
    inst._object = obj
    inst._className = className
    if type(obj.Start) == "function" then obj:Start() end
    autoSubscribe(inst, obj)
    return obj
end
NodeM.GetScriptObject = function(n, className)
    for _, c in ipairs(n._components) do
        if c._typeName == "LuaScriptInstance" and (className == nil or c._className == className) then
            return c._object
        end
    end
    return nil
end

Lib.register("LuaScriptInstance", function() return Lib.construct(LuaScriptInstance) end)

return Lib
