-- Node:LoadXML / Scene:LoadXML / Node:Load：读取 Urho 场景/prefab XML。
local NodeLib = require("shim.scene.node")
local X = require("shim.scene.xform")
local XML = require("shim.resource.xml")

local NM = NodeLib.Node.methods
local Lib = {}

local function nums(s)
    local out = {}
    for v in tostring(s or ""):gmatch("[^%s]+") do out[#out + 1] = tonumber(v) or 0 end
    return out
end

local function eachChild(el, name, fn)
    local c = el:GetChild(name)
    while c:NotNull() do
        fn(c)
        c = c:GetNext(name)
    end
end

local function nodeAttr(n, name, el)
    local v = el:GetAttribute("value")
    if name == "Name" then
        n._name = v
    elseif name == "Is Enabled" then
        n:SetEnabled(v == "true" or v == "1")
    elseif name == "Position" then
        local t = nums(v)
        NodeLib.setPos(n, t[1] or 0, t[2] or 0, t[3] or 0)
    elseif name == "Rotation" then
        local t = nums(v)
        if #t == 3 then
            n:SetRotation(Quaternion(t[1], t[2], t[3]))
        else
            NodeLib.setRot(n, t[1] or 1, t[2] or 0, t[3] or 0, t[4] or 0)
        end
    elseif name == "Scale" then
        local t = nums(v)
        NodeLib.setScl(n, t[1] or 1, t[2] or 1, t[3] or 1)
    elseif name == "Direction" then
        -- 只用于内置 LightGroup 预设
        local t = nums(v)
        NodeLib.setRot(n, X.qFromRotationTo(0, 0, 1, t[1] or 0, t[2] or 0, t[3] or 1))
    elseif name == "Tags" then
        eachChild(el, "string", function(s) n:AddTag(s:GetAttribute("value")) end)
    elseif name == "Variables" then
        eachChild(el, "variant", function(var)
            local hash = var:GetAttribute("hash")
            local key = var:HasAttribute("name") and var:GetAttribute("name") or hash
            local t = var:GetAttribute("type")
            local value = var:GetAttribute("value")
            if t == "Int" then value = math.tointeger(tonumber(value)) or 0
            elseif t == "Float" or t == "Double" then value = (tonumber(value) or 0) + 0.0
            elseif t == "Bool" then value = value == "true" end
            n:SetVar(key, value)
        end)
    end
end

local afterLoad = {}

local function loadComponent(n, el)
    local typeName = el:GetAttribute("type")
    local c = n:CreateComponent(typeName)
    if not c then return true end
    eachChild(el, "attribute", function(a)
        local name = a:GetAttribute("name")
        if c.SetAttribute then
            -- 资源引用列表等直接把原字符串交给组件
            c:SetAttribute(name, a:GetAttribute("value"))
        end
    end)
    if c._afterLoad then afterLoad[#afterLoad + 1] = c end
    return true
end

local function loadNode(n, el)
    eachChild(el, "attribute", function(a) nodeAttr(n, a:GetAttribute("name"), a) end)
    eachChild(el, "component", function(c) loadComponent(n, c) end)
    eachChild(el, "node", function(child)
        local cn = n:CreateChild("")
        loadNode(cn, child)
    end)
    return true
end

local function load(n, el)
    if not el or el:IsNull() then return false end
    n:RemoveAllChildren()
    n:RemoveAllComponents()
    local outer = #afterLoad
    local ok, err = pcall(loadNode, n, el)
    -- 组件的收尾（例如 AnimatedModel 分配/创建骨骼节点）
    for i = #afterLoad, outer + 1, -1 do
        local c = table.remove(afterLoad, i)
        if c._node then c:_afterLoad() end
    end
    if not ok then
        log:Write(LOG_ERROR, "LoadXML failed: " .. tostring(err))
        return false
    end
    return true
end
Lib.load = load

NM.LoadXML = function(n, src)
    -- 参数可以是 XMLElement，也可以是 XMLFile / File
    if type(src) == "table" then
        if src.GetRoot then return load(n, src:GetRoot()) end
        if src._isBuffer then
            local f = XML.newFile("", src:ReadAll())
            return f and load(n, f:GetRoot()) or false
        end
    end
    return load(n, src)
end
NM.Load = function(n, src)
    -- 二进制场景格式不支持
    return false
end
NM.LoadJSON = function() return false end
NM.SaveXML = function() return false end
NM.SaveJSON = function() return false end
NM.Save = function() return false end

local SM = NodeLib.Scene.methods
SM.LoadXML = NM.LoadXML
SM.LoadAsyncXML = function(s, file) return NM.LoadXML(s, file) end
SM.InstantiateXML = function(s, src, pos, rot, mode)
    local el = src
    if type(src) == "table" and src.GetRoot then el = src:GetRoot() end
    local n = s:CreateChild("")
    if not load(n, el) then n:Remove() return nil end
    n:SetTransform(pos, rot)
    return n
end

return Lib
