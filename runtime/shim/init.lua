-- UrhoX 脚本运行时入口：装全局、跑主脚本、驱动帧循环。
-- 宿主（TS）调用：
--   __engine.start(mainModule)   执行主脚本并调用 Start()
--   __engine.frame(dt)           一帧：异步结果 → 输入 → BeginFrame → Update(含场景) → PostUpdate
--                                → RenderUpdate → PostRenderUpdate → 同步渲染对象 → NanoVGRender → EndFrame
--   __engine.stop()              页面卸载
-- 宿主函数清单见 docs/port/HOST-API.md。
local H = __host

collectgarbage("generational")

require("shim.constants")
require("shim.math")

local Class = require("shim.core.class")
require("shim.core.variant")
local Events = require("shim.core.events")
Events.installGlobals()

cjson = require("shim.cjson")
package.loaded["cjson"] = cjson

require("shim.resource.xml")
local Files = require("shim.resource.files")
local Res = require("shim.resource.resources")
local NodeLib = require("shim.scene.node")
require("shim.scene.component")
local Drawable = require("shim.scene.drawable")
require("shim.scene.models")
local Render = require("shim.scene.render")
require("shim.scene.extras")
require("shim.scene.physics")
require("shim.scene.serialize")
local Input = require("shim.input")
local Sub = require("shim.subsystems")
local Platform = require("shim.platform")

-- 2D：NanoVG / Yoga 绑定（由 2D 工作流提供）
local function optional(name)
    local ok, err = pcall(require, name)
    if not ok then
        if tostring(err):find("module '" .. name .. "' not found", 1, true) then return nil end
        error(err, 0)
    end
    return err
end
optional("shim.nanovg")
optional("shim.yoga")
-- 233：¥4.9 永久免广告卡：开卡后把「观看激励视频」类文案在绘制时换成「免广告」（见 shim/adfree.lua）
require("shim.adfree").install()

------------------------------------------------------------------------ 子系统全局
cache = Res.cache
fileSystem = Files.fileSystem
renderer = Render.renderer
input = Input.input
graphics = Sub.graphics
time = Sub.time
log = Sub.log
engine = Sub.engine
ui = Sub.ui
audio = Sub.audio
console = Sub.console
debugHud = Sub.debugHud
runtimeDebugger = Sub.runtimeDebugger
sdk = Platform.sdk
clientCloud = Platform.clientCloud
-- 网络/大厅/多语言：本运行时不提供（原版代码对 nil 都有降级）
http = nil
network = nil
lobby = nil
i18n = nil

GetCache = function() return cache end
GetFileSystem = function() return fileSystem end
GetRenderer = function() return renderer end
GetInput = function() return input end
GetGraphics = function() return graphics end
GetTime = function() return time end
GetLog = function() return log end
GetEngine = function() return engine end
GetUI = function() return ui end
GetAudio = function() return audio end
GetConsole = function() return console end
GetDebugHud = function() return debugHud end
GetHttp = function() return nil end
GetNetwork = function() return nil end

GetPlatform = Platform.GetPlatform
GetNativePlatform = Platform.GetPlatform
GetSafeAreaInsets = Platform.GetSafeAreaInsets
GetUserNickname = Platform.GetUserNickname
GetTapMakerEnvString = function() return "release" end
GetArguments = function() return {} end
GetNumPhysicalCPUs = function() return 4 end
GetNumLogicalCPUs = function() return 4 end
ErrorExit = function(msg) H.logWrite(LOG_ERROR, tostring(msg or "")); H.engineExit() end
OpenConsoleWindow = function() end
GetConsoleInput = function() return "" end
Platform.installGeometries(_G)
Platform.installCompat(_G)
-- 安全区内缩后，铺满安全区的蒙层/底色画到整个视口（见 shim/fullbleed.lua）
require("shim.fullbleed")

print = Sub.print

------------------------------------------------------------------------ 屏幕尺寸
local function applySize(w, h, dpr)
    local g = Sub.gstate
    g.w, g.h = math.max(1, math.floor(w)), math.max(1, math.floor(h))
    if dpr and dpr > 0 then g.dpr = dpr end
end
do
    local w, h, dpr = H.gfxSize()
    if w then applySize(w, h, dpr) end
end

------------------------------------------------------------------------ 帧循环
local tstate = Sub.tstate
local send = Events.send
local hasReceivers = Events.hasReceivers
local frameData = { FrameNumber = 0, TimeStep = 0.0 }
local stepData = { TimeStep = 0.0 }

local function sendIf(name, data)
    if hasReceivers(nil, name) then send(nil, name, data) end
end

local function pumpInput()
    Input.beginFrame()
    for _ = 1, 4096 do
        local kind, a, b, c, d, e = H.inputNext()
        if kind == nil then break end
        if kind == "resize" then
            applySize(a, b, c)
            Input.event("resize", Sub.gstate.w, Sub.gstate.h)
        else
            Input.event(kind, a, b, c, d, e)
        end
    end
end

local running = false
local frameErrors = 0

local function frame(dt)
    if type(dt) ~= "number" or dt ~= dt or dt < 0 then dt = 0 end
    -- Engine：最大步长与 Urho 默认 minFps=10 一致
    if dt > 0.1 then dt = 0.1 end
    tstate.step = dt
    tstate.frame = tstate.frame + 1
    tstate.elapsed = tstate.elapsed + dt

    Res.runDeferred()
    Platform.poll()
    pumpInput()

    frameData.FrameNumber, frameData.TimeStep = tstate.frame, dt
    sendIf("BeginFrame", frameData)
    stepData.TimeStep = dt
    send(nil, "Update", stepData) -- 场景在 Update 内推进（SceneUpdate / ScenePostUpdate）
    sendIf("PostUpdate", stepData)
    sendIf("RenderUpdate", stepData)
    sendIf("PostRenderUpdate", stepData)

    Drawable.syncAll()
    Render.flushSurfaces()

    -- NanoVG 订阅者按 context 订阅（UI / GameHUD / VirtualControls…），由 nanovg 绑定逐个派发
    if __nvg and __nvg.dispatchRender then __nvg.dispatchRender(stepData) else sendIf("NanoVGRender", stepData) end
    sendIf("EndRendering", stepData)
    sendIf("EndFrame", frameData)
end

local function reportError(err)
    H.logWrite(LOG_ERROR, tostring(err))
end

__engine = {}

function __engine.start(mainModule)
    mainModule = mainModule or "main"
    local ok, err = xpcall(require, debug.traceback, mainModule)
    if not ok then reportError(err); return false end
    if type(Start) == "function" then
        ok, err = xpcall(Start, debug.traceback)
        if not ok then reportError(err); return false end
    end
    running = true
    return true
end

function __engine.frame(dt)
    if not running then return end
    local ok, err = xpcall(frame, debug.traceback, dt)
    if not ok then
        frameErrors = frameErrors + 1
        if frameErrors <= 20 then reportError(err) end
    end
end

function __engine.stop()
    if type(Stop) == "function" then
        local ok, err = xpcall(Stop, debug.traceback)
        if not ok then reportError(err) end
    end
    running = false
end

-- 供宿主查询（调试用）
function __engine.stats()
    return tstate.frame, collectgarbage("count")
end

return __engine
