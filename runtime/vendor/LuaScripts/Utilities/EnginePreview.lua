-- LuaScripts/Utilities/EnginePreview.lua
-- Entry point for engine preview compatibility layer
-- Supports resource URIs (e.g., uuid://) on old C++ binaries

-- RuntimeMode fallback (default to client mode if C++ binding not available)
if GetRuntimeMode == nil then
    function GetRuntimeMode()
        return "client"
    end
end

if IsServerMode == nil then
    function IsServerMode()
        return false
    end
end

if IsClientMode == nil then
    function IsClientMode()
        return true
    end
end

-- GetNativePlatform fallback (use GetPlatform if C++ binding not available)
if GetNativePlatform == nil then
    function GetNativePlatform()
        return GetPlatform()
    end
end

-- Force UI layout update on startup
if ui then
    local root = ui:GetRoot()
    if root then
        root:UpdateLayout()
    end
end

require('LuaScripts/Utilities/Previews/InputAdaptor')
require('LuaScripts/Utilities/Previews/Scene')
require('LuaScripts/Utilities/Previews/SceneGuard')
require('LuaScripts/Utilities/Previews/UIGuard')
