-- UrhoX 的 cjson（RapidJSON 绑定）在纯 Lua 里的等价实现：encode / decode / null。
-- 规则见 runtime/vendor/engine-docs/recipes/json.md。
local cjson = {}

local byte, sub, find, format, char = string.byte, string.sub, string.find, string.format, string.char
local concat, mtype, tointeger = table.concat, math.type, math.tointeger
local huge = math.huge

------------------------------------------------------------------------ encode
local escapes = {
    ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
}
for i = 0, 31 do
    local c = char(i)
    if not escapes[c] then escapes[c] = format("\\u%04X", i) end
end
escapes[char(127)] = nil

local function encodeString(s)
    if find(s, '[%c"\\]') then
        s = s:gsub('[%c"\\]', function(c) return escapes[c] or c end)
    end
    return '"' .. s .. '"'
end

local function encodeNumber(n)
    if mtype(n) == "integer" then return format("%d", n) end
    if n ~= n or n == huge or n == -huge then error("Cannot encode NaN or Inf", 0) end
    local i = tointeger(n)
    if i then return format("%d", i) end
    -- 最短往返表示（同 RapidJSON Grisu2 的结果）
    local s = format("%.15g", n)
    if tonumber(s) ~= n then
        s = format("%.16g", n)
        if tonumber(s) ~= n then s = format("%.17g", n) end
    end
    -- 指数写法对齐 RapidJSON：1e-07 -> 1e-7, 1e+30 -> 1e30
    s = s:gsub("e%+?(%-?)0*(%d)", "e%1%2")
    return s
end

local function isArray(t)
    local n = #t
    local count = 0
    for k in pairs(t) do
        if mtype(k) ~= "integer" or k < 1 or k > n then return false end
        count = count + 1
    end
    return count == n and n > 0
end

