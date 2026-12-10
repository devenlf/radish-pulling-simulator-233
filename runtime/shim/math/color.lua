-- Color (Urho3D 1.8 Color.h/.cpp). Fields r, g, b, a stored raw.
-- ToUInt / FromUInt / ToString are float32-exact (they are the places where
-- the engine's float storage is observable as integers or text).
return function(M)
  local setmetatable, getmetatable, type = setmetatable, getmetatable, type
  local floor, fmod = math.floor, math.fmod
  local sformat = string.format
  local f32, feq, typeError, EPSILON = M.f32, M.feq, M.typeError, M.EPSILON
  local new3, new4 = M.newVector3, M.newVector4
  local V3, V4 = M.mt.Vector3, M.mt.Vector4

  local Color, C, Cget, _, Cconst, Cclsmt = M.defineClass("Color")
  local function newc(r, g, b, a) return setmetatable({ r = r, g = g, b = b, a = a }, C) end
  M.newColor = newc

  M.setConstructor(Color, Cclsmt, function(_, r, g, b, a)
    if b ~= nil then
      if a == nil then a = 1.0 end
      return setmetatable({ r = r - 0.0, g = g - 0.0, b = b - 0.0, a = a - 0.0 }, C)
    elseif r ~= nil then
      local mt = getmetatable(r)
      if mt == C then
        if g ~= nil then return setmetatable({ r = r.r, g = r.g, b = r.b, a = g - 0.0 }, C) end
        return setmetatable({ r = r.r, g = r.g, b = r.b, a = r.a }, C)
      end
      -- explicit Color(const Vector3&) / Color(const Vector4&) (C++ only; harmless)
      if g == nil and mt == V3 then return setmetatable({ r = r.x, g = r.y, b = r.z, a = 1.0 }, C) end
      if g == nil and mt == V4 then return setmetatable({ r = r.x, g = r.y, b = r.z, a = r.w }, C) end
      typeError("Color:new", r, g)
    elseif g ~= nil then
      typeError("Color:new", r, g)
    end
    return setmetatable({ r = 1.0, g = 1.0, b = 1.0, a = 1.0 }, C)
  end)

  C.__mul = function(a, b)
    if type(b) == "number" then return newc(a.r * b, a.g * b, a.b * b, a.a * b) end
    if type(a) == "number" and getmetatable(b) == C then return newc(b.r * a, b.g * a, b.b * a, b.a * a) end
    typeError("Color:operator*", a, b)
  end
  C.__add = function(a, b) return newc(a.r + b.r, a.g + b.g, a.b + b.b, a.a + b.a) end
  C.__sub = function(a, b) return newc(a.r - b.r, a.g - b.g, a.b - b.b, a.a - b.a) end
  C.__unm = function(a) return newc(-a.r, -a.g, -a.b, -a.a) end
  C.__eq = function(a, b)
    return getmetatable(a) == C and getmetatable(b) == C
      and a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a
  end
  C.__clone = function(a) return newc(a.r, a.g, a.b, a.a) end
  C.__concat = function(a, b) return tostring(a) .. tostring(b) end
  local function toString(c) return sformat("%g %g %g %g", f32(c.r), f32(c.g), f32(c.b), f32(c.a)) end
  C.__tostring = toString
  Color.ToString = toString

  -- (unsigned)Clamp((int)(r_ * 255.0f), 0, 255) with float32 r_
  local function channel(v)
    v = f32(f32(v) * 255.0)
    if v ~= v then return 0 end
    if v >= 255.0 then return 255 end
    if v <= 0.0 then return 0 end
    return floor(v) -- positive: truncation == floor
  end
  local function toUInt(c)
    return (channel(c.a) << 24) | (channel(c.b) << 16) | (channel(c.g) << 8) | channel(c.r)
  end
  Color.ToUInt = toUInt
  Color.ToHash = toUInt
  function Color.ToUIntArgb(c)
    -- ToUIntMask(ARGB): (unsigned)Clamp(double(x) * mask, 0, M_MAX_UNSIGNED) & mask
    local function m(v, mask)
      v = f32(v) * mask
      if v ~= v or v <= 0 then return 0 end
      if v >= 4294967295 then return 4294967295 & mask end
      return floor(v) & mask
    end
    return m(c.r, 0x00ff0000) | m(c.g, 0x0000ff00) | m(c.b, 0x000000ff) | m(c.a, 0xff000000)
  end
  function Color.FromUInt(c, color)
    color = M.touint(color)
    c.a = f32(((color >> 24) & 0xff) / 255.0)
    c.b = f32(((color >> 16) & 0xff) / 255.0)
    c.g = f32(((color >> 8) & 0xff) / 255.0)
    c.r = f32((color & 0xff) / 255.0)
  end

  local function bounds(c, clipped)
    local r, g, b = c.r, c.g, c.b
    local mn, mx
    if r > g then
      if g > b then mx, mn = r, b
      else mx = (r > b) and r or b; mn = g end
    else
      if b > g then mx, mn = b, r
      else mx = g; mn = (r < b) and r or b end
    end
    if clipped then
      mx = mx > 1.0 and 1.0 or (mx < 0.0 and 0.0 or mx)
      mn = mn > 1.0 and 1.0 or (mn < 0.0 and 0.0 or mn)
    end
    return mn, mx
  end
  local function hue(c, mn, mx)
    local chroma = mx - mn
    if chroma <= EPSILON then return 0.0 end
    if feq(c.g, mx) then
      return (c.b + 2.0 * chroma - c.r) / (6.0 * chroma)
    elseif feq(c.b, mx) then
      return (4.0 * chroma - c.g + c.r) / (6.0 * chroma)
    end
    local r = (c.g - c.b) / (6.0 * chroma)
    if r < 0.0 then return 1.0 + r elseif r >= 1.0 then return r - 1.0 end
    return r
  end
  local function satHSV(mn, mx)
    if mx <= EPSILON then return 0.0 end
    return 1.0 - (mn / mx)
  end
  local function satHSL(mn, mx)
    if mx <= EPSILON or mn >= 1.0 - EPSILON then return 0.0 end
    local hl = mx + mn
    if hl <= 1.0 then return (mx - mn) / hl end
    return (mn - mx) / (hl - 2.0)
  end
  local function fromHCM(c, h, ch, m)
    if h < 0.0 or h >= 1.0 then h = h - floor(h) end
    local hs = h * 6.0
    local x = fmod(hs, 2.0) - 1.0
    if x < 0 then x = -x end
    x = ch * (1.0 - x)
    local r, g, b
    if hs < 2.0 then
      b = 0.0
      if hs < 1.0 then g, r = x, ch else g, r = ch, x end
    elseif hs < 4.0 then
      r = 0.0
      if hs < 3.0 then g, b = ch, x else g, b = x, ch end
    else
      g = 0.0
      if hs < 5.0 then r, b = x, ch else r, b = ch, x end
    end
    c.r, c.g, c.b = r + m, g + m, b + m
  end

  function Color.ToHSL(c)
    local mn, mx = bounds(c, true)
    return new3(hue(c, mn, mx), satHSL(mn, mx), (mx + mn) * 0.5)
  end
  function Color.ToHSV(c)
    local mn, mx = bounds(c, true)
    return new3(hue(c, mn, mx), satHSV(mn, mx), mx)
  end
  function Color.FromHSL(c, h, s, l, a)
    local ch
    if l < 0.5 then ch = (1.0 + (2.0 * l - 1.0)) * s else ch = (1.0 - (2.0 * l - 1.0)) * s end
    fromHCM(c, h, ch, l - 0.5 * ch)
    c.a = (a == nil) and 1.0 or (a - 0.0)
  end
  function Color.FromHSV(c, h, s, v, a)
    local ch = v * s
    fromHCM(c, h, ch, v - ch)
    c.a = (a == nil) and 1.0 or (a - 0.0)
  end
  function Color.ToVector3(c) return new3(c.r, c.g, c.b) end
  function Color.ToVector4(c) return new4(c.r, c.g, c.b, c.a) end
  local function sumRGB(c) return c.r + c.g + c.b end
  local function average(c) return (c.r + c.g + c.b) / 3.0 end
  local function luma(c) return c.r * 0.299 + c.g * 0.587 + c.b * 0.114 end
  local function chroma(c) local mn, mx = bounds(c, true) return mx - mn end
  local function hueM(c) local mn, mx = bounds(c, true) return hue(c, mn, mx) end
  local function saturationHSL(c) local mn, mx = bounds(c, true) return satHSL(mn, mx) end
  local function saturationHSV(c) local mn, mx = bounds(c, true) return satHSV(mn, mx) end
  local function maxRGB(c)
    local r, g, b = c.r, c.g, c.b
    if r > g then return (r > b) and r or b end
    return (g > b) and g or b
  end
  local function minRGB(c)
    local r, g, b = c.r, c.g, c.b
    if r < g then return (r < b) and r or b end
    return (g < b) and g or b
  end
  local function lightness(c) local mn, mx = bounds(c, true) return (mx + mn) * 0.5 end
  local function range(c) local mn, mx = bounds(c, false) return mx - mn end
  local function abs(c)
    local function fa(v) if v >= 0.0 then return v end return -v end
    return newc(fa(c.r), fa(c.g), fa(c.b), fa(c.a))
  end
  Color.SumRGB, Color.Average, Color.Luma, Color.Chroma = sumRGB, average, luma, chroma
  Color.Hue, Color.SaturationHSL, Color.SaturationHSV = hueM, saturationHSL, saturationHSV
  Color.Value, Color.Lightness, Color.MaxRGB, Color.MinRGB, Color.Range = maxRGB, lightness, maxRGB, minRGB, range
  Color.Abs = abs
  function Color.Clip(c, clipAlpha)
    local function cl(v) if v > 1.0 then return 1.0 elseif v < 0.0 then return 0.0 end return v end
    c.r, c.g, c.b = cl(c.r), cl(c.g), cl(c.b)
    if clipAlpha then c.a = cl(c.a) end
  end
  function Color.Invert(c, invertAlpha)
    c.r, c.g, c.b = 1.0 - c.r, 1.0 - c.g, 1.0 - c.b
    if invertAlpha then c.a = 1.0 - c.a end
  end
  function Color.Lerp(c, rhs, t)
    local it = 1.0 - t
    return newc(c.r * it + rhs.r * t, c.g * it + rhs.g * t, c.b * it + rhs.b * t, c.a * it + rhs.a * t)
  end
  function Color.Equals(a, b) return feq(a.r, b.r) and feq(a.g, b.g) and feq(a.b, b.b) and feq(a.a, b.a) end
  local function g2l(v)
    if v <= 0.04045 then return v / 12.92 elseif v < 1.0 then return ((v + 0.055) / 1.055) ^ 2.4 end
    return v ^ 2.2
  end
  local function l2g(v)
    if v <= 0.0 then return 0.0 elseif v <= 0.0031308 then return 12.92 * v
    elseif v < 1.0 then return 1.055 * v ^ 0.4166667 - 0.055 end
    return v ^ 0.45454545
  end
  function Color.GammaToLinear(c) return newc(g2l(c.r), g2l(c.g), g2l(c.b), c.a) end
  function Color.LinearToGamma(c) return newc(l2g(c.r), l2g(c.g), l2g(c.b), c.a) end

  Cget.sumRGB, Cget.average, Cget.luma, Cget.chroma = sumRGB, average, luma, chroma
  Cget.hue, Cget.saturationHSL, Cget.saturationHSV = hueM, saturationHSL, saturationHSV
  Cget.value, Cget.lightness, Cget.maxRGB, Cget.minRGB = maxRGB, lightness, maxRGB, minRGB
  Cget.range, Cget.abs = range, abs

  Cconst.WHITE = function() return newc(1.0, 1.0, 1.0, 1.0) end
  Cconst.GRAY = function() return newc(0.5, 0.5, 0.5, 1.0) end
  Cconst.BLACK = function() return newc(0.0, 0.0, 0.0, 1.0) end
  Cconst.RED = function() return newc(1.0, 0.0, 0.0, 1.0) end
  Cconst.GREEN = function() return newc(0.0, 1.0, 0.0, 1.0) end
  Cconst.BLUE = function() return newc(0.0, 0.0, 1.0, 1.0) end
  Cconst.CYAN = function() return newc(0.0, 1.0, 1.0, 1.0) end
  Cconst.MAGENTA = function() return newc(1.0, 0.0, 1.0, 1.0) end
  Cconst.YELLOW = function() return newc(1.0, 1.0, 0.0, 1.0) end
  Cconst.TRANSPARENT_BLACK = function() return newc(0.0, 0.0, 0.0, 0.0) end
end
