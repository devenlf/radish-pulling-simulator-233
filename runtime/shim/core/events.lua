-- 事件总线：照 Urho3D Object/Context 的语义。
--  * 接收者（receiver）对同一事件（同一 sender）只有一个处理函数，再次订阅即替换；
--  * 全局 SubscribeToEvent 的接收者是脚本系统本身（一个），ScriptObject 实例各自是接收者；
--  * 派发：先 sender 定向的接收者，再非定向的；各自按订阅先后；
--  * 派发过程中新增的订阅本次不触发，被取消的立即跳过。
local Variant = require("shim.core.variant")

local Events = {}

-- groups[key] = { list = { entry... }, sending = 0, dirty = false }
-- key：事件名（非定向），或 sender 对象 -> 事件名（定向）
local general = {}
local specific = setmetatable({}, { __mode = "k" })
local hashCache = {}

local function nameOf(e)
    if type(e) == "table" and e.__shname then return e.__shname end
    return e
end

local function eventHash(name)
    local h = hashCache[name]
    if not h then h = StringHash(name); hashCache[name] = h end
    return h
end

local function groupFor(sender, name, create)
    local g
    if sender ~= nil then
        local bySender = specific[sender]
        if not bySender then
            if not create then return nil end
            bySender = {}; specific[sender] = bySender
        end
        g = bySender[name]
        if not g and create then g = { list = {}, sending = 0, dirty = false }; bySender[name] = g end
    else
        g = general[name]
        if not g and create then g = { list = {}, sending = 0, dirty = false }; general[name] = g end
    end
    return g
end

