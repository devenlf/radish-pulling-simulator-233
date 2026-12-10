-- Input 子系统 + Controls + TouchState。宿主把浏览器事件排进队列，帧开头按 Urho Input::Update 的顺序处理。
local Class = require("shim.core.class")
local Events = require("shim.core.events")
local H = __host

local Lib = {}

------------------------------------------------------------------------ TouchState
local TouchState = Class.define("TouchState")
do
    local G = TouchState.getters
    G.touchID = function(t) return t._id end
    G.position = function(t) return IntVector2(t._x, t._y) end
    G.lastPosition = function(t) return IntVector2(t._lx, t._ly) end
    G.delta = function(t) return IntVector2(t._dx, t._dy) end
    G.pressure = function(t) return t._pressure end
    G.touchedElement = function() return nil end
    TouchState.methods.GetTouchedElement = G.touchedElement
end

------------------------------------------------------------------------ Controls
local Controls = Class.define("Controls")
do
    local M, G, S = Controls.methods, Controls.getters, Controls.setters
    M.Set = function(c, buttons, down)
        if down == nil then down = true end
        if down then c._buttons = c._buttons | buttons else c._buttons = c._buttons & ~buttons end
    end
    M.IsDown = function(c, button) return (c._buttons & button) ~= 0 end
    M.IsPressed = function(c, button, prev) return (c._buttons & button) ~= 0 and (prev._buttons & button) == 0 end
    M.Reset = function(c) c._buttons, c._yaw, c._pitch = 0, 0, 0; c._extra = VariantMap() end
    G.buttons = function(c) return c._buttons end
    S.buttons = function(c, v) c._buttons = v end
    G.yaw = function(c) return c._yaw end
    S.yaw = function(c, v) c._yaw = v end
    G.pitch = function(c) return c._pitch end
    S.pitch = function(c, v) c._pitch = v end
    G.extraData = function(c) return c._extra end
    S.extraData = function(c, v) c._extra = v end
end
Class.expose(Controls, function()
    return Class.new(Controls, { _buttons = 0, _yaw = 0, _pitch = 0, _extra = VariantMap() })
end)

------------------------------------------------------------------------ Input
local Input = Class.define("Input")
local st = {
    keyDown = {}, keyPress = {}, scanDown = {}, scanPress = {},
    mouseDown = 0, mousePress = 0, mx = 0, my = 0, mdx = 0, mdy = 0, wheel = 0,
    touches = {}, touchOrder = {},
    focus = true, minimized = false,
    mouseMode = MM_ABSOLUTE, mouseVisible = true, mouseLocked = false,
    qualifiers = 0, touchEmulation = false, screenKeyboard = false,
}
Lib.state = st

local QUAL = { [KEY_LSHIFT] = QUAL_SHIFT, [KEY_RSHIFT] = QUAL_SHIFT, [KEY_LCTRL] = QUAL_CTRL, [KEY_RCTRL] = QUAL_CTRL,
    [KEY_LALT] = QUAL_ALT, [KEY_RALT] = QUAL_ALT }

