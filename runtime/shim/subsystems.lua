-- graphics / time / log / engine / ui / console / debugHud / audio(+SoundSource)
local Class = require("shim.core.class")
local Events = require("shim.core.events")
local CompLib = require("shim.scene.component")
local H = __host

local Lib = {}

------------------------------------------------------------------------ Graphics
local Graphics = Class.define("Graphics")
local gstate = { w = 1280, h = 720, dpr = 1, title = "" }
Lib.gstate = gstate
do
    local M, G, S = Graphics.methods, Graphics.getters, Graphics.setters
    M.GetWidth = function() return gstate.w end
    M.GetHeight = function() return gstate.h end
    G.width = M.GetWidth
    G.height = M.GetHeight
    M.GetSize = function() return IntVector2(gstate.w, gstate.h) end
    G.size = M.GetSize
    M.GetDPR = function() return gstate.dpr end
    G.dpr = M.GetDPR
    M.GetDisplayDPI = function() return Vector3(96 * gstate.dpr, 96 * gstate.dpr, 96 * gstate.dpr) end
    M.GetRGBAFormat = function() return 0x8058 end
    M.GetRGBFormat = function() return 0x8051 end
    M.GetAlphaFormat = function() return 0x1906 end
    M.GetLuminanceFormat = function() return 0x1909 end
    M.GetFloat32Format = function() return 0x8814 end
    M.GetFloat16Format = function() return 0x881A end
    M.GetDepthStencilFormat = function() return 0x88F0 end
    M.GetFormat = function() return 0x8058 end
    G.windowTitle = function() return gstate.title end
    S.windowTitle = function(_, v) gstate.title = tostring(v); H.gfxTitle(gstate.title) end
    M.SetWindowTitle = S.windowTitle
    M.SetWindowIcon = function() end
    M.SetMode = function() return true end
    M.SetDefaultTextureFilterMode = function() end
    M.SetDefaultTextureAnisotropy = function() end
    M.SetSRGB = function() end
    M.GetSRGB = function() return false end
    G.sRGB = M.GetSRGB
    S.sRGB = function() end
    G.fullscreen = function() return true end
    S.fullscreen = function() end
    G.transparent = function() return false end
    S.transparent = function() end
    G.borderless = function() return true end
    G.resizable = function() return true end
    G.vsync = function() return true end
    G.tripleBuffer = function() return false end
    G.multiSample = function() return 1 end
    G.apiName = function() return "WebGL" end
    M.GetApiName = G.apiName
    M.IsInitialized = function() return true end
    M.IsDeviceLost = function() return false end
    M.GetNumPrimitives = function() return 0 end
    M.GetNumBatches = function() return 0 end
    M.TakeScreenShot = function(_, image) return false end
    M.ToggleFullscreen = function() return true end
    M.Maximize = function() end
    M.Minimize = function() end
    M.Raise = function() end
    M.GetMonitorCount = function() return 1 end
    M.GetCurrentMonitor = function() return 0 end
    M.GetDesktopResolution = function() return IntVector2(gstate.w, gstate.h) end
    M.GetScreenRefreshRate = function() return 60 end
    M.GetRefreshRate = M.GetScreenRefreshRate
    G.screenRefreshRate = M.GetScreenRefreshRate
    M.GetOrientations = function() return "LandscapeLeft LandscapeRight" end
    M.SetOrientations = function() end
end
Lib.graphics = Class.new(Graphics, {})
-- 静态调用 Graphics:GetRGBAFormat()
Graphics.GetRGBAFormat = Graphics.methods.GetRGBAFormat
Graphics.GetRGBFormat = Graphics.methods.GetRGBFormat
Graphics.GetAlphaFormat = Graphics.methods.GetAlphaFormat
Graphics.GetFloat32Format = Graphics.methods.GetFloat32Format
_G.Graphics = Graphics

