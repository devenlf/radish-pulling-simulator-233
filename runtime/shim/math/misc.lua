-- Math-typed string parsers from StringUtils.h (ToVector3, ToColor, ...).
-- Semantics: CountElements(source, ' ') decides how many values are read;
-- each value is read with strtod/strtol from the current position (leading
-- whitespace skipped, longest numeric prefix, 0 and no advance on failure),
-- then cast to float32 / int as in the C++ code.
-- Non-math StringUtils (ToBool/ToFloat/ToInt/...) and StringHash belong to
-- other workstreams and are not defined here.
return function(M)
  local f32, tostring, type = M.f32, tostring, type
  local sfind, ssub, slower = string.find, string.sub, string.lower

  local function countElements(s)
    local n = 0
    for _ in s:gmatch("[^ ]+") do n = n + 1 end
    return n
  end
  M.countElements = countElements

  -- strtod prefix scanner: returns value, newPos
  local function strtod(s, pos)
    local _, e = sfind(s, "^%s*", pos)
    local p = e + 1
    -- hexadecimal integer / float prefix (best effort)
    local hs, he, sign, hex = sfind(s, "^([+-]?)0[xX](%x+)", p)
    if hs then
      local v = tonumber(hex, 16) + 0.0
      if sign == "-" then v = -v end
      return v, he + 1
    end
    local ms, me = sfind(s, "^[+-]?%d+%.?%d*", p)
    if not ms then ms, me = sfind(s, "^[+-]?%.%d+", p) end
    if ms then
      local es, ee = sfind(s, "^[eE][+-]?%d+", me + 1)
      if es then me = ee end
      return tonumber(ssub(s, ms, me)) + 0.0, me + 1
    end
    -- inf / infinity / nan (case-insensitive)
    local word_s, word_e, sg, word = sfind(s, "^([+-]?)(%a+)", p)
    if word_s then
      local w = slower(word)
      local val, len
      if ssub(w, 1, 8) == "infinity" then val, len = math.huge, 8
      elseif ssub(w, 1, 3) == "inf" then val, len = math.huge, 3
      elseif ssub(w, 1, 3) == "nan" then val, len = 0.0 / 0.0, 3 end
      if val then
        if sg == "-" then val = -val end
        return val, word_s + #sg + len
      end
    end
    return 0.0, pos
  end
  -- strtol(base 10) then (int) cast (wrap to 32 bit)
  local function strtol(s, pos)
    local _, e = sfind(s, "^%s*", pos)
    local ms, me = sfind(s, "^[+-]?%d+", e + 1)
    if not ms then return 0, pos end
    local v = math.tointeger(tonumber(ssub(s, ms, me)))
    if v == nil then -- out of long range: LONG_MAX / LONG_MIN
      v = (ssub(s, ms, ms) == "-") and math.mininteger or math.maxinteger
    end
    v = v & 0xFFFFFFFF
    if v >= 0x80000000 then v = v - 0x100000000 end
    return v, me + 1
  end
  M.strtod, M.strtol = strtod, strtol

  local function readFloats(s, n)
    local out, pos = {}, 1
    for i = 1, n do
      local v
      v, pos = strtod(s, pos)
      out[i] = f32(v)
    end
    return out
  end
  local function readInts(s, n)
    local out, pos = {}, 1
    for i = 1, n do
      local v
      v, pos = strtol(s, pos)
      out[i] = v
    end
    return out
  end
  local function src(source)
    if type(source) ~= "string" then source = tostring(source or "") end
    return source
  end

  local F = M.functions
  function F.ToVector2(source)
    source = src(source)
    if countElements(source) < 2 then return M.newVector2(0.0, 0.0) end
    local v = readFloats(source, 2)
    return M.newVector2(v[1], v[2])
  end
  function F.ToVector3(source)
    source = src(source)
    if countElements(source) < 3 then return M.newVector3(0.0, 0.0, 0.0) end
    local v = readFloats(source, 3)
    return M.newVector3(v[1], v[2], v[3])
  end
  function F.ToVector4(source, allowMissingCoords)
    source = src(source)
    local n = countElements(source)
    if not allowMissingCoords then
      if n < 4 then return M.newVector4(0.0, 0.0, 0.0, 0.0) end
      local v = readFloats(source, 4)
      return M.newVector4(v[1], v[2], v[3], v[4])
    end
    if n > 4 then n = 4 end
    local v = readFloats(source, n)
    return M.newVector4(v[1] or 0.0, v[2] or 0.0, v[3] or 0.0, v[4] or 0.0)
  end
  function F.ToColor(source)
    source = src(source)
    local n = countElements(source)
    if n < 3 then return M.newColor(1.0, 1.0, 1.0, 1.0) end
    local v = readFloats(source, n > 3 and 4 or 3)
    return M.newColor(v[1], v[2], v[3], v[4] or 1.0)
  end
  function F.ToQuaternion(source)
    source = src(source)
    local n = countElements(source)
    if n < 3 then return M.newQuaternion(1.0, 0.0, 0.0, 0.0) end
    if n < 4 then
      local v = readFloats(source, 3)
      return M.class.Quaternion(v[1], v[2], v[3])
    end
    local v = readFloats(source, 4)
    return M.newQuaternion(v[1], v[2], v[3], v[4])
  end
  function F.ToRect(source)
    source = src(source)
    if countElements(source) < 4 then return M.newRect(0.0, 0.0, 0.0, 0.0) end
    local v = readFloats(source, 4)
    return M.newRect(v[1], v[2], v[3], v[4])
  end
  function F.ToIntRect(source)
    source = src(source)
    if countElements(source) < 4 then return M.newIntRect(0, 0, 0, 0) end
    local v = readInts(source, 4)
    return M.newIntRect(v[1], v[2], v[3], v[4])
  end
  function F.ToIntVector2(source)
    source = src(source)
    if countElements(source) < 2 then return M.newIntVector2(0, 0) end
    local v = readInts(source, 2)
    return M.newIntVector2(v[1], v[2])
  end
  function F.ToIntVector3(source)
    source = src(source)
    if countElements(source) < 3 then return M.newIntVector3(0, 0, 0) end
    local v = readInts(source, 3)
    return M.newIntVector3(v[1], v[2], v[3])
  end
  function F.ToMatrix3(source)
    source = src(source)
    if countElements(source) < 9 then return M.class.Matrix3.ZERO end
    return M.newMatrix3(table.unpack(readFloats(source, 9)))
  end
  function F.ToMatrix3x4(source)
    source = src(source)
    if countElements(source) < 12 then return M.class.Matrix3x4.ZERO end
    return M.newMatrix3x4(table.unpack(readFloats(source, 12)))
  end
  function F.ToMatrix4(source)
    source = src(source)
    if countElements(source) < 16 then return M.class.Matrix4.ZERO end
    return M.newMatrix4(table.unpack(readFloats(source, 16)))
  end
end