do
    local M, G, S = Input.methods, Input.getters, Input.setters
    M.GetKeyDown = function(_, key) return st.keyDown[key] == true end
    M.GetKeyPress = function(_, key) return st.keyPress[key] == true end
    M.GetScancodeDown = function(_, sc) return st.scanDown[sc] == true end
    M.GetScancodePress = function(_, sc) return st.scanPress[sc] == true end
    M.GetMouseButtonDown = function(_, b) return (st.mouseDown & b) ~= 0 end
    M.GetMouseButtonPress = function(_, b) return (st.mousePress & b) ~= 0 end
    M.GetQualifierDown = function(_, q) return (st.qualifiers & q) ~= 0 end
    M.GetQualifierPress = function() return false end
    M.GetQualifiers = function() return st.qualifiers end
    G.qualifiers = M.GetQualifiers
    M.GetMousePosition = function() return IntVector2(st.mx, st.my) end
    G.mousePosition = M.GetMousePosition
    M.GetMouseMove = function() return IntVector2(st.mdx, st.mdy) end
    G.mouseMove = M.GetMouseMove
    M.GetMouseMoveX = function() return st.mdx end
    M.GetMouseMoveY = function() return st.mdy end
    G.mouseMoveX = M.GetMouseMoveX
    G.mouseMoveY = M.GetMouseMoveY
    M.GetMouseMoveWheel = function() return st.wheel end
    G.mouseMoveWheel = M.GetMouseMoveWheel
    M.GetNumTouches = function() return #st.touchOrder end
    G.numTouches = M.GetNumTouches
    M.GetTouch = function(_, index)
        local id = st.touchOrder[index + 1]
        return id ~= nil and st.touches[id] or nil
    end
    M.GetTouchById = function(_, id) return st.touches[id] end
    M.HasFocus = function() return st.focus end
    G.focus = M.HasFocus
    M.IsMinimized = function() return st.minimized end
    G.minimized = M.IsMinimized
    M.GetMouseMode = function() return st.mouseMode end
    M.SetMouseMode = function(_, mode, suppressEvent)
        if mode == st.mouseMode then return end
        local prev = st.mouseMode
        st.mouseMode = mode
        st.mouseLocked = (mode == MM_RELATIVE)
        H.inputMouseMode(mode)
        if mode == MM_RELATIVE then st.mouseVisible = false; H.inputMouseVisible(false) end
        if not suppressEvent then
            local d = VariantMap()
            d:SetInt("Mode", mode)
            d:SetBool("MouseLocked", st.mouseLocked)
            Events.send(nil, "MouseModeChanged", d)
        end
    end
    G.mouseMode = M.GetMouseMode
    S.mouseMode = function(i, v) M.SetMouseMode(i, v) end
    M.IsMouseVisible = function() return st.mouseVisible end
    M.SetMouseVisible = function(_, v)
        v = v and true or false
        if st.mouseMode == MM_RELATIVE then v = false end
        if v == st.mouseVisible then return end
        st.mouseVisible = v
        H.inputMouseVisible(v)
        local d = VariantMap(); d:SetBool("Visible", v)
        Events.send(nil, "MouseVisibleChanged", d)
    end
    G.mouseVisible = M.IsMouseVisible
    S.mouseVisible = M.SetMouseVisible
    M.IsMouseLocked = function() return st.mouseLocked end
    G.mouseLocked = M.IsMouseLocked
    M.IsMouseGrabbed = function() return false end
    M.SetMouseGrabbed = function() end
    G.mouseGrabbed = M.IsMouseGrabbed
    S.mouseGrabbed = function() end
    M.GetTouchEmulation = function() return st.touchEmulation end
    M.SetTouchEmulation = function(_, v) st.touchEmulation = v and true or false end
    G.touchEmulation = M.GetTouchEmulation
    S.touchEmulation = M.SetTouchEmulation
    M.GetNumJoysticks = function() return 0 end
    G.numJoysticks = M.GetNumJoysticks
    M.GetJoystick = function() return nil end
    M.GetJoystickByIndex = function() return nil end
    M.GetJoystickByName = function() return nil end
    M.AddScreenJoystick = function() return -1 end
    M.RemoveScreenJoystick = function() return false end
    M.SetScreenJoystickVisible = function() end
    M.IsScreenJoystickVisible = function() return false end
    M.SetScreenKeyboardVisible = function(_, v) st.screenKeyboard = v and true or false; H.inputScreenKeyboard(st.screenKeyboard) end
    M.IsScreenKeyboardVisible = function() return st.screenKeyboard end
    G.screenKeyboardVisible = M.IsScreenKeyboardVisible
    S.screenKeyboardVisible = M.SetScreenKeyboardVisible
    M.GetScreenKeyboardSupport = function() return H.inputHasTouch() == true end
    G.screenKeyboardSupport = M.GetScreenKeyboardSupport
    M.GetTouchSupport = function() return H.inputHasTouch() == true end
    M.EnableAccelerometer = function() return false end
    M.DisableAccelerometer = function() end
    M.GetKeyFromName = function(_, name) return _G["KEY_" .. tostring(name):upper()] or 0 end
    M.GetKeyFromScancode = function(_, sc) return sc end
    M.GetScancodeFromKey = function(_, key) return key end
    M.GetKeyName = function(_, key)
        if key >= 32 and key < 127 then return string.char(key):upper() end
        return ""
    end
    M.SetToggleFullscreen = function() end
    M.SetMouseGrabbed = function() end
    M.CenterMousePosition = function() end
    M.SetMousePosition = function(_, p) st.mx, st.my = p.x, p.y end
    M.IsMouseInWindow = function() return true end
    M.GetInputScale = function() return Vector2(1, 1) end
    M.RecordGesture = function() return false end
    M.SetEnabled = function() end
end
Lib.input = Class.new(Input, {})

------------------------------------------------------------------------ 帧处理
-- Urho Input::Update：先清每帧状态，再处理排队的系统事件
function Lib.beginFrame()
    st.keyPress, st.scanPress = {}, {}
    st.mousePress, st.mdx, st.mdy, st.wheel = 0, 0, 0, 0
    for _, id in ipairs(st.touchOrder) do
        local t = st.touches[id]
        t._lx, t._ly, t._dx, t._dy = t._x, t._y, 0, 0
    end
end

local function send(name, fields)
    local d = VariantMap()
    for k, v in pairs(fields) do
        if type(v) == "number" then
            if math.type(v) == "integer" then d:SetInt(k, v) else d:SetFloat(k, v) end
        elseif type(v) == "boolean" then d:SetBool(k, v)
        else d:SetString(k, tostring(v)) end
    end
    Events.send(nil, name, d)
