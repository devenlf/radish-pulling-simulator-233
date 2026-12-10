-- Vector2 / Vector3 / Vector4 / IntVector2 / IntVector3 and the Vector*
-- global helpers. Urho3D 1.8 Vector2.h / Vector3.h / Vector4.h semantics.
-- Instances are plain tables {x=,y=,z=} sharing one metatable per type;
-- float components are stored as Lua floats (the engine stores float32 and
-- pushes Lua floats), int components as Lua integers.
return function(M)
  local setmetatable, getmetatable, type = setmetatable, getmetatable, type
  local sqrt, floor, ceil, acos, sin = math.sqrt, math.floor, math.ceil, math.acos, math.sin
  local sformat, spack, sunpack = string.format, string.pack, string.unpack
  local f32, feq, toint, cround = M.f32, M.feq, M.toint, M.cround
  local typeError = M.typeError
  local RAD2DEG = M.RAD2DEG
  local LARGE_EPSILON = M.LARGE_EPSILON

  local function acosDeg(x) -- Urho3D::Acos (clamped, degrees)
    if x < -1.0 then x = -1.0 elseif x > 1.0 then x = 1.0 end
    return RAD2DEG * acos(x)
  end
  local function fabs(x) if x >= 0.0 then return x end return -x end
  local function floatBits(x) return (sunpack("<I4", spack("<f", x))) end
  -- C-style truncating integer division
  local function idiv(a, b)
    if b == 0 then error("integer division by zero", 3) end
    local q = a // b
    if q < 0 and q * b ~= a then q = q + 1 end
    return q
  end
  local function concat(a, b) return tostring(a) .. tostring(b) end

  local Vector2, V2, V2get, _, V2const, V2clsmt = M.defineClass("Vector2")
  local Vector3, V3, V3get, _, V3const, V3clsmt = M.defineClass("Vector3")
  local Vector4, V4, V4get, _, V4const, V4clsmt = M.defineClass("Vector4")
  local IntVector2, IV2, _, _, IV2const, IV2clsmt = M.defineClass("IntVector2")
  local IntVector3, IV3, _, _, IV3const, IV3clsmt = M.defineClass("IntVector3")

  local function new2(x, y) return setmetatable({ x = x, y = y }, V2) end
  local function new3(x, y, z) return setmetatable({ x = x, y = y, z = z }, V3) end
  local function new4(x, y, z, w) return setmetatable({ x = x, y = y, z = z, w = w }, V4) end
  local function newi2(x, y) return setmetatable({ x = x, y = y }, IV2) end
  local function newi3(x, y, z) return setmetatable({ x = x, y = y, z = z }, IV3) end
  M.newVector2, M.newVector3, M.newVector4 = new2, new3, new4
  M.newIntVector2, M.newIntVector3 = newi2, newi3

  ---------------------------------------------------------------------------
  -- Vector3
  ---------------------------------------------------------------------------
  -- Vector3(), Vector3(v3), Vector3(v2), Vector3(v2, z), Vector3(x, y),
  -- Vector3(x, y, z); Vector3(IntVector3) is deprecated in UrhoX (still works).
  -- `- 0.0` converts integer/numeric-string args to floats (keeps -0.0).
  M.setConstructor(Vector3, V3clsmt, function(_, a, b, c)
    if c ~= nil then
      return setmetatable({ x = a - 0.0, y = b - 0.0, z = c - 0.0 }, V3)
    elseif b ~= nil then
      if type(a) == "table" then
        if getmetatable(a) ~= V2 then typeError("Vector3:new", a, b) end
        return setmetatable({ x = a.x, y = a.y, z = b - 0.0 }, V3)
      end
      return setmetatable({ x = a - 0.0, y = b - 0.0, z = 0.0 }, V3)
    elseif a ~= nil then
      local mt = getmetatable(a)
      if mt == V3 then return setmetatable({ x = a.x, y = a.y, z = a.z }, V3) end
      if mt == V2 then return setmetatable({ x = a.x, y = a.y, z = 0.0 }, V3) end
      if mt == IV3 then
        M.deprecated("Vector3(IntVector3) is deprecated; construct from x/y/z")
        return setmetatable({ x = a.x + 0.0, y = a.y + 0.0, z = a.z + 0.0 }, V3)
      end
      typeError("Vector3:new", a)
    end
    return setmetatable({ x = 0.0, y = 0.0, z = 0.0 }, V3)
  end)

  -- Hot paths: setmetatable inlined, operands checked with type() only.
  -- getmetatable() checks would cost ~30 ns per op, so the vector-vector
  -- branches trust the other operand to be a Vector3 (on device a mismatch
  -- such as `v3 + v4` raises; here it uses the x/y/z fields; see docs).
  V3.__add = function(a, b)
    if type(b) == "number" then return setmetatable({ x = a.x + b, y = a.y + b, z = a.z + b }, V3) end
    if type(a) == "number" then return setmetatable({ x = a + b.x, y = a + b.y, z = a + b.z }, V3) end
    return setmetatable({ x = a.x + b.x, y = a.y + b.y, z = a.z + b.z }, V3)
  end
  V3.__sub = function(a, b)
    return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = a.z - b.z }, V3)
  end
  V3.__mul = function(a, b)
    if type(b) == "number" then return setmetatable({ x = a.x * b, y = a.y * b, z = a.z * b }, V3) end
    if type(a) == "number" then return setmetatable({ x = b.x * a, y = b.y * a, z = b.z * a }, V3) end
    return setmetatable({ x = a.x * b.x, y = a.y * b.y, z = a.z * b.z }, V3)
  end
  V3.__div = function(a, b)
    if type(b) == "number" then return setmetatable({ x = a.x / b, y = a.y / b, z = a.z / b }, V3) end
    return setmetatable({ x = a.x / b.x, y = a.y / b.y, z = a.z / b.z }, V3)
  end
  V3.__unm = function(a) return setmetatable({ x = -a.x, y = -a.y, z = -a.z }, V3) end
  V3.__eq = function(a, b)
    return getmetatable(a) == V3 and getmetatable(b) == V3 and a.x == b.x and a.y == b.y and a.z == b.z
  end
  V3.__clone = function(a) return new3(a.x, a.y, a.z) end
  V3.__concat = concat

  local function len3(v) local x, y, z = v.x, v.y, v.z return sqrt(x * x + y * y + z * z) end
  local FLT_EPSILON = M.FLT_EPSILON
  local function normalized3(v)
    local x, y, z = v.x, v.y, v.z
    local lsq = x * x + y * y + z * z
    -- !Equals(lsq, 1.0f) && lsq > 0  (feq inlined)
    if (lsq + FLT_EPSILON < 1.0 or lsq - FLT_EPSILON > 1.0) and lsq > 0.0 then
      local inv = 1.0 / sqrt(lsq)
      return setmetatable({ x = x * inv, y = y * inv, z = z * inv }, V3)
    end
    return setmetatable({ x = x, y = y, z = z }, V3)
  end
  local function toString3(v) return sformat("%g %g %g", f32(v.x), f32(v.y), f32(v.z)) end
  V3.__tostring = toString3

  function Vector3.Normalize(v)
    -- UrhoX: deprecated, logs an error and does NOT modify v (value type)
    M.deprecated("Vector3:Normalize() is deprecated and does not modify the vector; use v = v:Normalized()")
  end
  Vector3.Length = len3
  function Vector3.LengthSquared(v) local x, y, z = v.x, v.y, v.z return x * x + y * y + z * z end
  function Vector3.DotProduct(a, b) return a.x * b.x + a.y * b.y + a.z * b.z end
  function Vector3.AbsDotProduct(a, b) return fabs(a.x * b.x) + fabs(a.y * b.y) + fabs(a.z * b.z) end
  function Vector3.ProjectOntoAxis(v, axis)
    local n = normalized3(axis)
    return v.x * n.x + v.y * n.y + v.z * n.z
  end
  function Vector3.ProjectOntoPlane(v, origin, normal)
    local dx, dy, dz = v.x - origin.x, v.y - origin.y, v.z - origin.z
    local n = normalized3(normal)
    local d = dx * n.x + dy * n.y + dz * n.z -- delta.ProjectOntoAxis(normal)
    return new3(v.x - n.x * d, v.y - n.y * d, v.z - n.z * d)
  end
  function Vector3.ProjectOntoLine(v, from, to, clamped)
    local dx, dy, dz = to.x - from.x, to.y - from.y, to.z - from.z
    local lsq = dx * dx + dy * dy + dz * dz
    local factor = ((v.x - from.x) * dx + (v.y - from.y) * dy + (v.z - from.z) * dz) / lsq
    if clamped then
      if factor < 0.0 then factor = 0.0 elseif factor > 1.0 then factor = 1.0 end
    end
    return new3(from.x + dx * factor, from.y + dy * factor, from.z + dz * factor)
  end
  function Vector3.DistanceToPoint(v, p)
    local x, y, z = v.x - p.x, v.y - p.y, v.z - p.z
    return sqrt(x * x + y * y + z * z)
  end
  function Vector3.DistanceToPlane(v, origin, normal)
    local n = normalized3(normal)
    return (v.x - origin.x) * n.x + (v.y - origin.y) * n.y + (v.z - origin.z) * n.z
  end
  local function cross3(a, b)
    local ax, ay, az, bx, by, bz = a.x, a.y, a.z, b.x, b.y, b.z
    return new3(ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx)
  end
  Vector3.CrossProduct = cross3
  function Vector3.Orthogonalize(v, axis)
    return normalized3(cross3(cross3(axis, v), axis))
  end
  function Vector3.Abs(v) return new3(fabs(v.x), fabs(v.y), fabs(v.z)) end
  function Vector3.Lerp(a, b, t)
    local it = 1.0 - t
    return new3(a.x * it + b.x * t, a.y * it + b.y * t, a.z * it + b.z * t)
  end
  function Vector3.Equals(a, b) return feq(a.x, b.x) and feq(a.y, b.y) and feq(a.z, b.z) end
  function Vector3.IsNaN(v) return v.x ~= v.x or v.y ~= v.y or v.z ~= v.z end
  function Vector3.IsInf(v)
    local h = math.huge
    return v.x == h or v.x == -h or v.y == h or v.y == -h or v.z == h or v.z == -h
  end
  function Vector3.Angle(a, b)
    return acosDeg((a.x * b.x + a.y * b.y + a.z * b.z) / (len3(a) * len3(b)))
  end
  Vector3.Normalized = normalized3
  function Vector3.NormalizedOrDefault(v, def, eps)
    eps = eps or LARGE_EPSILON
    local x, y, z = v.x, v.y, v.z
    local lsq = x * x + y * y + z * z
    if lsq < eps * eps then
      if def then return new3(def.x, def.y, def.z) end
      return new3(0.0, 0.0, 0.0)
    end
    local l = sqrt(lsq)
    return new3(x / l, y / l, z / l)
  end
  function Vector3.ReNormalized(v, minLength, maxLength, def, eps)
    eps = eps or LARGE_EPSILON
    local x, y, z = v.x, v.y, v.z
    local lsq = x * x + y * y + z * z
    if lsq < eps * eps then
      if def then return new3(def.x, def.y, def.z) end
      return new3(0.0, 0.0, 0.0)
    end
    local l = sqrt(lsq)
    local nl = l
    if nl < minLength then nl = minLength elseif nl > maxLength then nl = maxLength end
    local k = nl / l
    return new3(x * k, y * k, z * k)
  end
  Vector3.ToString = toString3
  function Vector3.ToHash(v)
    local h = 37
    h = (37 * h + floatBits(v.x)) & 0xFFFFFFFF
    h = (37 * h + floatBits(v.y)) & 0xFFFFFFFF
    h = (37 * h + floatBits(v.z)) & 0xFFFFFFFF
    return h
  end
  V3get.length = len3
  V3get.lengthSquared = Vector3.LengthSquared
  V3get.normalized = normalized3
  V3get.abs = Vector3.Abs

  V3const.ZERO = function() return new3(0.0, 0.0, 0.0) end
  V3const.LEFT = function() return new3(-1.0, 0.0, 0.0) end
  V3const.RIGHT = function() return new3(1.0, 0.0, 0.0) end
  V3const.UP = function() return new3(0.0, 1.0, 0.0) end
  V3const.DOWN = function() return new3(0.0, -1.0, 0.0) end
  V3const.FORWARD = function() return new3(0.0, 0.0, 1.0) end
  V3const.BACK = function() return new3(0.0, 0.0, -1.0) end
  V3const.ONE = function() return new3(1.0, 1.0, 1.0) end

  ---------------------------------------------------------------------------
  -- Vector2
  ---------------------------------------------------------------------------
  M.setConstructor(Vector2, V2clsmt, function(_, a, b)
    if b ~= nil then return setmetatable({ x = a - 0.0, y = b - 0.0 }, V2) end
    if a ~= nil then
      local mt = getmetatable(a)
      if mt == V2 then return setmetatable({ x = a.x, y = a.y }, V2) end
      if mt == IV2 then
        M.deprecated("Vector2(IntVector2) is deprecated; construct from x/y")
        return setmetatable({ x = a.x + 0.0, y = a.y + 0.0 }, V2)
      end
      typeError("Vector2:new", a)
    end
    return setmetatable({ x = 0.0, y = 0.0 }, V2)
  end)

  V2.__add = function(a, b)
    if type(b) == "number" then return setmetatable({ x = a.x + b, y = a.y + b }, V2) end
    if type(a) == "number" then return setmetatable({ x = a + b.x, y = a + b.y }, V2) end
    return setmetatable({ x = a.x + b.x, y = a.y + b.y }, V2)
  end
  V2.__sub = function(a, b) return setmetatable({ x = a.x - b.x, y = a.y - b.y }, V2) end
  V2.__mul = function(a, b)
    if type(b) == "number" then return setmetatable({ x = a.x * b, y = a.y * b }, V2) end
    if type(a) == "number" then return setmetatable({ x = b.x * a, y = b.y * a }, V2) end
    return setmetatable({ x = a.x * b.x, y = a.y * b.y }, V2)
  end
  V2.__div = function(a, b)
    if type(b) == "number" then return setmetatable({ x = a.x / b, y = a.y / b }, V2) end
    return setmetatable({ x = a.x / b.x, y = a.y / b.y }, V2)
  end
  V2.__unm = function(a) return setmetatable({ x = -a.x, y = -a.y }, V2) end
  V2.__eq = function(a, b)
    return getmetatable(a) == V2 and getmetatable(b) == V2 and a.x == b.x and a.y == b.y
  end
  V2.__clone = function(a) return new2(a.x, a.y) end
  V2.__concat = concat

  local function len2(v) local x, y = v.x, v.y return sqrt(x * x + y * y) end
  local function normalized2(v)
    local x, y = v.x, v.y
    local lsq = x * x + y * y
    if not feq(lsq, 1.0) and lsq > 0.0 then
      local inv = 1.0 / sqrt(lsq)
      return new2(x * inv, y * inv)
    end
    return new2(x, y)
  end
  local function toString2(v) return sformat("%g %g", f32(v.x), f32(v.y)) end
  V2.__tostring = toString2

  function Vector2.Normalize(v)
    M.deprecated("Vector2:Normalize() is deprecated and does not modify the vector; use v = v:Normalized()")
  end
  Vector2.Length = len2
  function Vector2.LengthSquared(v) return v.x * v.x + v.y * v.y end
  function Vector2.DotProduct(a, b) return a.x * b.x + a.y * b.y end
  function Vector2.AbsDotProduct(a, b) return fabs(a.x * b.x) + fabs(a.y * b.y) end
  function Vector2.ProjectOntoAxis(v, axis)
    local n = normalized2(axis)
    return v.x * n.x + v.y * n.y
  end
  function Vector2.Angle(a, b) return acosDeg((a.x * b.x + a.y * b.y) / (len2(a) * len2(b))) end
  function Vector2.Abs(v) return new2(fabs(v.x), fabs(v.y)) end
  function Vector2.Lerp(a, b, t)
    local it = 1.0 - t
    return new2(a.x * it + b.x * t, a.y * it + b.y * t)
  end
  function Vector2.Equals(a, b) return feq(a.x, b.x) and feq(a.y, b.y) end
  function Vector2.IsNaN(v) return v.x ~= v.x or v.y ~= v.y end
  function Vector2.IsInf(v)
    local h = math.huge
    return v.x == h or v.x == -h or v.y == h or v.y == -h
  end
  Vector2.Normalized = normalized2
  function Vector2.NormalizedOrDefault(v, def, eps)
    eps = eps or LARGE_EPSILON
    local lsq = v.x * v.x + v.y * v.y
    if lsq < eps * eps then
      if def then return new2(def.x, def.y) end
      return new2(0.0, 0.0)
    end
    local l = sqrt(lsq)
    return new2(v.x / l, v.y / l)
  end
  function Vector2.ReNormalized(v, minLength, maxLength, def, eps)
    eps = eps or LARGE_EPSILON
    local lsq = v.x * v.x + v.y * v.y
    if lsq < eps * eps then
      if def then return new2(def.x, def.y) end
      return new2(0.0, 0.0)
    end
    local l = sqrt(lsq)
    local nl = l
    if nl < minLength then nl = minLength elseif nl > maxLength then nl = maxLength end
    local k = nl / l
    return new2(v.x * k, v.y * k)
  end
  Vector2.ToString = toString2
  function Vector2.ToHash(v)
    local h = 37
    h = (37 * h + floatBits(v.x)) & 0xFFFFFFFF
    h = (37 * h + floatBits(v.y)) & 0xFFFFFFFF
    return h
  end
  V2get.length = len2
  V2get.lengthSquared = Vector2.LengthSquared
  V2get.normalized = normalized2
  V2get.abs = Vector2.Abs

  V2const.ZERO = function() return new2(0.0, 0.0) end
  V2const.LEFT = function() return new2(-1.0, 0.0) end
  V2const.RIGHT = function() return new2(1.0, 0.0) end
  V2const.UP = function() return new2(0.0, 1.0) end
  V2const.DOWN = function() return new2(0.0, -1.0) end
  V2const.ONE = function() return new2(1.0, 1.0) end

  ---------------------------------------------------------------------------
  -- Vector4
  ---------------------------------------------------------------------------
  M.setConstructor(Vector4, V4clsmt, function(_, a, b, c, d)
    if d ~= nil then
      return setmetatable({ x = a - 0.0, y = b - 0.0, z = c - 0.0, w = d - 0.0 }, V4)
    elseif b ~= nil then
      if getmetatable(a) ~= V3 then typeError("Vector4:new", a, b, c) end
      return setmetatable({ x = a.x, y = a.y, z = a.z, w = b - 0.0 }, V4)
    elseif a ~= nil then
      if getmetatable(a) ~= V4 then typeError("Vector4:new", a) end
      return setmetatable({ x = a.x, y = a.y, z = a.z, w = a.w }, V4)
    end
    return setmetatable({ x = 0.0, y = 0.0, z = 0.0, w = 0.0 }, V4)
  end)
  V4.__add = function(a, b) return new4(a.x + b.x, a.y + b.y, a.z + b.z, a.w + b.w) end
  V4.__sub = function(a, b) return new4(a.x - b.x, a.y - b.y, a.z - b.z, a.w - b.w) end
  V4.__mul = function(a, b)
    if type(b) == "number" then return new4(a.x * b, a.y * b, a.z * b, a.w * b) end
    if type(a) == "number" then return new4(b.x * a, b.y * a, b.z * a, b.w * a) end
    return new4(a.x * b.x, a.y * b.y, a.z * b.z, a.w * b.w)
  end
  V4.__div = function(a, b)
    if type(b) == "number" then return new4(a.x / b, a.y / b, a.z / b, a.w / b) end
    return new4(a.x / b.x, a.y / b.y, a.z / b.z, a.w / b.w)
  end
  V4.__unm = function(a) return new4(-a.x, -a.y, -a.z, -a.w) end
  V4.__eq = function(a, b)
    return getmetatable(a) == V4 and getmetatable(b) == V4
      and a.x == b.x and a.y == b.y and a.z == b.z and a.w == b.w
  end
  V4.__clone = function(a) return new4(a.x, a.y, a.z, a.w) end
  V4.__concat = concat
  local function toString4(v) return sformat("%g %g %g %g", f32(v.x), f32(v.y), f32(v.z), f32(v.w)) end
  V4.__tostring = toString4
  function Vector4.DotProduct(a, b) return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w end
  function Vector4.AbsDotProduct(a, b)
    return fabs(a.x * b.x) + fabs(a.y * b.y) + fabs(a.z * b.z) + fabs(a.w * b.w)
  end
  function Vector4.ProjectOntoAxis(v, axis) -- axis is a Vector3
    local n = normalized3(axis)
    return v.x * n.x + v.y * n.y + v.z * n.z
  end
  function Vector4.Abs(v) return new4(fabs(v.x), fabs(v.y), fabs(v.z), fabs(v.w)) end
  function Vector4.Lerp(a, b, t)
    local it = 1.0 - t
    return new4(a.x * it + b.x * t, a.y * it + b.y * t, a.z * it + b.z * t, a.w * it + b.w * t)
  end
  function Vector4.Equals(a, b) return feq(a.x, b.x) and feq(a.y, b.y) and feq(a.z, b.z) and feq(a.w, b.w) end
  function Vector4.IsNaN(v) return v.x ~= v.x or v.y ~= v.y or v.z ~= v.z or v.w ~= v.w end
  Vector4.ToString = toString4
  function Vector4.ToHash(v)
    local h = 37
    h = (37 * h + floatBits(v.x)) & 0xFFFFFFFF
    h = (37 * h + floatBits(v.y)) & 0xFFFFFFFF
    h = (37 * h + floatBits(v.z)) & 0xFFFFFFFF
    h = (37 * h + floatBits(v.w)) & 0xFFFFFFFF
    return h
  end
  V4get.abs = Vector4.Abs
  V4const.ZERO = function() return new4(0.0, 0.0, 0.0, 0.0) end
  V4const.ONE = function() return new4(1.0, 1.0, 1.0, 1.0) end

  ---------------------------------------------------------------------------
  -- IntVector2 / IntVector3 (int components; C truncating semantics)
  ---------------------------------------------------------------------------
  M.setConstructor(IntVector2, IV2clsmt, function(_, a, b)
    if b ~= nil then return setmetatable({ x = toint(a), y = toint(b) }, IV2) end
    if a ~= nil then
      if getmetatable(a) ~= IV2 then typeError("IntVector2:new", a) end
      return setmetatable({ x = a.x, y = a.y }, IV2)
    end
    return setmetatable({ x = 0, y = 0 }, IV2)
  end)
  IV2.__add = function(a, b) return newi2(a.x + b.x, a.y + b.y) end
  IV2.__sub = function(a, b) return newi2(a.x - b.x, a.y - b.y) end
  IV2.__unm = function(a) return newi2(-a.x, -a.y) end
  IV2.__mul = function(a, b)
    if type(b) == "number" then b = toint(b) return newi2(a.x * b, a.y * b) end
    if type(a) == "number" then a = toint(a) return newi2(b.x * a, b.y * a) end
    return newi2(a.x * b.x, a.y * b.y)
  end
  IV2.__div = function(a, b)
    if type(b) == "number" then b = toint(b) return newi2(idiv(a.x, b), idiv(a.y, b)) end
    return newi2(idiv(a.x, b.x), idiv(a.y, b.y))
  end
  IV2.__eq = function(a, b)
    return getmetatable(a) == IV2 and getmetatable(b) == IV2 and a.x == b.x and a.y == b.y
  end
  IV2.__clone = function(a) return newi2(a.x, a.y) end
  IV2.__concat = concat
  local function toStringI2(v) return sformat("%d %d", v.x, v.y) end
  IV2.__tostring = toStringI2
  IntVector2.ToString = toStringI2
  function IntVector2.ToHash(v) return (v.x * 31 + v.y) & 0xFFFFFFFF end
  function IntVector2.Length(v) return f32(sqrt(f32(v.x * v.x + v.y * v.y))) end
  IV2const.ZERO = function() return newi2(0, 0) end
  IV2const.LEFT = function() return newi2(-1, 0) end
  IV2const.RIGHT = function() return newi2(1, 0) end
  IV2const.UP = function() return newi2(0, 1) end
  IV2const.DOWN = function() return newi2(0, -1) end
  IV2const.ONE = function() return newi2(1, 1) end

  M.setConstructor(IntVector3, IV3clsmt, function(_, a, b, c)
    if c ~= nil then return setmetatable({ x = toint(a), y = toint(b), z = toint(c) }, IV3) end
    if a ~= nil and b == nil then
      if getmetatable(a) ~= IV3 then typeError("IntVector3:new", a) end
      return setmetatable({ x = a.x, y = a.y, z = a.z }, IV3)
    end
    if a ~= nil then typeError("IntVector3:new", a, b) end
    return setmetatable({ x = 0, y = 0, z = 0 }, IV3)
  end)
  IV3.__add = function(a, b) return newi3(a.x + b.x, a.y + b.y, a.z + b.z) end
  IV3.__sub = function(a, b) return newi3(a.x - b.x, a.y - b.y, a.z - b.z) end
  IV3.__unm = function(a) return newi3(-a.x, -a.y, -a.z) end
  IV3.__mul = function(a, b)
    if type(b) == "number" then b = toint(b) return newi3(a.x * b, a.y * b, a.z * b) end
    if type(a) == "number" then a = toint(a) return newi3(b.x * a, b.y * a, b.z * a) end
    return newi3(a.x * b.x, a.y * b.y, a.z * b.z)
  end
  IV3.__div = function(a, b)
    if type(b) == "number" then b = toint(b) return newi3(idiv(a.x, b), idiv(a.y, b), idiv(a.z, b)) end
    return newi3(idiv(a.x, b.x), idiv(a.y, b.y), idiv(a.z, b.z))
  end
  IV3.__eq = function(a, b)
    return getmetatable(a) == IV3 and getmetatable(b) == IV3 and a.x == b.x and a.y == b.y and a.z == b.z
  end
  IV3.__clone = function(a) return newi3(a.x, a.y, a.z) end
  IV3.__concat = concat
  local function toStringI3(v) return sformat("%d %d %d", v.x, v.y, v.z) end
  IV3.__tostring = toStringI3
  IntVector3.ToString = toStringI3
  function IntVector3.ToHash(v) -- not bound in 1.8 C++; mirrors IntVector2's scheme
    return (((v.x * 31) + v.y) * 31 + v.z) & 0xFFFFFFFF
  end
  function IntVector3.Length(v) return f32(sqrt(f32(v.x * v.x + v.y * v.y + v.z * v.z))) end
  IV3const.ZERO = function() return newi3(0, 0, 0) end
  IV3const.LEFT = function() return newi3(-1, 0, 0) end
  IV3const.RIGHT = function() return newi3(1, 0, 0) end
  IV3const.UP = function() return newi3(0, 1, 0) end
  IV3const.DOWN = function() return newi3(0, -1, 0) end
  IV3const.FORWARD = function() return newi3(0, 0, 1) end
  IV3const.BACK = function() return newi3(0, 0, -1) end
  IV3const.ONE = function() return newi3(1, 1, 1) end

  ---------------------------------------------------------------------------
  -- Global vector helpers (overloaded on argument type)
  ---------------------------------------------------------------------------
  local F = M.functions
  local function fmin(a, b) if a < b then return a end return b end
  local function fmax(a, b) if a > b then return a end return b end

  function F.VectorLerp(a, b, t)
    local mt = getmetatable(a)
    if mt == V3 then
      return new3(a.x + (b.x - a.x) * t.x, a.y + (b.y - a.y) * t.y, a.z + (b.z - a.z) * t.z)
    elseif mt == V2 then
      return new2(a.x + (b.x - a.x) * t.x, a.y + (b.y - a.y) * t.y)
    elseif mt == V4 then
      return new4(a.x + (b.x - a.x) * t.x, a.y + (b.y - a.y) * t.y, a.z + (b.z - a.z) * t.z, a.w + (b.w - a.w) * t.w)
    end
    typeError("VectorLerp", a, b, t)
  end
  local function componentwise2(name, op)
    return function(a, b)
      local mt = getmetatable(a)
      if mt == V3 then return new3(op(a.x, b.x), op(a.y, b.y), op(a.z, b.z))
      elseif mt == V2 then return new2(op(a.x, b.x), op(a.y, b.y))
      elseif mt == V4 then return new4(op(a.x, b.x), op(a.y, b.y), op(a.z, b.z), op(a.w, b.w))
      elseif mt == IV2 then return newi2(op(a.x, b.x), op(a.y, b.y))
      elseif mt == IV3 then return newi3(op(a.x, b.x), op(a.y, b.y), op(a.z, b.z))
      end
      typeError(name, a, b)
    end
  end
  F.VectorMin = componentwise2("VectorMin", fmin)
  F.VectorMax = componentwise2("VectorMax", fmax)
  local function componentwise1(name, op, intResult)
    return function(v)
      local mt = getmetatable(v)
      if mt == V3 then
        if intResult then return newi3(toint(op(v.x)), toint(op(v.y)), toint(op(v.z))) end
        return new3(op(v.x) + 0.0, op(v.y) + 0.0, op(v.z) + 0.0)
      elseif mt == V2 then
        if intResult then return newi2(toint(op(v.x)), toint(op(v.y))) end
        return new2(op(v.x) + 0.0, op(v.y) + 0.0)
      elseif mt == V4 and not intResult then
        return new4(op(v.x) + 0.0, op(v.y) + 0.0, op(v.z) + 0.0, op(v.w) + 0.0)
      elseif mt == IV2 and name == "VectorAbs" then
        return newi2(op(v.x), op(v.y))
      elseif mt == IV3 and name == "VectorAbs" then
        return newi3(op(v.x), op(v.y), op(v.z))
      end
      typeError(name, v)
    end
  end
  F.VectorFloor = componentwise1("VectorFloor", floor)
  F.VectorRound = componentwise1("VectorRound", cround)
  F.VectorCeil = componentwise1("VectorCeil", ceil)
  F.VectorAbs = componentwise1("VectorAbs", fabs)
  F.VectorFloorToInt = componentwise1("VectorFloorToInt", floor, true)
  F.VectorRoundToInt = componentwise1("VectorRoundToInt", cround, true)
  F.VectorCeilToInt = componentwise1("VectorCeilToInt", ceil, true)

  -- StableRandom: Fract(Sin(dot(seed, (12.9898f, 78.233f)) * M_RADTODEG) * 43758.5453f)
  -- evaluated step by step in float32 (the hash amplifies rounding, so this
  -- is only bit-exact if the device's sinf rounds like correctly-rounded sin).
  local K1, K2, K3 = f32(12.9898), f32(78.233), f32(43758.5453)
  local DEG_F, RAD_F = M.constants.M_DEGTORAD, M.constants.M_RADTODEG
  local function stable2(sx, sy)
    sx, sy = f32(sx), f32(sy)
    local dot = f32(f32(sx * K1) + f32(sy * K2))
    local a = f32(dot * RAD_F)
    local s = f32(sin(f32(a * DEG_F)))
    local v = f32(s * K3)
    return f32(v - floor(v))
  end
  function F.StableRandom(seed)
    if type(seed) == "number" then return stable2(seed, seed) end
    local mt = getmetatable(seed)
    if mt == V2 then return stable2(seed.x, seed.y) end
    if mt == V3 then return stable2(stable2(seed.x, seed.y), seed.z) end
    typeError("StableRandom", seed)
  end
end
