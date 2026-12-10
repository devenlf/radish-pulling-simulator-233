-- UrhoX math shim: shared helpers, class factory, MathDefs constants,
-- scalar global functions and Urho's own random generator.
-- Formulas follow Urho3D 1.8 Source/Urho3D/Math/MathDefs.h + Random.cpp.
return function(M)
  local floor, ceil, sqrt, abs = math.floor, math.ceil, math.sqrt, math.abs
  local sin, cos, tan, asin, acos, atan = math.sin, math.cos, math.tan, math.asin, math.acos, math.atan
  local log, fmod, huge = math.log, math.fmod, math.huge
  local spack, sunpack, sformat = string.pack, string.unpack, string.format
  local type, setmetatable, rawset, getmetatable = type, setmetatable, rawset, getmetatable
  local tointeger, mtype = math.tointeger, math.type

  ---------------------------------------------------------------------------
  -- float32 emulation. string.pack("f") performs the C (float) cast, i.e.
  -- IEEE round-to-nearest-even with float32 range/denormals; unpack widens
  -- back exactly. A single +,-,*,/,sqrt computed in double and then rounded
  -- with f32() equals the float32 operation (no double-rounding problem).
  ---------------------------------------------------------------------------
  local function f32(x) return (sunpack("f", spack("f", x))) end
  M.f32 = f32

  -- C (int) cast of a double: truncate toward zero. Returns a Lua integer
  -- when representable (math.floor/ceil already do that in 5.4).
  local function trunc(x)
    if x >= 0 then return floor(x) end
    return ceil(x)
  end
  M.trunc = trunc

  -- tolua converts Lua numbers for `int` parameters with a C cast.
  local function toint(x)
    if mtype(x) == "integer" then return x end
    local v = trunc(x - 0.0)
    if mtype(v) ~= "integer" then error("number has no integer representation", 2) end
    return v
  end
  M.toint = toint

  -- `unsigned` parameters: integers wrap modulo 2^32 (what a 32-bit C
  -- conversion of an in-range int64 does); floats are truncated first.
  local function touint(x)
    if mtype(x) ~= "integer" then x = trunc(x - 0.0) end
    if mtype(x) ~= "integer" then return 0 end
    return x & 0xFFFFFFFF
  end
  M.touint = touint

  -- Urho3D::Equals<float>: lhs + eps >= rhs && lhs - eps <= rhs (FLT_EPSILON)
  local FLT_EPSILON = 1.1920928955078125e-07
  M.FLT_EPSILON = FLT_EPSILON
  local function feq(l, r) return l + FLT_EPSILON >= r and l - FLT_EPSILON <= r end
  M.feq = feq

  -- %g of the float32 value, exactly what Urho's sprintf("%g") prints.
  local function g(x) return sformat("%g", f32(x)) end
  M.fmtg = g

  ---------------------------------------------------------------------------
  -- Class factory.
  --   cls   : the global class table (methods live here, callable, constants)
  --   mt    : metatable shared by all instances (fields are raw on instances)
  --   get   : read-only/rw property getters  (name -> function(self))
  --   set   : property setters               (name -> function(self, v))
  --   const : static constants               (name -> function() -> fresh copy)
  -- Instance lookup order for a missing raw key: getter, then class table.
  -- Static constants are returned as fresh copies (value semantics: mutating
  -- `Vector3.ZERO.x` can never corrupt the constant).
  ---------------------------------------------------------------------------
  M.mt = {}          -- TypeName -> instance metatable
  M.class = {}       -- TypeName -> class table
  M.typeOfMT = {}    -- instance metatable -> TypeName
  M.getters = {}
  M.setters = {}
  M.consts = {}

  function M.defineClass(name)
    local cls, mt, get, set, const = {}, { __name = name }, {}, {}, {}
    mt.__index = function(t, k)
      local gf = get[k]
      if gf ~= nil then return gf(t) end
      return cls[k]
    end
    local clsmt = {
      __name = name .. "(class)",
      __index = function(_, k)
        local c = const[k]
        if c ~= nil then return c() end
        return nil
      end,
    }
    setmetatable(cls, clsmt)
    -- tolua++ compatibility: obj:delete() exists on every bound class
    rawset(cls, "delete", function() end)
    M.mt[name], M.class[name], M.typeOfMT[mt] = mt, cls, name
    M.getters[name], M.setters[name], M.consts[name] = get, set, const
    return cls, mt, get, set, const, clsmt
  end

  -- Adds a __newindex dispatching to property setters (only used by the
  -- compound types whose Vector-valued members are stored flat).
  function M.enableSetters(mt, set)
    mt.__newindex = function(t, k, v)
      local s = set[k]
      if s ~= nil then return s(t, v) end
      rawset(t, k, v)
    end
  end

  -- `Class(...)` and `Class.new(...)` / `Class:new(...)` share one ctor.
  -- `.new` is fixed-arity (no varargs) for ctors with <= 4 arguments.
  function M.setConstructor(cls, clsmt, ctor, maxArgs)
    clsmt.__call = ctor
    if (maxArgs or 4) <= 4 then
      rawset(cls, "new", function(a, b, c, d, e)
        if a == cls then return ctor(cls, b, c, d, e) end
        return ctor(cls, a, b, c, d)
      end)
    else
      rawset(cls, "new", function(a, ...)
        if a == cls then return ctor(cls, ...) end
        return ctor(cls, a, ...)
      end)
    end
  end

  function M.typeOf(x)
    local mt = getmetatable(x)
    return mt ~= nil and M.typeOfMT[mt] or nil
  end
  function M.is(x, name) return getmetatable(x) == M.mt[name] end

  -- Generic deep value copy of any math value (nil for non-math values).
  function M.clone(x)
    local mt = getmetatable(x)
    local c = mt and mt.__clone
    if c then return c(x) end
    return nil
  end

  -- Deprecated-API reporting (Vector2/3:Normalize). UrhoX logs an error and
  -- leaves the value untouched; we report each distinct message once.
  local reported = {}
  M.onDeprecated = function(msg) print("ERROR: " .. msg) end
  function M.deprecated(msg)
    if not reported[msg] then
      reported[msg] = true
      M.onDeprecated(msg)
    end
  end

  local function typeError(fname, ...)
    local parts = {}
    for i = 1, select("#", ...) do
      local v = select(i, ...)
      parts[i] = M.typeOf(v) or type(v)
    end
    error(sformat("error in function '%s': no overload for (%s)", fname, table.concat(parts, ", ")), 3)
  end
  M.typeError = typeError

  ---------------------------------------------------------------------------
  -- MathDefs constants: float constants are the float32 values the engine
  -- pushes to Lua (e.g. M_PI == 3.1415927410125732, not math.pi).
  ---------------------------------------------------------------------------
  local PI_F = f32(3.14159265358979323846)
  local C = {}
  C.M_PI = PI_F
  C.M_HALF_PI = f32(PI_F * 0.5)
  C.M_MIN_INT = -2147483648
  C.M_MAX_INT = 2147483647
  C.M_MIN_UNSIGNED = 0
  C.M_MAX_UNSIGNED = 4294967295
  C.M_EPSILON = f32(0.000001)
  C.M_LARGE_EPSILON = f32(0.00005)
  C.M_MIN_NEARCLIP = f32(0.01)
  C.M_MAX_FOV = 160.0
  C.M_LARGE_VALUE = 100000000.0
  C.M_INFINITY = huge
  C.M_DEGTORAD = f32(PI_F / 180.0)
  C.M_DEGTORAD_2 = f32(PI_F / 360.0)
  C.M_RADTODEG = f32(1.0 / C.M_DEGTORAD)
  -- enum Intersection
  C.OUTSIDE, C.INTERSECTS, C.INSIDE = 0, 1, 2
  M.constants = C

  -- Internal double-precision angle factors used by the vector/quaternion
  -- code (see docs: math is evaluated in double precision).
  M.DEG2RAD = math.pi / 180.0
  M.DEG2RAD_2 = math.pi / 360.0
  M.RAD2DEG = 180.0 / math.pi
  M.EPSILON = C.M_EPSILON
  M.LARGE_EPSILON = C.M_LARGE_EPSILON
  M.MIN_NEARCLIP = C.M_MIN_NEARCLIP
  M.OUTSIDE, M.INTERSECTS, M.INSIDE = 0, 1, 2

  ---------------------------------------------------------------------------
  -- Scalar functions (MathDefs.pkg). The engine binds them with `float`
  -- parameters/results: arguments are converted to float32 and the result is
  -- returned as a float32 value, so we do the same (f32 in and out).
  -- `int` variants (…Int, FloorToInt…) return Lua integers.
  ---------------------------------------------------------------------------
  local DEG_F, RAD_F = C.M_DEGTORAD, C.M_RADTODEG
  local F = {}

  function F.Equals(lhs, rhs)
    lhs, rhs = f32(lhs), f32(rhs)
    return f32(lhs + FLT_EPSILON) >= rhs and f32(lhs - FLT_EPSILON) <= rhs
  end
  function F.IsNaN(v) v = f32(v) return v ~= v end
  -- template Lerp<float,float>: lhs * (1.0 - t) + rhs * t
  --   lhs * (1.0 - t) is a double product, rhs * t a float product,
  --   the sum is double and the result is cast to float.
  function F.Lerp(lhs, rhs, t)
    lhs, rhs, t = f32(lhs), f32(rhs), f32(t)
    return f32(lhs * (1.0 - t) + f32(rhs * t))
  end
  function F.InverseLerp(lhs, rhs, x)
    lhs, rhs, x = f32(lhs), f32(rhs), f32(x)
    return f32(f32(x - lhs) / f32(rhs - lhs))
  end
  function F.Min(l, r) l, r = f32(l), f32(r) if l < r then return l end return r end
  function F.Max(l, r) l, r = f32(l), f32(r) if l > r then return l end return r end
  function F.Abs(v) v = f32(v) if v >= 0.0 then return v end return -v end
  function F.Sign(v) v = f32(v) if v > 0.0 then return 1.0 elseif v < 0.0 then return -1.0 end return 0.0 end
  function F.Clamp(v, mn, mx)
    v, mn, mx = f32(v), f32(mn), f32(mx)
    if v < mn then return mn elseif v > mx then return mx end
    return v
  end
  function F.SmoothStep(lhs, rhs, t)
    lhs, rhs, t = f32(lhs), f32(rhs), f32(t)
    t = f32(f32(t - lhs) / f32(rhs - lhs))
    if t < 0.0 then t = 0.0 elseif t > 1.0 then t = 1.0 end
    -- t * t * (3.0 - 2.0 * t): float*float, then * double expression
    return f32(f32(t * t) * (3.0 - 2.0 * t))
  end
  function F.Sin(a) return f32(sin(f32(f32(a) * DEG_F))) end
  function F.Cos(a) return f32(cos(f32(f32(a) * DEG_F))) end
  function F.Tan(a) return f32(tan(f32(f32(a) * DEG_F))) end
  local function clamp1(x) if x < -1.0 then return -1.0 elseif x > 1.0 then return 1.0 end return x end
  function F.Asin(x) return f32(RAD_F * f32(asin(clamp1(f32(x))))) end
  function F.Acos(x) return f32(RAD_F * f32(acos(clamp1(f32(x))))) end
  function F.Atan(x) return f32(RAD_F * f32(atan(f32(x)))) end
  function F.Atan2(y, x) return f32(RAD_F * f32(atan(f32(y), f32(x)))) end
  function F.Sqrt(x) return f32(sqrt(f32(x))) end
  function F.Pow(x, y) return f32(f32(x) ^ f32(y)) end
  function F.Ln(x) return f32(log(f32(x))) end
  function F.Mod(x, y) return f32(fmod(f32(x), f32(y))) end
  function F.Fract(v) v = f32(v) return f32(v - floor(v)) end
  function F.Floor(x) return floor(f32(x)) + 0.0 end
  function F.Ceil(x) return ceil(f32(x)) + 0.0 end
  -- C round(): half away from zero
  local function cround(x)
    if x ~= x or x == huge or x == -huge then return x end
    if x >= 0 then
      local r = floor(x)
      if x - r >= 0.5 then r = r + 1 end
      return r
    end
    local r = ceil(x)
    if r - x >= 0.5 then r = r - 1 end
    return r
  end
  M.cround = cround
  function F.Round(x) return cround(f32(x)) + 0.0 end
  function F.FloorToInt(x) return toint(floor(f32(x))) end
  function F.RoundToInt(x) return toint(cround(f32(x))) end
  function F.CeilToInt(x) return toint(ceil(f32(x))) end
  function F.MinInt(l, r) l, r = toint(l), toint(r) if l < r then return l end return r end
  function F.MaxInt(l, r) l, r = toint(l), toint(r) if l > r then return l end return r end
  function F.AbsInt(v) v = toint(v) if v >= 0 then return v end return -v end
  function F.ClampInt(v, mn, mx)
    v, mn, mx = toint(v), toint(mn), toint(mx)
    if v < mn then return mn elseif v > mx then return mx end
    return v
  end
  function F.IsPowerOfTwo(v)
    v = touint(v)
    return v ~= 0 and (v & ((v - 1) & 0xFFFFFFFF)) == 0
  end
  function F.NextPowerOfTwo(v)
    v = (touint(v) - 1) & 0xFFFFFFFF
    v = v | (v >> 1); v = v | (v >> 2); v = v | (v >> 4); v = v | (v >> 8); v = v | (v >> 16)
    return (v + 1) & 0xFFFFFFFF
  end
  function F.CountSetBits(v)
    v = touint(v)
    local n = 0
    while v ~= 0 do v = v & (v - 1); n = n + 1 end
    return n
  end
  function F.LogBaseTwo(v)
    v = touint(v)
    local r = 0
    v = v >> 1
    while v ~= 0 do r = r + 1; v = v >> 1 end
    return r
  end
  function F.SDBMHash(hash, c)
    hash = touint(hash)
    c = touint(c) & 0xFF
    return (c + (hash << 6) + (hash << 16) - hash) & 0xFFFFFFFF
  end

  ---------------------------------------------------------------------------
  -- Random (Random.cpp + MathDefs.h). Urho's own LCG, global state, seed 1.
  --   Rand(): seed = seed * 214013 + 2531011 (uint32); (seed >> 16) & 32767
  --   Random()          = Rand() / 32768.0f
  --   Random(range)     = Rand() * range / 32767.0f          (note 32767)
  --   Random(min, max)  = Rand() * (max - min) / 32767.0f + min
  --   RandomInt(range)  = (int)(Random() * range)
  --   RandomInt(mn, mx) = (int)(Random() * (float)(mx - mn)) + mn   [mn, mx)
  -- All float steps are rounded to float32 exactly like the C++ code.
  -- NOTE: on device the engine itself also consumes this generator
  -- (particles etc.), so long sequences there are not reproducible anyway.
  ---------------------------------------------------------------------------
  local seed = 1
  local function Rand()
    seed = (seed * 214013 + 2531011) & 0xFFFFFFFF
    return (seed >> 16) & 32767
  end
  F.Rand = Rand
  function F.SetRandomSeed(s) seed = touint(s) end
  function F.GetRandomSeed() return seed end
  function F.Random(a, b)
    if b ~= nil then
      local mn, mx = f32(a), f32(b)
      return f32(f32(f32(Rand() * f32(mx - mn)) / 32767.0) + mn)
    elseif a ~= nil then
      return f32(f32(Rand() * f32(a)) / 32767.0)
    end
    return Rand() / 32768.0
  end
  function F.RandomInt(a, b)
    if b ~= nil then
      local mn, mx = toint(a), toint(b)
      local range = f32(mx - mn)
      return toint(f32((Rand() / 32768.0) * range)) + mn
    end
    local range = toint(a)
    -- (int)(Random() * range): float * int -> float
    return toint(f32((Rand() / 32768.0) * f32(range)))
  end
  local function RandStandardNormal()
    local val = 0.0
    for _ = 1, 12 do val = f32(val + Rand() / 32768.0) end
    return f32(val - 6.0)
  end
  F.RandStandardNormal = RandStandardNormal
  function F.RandomNormal(meanValue, variance)
    -- assumes no FMA contraction of `x * sqrtf(v) + mean` (see docs)
    return f32(f32(RandStandardNormal() * f32(sqrt(f32(variance)))) + f32(meanValue))
  end

  M.functions = F
  M.Rand = Rand
end