------------------------------------------------------------------------ Time
local Time = Class.define("Time")
local tstate = { elapsed = 0.0, step = 0.0, frame = 0, start = 0 }
Lib.tstate = tstate
do
    local M, G = Time.methods, Time.getters
    M.GetElapsedTime = function() return tstate.elapsed end
    G.elapsedTime = M.GetElapsedTime
    M.GetTimeStep = function() return tstate.step end
    G.timeStep = M.GetTimeStep
    M.GetFrameNumber = function() return tstate.frame end
    G.frameNumber = M.GetFrameNumber
    M.GetFramesPerSecond = function() return tstate.step > 0 and 1 / tstate.step or 0 end
    G.framesPerSecond = M.GetFramesPerSecond
    M.GetTimerPeriod = function() return 0 end
    M.GetSystemTime = function() return math.floor(H.timeNowMs()) & 0xffffffff end
    G.systemTime = M.GetSystemTime
    M.GetTimeSinceEpoch = function() return math.floor(H.timeNowMs() / 1000) end
    G.timeSinceEpoch = M.GetTimeSinceEpoch
    M.GetTimeStamp = function() return os.date("%a %b %d %H:%M:%S %Y") end
    G.timeStamp = M.GetTimeStamp
    M.Sleep = function() end
end
Lib.time = Class.new(Time, {})
-- 静态函数：Time.GetSystemTime() / Time:GetSystemTime()
Time.GetSystemTime = function() return Time.methods.GetSystemTime() end
Time.GetTimeSinceEpoch = function() return Time.methods.GetTimeSinceEpoch() end
Time.GetTimeStamp = function() return Time.methods.GetTimeStamp() end
_G.Time = Time

------------------------------------------------------------------------ Log
local Log = Class.define("Log")
local lstate = { level = LOG_INFO, quiet = false, timeStamp = true }
local LEVEL_NAMES = { [LOG_TRACE] = "TRACE", [LOG_DEBUG] = "DEBUG", [LOG_INFO] = "INFO", [LOG_WARNING] = "WARNING", [LOG_ERROR] = "ERROR" }
do
    local M, G, S = Log.methods, Log.getters, Log.setters
    M.Write = function(_, level, message)
        if message == nil then message, level = level, LOG_INFO end
        if level ~= LOG_RAW and level < lstate.level then return end
        local text = tostring(message)
        if level ~= LOG_RAW then text = "[" .. (LEVEL_NAMES[level] or "INFO") .. "] " .. text end
        H.logWrite(level, text)
    end
    M.WriteRaw = function(_, message) H.logWrite(LOG_RAW, tostring(message)) end
    M.Debug = function(l, m) M.Write(l, LOG_DEBUG, m) end
    M.Info = function(l, m) M.Write(l, LOG_INFO, m) end
    M.Warning = function(l, m) M.Write(l, LOG_WARNING, m) end
    M.Error = function(l, m) M.Write(l, LOG_ERROR, m) end
    G.level = function() return lstate.level end
    S.level = function(_, v) lstate.level = v end
    M.SetLevel = S.level
    M.GetLevel = G.level
    G.quiet = function() return lstate.quiet end
    S.quiet = function(_, v) lstate.quiet = v end
    M.SetQuiet = S.quiet
    G.timeStamp = function() return lstate.timeStamp end
    S.timeStamp = function(_, v) lstate.timeStamp = v end
    M.SetTimeStamp = S.timeStamp
    M.Open = function() end
    M.Close = function() end
    M.GetLastMessage = function() return "" end
end
Lib.log = Class.new(Log, {})
-- Urho 全局 print 走日志
function Lib.print(...)
    local n = select("#", ...)
    local parts = {}
    for i = 1, n do parts[i] = tostring((select(i, ...))) end
    H.logWrite(LOG_RAW, table.concat(parts, "    "))
end