local encodeValue
local function encodeTable(t, depth, out)
    if depth > 64 then error("Max nesting depth exceeded", 0) end
    if isArray(t) then
        out[#out + 1] = "["
        for i = 1, #t do
            if i > 1 then out[#out + 1] = "," end
            encodeValue(t[i], depth + 1, out)
        end
        out[#out + 1] = "]"
        return
    end
    out[#out + 1] = "{"
    local first = true
    for k, v in pairs(t) do
        local key
        local kt = type(k)
        if kt == "string" then key = k
        elseif kt == "number" then
            if mtype(k) == "integer" then key = format("%d", k) else key = format("%g", k) end
        end
        if key ~= nil then
            if not first then out[#out + 1] = "," end
            first = false
            out[#out + 1] = encodeString(key)
            out[#out + 1] = ":"
            encodeValue(v, depth + 1, out)
        end
    end
    out[#out + 1] = "}"
end

encodeValue = function(v, depth, out)
    local t = type(v)
    if t == "string" then out[#out + 1] = encodeString(v)
    elseif t == "number" then out[#out + 1] = encodeNumber(v)
    elseif t == "boolean" then out[#out + 1] = v and "true" or "false"
    elseif t == "table" then
        if getmetatable(v) ~= nil and getmetatable(v).__name then
            -- Vector3 等引擎对象 -> null
            out[#out + 1] = "null"
        else
            encodeTable(v, depth, out)
        end
    else out[#out + 1] = "null" end
end

function cjson.encode(v)
    local out = {}
    encodeValue(v, 0, out)
    return concat(out)
end

------------------------------------------------------------------------ decode
local decodeValue

local function skip(s, i)
    local _, e = find(s, "^[ \n\r\t]*", i)
    return e + 1
end

local function decodeError(s, i, msg)
    error(format("Expected %s at character %d", msg, i), 0)
end

local utf8char = utf8.char
local function decodeStringAt(s, i)
    -- s[i] == '"'
    local j = i + 1
    local parts, np = nil, 0
    while true do
        local a, b = find(s, '["\\]', j)
        if not a then decodeError(s, i, "closing quote") end
        local c = byte(s, a)
        if c == 34 then
            local piece = sub(s, j, a - 1)
            if parts then
                np = np + 1; parts[np] = piece
                return concat(parts), a + 1
            end
            return piece, a + 1
        end
        parts = parts or {}
        np = np + 1; parts[np] = sub(s, j, a - 1)
        local e = byte(s, a + 1)
        if e == 117 then -- \uXXXX
            local hex = sub(s, a + 2, a + 5)
            local cp = tonumber(hex, 16)
            if not cp then decodeError(s, a, "hex escape") end
            local nextJ = a + 6
            if cp >= 0xD800 and cp <= 0xDBFF and sub(s, nextJ, nextJ + 1) == "\\u" then
                local lo = tonumber(sub(s, nextJ + 2, nextJ + 5), 16)
                if lo and lo >= 0xDC00 and lo <= 0xDFFF then
                    cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00)
                    nextJ = nextJ + 6
                end
            end
            np = np + 1; parts[np] = utf8char(cp)
            j = nextJ
        else
            local map = { [34] = '"', [92] = "\\", [47] = "/", [98] = "\b", [102] = "\f", [110] = "\n", [114] = "\r", [116] = "\t" }
            local r = map[e]
            if not r then decodeError(s, a, "valid escape") end
            np = np + 1; parts[np] = r
            j = a + 2
        end
    end
end

local function decodeNumber(s, i)
    local a, b = find(s, "^-?%d+", i)
    if not a then decodeError(s, i, "value") end
    local isFloat = false
    local c = byte(s, b + 1)
    if c == 46 then -- .
        local _, b2 = find(s, "^%d+", b + 2)
        if not b2 then decodeError(s, b + 1, "digit") end
        b = b2; isFloat = true
        c = byte(s, b + 1)
    end
    if c == 101 or c == 69 then -- e/E
        local _, b2 = find(s, "^[+-]?%d+", b + 2)
        if not b2 then decodeError(s, b + 1, "exponent") end
        b = b2; isFloat = true
    end
    local str = sub(s, i, b)
    local n
    if isFloat then
        n = tonumber(str) + 0.0
    else
        n = math.tointeger(tonumber(str))
        if n == nil then n = tonumber(str) + 0.0 end
    end
    return n, b + 1
end

decodeValue = function(s, i, depth)
    i = skip(s, i)
    local c = byte(s, i)
    if c == 123 then -- {
        if depth >= 64 then error("Max nesting depth exceeded", 0) end
        local t = {}
        i = skip(s, i + 1)
        if byte(s, i) == 125 then return t, i + 1 end
        while true do
            if byte(s, i) ~= 34 then decodeError(s, i, "string key") end
            local k
            k, i = decodeStringAt(s, i)
            i = skip(s, i)
            if byte(s, i) ~= 58 then decodeError(s, i, "':'") end
            local v
            v, i = decodeValue(s, i + 1, depth + 1)
            t[k] = v
            i = skip(s, i)
            local d = byte(s, i)
            if d == 44 then i = skip(s, i + 1)
            elseif d == 125 then return t, i + 1
            else decodeError(s, i, "',' or '}'") end
        end
    elseif c == 91 then -- [
        if depth >= 64 then error("Max nesting depth exceeded", 0) end
        local t = {}
        local n = 0
        i = skip(s, i + 1)
        if byte(s, i) == 93 then return t, i + 1 end
        while true do
            local v
            v, i = decodeValue(s, i, depth + 1)
            n = n + 1
            t[n] = v
            i = skip(s, i)
            local d = byte(s, i)
            if d == 44 then i = i + 1
            elseif d == 93 then return t, i + 1
            else decodeError(s, i, "',' or ']'") end
        end
    elseif c == 34 then
        return decodeStringAt(s, i)
    elseif c == 116 then
        if sub(s, i, i + 3) == "true" then return true, i + 4 end
    elseif c == 102 then
        if sub(s, i, i + 4) == "false" then return false, i + 5 end
    elseif c == 110 then
        if sub(s, i, i + 3) == "null" then return nil, i + 4 end
    elseif c == 45 or (c and c >= 48 and c <= 57) then
        return decodeNumber(s, i)
    end
    decodeError(s, i, "value")
end

function cjson.decode(s)
    if type(s) ~= "string" then error("bad argument #1 to 'decode' (string expected)", 2) end
    local v, i = decodeValue(s, 1, 0)
    i = skip(s, i)
    if i <= #s then decodeError(s, i, "end of input") end
    return v
end

function cjson.null() return nil end

return cjson
