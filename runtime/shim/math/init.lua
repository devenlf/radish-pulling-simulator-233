-- UrhoX math API in pure Lua (Urho3D 1.8 semantics).
--   require("shim.math") installs into _G:
--     classes   Vector2 Vector3 Vector4 IntVector2 IntVector3 Quaternion Color
--               Matrix2 Matrix3 Matrix3x4 Matrix4 Rect IntRect BoundingBox
--               Sphere Plane Ray Frustum Polyhedron
--     constants M_PI M_EPSILON ... OUTSIDE/INTERSECTS/INSIDE, PLANE_*, NUM_FRUSTUM_*
--     functions Clamp Lerp Random RandomInt Sin ... VectorLerp ... ToVector3 ...
--   and returns the module table M (integrator API: M.newVector3(x,y,z) etc.
--   take already-float args and skip overload dispatch; M.typeOf(v) -> type
--   name; M.clone(v); M.mt[TypeName] metatables; M.install(env)).
-- See docs/port/workstreams/math.md.
local prefix = ...
if type(prefix) ~= "string" then prefix = "shim.math" end
prefix = prefix:gsub("%.init$", "")

local M = {}
local parts = { "core", "vector", "quaternion", "color", "matrix", "geometry", "misc" }
for i = 1, #parts do
  local build = require(prefix .. "." .. parts[i])
  build(M)
end

local C = M.constants
C.PLANE_NEAR, C.PLANE_LEFT, C.PLANE_RIGHT, C.PLANE_UP, C.PLANE_DOWN, C.PLANE_FAR = 0, 1, 2, 3, 4, 5
C.NUM_FRUSTUM_PLANES, C.NUM_FRUSTUM_VERTICES = 6, 8

M.classNames = {
  "Vector2", "Vector3", "Vector4", "IntVector2", "IntVector3", "Quaternion", "Color",
  "Matrix2", "Matrix3", "Matrix3x4", "Matrix4", "Rect", "IntRect", "BoundingBox",
  "Sphere", "Plane", "Ray", "Frustum", "Polyhedron",
}

-- Installs classes, constants and functions into `env` (default _G).
function M.install(env)
  env = env or _G
  for i = 1, #M.classNames do
    local n = M.classNames[i]
    env[n] = M.class[n]
  end
  for k, v in pairs(M.constants) do env[k] = v end
  for k, v in pairs(M.functions) do env[k] = v end
  return env
end

M.install(_G)
return M