------------------------------------------------------------------------ Engine
local Engine = Class.define("Engine")
do
    local M, G, S = Engine.methods, Engine.getters, Engine.setters
    M.Exit = function() H.engineExit() end
    M.IsExiting = function() return false end
    G.exiting = M.IsExiting
    M.IsHeadless = function() return false end
    G.headless = M.IsHeadless
    M.CreateConsole = function() return Lib.console end
    M.CreateDebugHud = function() return Lib.debugHud end
    local function flag(name, default)
        local v = default
        G[name] = function() return v end
        S[name] = function(_, x) v = x end
        M["Set" .. name:sub(1, 1):upper() .. name:sub(2)] = S[name]
        M["Get" .. name:sub(1, 1):upper() .. name:sub(2)] = G[name]
    end
    flag("minFps", 10); flag("maxFps", 60); flag("maxInactiveFps", 60); flag("timeStepSmoothing", 2)
    flag("pauseMinimized", false); flag("autoExit", true)
    M.DumpResources = function() end
    M.DumpMemory = function() end
    M.DumpProfiler = function() end
    M.GetNextTimeStep = function() return 1 / 60 end
    M.SetNextTimeStep = function() end
end
Lib.engine = Class.new(Engine, {})

------------------------------------------------------------------------ Console / DebugHud / runtimeDebugger（只保留接口）
local function stubObject(name, fields)
    local C = Class.define(name)
    local M, G, S = C.methods, C.getters, C.setters
    local state = {}
    for k, v in pairs(fields or {}) do state[k] = v end
    C.mt.__index = function(self, k)
        local m = M[k]
        if m then return m end
        if state[k] ~= nil then return state[k] end
        return function() return nil end
    end
    C.mt.__newindex = function(self, k, v) state[k] = v end
    return Class.new(C, {}), M, state
end
do
    local con, M, st = stubObject("Console", { visible = false, background = { opacity = 1 }, numRows = 16 })
    M.IsVisible = function() return st.visible end
    M.SetVisible = function(_, v) st.visible = v and true or false end
    M.Toggle = function() st.visible = not st.visible end
    M.SetDefaultStyle = function() end
    M.GetBackground = function() return nil end
    Lib.console = con
    local hud, HM, hs = stubObject("DebugHud", { mode = 0, defaultStyle = nil })
    HM.Toggle = function() end
    HM.ToggleAll = function() end
    HM.SetMode = function(_, m) hs.mode = m end
    HM.GetMode = function() return hs.mode end
    HM.SetDefaultStyle = function() end
    HM.SetAppStats = function() end
    Lib.debugHud = hud
    local dbg, DM = stubObject("RuntimeDebugger", {})
    DM.Toggle = function() end
    Lib.runtimeDebugger = dbg
end

------------------------------------------------------------------------ UI 子系统（原生 UIElement 体系未用到，保留根节点/光标/剪贴板）
local UIElement = Class.define("UIElement")
do
    local M, G, S = UIElement.methods, UIElement.getters, UIElement.setters
    local function prop(name, default)
        G[name] = function(e) local v = e["_" .. name]; if v == nil then return default end return v end
        S[name] = function(e, v) e["_" .. name] = v end
        M["Set" .. name:sub(1, 1):upper() .. name:sub(2)] = S[name]
        M["Get" .. name:sub(1, 1):upper() .. name:sub(2)] = G[name]
    end
    prop("visible", true); prop("enabled", true); prop("name", ""); prop("opacity", 1); prop("priority", 0)
    prop("focus", false); prop("shape", 0); prop("useSystemShapes", true)
    M.IsVisible = G.visible
    M.IsEnabled = G.enabled
    M.GetSize = function() return IntVector2(Lib.graphics:GetWidth(), Lib.graphics:GetHeight()) end
    G.size = M.GetSize
    G.width = function() return Lib.graphics:GetWidth() end
    G.height = function() return Lib.graphics:GetHeight() end
    M.GetWidth = G.width
    M.GetHeight = G.height
    M.SetSize = function() end
    M.SetWidth = function() end
    M.SetHeight = function() end
    M.SetPosition = function() end
    M.GetPosition = function() return IntVector2(0, 0) end
    M.AddChild = function() end
    M.RemoveChild = function() end
    M.RemoveAllChildren = function() end
    M.GetNumChildren = function() return 0 end
    M.GetChildren = function() return {} end
    M.GetChild = function() return nil end
    M.SetStyleAuto = function() end
    M.SetStyle = function() end
    M.SetDefaultStyle = function() end
    M.Remove = function() end
    M.CreateChild = function() return Class.new(UIElement, {}) end
    M.SetShape = function(e, s)
        e._shape = s
        H.uiCursorShape(s)
    end
    S.shape = M.SetShape