end

local toint = math.tointeger
local function I(v) return toint(v) or math.floor(v) end

-- 宿主调用：__shim.input(kind, a, b, c, d, e)
function Lib.event(kind, a, b, c, d, e)
    if kind == "touchstart" then
        local id, x, y, p = I(a), I(b), I(c), d or 1.0
        local t = Class.new(TouchState, { _id = id, _x = x, _y = y, _lx = x, _ly = y, _dx = 0, _dy = 0, _pressure = p })
        if not st.touches[id] then st.touchOrder[#st.touchOrder + 1] = id end
        st.touches[id] = t
        send("TouchBegin", { TouchID = id, X = x, Y = y, Pressure = p + 0.0 })
    elseif kind == "touchmove" then
        local id, x, y, p = I(a), I(b), I(c), d or 1.0
        local t = st.touches[id]
        if not t then return end
        local dx, dy = x - t._x, y - t._y
        t._dx, t._dy = t._dx + dx, t._dy + dy
        t._x, t._y, t._pressure = x, y, p
        send("TouchMove", { TouchID = id, X = x, Y = y, DX = dx, DY = dy, Pressure = p + 0.0 })
    elseif kind == "touchend" then
        local id, x, y = I(a), I(b), I(c)
        local t = st.touches[id]
        if not t then return end
        t._x, t._y = x, y
        st.touches[id] = nil
        for i, v in ipairs(st.touchOrder) do if v == id then table.remove(st.touchOrder, i) break end end
        send("TouchEnd", { TouchID = id, X = x, Y = y })
    elseif kind == "mousedown" then
        local button, x, y = I(a), I(b), I(c)
        st.mx, st.my = x, y
        st.mouseDown = st.mouseDown | button
        st.mousePress = st.mousePress | button
        send("MouseButtonDown", { Button = button, Buttons = st.mouseDown, Qualifiers = st.qualifiers, Clicks = 1, X = x, Y = y })
    elseif kind == "mouseup" then
        local button, x, y = I(a), I(b), I(c)
        st.mx, st.my = x, y
        st.mouseDown = st.mouseDown & ~button
        send("MouseButtonUp", { Button = button, Buttons = st.mouseDown, Qualifiers = st.qualifiers, X = x, Y = y })
    elseif kind == "mousemove" then
        local x, y, dx, dy = I(a), I(b), I(c), I(d)
        st.mdx, st.mdy = st.mdx + dx, st.mdy + dy
        if st.mouseMode ~= MM_RELATIVE then st.mx, st.my = x, y end
        send("MouseMove", { X = st.mx, Y = st.my, DX = dx, DY = dy, Buttons = st.mouseDown, Qualifiers = st.qualifiers })
    elseif kind == "wheel" then
        local w = I(a)
        st.wheel = st.wheel + w
        send("MouseWheel", { Wheel = w, Buttons = st.mouseDown, Qualifiers = st.qualifiers })
    elseif kind == "keydown" then
        local key, sc, rep = I(a), I(b or 0), c == true
        if QUAL[key] then st.qualifiers = st.qualifiers | QUAL[key] end
        if not st.keyDown[key] then st.keyPress[key] = true end
        st.keyDown[key] = true
        st.scanDown[sc] = true; st.scanPress[sc] = true
        send("KeyDown", { Key = key, Scancode = sc, Buttons = st.mouseDown, Qualifiers = st.qualifiers, Repeat = rep })
    elseif kind == "keyup" then
        local key, sc = I(a), I(b or 0)
        if QUAL[key] then st.qualifiers = st.qualifiers & ~QUAL[key] end
        st.keyDown[key] = nil
        st.scanDown[sc] = nil
        send("KeyUp", { Key = key, Scancode = sc, Buttons = st.mouseDown, Qualifiers = st.qualifiers })
    elseif kind == "text" then
        send("TextInput", { Text = tostring(a) })
    elseif kind == "focus" then
        local focus, minimized = a == true, b == true
        if focus == st.focus and minimized == st.minimized then return end
        st.focus, st.minimized = focus, minimized
        if not focus then
            -- Urho：失去焦点时释放按键/鼠标/触摸
            st.keyDown, st.scanDown, st.mouseDown, st.qualifiers = {}, {}, 0, 0
            for _, id in ipairs(st.touchOrder) do
                local t = st.touches[id]
                send("TouchEnd", { TouchID = id, X = t._x, Y = t._y })
            end
            st.touches, st.touchOrder = {}, {}
        end
        send("InputFocus", { Focus = focus, Minimized = minimized })
    elseif kind == "resize" then
        send("ScreenMode", { Width = I(a), Height = I(b), Fullscreen = true, Borderless = false, Resizable = true, HighDPI = true, Monitor = 0, RefreshRate = 60 })
    end
end

return Lib
