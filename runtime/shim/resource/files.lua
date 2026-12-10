-- File / VectorBuffer / FileSystem
-- 用户文件（存档等）落在宿主存储（__host.storeRead/storeWrite，键是原相对路径）；
-- 资源包里的只读文件通过 __host.fileRead 读取。
local Class = require("shim.core.class")
local H = __host

local Lib = {}
local spack, sunpack = string.pack, string.unpack

------------------------------------------------------------------------ 共用的读写缓冲
-- 缓冲对象字段：_data（已拼接的字符串）、_parts（待拼接）、_pos（0 基读写位置）
local function flatten(b)
    local parts = b._parts
    if parts and #parts > 0 then
        b._data = (b._data or "") .. table.concat(parts)
        b._parts = {}
    end
    return b._data or ""
end

local function totalLen(b)
    local n = b._len
    if n == nil then n = #flatten(b); b._len = n end
    return n
end

local function writeBytes(b, s)
    local pos = b._pos
    local len = totalLen(b)
    if pos == len then
        -- 追加：不拼接，放进 _parts
        local parts = b._parts
        parts[#parts + 1] = s
        b._len = len + #s
    else
        local data = flatten(b)
        b._data = data:sub(1, pos) .. s .. data:sub(pos + #s + 1)
        b._len = #b._data
    end
    b._pos = pos + #s
    b._dirty = true
    return true
end

local function readBytes(b, n)
    local data = flatten(b)
    local pos = b._pos
    local s = data:sub(pos + 1, pos + n)
    b._pos = pos + #s
    return s
end

local function streamMethods(C)
    local M, G, S = C.methods, C.getters, C.setters
    M.GetSize = function(b) return #flatten(b) end
    G.size = M.GetSize
    M.GetPosition = function(b) return b._pos end
    G.position = M.GetPosition
    M.Seek = function(b, p) local size = #flatten(b); if p > size then p = size end; b._pos = p; return p end
    M.SeekRelative = function(b, d) return M.Seek(b, math.max(0, b._pos + d)) end
    M.IsEof = function(b) return b._pos >= #flatten(b) end
    G.eof = M.IsEof
    M.GetChecksum = function(b)
        local data = flatten(b)
        local h = 0
        for i = 1, #data do h = (string.byte(data, i) + (h << 6) + (h << 16) - h) & 0xffffffff end
        return h
    end
    G.checksum = M.GetChecksum
    -- 读
    M.ReadString = function(b)
        local data = flatten(b)
        local pos = b._pos
        local z = data:find("\0", pos + 1, true)
        local s
        if z then s = data:sub(pos + 1, z - 1); b._pos = z
        else s = data:sub(pos + 1); b._pos = #data end
        return s
    end
    M.ReadLine = function(b)
        local data = flatten(b)
        local pos = b._pos
        if pos >= #data then return "" end
        local e = data:find("[\r\n]", pos + 1)
        local s
        if e then
            s = data:sub(pos + 1, e - 1)
            local nextPos = e
            if data:sub(e, e) == "\r" and data:sub(e + 1, e + 1) == "\n" then nextPos = e + 1 end
            b._pos = nextPos
        else
            s = data:sub(pos + 1); b._pos = #data
        end
        return s
    end
    M.ReadAll = function(b) local s = flatten(b):sub(b._pos + 1); b._pos = #flatten(b); return s end
    M.ReadText = M.ReadAll
    M.Read = function(b, n) return readBytes(b, n) end
    M.ReadFileID = function(b) return readBytes(b, 4) end
    local function rd(fmt, size)
        return function(b)
            local s = readBytes(b, size)
            if #s < size then return 0 end
            return (sunpack(fmt, s))
        end
    end
    M.ReadInt = rd("<i4", 4); M.ReadUInt = rd("<I4", 4)
    M.ReadShort = rd("<i2", 2); M.ReadUShort = rd("<I2", 2)
    M.ReadByte = rd("<i1", 1); M.ReadUByte = rd("<I1", 1)
    M.ReadInt64 = rd("<i8", 8); M.ReadUInt64 = rd("<i8", 8)
    M.ReadFloat = rd("<f", 4); M.ReadDouble = rd("<d", 8)
    M.ReadBool = function(b) return M.ReadUByte(b) ~= 0 end
    M.ReadVector2 = function(b) return Vector2(M.ReadFloat(b), M.ReadFloat(b)) end
    M.ReadVector3 = function(b) return Vector3(M.ReadFloat(b), M.ReadFloat(b), M.ReadFloat(b)) end
    M.ReadVector4 = function(b) return Vector4(M.ReadFloat(b), M.ReadFloat(b), M.ReadFloat(b), M.ReadFloat(b)) end
    M.ReadQuaternion = function(b) return Quaternion(M.ReadFloat(b), M.ReadFloat(b), M.ReadFloat(b), M.ReadFloat(b)) end
    M.ReadColor = function(b) return Color(M.ReadFloat(b), M.ReadFloat(b), M.ReadFloat(b), M.ReadFloat(b)) end
    M.ReadVLE = function(b)
        local ret, shift = 0, 0
        repeat
            local byte = M.ReadUByte(b)
            ret = ret | ((byte & 0x7f) << shift)
            shift = shift + 7
        until byte < 0x80 or shift > 28
        return ret
    end
    M.ReadStringHash = function(b) return M.ReadUInt(b) end
    -- 写
    M.WriteString = function(b, s) return writeBytes(b, tostring(s) .. "\0") end
    M.WriteLine = function(b, s) return writeBytes(b, tostring(s) .. "\n") end
    M.Write = function(b, s)
        if type(s) == "table" and s._isBuffer then s = flatten(s) end
        writeBytes(b, tostring(s))
        return #tostring(s)
    end
    M.WriteFileID = function(b, s) return writeBytes(b, (tostring(s) .. "    "):sub(1, 4)) end
    local function wr(fmt)
        return function(b, v) return writeBytes(b, spack(fmt, v)) end
    end
    M.WriteInt = function(b, v) return writeBytes(b, spack("<i4", math.tointeger(v) or 0)) end
    M.WriteUInt = function(b, v) return writeBytes(b, spack("<I4", (math.tointeger(v) or 0) & 0xffffffff)) end
    M.WriteShort = function(b, v) return writeBytes(b, spack("<i2", math.tointeger(v) or 0)) end
    M.WriteUShort = function(b, v) return writeBytes(b, spack("<I2", (math.tointeger(v) or 0) & 0xffff)) end
    M.WriteByte = function(b, v) return writeBytes(b, spack("<i1", math.tointeger(v) or 0)) end
    M.WriteUByte = function(b, v) return writeBytes(b, spack("<I1", (math.tointeger(v) or 0) & 0xff)) end
    M.WriteInt64 = function(b, v) return writeBytes(b, spack("<i8", math.tointeger(v) or 0)) end
    M.WriteUInt64 = M.WriteInt64
    M.WriteFloat = wr("<f")
    M.WriteDouble = wr("<d")
    M.WriteBool = function(b, v) return writeBytes(b, spack("<I1", v and 1 or 0)) end
    M.WriteVector2 = function(b, v) return writeBytes(b, spack("<ff", v.x, v.y)) end
    M.WriteVector3 = function(b, v) return writeBytes(b, spack("<fff", v.x, v.y, v.z)) end
    M.WriteVector4 = function(b, v) return writeBytes(b, spack("<ffff", v.x, v.y, v.z, v.w)) end
    M.WriteQuaternion = function(b, q) return writeBytes(b, spack("<ffff", q.w, q.x, q.y, q.z)) end
    M.WriteColor = function(b, c) return writeBytes(b, spack("<ffff", c.r, c.g, c.b, c.a)) end
    M.WriteVLE = function(b, v)
        local out = {}
        repeat
            local byte = v & 0x7f
            v = v >> 7
            if v > 0 then byte = byte | 0x80 end
            out[#out + 1] = string.char(byte)
        until v == 0
        return writeBytes(b, table.concat(out))
    end
end
Lib.flatten = flatten

------------------------------------------------------------------------ VectorBuffer
local VectorBuffer = Class.define("VectorBuffer")
streamMethods(VectorBuffer)
do
    local M = VectorBuffer.methods
    M.GetData = function(b) return flatten(b) end
    M.SetData = function(b, s, size)
        if type(s) == "table" and s._isBuffer then s = flatten(s) end
        b._data = tostring(s or ""); b._parts = {}; b._pos = 0; b._len = nil
    end
    M.Clear = function(b) b._data = ""; b._parts = {}; b._pos = 0; b._len = 0 end
    M.Resize = function(b, n)
        local d = flatten(b)
        if n < #d then b._data = d:sub(1, n) else b._data = d .. string.rep("\0", n - #d) end
        b._len = n
        if b._pos > n then b._pos = n end
    end
    M.GetName = function() return "" end
    VectorBuffer.getters.name = M.GetName
end
local function newVectorBuffer(data)
    local b = Class.new(VectorBuffer, { _data = "", _parts = {}, _pos = 0, _isBuffer = true })
    if data ~= nil then VectorBuffer.methods.SetData(b, data) end
    return b
end
Lib.newVectorBuffer = newVectorBuffer
Class.expose(VectorBuffer, newVectorBuffer)

------------------------------------------------------------------------ File
local File = Class.define("File")
streamMethods(File)
do
    local M, G = File.methods, File.getters
    M.IsOpen = function(f) return f._open == true end
    G.open = M.IsOpen
    M.GetName = function(f) return f._name or "" end
    G.name = M.GetName
    M.SetName = function(f, n) f._name = n end
    M.GetMode = function(f) return f._mode or FILE_READ end
    G.mode = M.GetMode
    M.IsPackaged = function(f) return f._packaged == true end
    M.Flush = function(f)
        if f._open and f._mode ~= FILE_READ and f._dirty then
            local ok = H.storeWrite(f._name, flatten(f))
            f._dirty = false
            return ok ~= false
        end
        return true
    end
    M.Close = function(f)
        if not f._open then return end
        M.Flush(f)
        f._open = false
    end
    M.Dispose = M.Close
    M.Open = function(f, name, mode)
        M.Close(f)
        return Lib.openInto(f, name, mode)
    end
    local baseWrite = M.WriteString
    for _, k in ipairs({ "WriteString", "WriteLine", "Write", "WriteInt", "WriteUInt", "WriteShort", "WriteUShort",
        "WriteByte", "WriteUByte", "WriteFloat", "WriteDouble", "WriteBool", "WriteVector2", "WriteVector3",
        "WriteVector4", "WriteQuaternion", "WriteColor", "WriteVLE", "WriteInt64", "WriteUInt64", "WriteFileID" }) do
        local w = M[k]
        M[k] = function(f, ...)
            if not f._open or f._mode == FILE_READ then return false end
            return w(f, ...)
        end
    end
end
File.mt.__gc = function(f) if f._open then pcall(File.methods.Close, f) end end

local function normPath(p)
    p = tostring(p or ""):gsub("\\", "/")
    return p
end
Lib.normPath = normPath

function Lib.openInto(f, name, mode)
    name = normPath(name)
    mode = mode or FILE_READ
    f._name, f._mode, f._pos, f._parts, f._dirty, f._len = name, mode, 0, {}, false, nil
    if mode == FILE_READ then
        local data = H.storeRead(name)
        if data == nil then
            data = H.fileRead(name)
            f._packaged = data ~= nil
        end
        if data == nil then
            f._open = false
            log:Write(LOG_ERROR, "Could not open file " .. name)
            return false
        end
        f._data = data
    elseif mode == FILE_WRITE then
        f._data = ""
        f._dirty = true -- 以写模式打开即截断
    else
        f._data = H.storeRead(name) or ""
    end
    f._open = true
    return true
end

function Lib.newFile(name, mode)
    local f = Class.new(File, { _data = "", _parts = {}, _pos = 0, _isBuffer = true, _open = false })
    if name ~= nil and name ~= "" then Lib.openInto(f, name, mode) end
    return f
end
function Lib.packagedFile(name, data)
    return Class.new(File, { _data = data, _parts = {}, _pos = 0, _isBuffer = true, _open = true,
        _name = name, _mode = FILE_READ, _packaged = true })
end
Class.expose(File, Lib.newFile)

------------------------------------------------------------------------ FileSystem
local FileSystem = Class.define("FileSystem")
do
    local M = FileSystem.methods
    M.FileExists = function(_, name)
        name = normPath(name)
        return H.storeExists(name) == true or H.fileExists(name) == true
    end
    M.DirExists = function(_, name) return true end
    M.CreateDir = function() return true end
    M.CreateDirs = function() return true end
    M.CreateDirsRecursive = function() return true end
    M.Delete = function(_, name) return H.storeDelete(normPath(name)) ~= false end
    M.Rename = function(_, a, b)
        a, b = normPath(a), normPath(b)
        local data = H.storeRead(a)
        if data == nil then return false end
        H.storeWrite(b, data); H.storeDelete(a)
        return true
    end
    M.Copy = function(_, a, b)
        local data = H.storeRead(normPath(a)) or H.fileRead(normPath(a))
        if data == nil then return false end
        return H.storeWrite(normPath(b), data) ~= false
    end
    M.GetProgramDir = function() return "" end
    M.GetUserDocumentsDir = function() return "" end
    M.GetAppPreferencesDir = function() return "" end
    M.GetCurrentDir = function() return "" end
    M.GetTemporaryDir = function() return "tmp/" end
    M.SetCurrentDir = function() return true end
    M.ScanDir = function(_, path, filter, flags, recursive)
        local list = H.storeList(normPath(path or "")) or ""
        local out = {}
        for name in list:gmatch("[^\n]+") do out[#out + 1] = name end
        return out
    end
    M.GetLastModifiedTime = function() return 0 end
    M.SystemCommand = function() return -1 end
    M.SystemRun = function() return -1 end
    M.SystemOpen = function() return false end
    M.CheckAccess = function() return true end
    M.HasRegisteredPaths = function() return false end
end
Lib.fileSystem = Class.new(FileSystem, {})

return Lib
