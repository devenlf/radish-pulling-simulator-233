-- 原生 Lua 5.4 无头运行：用桩宿主跑 shim + 原版主脚本，找缺失 API / 运行时错误。
-- 用法：.cache/bin/lua5.4 tools/port/headless.lua <frames> [script.lua]
--   script.lua 可选：返回 function(api, frame) 的自动操作脚本（注入点击等）
local PROJECT = assert(os.getenv("FP_PROJECT"), "FP_PROJECT")
local ORIGIN = assert(os.getenv("FP_ORIGIN"), "FP_ORIGIN")
local FRAMES = tonumber(arg[1] or "120")
local DRIVER = arg[2]

local MODULE_ROOTS = { ORIGIN .. "/scripts", PROJECT .. "/runtime/overrides", PROJECT .. "/runtime/vendor", PROJECT .. "/runtime" }
local RES_ROOTS = { ORIGIN .. "/assets", PROJECT .. "/runtime/vendor/CoreData", PROJECT .. "/runtime/vendor" }

local function readFile(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end

-- FP_PACK=<lua-pack.json>：只从打包结果加载（校验打包是否完整），根顺序与 Engine.ts 相同
local PACK
if os.getenv("FP_PACK") then
    local f = assert(io.open(os.getenv("FP_PACK"), "rb"))
    local text = f:read("a"); f:close()
    PACK = {}
    -- 简易 JSON 字符串表解析：{"k":"v",...}
    local i, n = 2, #text
    local function str()
        assert(text:sub(i, i) == '"', "pack: expected string at " .. i)
        i = i + 1
        local parts = {}
        while true do
            local j = text:find('[\\"]', i)
            parts[#parts + 1] = text:sub(i, j - 1)
            if text:sub(j, j) == '"' then i = j + 1; break end
            local c = text:sub(j + 1, j + 1)
            local map = { n = "\n", t = "\t", r = "\r", b = "\b", f = "\f", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
            if c == "u" then
                local cp = tonumber(text:sub(j + 2, j + 5), 16)
                if cp >= 0xD800 and cp <= 0xDBFF then
                    local lo = tonumber(text:sub(j + 8, j + 11), 16)
                    cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
                    i = j + 12
                else i = j + 6 end
                parts[#parts + 1] = utf8.char(cp)
            else parts[#parts + 1] = map[c]; i = j + 2 end
        end
        return table.concat(parts)
    end
    while i < n do
        local k = str(); assert(text:sub(i, i) == ":"); i = i + 1
        PACK[k] = str()
        if text:sub(i, i) == "," then i = i + 1 end
        if text:sub(i, i) == "}" then break end
    end
end
table.insert(package.searchers, 2, function(name)
    local rel = name:gsub("%.", "/")
    if PACK then
        for _, r in ipairs({ "scripts/", "overrides/", "vendor/", "runtime/" }) do
            for _, cand in ipairs({ r .. rel .. ".lua", r .. rel .. "/init.lua" }) do
                local src = PACK[cand]
                if src then
                    local fn, err = load(src, "@" .. cand, "t")
                    if not fn then error(err, 0) end
                    return fn, cand
                end
            end
        end
        return "\n\tno packed module '" .. name .. "'"
    end
    for _, root in ipairs(MODULE_ROOTS) do
        for _, cand in ipairs({ rel .. ".lua", rel .. "/init.lua" }) do
            local src = readFile(root .. "/" .. cand)
            if src then
                local chunkname = root == MODULE_ROOTS[1] and ("@scripts/" .. cand) or ("@" .. cand)
                local fn, err = load(src, chunkname, "t")
                if not fn then error(err, 0) end
                return fn, cand
            end
        end
    end
    return "\n\tno shim module '" .. name .. "'"
end)
-- 禁掉原生 package.path / cpath，避免误加载系统库
package.path, package.cpath = "", ""

local function resPath(p)
    p = tostring(p):gsub("\\", "/"):gsub("^/+", "")
    for _, root in ipairs(RES_ROOTS) do
        local full = root .. "/" .. p
        local f = io.open(full, "rb")
        if f then f:close(); return full end
    end
    return nil
end

------------------------------------------------------------------------ 桩宿主
local missing = {}
local calls = {}
local nextId = 100
local function newId() nextId = nextId + 1; return nextId end
local inputQueue, asyncQueue = {}, {}
local store = {}
local startClock = os.clock()

local host = {}
host.gfxSize = function() return 1280, 720, 2 end
host.gfxDpr = function() return 2 end
host.gfxTitle = function() end
host.timeNowMs = function() return (os.clock() - startClock) * 1000 + 1.7e12 end
host.logWrite = function(level, text)
    if level >= 3 or os.getenv("FP_VERBOSE") then io.stderr:write(text, "\n") end
end
host.engineExit = function() end
host.inputNext = function()
    local e = table.remove(inputQueue, 1)
    if e then return table.unpack(e, 1, 6) end
end
host.asyncNext = function()
    local e = table.remove(asyncQueue, 1)
    if e then return table.unpack(e, 1, 4) end
end
host.platform = function() return os.getenv("FP_PLATFORM") or "Web" end
host.safeInsets = function() return 0, 0, 0, 0 end
host.menuRect = function() return nil end
host.vibrate = function() return false end
host.clipboardGet = function() return nil end
host.clipboardSet = function() end
host.uiCursorShape = function() end
-- 云：内存后端
local cloud = { values = {}, iscores = {} }
host.cloudUserId = function() return 424242 end
host.cloudReq = function(op, payload)
    local id = newId()
    local data = cjson.decode(payload)
    local result = {}
    if op == "get" then
        result.values, result.iscores = {}, {}
        for _, k in ipairs(data.keys) do result.values[k] = cloud.values[k]; result.iscores[k] = cloud.iscores[k] end
    elseif op == "set" then
        for _, o in ipairs(data.ops) do
            if o[1] == "set" then cloud.values[o[2]] = o[3]
            elseif o[1] == "setInt" then cloud.iscores[o[2]] = o[3]
            elseif o[1] == "add" then cloud.iscores[o[2]] = (cloud.iscores[o[2]] or 0) + o[3]
            elseif o[1] == "del" then cloud.values[o[2]] = nil end
        end
    elseif op == "rankList" then
        result.items = {}
        if cloud.iscores[data.key] then
            local it = { userId = 424242, iscore = { [data.key] = cloud.iscores[data.key] }, score = {} }
            for _, k in ipairs(data.keys) do it.score[k] = cloud.values[k]; it.iscore[k] = it.iscore[k] or cloud.iscores[k] end
            result.items[1] = it
        end
    elseif op == "userRank" then
        result.rank = cloud.iscores[data.key] and 1 or nil
        result.score = cloud.iscores[data.key]
    elseif op == "rankTotal" then
        result.total = cloud.iscores[data.key] and 1 or 0
    elseif op == "nicknames" then
        result.items = {}
    end
    asyncQueue[#asyncQueue + 1] = { id, "ok", cjson.encode(result) }
    return id
end
host.adShow = function()
    local id = newId()
    asyncQueue[#asyncQueue + 1] = { id, "ok", '{"success":true,"msg":"embed success"}' }
    return id
end
-- 文件
host.fileExists = function(p) return resPath(p) ~= nil end
host.fileRead = function(p) local full = resPath(p); return full and readFile(full) or nil end
host.fontExists = function(p) return resPath(p) ~= nil end
host.storeRead = function(p) return store[p] end
host.storeWrite = function(p, s) store[p] = s; return true end
host.storeExists = function(p) return store[p] ~= nil end
host.storeDelete = function(p) store[p] = nil; return true end
host.storeList = function(prefix)
    local out = {}
    for k in pairs(store) do if k:sub(1, #prefix) == prefix then out[#out + 1] = k end end
    return table.concat(out, "\n")
end
-- 资源
host.texLoad = function(p) if resPath(p) then return newId(), 256, 256 end end
host.imageLoad = function(p) if resPath(p) then return 4, 4, string.rep("\255", 64) end end
local mdlInfo = dofile(PROJECT .. "/tools/port/mdlinfo.lua")
host.mdlInfo = function(p)
    local full = resPath(p)
    if not full then return nil end
    local ok, info = pcall(mdlInfo, readFile(full), cjson)
    if not ok then io.stderr:write("[headless] mdl parse failed " .. p .. ": " .. tostring(info) .. "\n"); return nil end
    return info
end
host.mdlLoad = function() return newId() end
host.sndLoad = function(p) if resPath(p) then return newId(), 1.0, 44100 end end
host.geoProc = function(kind) return newId(), 24, 36, -0.5, -0.5, -0.5, 0.5, 0.5, 0.5 end
host.sndIsPlaying = function() return false end
for _, n in ipairs({ "scnNew", "objNew", "mdlNew", "mdlClone", "matNew", "matClone", "texNew", "vbNew", "ibNew", "geoNew",
    "sndSourceNew", "lightNew", "camNew" }) do
    host[n] = function() return newId() end
end

__host = setmetatable({}, { __index = function(t, name)
    local impl = host[name]
    local fn
    if impl then
        fn = function(...) calls[name] = (calls[name] or 0) + 1; return impl(...) end
    else
        fn = function(...) calls[name] = (calls[name] or 0) + 1; missing[name] = (missing[name] or 0) + 1 end
    end
    rawset(t, name, fn)
    return fn
end })
__host_ref = function(fn) return newId() end
__host_unref = function() end

------------------------------------------------------------------------ 运行
cjson = nil
-- 无头没有 NanoVG/Yoga 宿主：跳过真绑定，改用 stub2d 占位
package.loaded["shim.nanovg"] = true
package.loaded["shim.yoga"] = true
local engine = require("shim.init")
if nvgCreate == nil then dofile(PROJECT .. "/tools/port/stub2d.lua"); io.stderr:write("[headless] 2D stubs active\n") end
local t0 = os.clock()
local ok = engine.start("main")
io.stderr:write(string.format("[headless] start=%s (%.2fs)\n", tostring(ok), os.clock() - t0))

local api = {
    tap = function(x, y)
        inputQueue[#inputQueue + 1] = { "mousedown", 1, x, y }
        inputQueue[#inputQueue + 1] = { "mouseup", 1, x, y }
    end,
    touch = function(kind, id, x, y) inputQueue[#inputQueue + 1] = { kind, id, x, y } end,
    key = function(k) inputQueue[#inputQueue + 1] = { "keydown", k, 0, false }; inputQueue[#inputQueue + 1] = { "keyup", k, 0 } end,
    queue = inputQueue,
    store = store,
    cloud = cloud,
}
local driver = DRIVER and dofile(DRIVER)
t0 = os.clock()
for i = 1, FRAMES do
    if driver then driver(api, i) end
    engine.frame(1 / 60)
end
local dt = os.clock() - t0
io.stderr:write(string.format("[headless] %d frames in %.2fs (%.2f ms/frame), mem %.1f MB\n", FRAMES, dt, dt * 1000 / math.max(1, FRAMES), collectgarbage("count") / 1024))
local names = {}
for k in pairs(missing) do names[#names + 1] = k end
table.sort(names)
if #names > 0 then io.stderr:write("[headless] host functions without stub: " .. table.concat(names, ", ") .. "\n") end
if os.getenv("FP_CALLS") then
    local all = {}
    for k, v in pairs(calls) do all[#all + 1] = string.format("%s=%d", k, v) end
    table.sort(all)
    io.stderr:write("[headless] calls: " .. table.concat(all, " ") .. "\n")
end