local function compact(g)
    if g.sending > 0 or not g.dirty then return end
    local out = {}
    for _, e in ipairs(g.list) do if not e.removed then out[#out + 1] = e end end
    g.list = out
    g.dirty = false
end

--- 订阅。receiver：接收者对象（全局脚本用 Events.SCRIPT）；call(eventHash, eventData) 是已解析好的调用。
function Events.subscribe(receiver, sender, name, call)
    name = nameOf(name)
    local g = groupFor(sender, name, true)
    for _, e in ipairs(g.list) do
        if e.receiver == receiver and not e.removed then
            e.call = call -- 替换处理函数，保持原位置（Urho 同样保留 receiver 在组内的位置）
            return
        end
    end
    g.list[#g.list + 1] = { receiver = receiver, call = call }
    receiver.__subs = receiver.__subs or {}
    receiver.__subs[#receiver.__subs + 1] = { sender = sender, name = name }
end

local function removeFrom(g, receiver)
    if not g then return end
    for _, e in ipairs(g.list) do
        if e.receiver == receiver and not e.removed then
            e.removed = true
            g.dirty = true
        end
    end
    compact(g)
end

--- 取消订阅：sender 为 nil 时只取消非定向订阅（Urho UnsubscribeFromEvent(eventType)）。
function Events.unsubscribe(receiver, sender, name)
    name = nameOf(name)
    removeFrom(groupFor(sender, name, false), receiver)
end

--- 取消接收者对某 sender 的全部订阅。
function Events.unsubscribeSender(receiver, sender)
    local bySender = specific[sender]
    if not bySender then return end
    for _, g in pairs(bySender) do removeFrom(g, receiver) end
end

function Events.unsubscribeAll(receiver)
    for _, g in pairs(general) do removeFrom(g, receiver) end
    for _, bySender in pairs(specific) do
        for _, g in pairs(bySender) do removeFrom(g, receiver) end
    end
    receiver.__subs = nil
end

function Events.hasSubscribed(receiver, sender, name)
    local g = groupFor(sender, nameOf(name), false)
    if not g then return false end
    for _, e in ipairs(g.list) do
        if e.receiver == receiver and not e.removed then return true end
    end
    return false
end

local function dispatch(g, hash, data)
    if not g then return end
    g.sending = g.sending + 1
    local list = g.list
    local n = #list
    for i = 1, n do
        local e = list[i]
        if not e.removed then
            local ok, err = xpcall(e.call, debug.traceback, hash, data)
            if not ok then
                Events.reportError(err)
            end
        end
    end
    g.sending = g.sending - 1
    compact(g)
end

--- 发送事件。data 可以是 VariantMap、普通 Lua 表（会转成 VariantMap）或 nil。
function Events.send(sender, name, data)
    name = nameOf(name)
    local gs = sender ~= nil and groupFor(sender, name, false) or nil
    local gg = general[name]
    if not gs and not gg then return data end
    if data == nil then
        data = VariantMap()
    elseif getmetatable(data) == nil then
        data = Variant.fromTable(data)
    end
    local hash = eventHash(name)
    if gs then dispatch(gs, hash, data) end
    if gg then dispatch(gg, hash, data) end
    return data
end

--- 是否有人订阅（引擎热路径用来跳过构造 eventData）。
function Events.hasReceivers(sender, name)
    local g = general[name]
    if g and #g.list > 0 then return true end
    if sender ~= nil then
        g = groupFor(sender, name, false)
        if g and #g.list > 0 then return true end
    end
    return false
end

--- sender 被销毁时清掉定向订阅。
function Events.forgetSender(sender)
    specific[sender] = nil
end

Events.errorCount = 0
function Events.reportError(err)
    Events.errorCount = Events.errorCount + 1
    -- Urho 的 Lua 事件处理出错只打日志，不中断其他接收者。
    if log and log.Write then
        log:Write(LOG_ERROR, tostring(err))
    else
        print("[Lua error] " .. tostring(err))
    end
end

------------------------------------------------------------------------ 处理函数解析
-- 解析 "Name" / "Class:Method" / "Class.Method" / 函数
local function resolveFunction(handler)
    if type(handler) == "function" then return handler, false end
    if type(handler) ~= "string" then return nil end
    local cls, method = handler:match("^([%w_%.]+):([%w_]+)$")
    if cls then
        local t = _G
        for part in cls:gmatch("[^%.]+") do t = t and t[part] end
        local f = t and t[method]
        return f, true
    end
    local t = _G
    for part in handler:gmatch("[^%.]+") do
        if type(t) ~= "table" then return nil end
        t = t[part]
    end
    if type(t) == "function" then return t, false end
    return nil
end
Events.resolveFunction = resolveFunction

-- 全局脚本接收者（LuaScript 的 eventInvoker）
Events.SCRIPT = { __name = "LuaScript" }

local function globalCall(fn)
    return function(hash, data) return fn(hash, data) end
end

--- 全局 SubscribeToEvent([sender,] eventName, handler)
local function parseArgs(a, b, c)
    if c ~= nil then return a, b, c end
    return nil, a, b
end

function Events.installGlobals()
    function SubscribeToEvent(a, b, c)
        local sender, name, handler = parseArgs(a, b, c)
        local fn, isMethod = resolveFunction(handler)
        if not fn then
            Events.reportError("SubscribeToEvent: handler not found: " .. tostring(handler))
            return
        end
        if isMethod then
            -- "Class:Method" 订阅到全局：以类表为 self 调用
            local clsName = handler:match("^([%w_%.]+):")
            local selfObj = _G[clsName]
            Events.subscribe(Events.SCRIPT, sender, name, function(h, d) return fn(selfObj, h, d) end)
        else
            Events.subscribe(Events.SCRIPT, sender, name, globalCall(fn))
        end
    end
    function UnsubscribeFromEvent(a, b)
        if b ~= nil then
            Events.unsubscribe(Events.SCRIPT, a, b)
        elseif type(a) == "string" or (type(a) == "table" and a.__shname) then
            Events.unsubscribe(Events.SCRIPT, nil, a)
        else
            Events.unsubscribeSender(Events.SCRIPT, a)
        end
    end
    function UnsubscribeFromAllEvents() Events.unsubscribeAll(Events.SCRIPT) end
    function UnsubscribeFromAllEventsExcept(except)
        -- 很少用：保留列出的事件
        local keep = {}
        for _, n in ipairs(except or {}) do keep[nameOf(n)] = true end
        for name, g in pairs(general) do
            if not keep[name] then removeFrom(g, Events.SCRIPT) end
        end
    end
    function HasSubscribedToEvent(a, b)
        if b ~= nil then return Events.hasSubscribed(Events.SCRIPT, a, b) end
        return Events.hasSubscribed(Events.SCRIPT, nil, a)
    end
    function SendEvent(name, data) Events.send(nil, name, data) end
    function GetEventSender() return Events.currentSender end
end

--- ScriptObject 实例的订阅：处理函数以实例为 self。
function Events.instanceSubscribe(instance, a, b, c)
    local sender, name, handler = parseArgs(a, b, c)
    local fn
    if type(handler) == "function" then
        fn = handler
    elseif type(handler) == "string" then
        local method = handler:match(":([%w_]+)$")
        if method then
            fn = instance[method]
            if type(fn) ~= "function" then fn = resolveFunction(handler) end
        else
            fn = instance[handler]
            if type(fn) ~= "function" then fn = resolveFunction(handler) end
        end
    end
    if not fn then
        Events.reportError("ScriptObject:SubscribeToEvent: handler not found: " .. tostring(handler))
        return
    end
    Events.subscribe(instance, sender, name, function(h, d) return fn(instance, h, d) end)
end

return Events