end
local cursorObj
local UI = Class.define("UI")
local uistate = { scale = 1, clipboard = "", useSystemClipboard = true }
do
    local M, G, S = UI.methods, UI.getters, UI.setters
    local root = Class.new(UIElement, {})
    M.GetRoot = function() return root end
    G.root = M.GetRoot
    M.GetRootModalElement = function() return root end
    G.rootModalElement = M.GetRootModalElement
    M.GetCursor = function() return cursorObj end
    M.SetCursor = function(_, c) cursorObj = c end
    G.cursor = M.GetCursor
    S.cursor = M.SetCursor
    M.GetScale = function() return uistate.scale end
    M.SetScale = function(_, s) uistate.scale = s end
    G.scale = M.GetScale
    S.scale = M.SetScale
    M.SetWidth = function() end
    M.SetHeight = function() end
    M.Clear = function() end
    M.IsDragging = function() return false end
    M.GetFocusElement = function() return nil end
    G.focusElement = M.GetFocusElement
    M.SetFocusElement = function() end
    M.GetElementAt = function() return nil end
    M.GetClipboardText = function()
        local s = H.clipboardGet()
        if s ~= nil then uistate.clipboard = s end
        return uistate.clipboard
    end
    M.SetClipboardText = function(_, s) uistate.clipboard = tostring(s or ""); H.clipboardSet(uistate.clipboard) end
    G.useSystemClipboard = function() return uistate.useSystemClipboard end
    S.useSystemClipboard = function(_, v) uistate.useSystemClipboard = v end
    M.SetUseSystemClipboard = S.useSystemClipboard
    M.SetUseScreenKeyboard = function() end
    M.SetUseMutableGlyphs = function() end
    M.SetForceAutoHint = function() end
    M.SetFontHintLevel = function() end
    M.SetCustomSize = function() end
    M.LoadLayout = function() return nil end
    M.DebugDraw = function() end
end
Lib.ui = Class.new(UI, {})
Class.expose(UIElement, function() return Class.new(UIElement, {}) end)
local Cursor = Class.define("Cursor", UIElement)
Class.expose(Cursor, function() return Class.new(Cursor, {}) end)

------------------------------------------------------------------------ Audio + SoundSource
local Audio = Class.define("Audio")
local astate = { master = { Master = 1, Effect = 1, Ambient = 1, Voice = 1, Music = 1 }, playing = true }
do
    local M, G = Audio.methods, Audio.getters
    M.SetMasterGain = function(_, t, g) astate.master[t] = g; H.audioMaster(t, g) end
    M.GetMasterGain = function(_, t) return astate.master[t] or 1 end
    M.IsSoundTypePaused = function() return false end
    M.PauseSoundType = function(_, t) H.audioPause(t, true) end
    M.ResumeSoundType = function(_, t) H.audioPause(t, false) end
    M.ResumeAll = function() H.audioPause("", false) end
    M.Play = function() astate.playing = true; return true end
    M.Stop = function() astate.playing = false end
    M.IsPlaying = function() return astate.playing end
    G.playing = M.IsPlaying
    M.IsInitialized = function() return true end
    G.initialized = M.IsInitialized
    M.SetMode = function() return true end
    M.GetMixRate = function() return 44100 end
    G.mixRate = M.GetMixRate
    M.SetListener = function() end
    M.GetListener = function() return nil end
