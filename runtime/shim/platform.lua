-- 平台层：异步结果分发、clientCloud（云变量；233 版游戏不调用）、sdk（激励视频/震动/胶囊）、
-- GetPlatform/GetSafeAreaInsets 等全局、Lua 5.1 兼容、程序化几何体。
-- 宿主函数见 docs/port/HOST-API.md。
local Class = require("shim.core.class")
local cjson = require("shim.cjson")
local H = __host

local Lib = {}

------------------------------------------------------------------------ 异步结果
-- 宿主把完成的请求排队，帧开头由 Lua 主动拉取（H.asyncNext），保证回调总在 Lua 帧循环里执行。
local pending = {}
local deferred = {} -- Lua 侧需要“下一帧”触发的回调（例如 -429）

function Lib.track(id, handler)
    pending[id] = handler
end

function Lib.nextFrame(fn)
    deferred[#deferred + 1] = fn
end

local function runSafe(fn, ...)
    local ok, err = xpcall(fn, debug.traceback, ...)
    if not ok then H.logWrite(LOG_ERROR, "[async] " .. tostring(err)) end
end

function Lib.poll()
    if #deferred > 0 then
        local list = deferred
        deferred = {}
        for i = 1, #list do runSafe(list[i]) end
    end
    for _ = 1, 256 do
        local id, status, a, b = H.asyncNext()
        if id == nil then break end
        local handler = pending[id]
        pending[id] = nil
        if handler then runSafe(handler, status, a, b) end
    end
end

------------------------------------------------------------------------ 值编码
-- 云变量 values 可以是任意 Lua 值。宿主只存不透明字符串，这里做保类型的编码
-- （整数/浮点/字符串键/数字键都原样往返），与原生 msgpack 存储的语义一致。
local sfmt, mtype, concat = string.format, math.type, table.concat

local function encodeValue(v, out, depth)
    local t = type(v)
    if t == "string" then
        out[#out + 1] = "s" .. #v .. ":" .. v
    elseif t == "number" then
        if mtype(v) == "integer" then out[#out + 1] = "i" .. v .. ";"
        elseif v ~= v then out[#out + 1] = "dnan;"
        elseif v == math.huge then out[#out + 1] = "dinf;"
        elseif v == -math.huge then out[#out + 1] = "d-inf;"
        else out[#out + 1] = "d" .. sfmt("%.17g", v) .. ";" end
    elseif t == "boolean" then
        out[#out + 1] = v and "T" or "F"
    elseif t == "table" then
        if depth > 64 then error("cloud value nested too deep") end
        -- userdata 风格的数学对象按原生行为不可存；这里只接受普通表
        out[#out + 1] = "t"
        for k, x in pairs(v) do
            local kt = type(k)
            if kt == "string" or kt == "number" or kt == "boolean" then
                encodeValue(k, out, depth + 1)
                encodeValue(x, out, depth + 1)
            end
        end
        out[#out + 1] = "e"
    else
        out[#out + 1] = "N"
    end
end

function Lib.encodeValue(v)
    local out = {}
    encodeValue(v, out, 0)
    return concat(out)
end

local function decodeAt(s, i, depth)
    local c = s:sub(i, i)
    if c == "s" then
        local colon = s:find(":", i + 1, true)
        local n = tonumber(s:sub(i + 1, colon - 1))
        return s:sub(colon + 1, colon + n), colon + n + 1
    elseif c == "i" or c == "d" then
        local semi = s:find(";", i + 1, true)
        local body = s:sub(i + 1, semi - 1)
        local v
        if c == "i" then v = math.tointeger(tonumber(body))
        elseif body == "nan" then v = 0 / 0
        elseif body == "inf" then v = math.huge
        elseif body == "-inf" then v = -math.huge
        else v = tonumber(body) + 0.0 end
        return v, semi + 1
    elseif c == "T" then return true, i + 1
    elseif c == "F" then return false, i + 1
    elseif c == "N" then return nil, i + 1
    elseif c == "t" then
        if depth > 64 then error("cloud value nested too deep") end
        local tbl = {}
        i = i + 1
        while s:sub(i, i) ~= "e" do
            if i > #s then error("truncated cloud value") end
            local k, v
            k, i = decodeAt(s, i, depth + 1)
            v, i = decodeAt(s, i, depth + 1)
            if k ~= nil then tbl[k] = v end
        end
        return tbl, i + 1
    end
    error("bad cloud value at " .. i)
end

function Lib.decodeValue(s)
    if type(s) ~= "string" or s == "" then return nil end
    local ok, v = pcall(decodeAt, s, 1, 0)
    if ok then return v end
    -- 非本格式（例如宿主另行写入的 JSON/纯字符串）：按原生规则，字符串原样返回
    local jok, jv = pcall(cjson.decode, s)
    if jok and type(jv) == "table" then return jv end
    return s
end

------------------------------------------------------------------------ clientCloud
local function trunc32(n)
    n = math.tointeger(n) or 0
    n = n & 0xffffffff
    if n >= 0x80000000 then n = n - 0x100000000 end
    return n
end

-- 原生：SetInt/Add 只收整数，小数会被当成 0 写入
local function toInt(v)
    if type(v) ~= "number" then return 0 end
    local i = math.tointeger(v)
    if i == nil then return 0 end
    return i
end

-- 读/写各 300 次/分钟，超频下一帧 error(-429, "send failed")
local RATE, WINDOW = 300, 60
local lanes = { read = {}, write = {} }
local function allow(lane)
    local now = H.timeNowMs() / 1000
    local q = lanes[lane]
    local first = 1
    while q[first] and now - q[first] >= WINDOW do first = first + 1 end
    if first > 1 then table.move(q, first, #q + first - 1, 1); for j = #q - first + 2, #q do q[j] = nil end end
    if #q >= RATE then return false end
    q[#q + 1] = now
    return true
end

local function callEvent(events, name, ...)
    if type(events) ~= "table" then return end
    local fn = events[name]
    if type(fn) == "function" then fn(...) end
end

-- op: get / set / rankList / userRank / rankTotal / nicknames；payload 为 JSON
local function request(lane, op, payload, events, onOk)
    if not allow(lane) then
        Lib.nextFrame(function() callEvent(events, "error", -429, "send failed") end)
        return
    end
    local id = H.cloudReq(op, payload)
    if not id or id <= 0 then
        Lib.nextFrame(function() callEvent(events, "error", -1, "cloud unavailable") end)
        return
    end
    Lib.track(id, function(status, a, b)
        if status == "ok" then
            local data = a and a ~= "" and cjson.decode(a) or {}
            onOk(data)
        elseif status == "timeout" then
            callEvent(events, "timeout")
        else
            callEvent(events, "error", tonumber(a) or -1, b or tostring(a or "error"))
        end
    end)
end

local function decodeMaps(data)
    local values, iscores = {}, {}
    if type(data.values) == "table" then
        for k, v in pairs(data.values) do values[k] = Lib.decodeValue(v) end
    end
    if type(data.iscores) == "table" then
        for k, v in pairs(data.iscores) do iscores[k] = trunc32(v) end
    end
    return values, iscores
end

local function getKeys(keys, events)
    request("read", "get", cjson.encode({ keys = keys }), events, function(data)
        local values, iscores = decodeMaps(data)
        callEvent(events, "ok", values, iscores)
    end)
end

local function writeOps(ops, desc, events)
    request("write", "set", cjson.encode({ ops = ops, desc = desc or "" }), events, function()
        callEvent(events, "ok")
    end)
end

local BatchSet = Class.define("CloudBatchSet")
do
    local M = BatchSet.methods
    M.Set = function(b, key, value) b._ops[#b._ops + 1] = { "set", tostring(key), Lib.encodeValue(value) }; return b end
    M.SetInt = function(b, key, value) b._ops[#b._ops + 1] = { "setInt", tostring(key), toInt(value) }; return b end
    M.Add = function(b, key, delta) b._ops[#b._ops + 1] = { "add", tostring(key), toInt(delta) }; return b end
    M.Delete = function(b, key) b._ops[#b._ops + 1] = { "del", tostring(key) }; return b end
    M.Save = function(b, desc, events)
        if #b._ops == 0 then Lib.nextFrame(function() callEvent(events, "ok") end); return end
        writeOps(b._ops, desc, events)
    end
end
local BatchGet = Class.define("CloudBatchGet")
do
    local M = BatchGet.methods
    M.Key = function(b, key) b._keys[#b._keys + 1] = tostring(key); return b end
    M.Fetch = function(b, events) getKeys(b._keys, events) end
end

local ClientCloud = Class.define("ClientCloud")
do
    local M, G = ClientCloud.methods, ClientCloud.getters
    G.userId = function()
        local id = H.cloudUserId()
        if type(id) == "number" and id > 0 then return math.tointeger(id) or id end
        return nil
    end
    G.mapName = function() return "" end
    M.Get = function(_, key, events) getKeys({ tostring(key) }, events) end
    M.Set = function(_, key, value, events) writeOps({ { "set", tostring(key), Lib.encodeValue(value) } }, "", events) end
    M.SetInt = function(_, key, value, events) writeOps({ { "setInt", tostring(key), toInt(value) } }, "", events) end
    M.Add = function(_, key, delta, events) writeOps({ { "add", tostring(key), toInt(delta) } }, "", events) end
    M.BatchSet = function() return Class.new(BatchSet, { _ops = {} }) end
    M.BatchGet = function() return Class.new(BatchGet, { _keys = {} }) end
    -- GetRankList(key, start, count, [orderAsc,] events, otherKey...)
    M.GetRankList = function(_, key, start, count, a, b, ...)
        local asc, events, extra
        if type(a) == "boolean" or a == nil and type(b) == "table" then
            asc, events, extra = a == true, b, { ... }
        else
            asc, events, extra = false, a, { b, ... }
        end
        local others = {}
        for i = 1, math.min(#extra, 10) do
            if extra[i] ~= nil then others[#others + 1] = tostring(extra[i]) end
        end
        local payload = cjson.encode({ key = tostring(key), start = math.max(0, toInt(start)),
            count = math.max(0, toInt(count)), asc = asc, keys = others })
        request("read", "rankList", payload, events, function(data)
            local list = {}
            for i, item in ipairs(data.items or {}) do
                local iscore, score = {}, {}
                for k, v in pairs(item.iscore or {}) do iscore[k] = trunc32(v) end
                for k, v in pairs(item.score or {}) do score[k] = Lib.decodeValue(v) end
                list[i] = { userId = math.tointeger(item.userId) or item.userId, iscore = iscore, score = score, sscore = {} }
            end
            callEvent(events, "ok", list)
        end)
    end
    M.GetUserRank = function(_, userId, key, events)
        local payload = cjson.encode({ userId = userId, key = tostring(key) })
        request("read", "userRank", payload, events, function(data)
            local rank = data.rank
            if type(rank) ~= "number" or rank < 1 then rank = nil else rank = math.tointeger(rank) or rank end
            callEvent(events, "ok", rank, data.score ~= nil and trunc32(data.score) or nil)
        end)
    end
    M.GetRankTotal = function(_, key, events)
        request("read", "rankTotal", cjson.encode({ key = tostring(key) }), events, function(data)
            callEvent(events, "ok", math.tointeger(data.total) or 0)
        end)
    end
    M.SaveScene = function(_, _, events) Lib.nextFrame(function() callEvent(events, "error", -1, "unsupported") end); return false end
    M.LoadScene = function(_, _, events) Lib.nextFrame(function() callEvent(events, "error", -1, "unsupported") end); return false end
end
Lib.clientCloud = Class.new(ClientCloud, {})

function Lib.GetUserNickname(options)
    if type(options) ~= "table" then return end
    local ids = {}
    for i, id in ipairs(options.userIds or {}) do ids[i] = id end
    request("read", "nicknames", cjson.encode({ userIds = ids }), {
        error = function(code) if options.onError then options.onError(code) end end,
        timeout = function() if options.onError then options.onError(-1) end end,
    }, function(data)
        local list = {}
        for i, info in ipairs(data.items or {}) do
            list[i] = { userId = math.tointeger(info.userId) or info.userId, nickname = info.nickname or "" }
        end
        if options.onSuccess then options.onSuccess(list) end
    end)
end

------------------------------------------------------------------------ sdk
local sdk = {}
local adActive, adLastAt = false, -1e9
local adSupported = false

-- 233 扩展：宿主确认当前环境支持激励视频才为 true。SDK 可能晚于启动才确认，
-- 所以一直为 false 时每次都问宿主；变 true 后不会再变回去。
function sdk:IsRewardVideoAdSupported()
    if not adSupported then adSupported = H.adSupported() == true end
    return adSupported
end

function sdk:ShowRewardVideoAd(callback)
    if type(callback) ~= "function" then return false end
    local now = H.timeNowMs() / 1000
    -- 已开通免广告卡时宿主直接回“完整观看”，不需要两次请求间隔 3 秒
    if adActive or (now - adLastAt < 3 and H.adFreeState() ~= "owned") then return false end
    local id = H.adShow()
    if not id or id <= 0 then return false end
    adActive, adLastAt = true, now
    Lib.track(id, function(status, payload)
        adActive = false
        local result = { success = false, msg = "unsupported platform", extra = "" }
        if status == "ok" and payload then
            local ok, data = pcall(cjson.decode, payload)
            if ok and type(data) == "table" then
                result.success = data.success == true
                result.msg = tostring(data.msg or (result.success and "embed success" or "error"))
                result.extra = type(data.extra) == "string" and data.extra or ""
            end
        end
        callback(result)
    end)
    return true
end

-- 233 扩展：¥4.9 永久免广告卡（宿主 assets/scripts/platform/Iap.ts，游戏侧 runtime/shim/adfree.lua）。
-- 开通后宿主的 adShow 直接回“完整观看”，游戏原有的激励视频流程照常发奖。
-- "owned" / "none" / "pending"（233 登录还没回来）
function sdk:GetAdFreeState()
    local state = H.adFreeState()
    return (state == "owned" or state == "pending") and state or "none"
end

-- {status, owned, pending, recovery, price}；status: ready / initializing / unavailable / login_failed / idle
function sdk:GetIapInfo()
    local ok, info = pcall(cjson.decode, H.iapInfo())
    return ok and type(info) == "table" and info or { status = "unavailable", owned = false, pending = false, recovery = "none", price = "" }
end

-- 拉起 233 购买；callback({kind, message})。kind: success / owned / failed / cancelled / unknown / error / storage_error / busy / unavailable
function sdk:BuyAdFree(callback)
    local id = H.iapBuy()
    if not id or id <= 0 then return false end
    Lib.track(id, function(status, payload)
        local result = { kind = "error", message = "支付服务暂时不可用，请在 233 乐园 App 内重试。" }
        if status == "ok" and payload then
            local ok, data = pcall(cjson.decode, payload)
            if ok and type(data) == "table" and type(data.kind) == "string" then
                result.kind, result.message = data.kind, tostring(data.message or "")
            end
        end
        if type(callback) == "function" then callback(result) end
    end)
    return true
end

local VIBRATE = { light = 15, medium = 30, heavy = 50 }
function sdk:VibrateShort(kind)
    if kind == nil then kind = "medium" end
    local ms = VIBRATE[kind]
    if not ms then return false end
    return H.vibrate(ms) == true
end
function sdk:VibrateLong() return H.vibrate(400) == true end

local menuRect
function sdk:GetNativeExitMenuRect()
    local l, t, r, b = H.menuRect()
    if l == nil then return nil end
    if menuRect == nil or menuRect.left ~= l or menuRect.top ~= t or menuRect.right ~= r or menuRect.bottom ~= b then
        menuRect = { left = l, top = t, right = r, bottom = b }
    end
    return { left = menuRect.left, top = menuRect.top, right = menuRect.right, bottom = menuRect.bottom }
end

function sdk:LogEvent(name, properties, callback)
    if type(properties) == "function" and callback == nil then callback, properties = properties, nil end
    if type(callback) == "function" then callback(1001, "TapDB unavailable") end
    return false
end
function sdk:IsAvailable() return true end
function sdk:SetAchievementToastEnabled() end
function sdk:ShowAchievements() return false end
function sdk:UnlockAchievement() return false end
function sdk:IncrementAchievement() return false end
function sdk:RegisterAchievementListener() end
function sdk:UnregisterAchievementListener() end
Lib.sdk = sdk

------------------------------------------------------------------------ 平台全局
local platformName
function Lib.GetPlatform()
    if not platformName then platformName = H.platform() or "Web" end
    return platformName
end

function Lib.GetSafeAreaInsets(calcScale)
    local l, t, r, b = H.safeInsets()
    l, t, r, b = l or 0, t or 0, r or 0, b or 0
    if calcScale then
        local dpr = H.gfxDpr() or 1
        if dpr > 0 then l, t, r, b = l / dpr, t / dpr, r / dpr, b / dpr end
    end
    return Rect(Vector2(l, t), Vector2(r, b))
end

------------------------------------------------------------------------ 程序化几何体（three.js 同名同参，宿主生成顶点）
local ProcGeometry = Class.define("ProcGeometry")
local function packArg(v)
    local t = type(v)
    if t == "number" or t == "boolean" or t == "string" or v == nil then return v end
    if t == "table" then
        local mt = getmetatable(v)
        if mt and v.x ~= nil and v.y ~= nil then
            if v.z ~= nil then return { v.x, v.y, v.z } end
            return { v.x, v.y }
        end
        if mt and v.w ~= nil then return { v.x, v.y, v.z, v.w } end
        local out = {}
        for i = 1, #v do out[i] = packArg(v[i]) end
        return out
    end
    if t == "userdata" then return nil end
    return nil
end
do
    local M = ProcGeometry.methods
    M.ToModel = function(g)
        if g._model then return g._model end
        local args = {}
        for i = 1, g._n do
            local a = g._args[i]
            if type(a) == "table" and getmetatable(a) == ProcGeometry.mt then
                args[i] = { __geo = a._kind, args = a:_packed() }
            else
                args[i] = packArg(a)
            end
            if args[i] == nil then args[i] = cjson.null end
        end
        local hid, nv, ni, x0, y0, z0, x1, y1, z1 = H.geoProc(g._kind, cjson.encode(args))
        if not hid or hid <= 0 then error(g._kind .. ": geometry generation failed", 2) end
        g._nv, g._ni = nv or 0, ni or 0
        g._bbox = { x0 or 0, y0 or 0, z0 or 0, x1 or 0, y1 or 0, z1 or 0 }
        local ResLib = require("shim.resource.resources")
        g._model = Class.new(ResLib.Model, { _name = g._kind, _hid = hid, _numGeometries = 1, _bbox = g._bbox })
        return g._model
    end
    M._packed = function(g)
        local args = {}
        for i = 1, g._n do args[i] = packArg(g._args[i]); if args[i] == nil then args[i] = cjson.null end end
        return args
    end
    M.GetVertexCount = function(g) g:ToModel(); return g._nv end
    M.GetIndexCount = function(g) g:ToModel(); return g._ni end
    M.GetBoundingBox = function(g)
        g:ToModel()
        local b = g._bbox
        return BoundingBox(Vector3(b[1], b[2], b[3]), Vector3(b[4], b[5], b[6]))
    end
    M.SetDynamic = function(g) return g end
    M.FillCustomGeometry = function(g, cg)
        error(g._kind .. ":FillCustomGeometry is not supported in this runtime; use ToModel()", 2)
    end
end
local GEOMETRIES = {
    "BoxGeometry", "PlaneGeometry", "SphereGeometry", "CylinderGeometry", "ConeGeometry", "CircleGeometry",
    "RingGeometry", "TorusGeometry", "TorusKnotGeometry", "TubeGeometry", "LatheGeometry", "CapsuleGeometry",
    "TetrahedronGeometry", "OctahedronGeometry", "IcosahedronGeometry", "DodecahedronGeometry",
    "PolyhedronGeometry", "ShapeGeometry", "ExtrudeGeometry", "RoundedBoxGeometry", "ConvexGeometry",
}
function Lib.installGeometries(env)
    for _, name in ipairs(GEOMETRIES) do
        env[name] = function(...)
            return Class.new(ProcGeometry, { _kind = name, _args = { ... }, _n = select("#", ...) })
        end
    end
end

------------------------------------------------------------------------ Lua 5.1 兼容
function Lib.installCompat(env)
    env.unpack = env.unpack or table.unpack
    env.loadstring = env.loadstring or function(s, chunkname) return load(s, chunkname, "t") end
    env.setfenv = env.setfenv or function(fn, tbl)
        if type(fn) ~= "function" then error("setfenv: function expected", 2) end
        local i = 1
        while true do
            local name = debug.getupvalue(fn, i)
            if name == "_ENV" then
                debug.upvaluejoin(fn, i, function() return tbl end, 1)
                break
            elseif name == nil then
                break
            end
            i = i + 1
        end
        return fn
    end
    env.getfenv = env.getfenv or function(fn)
        if type(fn) ~= "function" then return _G end
        local i = 1
        while true do
            local name, value = debug.getupvalue(fn, i)
            if name == "_ENV" then return value end
            if name == nil then return _G end
            i = i + 1
        end
    end
end

return Lib
