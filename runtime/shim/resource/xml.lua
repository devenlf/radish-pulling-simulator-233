-- XMLFile / XMLElement：纯 Lua 解析与生成（Urho XMLElement 的 Lua API 子集）。
local Class = require("shim.core.class")

local Lib = {}

------------------------------------------------------------------------ 解析
local entities = { lt = "<", gt = ">", amp = "&", quot = '"', apos = "'" }
local function unescape(s)
    if not s:find("&", 1, true) then return s end
    return (s:gsub("&(#?x?)(%w+);", function(kind, v)
        if kind == "" then return entities[v] or ("&" .. v .. ";") end
        local n = kind == "#x" and tonumber(v, 16) or tonumber(v)
        return n and utf8.char(n) or ""
    end))
end
local function escape(s)
    return (tostring(s):gsub("[<>&\"]", { ["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;", ['"'] = "&quot;" }))
end

local function newNode(name, parent)
    return { name = name, attrs = {}, order = {}, children = {}, text = "", parent = parent }
end

function Lib.parse(src)
    local root = newNode("#document")
    local cur = root
    local i = 1
    local n = #src
    while i <= n do
        local lt = src:find("<", i, true)
        if not lt then
            local text = src:sub(i)
            if cur ~= root then cur.text = cur.text .. unescape(text) end
            break
        end
        if lt > i and cur ~= root then cur.text = cur.text .. unescape(src:sub(i, lt - 1)) end
        local c = src:sub(lt + 1, lt + 1)
        if c == "?" then
            local e = src:find("?>", lt, true); if not e then return nil, "unterminated PI" end
            i = e + 2
        elseif src:sub(lt, lt + 3) == "<!--" then
            local e = src:find("-->", lt, true); if not e then return nil, "unterminated comment" end
            i = e + 3
        elseif src:sub(lt, lt + 8) == "<![CDATA[" then
            local e = src:find("]]>", lt, true); if not e then return nil, "unterminated CDATA" end
            cur.text = cur.text .. src:sub(lt + 9, e - 1)
            i = e + 3
        elseif c == "!" then
            local e = src:find(">", lt, true); if not e then return nil, "bad declaration" end
            i = e + 1
        elseif c == "/" then
            local e = src:find(">", lt, true); if not e then return nil, "bad close tag" end
            local name = src:sub(lt + 2, e - 1):match("^%s*([^%s]+)")
            if cur.name ~= name then return nil, "mismatched close tag " .. tostring(name) end
            cur = cur.parent
            i = e + 1
        else
            local _, nameEnd, name = src:find("^([^%s/>]+)", lt + 1)
            if not name then return nil, "bad tag" end
            local node = newNode(name, cur)
            cur.children[#cur.children + 1] = node
            local j = nameEnd + 1
            while true do
                local _, e1 = src:find("^%s*", j); j = e1 + 1
                local ch = src:sub(j, j)
                if ch == ">" then cur = node; i = j + 1; break end
                if ch == "/" and src:sub(j + 1, j + 1) == ">" then i = j + 2; break end
                local _, ae, an = src:find("^([^%s=/>]+)%s*=%s*", j)
                if not an then return nil, "bad attribute in <" .. name .. ">" end
                local q = src:sub(ae + 1, ae + 1)
                local ve = src:find(q, ae + 2, true)
                if (q ~= '"' and q ~= "'") or not ve then return nil, "bad attribute value" end
                local value = unescape(src:sub(ae + 2, ve - 1))
                if node.attrs[an] == nil then node.order[#node.order + 1] = an end
                node.attrs[an] = value
                j = ve + 1
            end
        end
    end
    if cur ~= root then return nil, "unclosed element " .. cur.name end
    return root
end

local function serialize(node, indent, out, level)
    local pad = string.rep(indent, level)
    local parts = { pad, "<", node.name }
    for _, k in ipairs(node.order) do
        parts[#parts + 1] = " " .. k .. '="' .. escape(node.attrs[k]) .. '"'
    end
    if #node.children == 0 and node.text == "" then
        parts[#parts + 1] = " />"
        out[#out + 1] = table.concat(parts)
        return
    end
    parts[#parts + 1] = ">"
    if #node.children == 0 then
        parts[#parts + 1] = escape(node.text) .. "</" .. node.name .. ">"
        out[#out + 1] = table.concat(parts)
        return
    end
    out[#out + 1] = table.concat(parts)
    for _, c in ipairs(node.children) do serialize(c, indent, out, level + 1) end
    out[#out + 1] = pad .. "</" .. node.name .. ">"
end

------------------------------------------------------------------------ XMLElement
local XMLElement = Class.define("XMLElement")
local M, G = XMLElement.methods, XMLElement.getters
local function wrap(file, node) return Class.new(XMLElement, { _file = file, _n = node }) end
Lib.wrap = wrap
local NULL = Class.new(XMLElement, {})

M.IsNull = function(e) return e._n == nil end
M.NotNull = function(e) return e._n ~= nil end
G.isNull = M.IsNull
G.notNull = M.NotNull
M.GetName = function(e) return e._n and e._n.name or "" end
G.name = M.GetName
M.GetParent = function(e)
    local p = e._n and e._n.parent
    if not p or p.name == "#document" then return NULL end
    return wrap(e._file, p)
end
G.parent = M.GetParent
M.GetFile = function(e) return e._file end
G.file = M.GetFile
M.GetChild = function(e, name)
    if not e._n then return NULL end
    for _, c in ipairs(e._n.children) do
        if name == nil or name == "" or c.name == name then return wrap(e._file, c) end
    end
    return NULL
end
M.HasChild = function(e, name) return M.GetChild(e, name)._n ~= nil end
M.GetNext = function(e, name)
    local n = e._n
    if not n or not n.parent then return NULL end
    local sib = n.parent.children
    local found = false
    for _, c in ipairs(sib) do
        if found and (name == nil or name == "" or c.name == name) then return wrap(e._file, c) end
        if c == n then found = true end
    end
    return NULL
end
M.GetNumAttributes = function(e) return e._n and #e._n.order or 0 end
G.numAttributes = M.GetNumAttributes
M.HasAttribute = function(e, name) return e._n ~= nil and e._n.attrs[name] ~= nil end
M.GetAttribute = function(e, name) return e._n and e._n.attrs[name or ""] or "" end
M.GetAttributeNames = function(e)
    local out = {}
    for i, k in ipairs(e._n and e._n.order or {}) do out[i] = k end
    return out
end
M.GetAttributeLower = function(e, name) return M.GetAttribute(e, name):lower() end
M.GetAttributeUpper = function(e, name) return M.GetAttribute(e, name):upper() end
M.GetValue = function(e) return e._n and e._n.text or "" end
G.value = M.GetValue
local function nums(s)
    local out = {}
    for v in s:gmatch("[^%s]+") do out[#out + 1] = tonumber(v) or 0 end
    return out
end
M.GetBool = function(e, name)
    local v = M.GetAttribute(e, name):lower()
    return v == "true" or v == "1" or v == "yes"
end
M.GetInt = function(e, name) local v = tonumber(M.GetAttribute(e, name)); return v and math.tointeger(v // 1) or 0 end
M.GetUInt = M.GetInt
M.GetFloat = function(e, name) return (tonumber(M.GetAttribute(e, name)) or 0) + 0.0 end
M.GetDouble = M.GetFloat
M.GetVector2 = function(e, name) local t = nums(M.GetAttribute(e, name)); return Vector2(t[1] or 0, t[2] or 0) end
M.GetVector3 = function(e, name) local t = nums(M.GetAttribute(e, name)); return Vector3(t[1] or 0, t[2] or 0, t[3] or 0) end
M.GetVector4 = function(e, name) local t = nums(M.GetAttribute(e, name)); return Vector4(t[1] or 0, t[2] or 0, t[3] or 0, t[4] or 0) end
M.GetVector = M.GetVector4
M.GetQuaternion = function(e, name)
    local t = nums(M.GetAttribute(e, name))
    if #t == 3 then return Quaternion(t[1], t[2], t[3]) end
    return Quaternion(t[1] or 1, t[2] or 0, t[3] or 0, t[4] or 0)
end
M.GetColor = function(e, name) local t = nums(M.GetAttribute(e, name)); return Color(t[1] or 0, t[2] or 0, t[3] or 0, t[4] or 1) end
M.GetIntVector2 = function(e, name) local t = nums(M.GetAttribute(e, name)); return IntVector2(t[1] or 0, t[2] or 0) end
M.GetBoundingBox = function(e)
    return BoundingBox(M.GetVector3(e, "min"), M.GetVector3(e, "max"))
end
M.GetResourceRef = function(e)
    local v = M.GetAttribute(e, "value")
    local t, name = v:match("^([^;]*);(.*)$")
    return { type = t or "", name = name or v }
end
M.GetVariantValue = function(e) return M.GetAttribute(e, "value") end

-- 写入
M.CreateChild = function(e, name)
    if not e._n then return NULL end
    local c = newNode(name or "", e._n)
    e._n.children[#e._n.children + 1] = c
    return wrap(e._file, c)
end
M.RemoveChild = function(e, arg)
    if not e._n then return false end
    local ch = e._n.children
    for i, c in ipairs(ch) do
        if (type(arg) == "string" and c.name == arg) or (type(arg) == "table" and arg._n == c) or (arg == nil) then
            table.remove(ch, i)
            return true
        end
    end
    return false
end
M.RemoveChildren = function(e, name)
    if not e._n then return false end
    local ch = e._n.children
    for i = #ch, 1, -1 do
        if name == nil or name == "" or ch[i].name == name then table.remove(ch, i) end
    end
    return true
end
M.Remove = function(e)
    local n = e._n
    if not n or not n.parent then return false end
    for i, c in ipairs(n.parent.children) do
        if c == n then table.remove(n.parent.children, i) return true end
    end
    return false
end
M.SetAttribute = function(e, name, value)
    if not e._n then return false end
    if value == nil then value, name = name, "" end
    if type(value) == "boolean" then value = value and "true" or "false" end
    if e._n.attrs[name] == nil then e._n.order[#e._n.order + 1] = name end
    e._n.attrs[name] = tostring(value)
    return true
end
M.RemoveAttribute = function(e, name)
    if not e._n or e._n.attrs[name] == nil then return false end
    e._n.attrs[name] = nil
    for i, k in ipairs(e._n.order) do if k == name then table.remove(e._n.order, i) break end end
    return true
end
M.SetValue = function(e, v) if e._n then e._n.text = tostring(v) end return e._n ~= nil end
G.value = M.GetValue
XMLElement.setters.value = M.SetValue
local function fmt(v) if math.type(v) == "integer" then return tostring(v) end return string.format("%g", v) end
M.SetBool = function(e, name, v) return M.SetAttribute(e, name, v and "true" or "false") end
M.SetInt = function(e, name, v) return M.SetAttribute(e, name, tostring(math.tointeger(v) or v)) end
M.SetUInt = M.SetInt
M.SetFloat = function(e, name, v) return M.SetAttribute(e, name, fmt(v)) end
M.SetDouble = M.SetFloat
M.SetVector2 = function(e, name, v) return M.SetAttribute(e, name, fmt(v.x) .. " " .. fmt(v.y)) end
M.SetVector3 = function(e, name, v) return M.SetAttribute(e, name, fmt(v.x) .. " " .. fmt(v.y) .. " " .. fmt(v.z)) end
M.SetVector4 = function(e, name, v) return M.SetAttribute(e, name, fmt(v.x) .. " " .. fmt(v.y) .. " " .. fmt(v.z) .. " " .. fmt(v.w)) end
M.SetQuaternion = function(e, name, q) return M.SetAttribute(e, name, fmt(q.w) .. " " .. fmt(q.x) .. " " .. fmt(q.y) .. " " .. fmt(q.z)) end
M.SetColor = function(e, name, c) return M.SetAttribute(e, name, fmt(c.r) .. " " .. fmt(c.g) .. " " .. fmt(c.b) .. " " .. fmt(c.a)) end
M.SetBoundingBox = function(e, bb)
    return M.SetVector3(e, "min", bb.min) and M.SetVector3(e, "max", bb.max)
end
M.SetVariant = function(e, v)
    M.SetAttribute(e, "type", type(v) == "number" and "Float" or "String")
    return M.SetAttribute(e, "value", tostring(v))
end
G.raw = function(e) return e._n end

------------------------------------------------------------------------ XMLFile
local XMLFile = Class.define("XMLFile")
local FM, FG = XMLFile.methods, XMLFile.getters
FM.GetRoot = function(f, name)
    local doc = f._doc
    local r = doc and doc.children[1]
    if not r or (name and name ~= "" and r.name ~= name) then return NULL end
    return wrap(f, r)
end
FG.root = FM.GetRoot
FM.CreateRoot = function(f, name)
    f._doc = newNode("#document")
    local r = newNode(name or "", f._doc)
    f._doc.children[1] = r
    return wrap(f, r)
end
FM.GetOrCreateRoot = function(f, name)
    local r = FM.GetRoot(f, name)
    if r._n then return r end
    return FM.CreateRoot(f, name)
end
FM.FromString = function(f, s)
    local doc, err = Lib.parse(s)
    if not doc then return false end
    f._doc = doc
    return true
end
FM.ToString = function(f, indent)
    local r = f._doc and f._doc.children[1]
    if not r then return "" end
    local out = { '<?xml version="1.0"?>' }
    serialize(r, indent or "\t", out, 0)
    return table.concat(out, "\n") .. "\n"
end
FM.GetName = function(f) return f._name or "" end
FG.name = FM.GetName
FM.Save = function(f, dest, indent)
    if dest and dest.WriteString then
        local s = FM.ToString(f, indent)
        dest:Write(s)
        return true
    end
    return false
end
FM.Patch = function(f, patch) return false end
FM.Load = function(f, src)
    local s = type(src) == "string" and src or (src and src.ReadAll and src:ReadAll()) or nil
    if not s then return false end
    return FM.FromString(f, s)
end
FM.GetMemoryUse = function() return 0 end

function Lib.newFile(name, text)
    local f = Class.new(XMLFile, { _name = name or "" })
    if text then
        local doc = Lib.parse(text)
        if not doc then return nil end
        f._doc = doc
    end
    return f
end
Class.expose(XMLFile, function() return Lib.newFile() end)
Lib.NULL = NULL
Lib.XMLFile, Lib.XMLElement = XMLFile, XMLElement
return Lib