end
Lib.audio = Class.new(Audio, {})

local SoundSource = CompLib.define("SoundSource")
do
    local M, G, S = SoundSource.methods, SoundSource.getters, SoundSource.setters
    local function handle(s)
        if not s._hid then s._hid = H.sndSourceNew(s._type or "Effect") end
        return s._hid
    end
    M.Play = function(s, sound, frequency, gain, panning)
        if not sound or not sound._hid then return end
        s._sound = sound
        if frequency and frequency > 0 then s._freq = frequency end
        if gain ~= nil then s._gain = gain end
        if panning ~= nil then s._panning = panning end
        local freqRatio = 1
        if s._freq and sound._freq and sound._freq > 0 then freqRatio = s._freq / sound._freq end
        s._playing = true
        s._startedAt = Lib.tstate.elapsed
        H.sndPlay(handle(s), sound._hid, s._gain or 1, freqRatio, sound._looped == true)
    end
    M.Stop = function(s)
        s._playing = false
        s._sound = nil
        if s._hid then H.sndStop(s._hid) end
    end
    M.IsPlaying = function(s)
        if not s._playing or not s._sound then return false end
        if s._sound._looped then return true end
        -- 由宿主报告实际播放状态
        local playing = s._hid and H.sndIsPlaying(s._hid)
        if playing == false then s._playing = false end
        return s._playing
    end
    G.playing = M.IsPlaying
    M.SetSoundType = function(s, t) s._type = t; if s._hid then H.sndSourceType(s._hid, t) end end
    M.GetSoundType = function(s) return s._type or "Effect" end
    G.soundType = M.GetSoundType
    S.soundType = M.SetSoundType
    M.SetGain = function(s, g) s._gain = g; if s._hid then H.sndGain(s._hid, g) end end
    M.GetGain = function(s) return s._gain or 1 end
    G.gain = M.GetGain
    S.gain = M.SetGain
    M.SetFrequency = function(s, f)
        s._freq = f
        if s._hid and s._sound and s._sound._freq then H.sndRate(s._hid, f / s._sound._freq) end
    end
    M.GetFrequency = function(s) return s._freq or (s._sound and s._sound._freq) or 0 end
    G.frequency = M.GetFrequency
    S.frequency = M.SetFrequency
    M.SetPanning = function(s, p) s._panning = p end
    M.GetPanning = function(s) return s._panning or 0 end
    G.panning = M.GetPanning
    S.panning = M.SetPanning
    M.SetAttenuation = function(s, a) s._attenuation = a end
    M.GetAttenuation = function(s) return s._attenuation or 1 end
    G.attenuation = M.GetAttenuation
    M.GetSound = function(s) return s._sound end
    G.sound = M.GetSound
    M.GetTimePosition = function(s) return s._playing and (Lib.tstate.elapsed - (s._startedAt or 0)) or 0 end
    G.timePosition = M.GetTimePosition
    M.Seek = function() end
    M.SetAutoRemoveMode = function() end
    M._onRemove = function(s)
        if s._hid then H.sndSourceFree(s._hid); s._hid = nil end
    end
    M._onEnabledChanged = function(s)
        if s._hid then H.sndEnabled(s._hid, s:IsEnabledEffective()) end
    end
end
SoundSource.mt.__gc = function(s) if s._hid then H.sndSourceFree(s._hid) end end
CompLib.register("SoundSource", function() return CompLib.construct(SoundSource) end)
local SoundSource3D = CompLib.define("SoundSource3D", SoundSource)
do
    local M = SoundSource3D.methods
    M.SetDistanceAttenuation = function() end
    M.SetNearDistance = function() end
    M.SetFarDistance = function() end
    M.SetAngleAttenuation = function() end
end
CompLib.register("SoundSource3D", function() return CompLib.construct(SoundSource3D) end)
CompLib.register("SoundListener", function() return CompLib.construct(CompLib.define("SoundListener")) end)

return Lib
