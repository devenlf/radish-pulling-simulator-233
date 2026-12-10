-- Matrix2 / Matrix3 / Matrix3x4 / Matrix4 (Urho3D 1.8, row-major, column
-- vectors: v' = M * v, translation in m03/m13/m23). Elements stored raw as
-- m00..m33. Computation in double precision.
return function(M)
  local setmetatable, getmetatable, type = setmetatable, getmetatable, type
  local sqrt = math.sqrt
  local sformat = string.format
  local f32, feq, typeError = M.f32, M.feq, M.typeError
  local new2, new3, new4 = M.newVector2, M.newVector3, M.newVector4
  local V2, V3, V4 = M.mt.Vector2, M.mt.Vector3, M.mt.Vector4
  local Q = M.mt.Quaternion
  local newq, quatFromM = M.newQuaternion, M.quatFromMatrixComponents

  local function concat(a, b) return tostring(a) .. tostring(b) end
  local function fmtN(n)
    local parts = {}
    for i = 1, n do parts[i] = "%g" end
    return table.concat(parts, " ")
  end

  ---------------------------------------------------------------------------
  -- Matrix2
  ---------------------------------------------------------------------------
  local Matrix2, M2, M2get, _, M2const, M2clsmt = M.defineClass("Matrix2")
  local function newm2(a, b, c, d) return setmetatable({ m00 = a, m01 = b, m10 = c, m11 = d }, M2) end
  M.newMatrix2 = newm2
  M.setConstructor(Matrix2, M2clsmt, function(_, a, b, c, d)
    if d ~= nil then return newm2(a - 0.0, b - 0.0, c - 0.0, d - 0.0) end
    if a ~= nil then
      if getmetatable(a) ~= M2 or b ~= nil then typeError("Matrix2:new", a, b, c) end
      return newm2(a.m00, a.m01, a.m10, a.m11)
    end
    return newm2(1.0, 0.0, 0.0, 1.0)
  end)
  M2.__eq = function(a, b)
    return getmetatable(a) == M2 and getmetatable(b) == M2
      and a.m00 == b.m00 and a.m01 == b.m01 and a.m10 == b.m10 and a.m11 == b.m11
  end
  M2.__add = function(a, b) return newm2(a.m00 + b.m00, a.m01 + b.m01, a.m10 + b.m10, a.m11 + b.m11) end
  M2.__sub = function(a, b) return newm2(a.m00 - b.m00, a.m01 - b.m01, a.m10 - b.m10, a.m11 - b.m11) end
  M2.__mul = function(a, b)
    if type(b) == "number" then return newm2(a.m00 * b, a.m01 * b, a.m10 * b, a.m11 * b) end
    if type(a) == "number" then return newm2(b.m00 * a, b.m01 * a, b.m10 * a, b.m11 * a) end
    local mb = getmetatable(b)
    if mb == V2 then return new2(a.m00 * b.x + a.m01 * b.y, a.m10 * b.x + a.m11 * b.y) end
    if mb == M2 then
      return newm2(a.m00 * b.m00 + a.m01 * b.m10, a.m00 * b.m01 + a.m01 * b.m11,
        a.m10 * b.m00 + a.m11 * b.m10, a.m10 * b.m01 + a.m11 * b.m11)
    end
    typeError("Matrix2:operator*", a, b)
  end
  M2.__clone = function(a) return newm2(a.m00, a.m01, a.m10, a.m11) end
  M2.__concat = concat
  local fmt4 = fmtN(4)
  local function m2str(m) return sformat(fmt4, f32(m.m00), f32(m.m01), f32(m.m10), f32(m.m11)) end
  M2.__tostring = m2str
  Matrix2.ToString = m2str
  function Matrix2.SetScale(m, s)
    if type(s) == "number" then m.m00, m.m11 = s - 0.0, s - 0.0 else m.m00, m.m11 = s.x, s.y end
  end
  local function m2scale(m)
    return new2(sqrt(m.m00 * m.m00 + m.m10 * m.m10), sqrt(m.m01 * m.m01 + m.m11 * m.m11))
  end
  Matrix2.Scale = m2scale
  local function m2transpose(m) return newm2(m.m00, m.m10, m.m01, m.m11) end
  Matrix2.Transpose = m2transpose
  function Matrix2.Scaled(m, s)
    return newm2(m.m00 * s.x, m.m01 * s.y, m.m10 * s.x, m.m11 * s.y)
  end
  function Matrix2.Equals(a, b)
    return feq(a.m00, b.m00) and feq(a.m01, b.m01) and feq(a.m10, b.m10) and feq(a.m11, b.m11)
  end
  local function m2inverse(m)
    local det = m.m00 * m.m11 - m.m01 * m.m10
    local invDet = 1.0 / det
    return newm2(m.m11 * invDet, -m.m01 * invDet, -m.m10 * invDet, m.m00 * invDet)
  end
  Matrix2.Inverse = m2inverse
  M2get.scale, M2get.transpose, M2get.inverse = m2scale, m2transpose, m2inverse
  M2const.ZERO = function() return newm2(0.0, 0.0, 0.0, 0.0) end
  M2const.IDENTITY = function() return newm2(1.0, 0.0, 0.0, 1.0) end

  ---------------------------------------------------------------------------
  -- Matrix3
  ---------------------------------------------------------------------------
  local Matrix3, M3, M3get, _, M3const, M3clsmt = M.defineClass("Matrix3")
  local function newm3(a00, a01, a02, a10, a11, a12, a20, a21, a22)
    return setmetatable({ m00 = a00, m01 = a01, m02 = a02, m10 = a10, m11 = a11, m12 = a12,
      m20 = a20, m21 = a21, m22 = a22 }, M3)
  end
  M.newMatrix3 = newm3
  M.setConstructor(Matrix3, M3clsmt, function(_, a00, a01, a02, a10, a11, a12, a20, a21, a22)
    if a22 ~= nil then
      return newm3(a00 - 0.0, a01 - 0.0, a02 - 0.0, a10 - 0.0, a11 - 0.0, a12 - 0.0, a20 - 0.0, a21 - 0.0, a22 - 0.0)
    end
    if a00 ~= nil then
      if getmetatable(a00) ~= M3 or a01 ~= nil then typeError("Matrix3:new", a00, a01) end
      local m = a00
      return newm3(m.m00, m.m01, m.m02, m.m10, m.m11, m.m12, m.m20, m.m21, m.m22)
    end
    return newm3(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0)
  end, 9)
  local K3 = { "m00", "m01", "m02", "m10", "m11", "m12", "m20", "m21", "m22" }
  M3.__eq = function(a, b)
    if getmetatable(a) ~= M3 or getmetatable(b) ~= M3 then return false end
    for i = 1, 9 do local k = K3[i] if a[k] ~= b[k] then return false end end
    return true
  end
  M3.__add = function(a, b)
    return newm3(a.m00 + b.m00, a.m01 + b.m01, a.m02 + b.m02, a.m10 + b.m10, a.m11 + b.m11, a.m12 + b.m12,
      a.m20 + b.m20, a.m21 + b.m21, a.m22 + b.m22)
  end
  M3.__sub = function(a, b)
    return newm3(a.m00 - b.m00, a.m01 - b.m01, a.m02 - b.m02, a.m10 - b.m10, a.m11 - b.m11, a.m12 - b.m12,
      a.m20 - b.m20, a.m21 - b.m21, a.m22 - b.m22)
  end
  local function m3scalar(a, s)
    return newm3(a.m00 * s, a.m01 * s, a.m02 * s, a.m10 * s, a.m11 * s, a.m12 * s, a.m20 * s, a.m21 * s, a.m22 * s)
  end
  local function m3mulv(a, v)
    local x, y, z = v.x, v.y, v.z
    return new3(a.m00 * x + a.m01 * y + a.m02 * z, a.m10 * x + a.m11 * y + a.m12 * z, a.m20 * x + a.m21 * y + a.m22 * z)
  end
  local function m3mul(a, b)
    return newm3(
      a.m00 * b.m00 + a.m01 * b.m10 + a.m02 * b.m20,
      a.m00 * b.m01 + a.m01 * b.m11 + a.m02 * b.m21,
      a.m00 * b.m02 + a.m01 * b.m12 + a.m02 * b.m22,
      a.m10 * b.m00 + a.m11 * b.m10 + a.m12 * b.m20,
      a.m10 * b.m01 + a.m11 * b.m11 + a.m12 * b.m21,
      a.m10 * b.m02 + a.m11 * b.m12 + a.m12 * b.m22,
      a.m20 * b.m00 + a.m21 * b.m10 + a.m22 * b.m20,
      a.m20 * b.m01 + a.m21 * b.m11 + a.m22 * b.m21,
      a.m20 * b.m02 + a.m21 * b.m12 + a.m22 * b.m22)
  end
  M3.__mul = function(a, b)
    if type(b) == "number" then return m3scalar(a, b) end
    if type(a) == "number" then return m3scalar(b, a) end
    local mb = getmetatable(b)
    if mb == V3 then return m3mulv(a, b) end
    if mb == M3 then return m3mul(a, b) end
    typeError("Matrix3:operator*", a, b)
  end
  M.m3mulv = m3mulv
  local function m3clone(m) return newm3(m.m00, m.m01, m.m02, m.m10, m.m11, m.m12, m.m20, m.m21, m.m22) end
  M3.__clone = m3clone
  M3.__concat = concat
  local fmt9 = fmtN(9)
  local function m3str(m)
    return sformat(fmt9, f32(m.m00), f32(m.m01), f32(m.m02), f32(m.m10), f32(m.m11), f32(m.m12),
      f32(m.m20), f32(m.m21), f32(m.m22))
  end
  M3.__tostring = m3str
  Matrix3.ToString = m3str
  local function setScaleDiag(m, s)
    if type(s) == "number" then s = s - 0.0; m.m00, m.m11, m.m22 = s, s, s
    else m.m00, m.m11, m.m22 = s.x, s.y, s.z end
  end
  Matrix3.SetScale = setScaleDiag
  local function colScale(m)
    return new3(
      sqrt(m.m00 * m.m00 + m.m10 * m.m10 + m.m20 * m.m20),
      sqrt(m.m01 * m.m01 + m.m11 * m.m11 + m.m21 * m.m21),
      sqrt(m.m02 * m.m02 + m.m12 * m.m12 + m.m22 * m.m22))
  end
  Matrix3.Scale = colScale
  local function m3transpose(m) return newm3(m.m00, m.m10, m.m20, m.m01, m.m11, m.m21, m.m02, m.m12, m.m22) end
  Matrix3.Transpose = m3transpose
  local function m3scaled(m, s)
    local sx, sy, sz = s.x, s.y, s.z
    return newm3(m.m00 * sx, m.m01 * sy, m.m02 * sz, m.m10 * sx, m.m11 * sy, m.m12 * sz, m.m20 * sx, m.m21 * sy, m.m22 * sz)
  end
  Matrix3.Scaled = m3scaled
  local function equalsKeys(keys)
    return function(a, b)
      for i = 1, #keys do local k = keys[i] if not feq(a[k], b[k]) then return false end end
      return true
    end
  end
  Matrix3.Equals = equalsKeys(K3)
  local function m3inverse(m)
    local m00, m01, m02, m10, m11, m12, m20, m21, m22 = m.m00, m.m01, m.m02, m.m10, m.m11, m.m12, m.m20, m.m21, m.m22
    local det = m00 * m11 * m22 + m10 * m21 * m02 + m20 * m01 * m12 - m20 * m11 * m02 - m10 * m01 * m22 - m00 * m21 * m12
    local invDet = 1.0 / det
    return newm3(
      (m11 * m22 - m21 * m12) * invDet, -(m01 * m22 - m21 * m02) * invDet, (m01 * m12 - m11 * m02) * invDet,
      -(m10 * m22 - m20 * m12) * invDet, (m00 * m22 - m20 * m02) * invDet, -(m00 * m12 - m10 * m02) * invDet,
      (m10 * m21 - m20 * m11) * invDet, -(m00 * m21 - m20 * m01) * invDet, (m00 * m11 - m10 * m01) * invDet)
  end
  Matrix3.Inverse = m3inverse
  local function anyKey(keys, pred)
    return function(m)
      for i = 1, #keys do if pred(m[keys[i]]) then return true end end
      return false
    end
  end
  local function isnan(v) return v ~= v end
  local function isinf(v) return v == math.huge or v == -math.huge end
  Matrix3.IsNaN, Matrix3.IsInf = anyKey(K3, isnan), anyKey(K3, isinf)
  M3get.scale, M3get.transpose, M3get.inverse = colScale, m3transpose, m3inverse
  M3const.ZERO = function() return newm3(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0) end
  M3const.IDENTITY = function() return newm3(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0) end

  -- shared helpers for 3x4 / 4x4 ------------------------------------------
  local function invScaleRot(m) -- RotationMatrix(): ToMatrix3().Scaled(1/Scale())
    local s = colScale(m)
    return m3scaled(m, new3(1.0 / s.x, 1.0 / s.y, 1.0 / s.z))
  end
  local function rotationQ(m)
    local r = invScaleRot(m)
    return quatFromM(newq(1.0, 0.0, 0.0, 0.0), r.m00, r.m01, r.m02, r.m10, r.m11, r.m12, r.m20, r.m21, r.m22)
  end
  local function translation(m) return new3(m.m03, m.m13, m.m23) end
  local function setTranslation(m, t) m.m03, m.m13, m.m23 = t.x, t.y, t.z end
  local function setRotation(m, r)
    m.m00, m.m01, m.m02 = r.m00, r.m01, r.m02
    m.m10, m.m11, m.m12 = r.m10, r.m11, r.m12
    m.m20, m.m21, m.m22 = r.m20, r.m21, r.m22
  end
  local function toMatrix3(m) return newm3(m.m00, m.m01, m.m02, m.m10, m.m11, m.m12, m.m20, m.m21, m.m22) end
  -- Decompose(translation, rotation, scale): fills the given objects in place
  -- (C++ out-params) and also returns them; missing ones are created.
  local function decompose(m, t, r, s)
    t = t or new3(0.0, 0.0, 0.0)
    r = r or newq(1.0, 0.0, 0.0, 0.0)
    s = s or new3(1.0, 1.0, 1.0)
    t.x, t.y, t.z = m.m03, m.m13, m.m23
    local sx = sqrt(m.m00 * m.m00 + m.m10 * m.m10 + m.m20 * m.m20)
    local sy = sqrt(m.m01 * m.m01 + m.m11 * m.m11 + m.m21 * m.m21)
    local sz = sqrt(m.m02 * m.m02 + m.m12 * m.m12 + m.m22 * m.m22)
    s.x, s.y, s.z = sx, sy, sz
    local ix, iy, iz = 1.0 / sx, 1.0 / sy, 1.0 / sz
    quatFromM(r, m.m00 * ix, m.m01 * iy, m.m02 * iz, m.m10 * ix, m.m11 * iy, m.m12 * iz, m.m20 * ix, m.m21 * iy, m.m22 * iz)
    return t, r, s
  end

  ---------------------------------------------------------------------------
  -- Matrix3x4
  ---------------------------------------------------------------------------
  local Matrix3x4, M34, M34get, _, M34const, M34clsmt = M.defineClass("Matrix3x4")
  local Matrix4, M44, M44get, _, M44const, M44clsmt = M.defineClass("Matrix4")
  local function newm34(a00, a01, a02, a03, a10, a11, a12, a13, a20, a21, a22, a23)
    return setmetatable({ m00 = a00, m01 = a01, m02 = a02, m03 = a03, m10 = a10, m11 = a11, m12 = a12, m13 = a13,
      m20 = a20, m21 = a21, m22 = a22, m23 = a23 }, M34)
  end
  local function newm44(a00, a01, a02, a03, a10, a11, a12, a13, a20, a21, a22, a23, a30, a31, a32, a33)
    return setmetatable({ m00 = a00, m01 = a01, m02 = a02, m03 = a03, m10 = a10, m11 = a11, m12 = a12, m13 = a13,
      m20 = a20, m21 = a21, m22 = a22, m23 = a23, m30 = a30, m31 = a31, m32 = a32, m33 = a33 }, M44)
  end
  M.newMatrix3x4, M.newMatrix4 = newm34, newm44
  local K34 = { "m00", "m01", "m02", "m03", "m10", "m11", "m12", "m13", "m20", "m21", "m22", "m23" }
  local K44 = { "m00", "m01", "m02", "m03", "m10", "m11", "m12", "m13", "m20", "m21", "m22", "m23",
    "m30", "m31", "m32", "m33" }

  M.setConstructor(Matrix3x4, M34clsmt, function(_, a00, a01, a02, a03, a10, a11, a12, a13, a20, a21, a22, a23)
    if a23 ~= nil then
      return newm34(a00 - 0.0, a01 - 0.0, a02 - 0.0, a03 - 0.0, a10 - 0.0, a11 - 0.0, a12 - 0.0, a13 - 0.0,
        a20 - 0.0, a21 - 0.0, a22 - 0.0, a23 - 0.0)
    end
    if a02 ~= nil then -- (translation, rotation, scale)
      if getmetatable(a00) ~= V3 or getmetatable(a01) ~= Q then typeError("Matrix3x4:new", a00, a01, a02) end
      local m = newm34(1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0)
      local r = M.class.Quaternion.RotationMatrix(a01)
      if type(a02) == "number" then setRotation(m, m3scalar(r, a02))
      elseif getmetatable(a02) == V3 then setRotation(m, m3scaled(r, a02))
      else typeError("Matrix3x4:new", a00, a01, a02) end
      setTranslation(m, a00)
      return m
    end
    if a00 ~= nil then
      if a01 ~= nil then typeError("Matrix3x4:new", a00, a01) end
      local mt, m = getmetatable(a00), a00
      if mt == M34 or mt == M44 then
        return newm34(m.m00, m.m01, m.m02, m.m03, m.m10, m.m11, m.m12, m.m13, m.m20, m.m21, m.m22, m.m23)
      elseif mt == M3 then
        return newm34(m.m00, m.m01, m.m02, 0.0, m.m10, m.m11, m.m12, 0.0, m.m20, m.m21, m.m22, 0.0)
      end
      typeError("Matrix3x4:new", a00)
    end
    return newm34(1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0)
  end, 12)
  local function eqKeys(mt, keys)
    return function(a, b)
      if getmetatable(a) ~= mt or getmetatable(b) ~= mt then return false end
      for i = 1, #keys do local k = keys[i] if a[k] ~= b[k] then return false end end
      return true
    end
  end
  M34.__eq = eqKeys(M34, K34)
  M34.__add = function(a, b)
    return newm34(a.m00 + b.m00, a.m01 + b.m01, a.m02 + b.m02, a.m03 + b.m03, a.m10 + b.m10, a.m11 + b.m11,
      a.m12 + b.m12, a.m13 + b.m13, a.m20 + b.m20, a.m21 + b.m21, a.m22 + b.m22, a.m23 + b.m23)
  end
  M34.__sub = function(a, b)
    return newm34(a.m00 - b.m00, a.m01 - b.m01, a.m02 - b.m02, a.m03 - b.m03, a.m10 - b.m10, a.m11 - b.m11,
      a.m12 - b.m12, a.m13 - b.m13, a.m20 - b.m20, a.m21 - b.m21, a.m22 - b.m22, a.m23 - b.m23)
  end
  local function m34scalar(a, s)
    return newm34(a.m00 * s, a.m01 * s, a.m02 * s, a.m03 * s, a.m10 * s, a.m11 * s, a.m12 * s, a.m13 * s,
      a.m20 * s, a.m21 * s, a.m22 * s, a.m23 * s)
  end
  local function m34mulv(a, v)
    local x, y, z = v.x, v.y, v.z
    return new3(a.m00 * x + a.m01 * y + a.m02 * z + a.m03,
      a.m10 * x + a.m11 * y + a.m12 * z + a.m13,
      a.m20 * x + a.m21 * y + a.m22 * z + a.m23)
  end
  M.m34mulv = m34mulv
  local function m34mulv4(a, v)
    local x, y, z, w = v.x, v.y, v.z, v.w
    return new3(a.m00 * x + a.m01 * y + a.m02 * z + a.m03 * w,
      a.m10 * x + a.m11 * y + a.m12 * z + a.m13 * w,
      a.m20 * x + a.m21 * y + a.m22 * z + a.m23 * w)
  end
  M.m34mulv4 = m34mulv4
  local function m34mul(a, b)
    return newm34(
      a.m00 * b.m00 + a.m01 * b.m10 + a.m02 * b.m20,
      a.m00 * b.m01 + a.m01 * b.m11 + a.m02 * b.m21,
      a.m00 * b.m02 + a.m01 * b.m12 + a.m02 * b.m22,
      a.m00 * b.m03 + a.m01 * b.m13 + a.m02 * b.m23 + a.m03,
      a.m10 * b.m00 + a.m11 * b.m10 + a.m12 * b.m20,
      a.m10 * b.m01 + a.m11 * b.m11 + a.m12 * b.m21,
      a.m10 * b.m02 + a.m11 * b.m12 + a.m12 * b.m22,
      a.m10 * b.m03 + a.m11 * b.m13 + a.m12 * b.m23 + a.m13,
      a.m20 * b.m00 + a.m21 * b.m10 + a.m22 * b.m20,
      a.m20 * b.m01 + a.m21 * b.m11 + a.m22 * b.m21,
      a.m20 * b.m02 + a.m21 * b.m12 + a.m22 * b.m22,
      a.m20 * b.m03 + a.m21 * b.m13 + a.m22 * b.m23 + a.m23)
  end
  local function m34mul44(a, b)
    return newm44(
      a.m00 * b.m00 + a.m01 * b.m10 + a.m02 * b.m20 + a.m03 * b.m30,
      a.m00 * b.m01 + a.m01 * b.m11 + a.m02 * b.m21 + a.m03 * b.m31,
      a.m00 * b.m02 + a.m01 * b.m12 + a.m02 * b.m22 + a.m03 * b.m32,
      a.m00 * b.m03 + a.m01 * b.m13 + a.m02 * b.m23 + a.m03 * b.m33,
      a.m10 * b.m00 + a.m11 * b.m10 + a.m12 * b.m20 + a.m13 * b.m30,
      a.m10 * b.m01 + a.m11 * b.m11 + a.m12 * b.m21 + a.m13 * b.m31,
      a.m10 * b.m02 + a.m11 * b.m12 + a.m12 * b.m22 + a.m13 * b.m32,
      a.m10 * b.m03 + a.m11 * b.m13 + a.m12 * b.m23 + a.m13 * b.m33,
      a.m20 * b.m00 + a.m21 * b.m10 + a.m22 * b.m20 + a.m23 * b.m30,
      a.m20 * b.m01 + a.m21 * b.m11 + a.m22 * b.m21 + a.m23 * b.m31,
      a.m20 * b.m02 + a.m21 * b.m12 + a.m22 * b.m22 + a.m23 * b.m32,
      a.m20 * b.m03 + a.m21 * b.m13 + a.m22 * b.m23 + a.m23 * b.m33,
      b.m30, b.m31, b.m32, b.m33)
  end
  M34.__mul = function(a, b)
    if type(b) == "number" then return m34scalar(a, b) end
    if type(a) == "number" then return m34scalar(b, a) end
    local mb = getmetatable(b)
    if mb == V3 then return m34mulv(a, b) end
    if mb == V4 then return m34mulv4(a, b) end
    if mb == M34 then return m34mul(a, b) end
    if mb == M44 then return m34mul44(a, b) end
    typeError("Matrix3x4:operator*", a, b)
  end
  M.m34mul = m34mul
  local function m34clone(m)
    return newm34(m.m00, m.m01, m.m02, m.m03, m.m10, m.m11, m.m12, m.m13, m.m20, m.m21, m.m22, m.m23)
  end
  M34.__clone = m34clone
  M34.__concat = concat
  local fmt12 = fmtN(12)
  local function m34str(m)
    return sformat(fmt12, f32(m.m00), f32(m.m01), f32(m.m02), f32(m.m03), f32(m.m10), f32(m.m11), f32(m.m12),
      f32(m.m13), f32(m.m20), f32(m.m21), f32(m.m22), f32(m.m23))
  end
  M34.__tostring = m34str
  Matrix3x4.ToString = m34str
  Matrix3x4.SetTranslation = setTranslation
  Matrix3x4.SetRotation = setRotation
  Matrix3x4.SetScale = setScaleDiag
  Matrix3x4.ToMatrix3 = toMatrix3
  local function m34to44(m)
    return newm44(m.m00, m.m01, m.m02, m.m03, m.m10, m.m11, m.m12, m.m13, m.m20, m.m21, m.m22, m.m23,
      0.0, 0.0, 0.0, 1.0)
  end
  Matrix3x4.ToMatrix4 = m34to44
  Matrix3x4.RotationMatrix = invScaleRot
  Matrix3x4.Translation = translation
  Matrix3x4.Rotation = rotationQ
  Matrix3x4.Scale = colScale
  Matrix3x4.Equals = equalsKeys(K34)
  Matrix3x4.Decompose = decompose
  Matrix3x4.IsNaN, Matrix3x4.IsInf = anyKey(K34, isnan), anyKey(K34, isinf)
  local function m34inverse(m)
    local m00, m01, m02, m03 = m.m00, m.m01, m.m02, m.m03
    local m10, m11, m12, m13 = m.m10, m.m11, m.m12, m.m13
    local m20, m21, m22, m23 = m.m20, m.m21, m.m22, m.m23
    local det = m00 * m11 * m22 + m10 * m21 * m02 + m20 * m01 * m12 - m20 * m11 * m02 - m10 * m01 * m22 - m00 * m21 * m12
    local invDet = 1.0 / det
    local r00 = (m11 * m22 - m21 * m12) * invDet
    local r01 = -(m01 * m22 - m21 * m02) * invDet
    local r02 = (m01 * m12 - m11 * m02) * invDet
    local r03 = -(m03 * r00 + m13 * r01 + m23 * r02)
    local r10 = -(m10 * m22 - m20 * m12) * invDet
    local r11 = (m00 * m22 - m20 * m02) * invDet
    local r12 = -(m00 * m12 - m10 * m02) * invDet
    local r13 = -(m03 * r10 + m13 * r11 + m23 * r12)
    local r20 = (m10 * m21 - m20 * m11) * invDet
    local r21 = -(m00 * m21 - m20 * m01) * invDet
    local r22 = (m00 * m11 - m10 * m01) * invDet
    local r23 = -(m03 * r20 + m13 * r21 + m23 * r22)
    return newm34(r00, r01, r02, r03, r10, r11, r12, r13, r20, r21, r22, r23)
  end
  Matrix3x4.Inverse = m34inverse
  M34get.rotationMatrix, M34get.translation, M34get.rotation, M34get.scale = invScaleRot, translation, rotationQ, colScale
  M34get.inverse = m34inverse
  M34const.ZERO = function() return newm34(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0) end
  M34const.IDENTITY = function() return newm34(1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0) end

  ---------------------------------------------------------------------------
  -- Matrix4
  ---------------------------------------------------------------------------
  M.setConstructor(Matrix4, M44clsmt, function(_, a00, a01, a02, a03, a10, a11, a12, a13,
                                                a20, a21, a22, a23, a30, a31, a32, a33)
    if a33 ~= nil then
      return newm44(a00 - 0.0, a01 - 0.0, a02 - 0.0, a03 - 0.0, a10 - 0.0, a11 - 0.0, a12 - 0.0, a13 - 0.0,
        a20 - 0.0, a21 - 0.0, a22 - 0.0, a23 - 0.0, a30 - 0.0, a31 - 0.0, a32 - 0.0, a33 - 0.0)
    end
    if a00 ~= nil then
      if a01 ~= nil then typeError("Matrix4:new", a00, a01) end
      local mt, m = getmetatable(a00), a00
      if mt == M44 then
        return newm44(m.m00, m.m01, m.m02, m.m03, m.m10, m.m11, m.m12, m.m13, m.m20, m.m21, m.m22, m.m23,
          m.m30, m.m31, m.m32, m.m33)
      elseif mt == M3 then
        return newm44(m.m00, m.m01, m.m02, 0.0, m.m10, m.m11, m.m12, 0.0, m.m20, m.m21, m.m22, 0.0, 0.0, 0.0, 0.0, 1.0)
      end
      typeError("Matrix4:new", a00)
    end
    return newm44(1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0)
  end, 16)
  M44.__eq = eqKeys(M44, K44)
  M44.__add = function(a, b)
    return newm44(a.m00 + b.m00, a.m01 + b.m01, a.m02 + b.m02, a.m03 + b.m03, a.m10 + b.m10, a.m11 + b.m11,
      a.m12 + b.m12, a.m13 + b.m13, a.m20 + b.m20, a.m21 + b.m21, a.m22 + b.m22, a.m23 + b.m23,
      a.m30 + b.m30, a.m31 + b.m31, a.m32 + b.m32, a.m33 + b.m33)
  end
  M44.__sub = function(a, b)
    return newm44(a.m00 - b.m00, a.m01 - b.m01, a.m02 - b.m02, a.m03 - b.m03, a.m10 - b.m10, a.m11 - b.m11,
      a.m12 - b.m12, a.m13 - b.m13, a.m20 - b.m20, a.m21 - b.m21, a.m22 - b.m22, a.m23 - b.m23,
      a.m30 - b.m30, a.m31 - b.m31, a.m32 - b.m32, a.m33 - b.m33)
  end
  local function m44scalar(a, s)
    return newm44(a.m00 * s, a.m01 * s, a.m02 * s, a.m03 * s, a.m10 * s, a.m11 * s, a.m12 * s, a.m13 * s,
      a.m20 * s, a.m21 * s, a.m22 * s, a.m23 * s, a.m30 * s, a.m31 * s, a.m32 * s, a.m33 * s)
  end
  local function m44mulv(a, v) -- with perspective divide
    local x, y, z = v.x, v.y, v.z
    local invW = 1.0 / (a.m30 * x + a.m31 * y + a.m32 * z + a.m33)
    return new3((a.m00 * x + a.m01 * y + a.m02 * z + a.m03) * invW,
      (a.m10 * x + a.m11 * y + a.m12 * z + a.m13) * invW,
      (a.m20 * x + a.m21 * y + a.m22 * z + a.m23) * invW)
  end
  M.m44mulv = m44mulv
  local function m44mulv4(a, v)
    local x, y, z, w = v.x, v.y, v.z, v.w
    return new4(a.m00 * x + a.m01 * y + a.m02 * z + a.m03 * w,
      a.m10 * x + a.m11 * y + a.m12 * z + a.m13 * w,
      a.m20 * x + a.m21 * y + a.m22 * z + a.m23 * w,
      a.m30 * x + a.m31 * y + a.m32 * z + a.m33 * w)
  end
  M.m44mulv4 = m44mulv4
  local function m44mul(a, b)
    return newm44(
      a.m00 * b.m00 + a.m01 * b.m10 + a.m02 * b.m20 + a.m03 * b.m30,
      a.m00 * b.m01 + a.m01 * b.m11 + a.m02 * b.m21 + a.m03 * b.m31,
      a.m00 * b.m02 + a.m01 * b.m12 + a.m02 * b.m22 + a.m03 * b.m32,
      a.m00 * b.m03 + a.m01 * b.m13 + a.m02 * b.m23 + a.m03 * b.m33,
      a.m10 * b.m00 + a.m11 * b.m10 + a.m12 * b.m20 + a.m13 * b.m30,
      a.m10 * b.m01 + a.m11 * b.m11 + a.m12 * b.m21 + a.m13 * b.m31,
      a.m10 * b.m02 + a.m11 * b.m12 + a.m12 * b.m22 + a.m13 * b.m32,
      a.m10 * b.m03 + a.m11 * b.m13 + a.m12 * b.m23 + a.m13 * b.m33,
      a.m20 * b.m00 + a.m21 * b.m10 + a.m22 * b.m20 + a.m23 * b.m30,
      a.m20 * b.m01 + a.m21 * b.m11 + a.m22 * b.m21 + a.m23 * b.m31,
      a.m20 * b.m02 + a.m21 * b.m12 + a.m22 * b.m22 + a.m23 * b.m32,
      a.m20 * b.m03 + a.m21 * b.m13 + a.m22 * b.m23 + a.m23 * b.m33,
      a.m30 * b.m00 + a.m31 * b.m10 + a.m32 * b.m20 + a.m33 * b.m30,
      a.m30 * b.m01 + a.m31 * b.m11 + a.m32 * b.m21 + a.m33 * b.m31,
      a.m30 * b.m02 + a.m31 * b.m12 + a.m32 * b.m22 + a.m33 * b.m32,
      a.m30 * b.m03 + a.m31 * b.m13 + a.m32 * b.m23 + a.m33 * b.m33)
  end
  local function m44mul34(a, b)
    return newm44(
      a.m00 * b.m00 + a.m01 * b.m10 + a.m02 * b.m20,
      a.m00 * b.m01 + a.m01 * b.m11 + a.m02 * b.m21,
      a.m00 * b.m02 + a.m01 * b.m12 + a.m02 * b.m22,
      a.m00 * b.m03 + a.m01 * b.m13 + a.m02 * b.m23 + a.m03,
      a.m10 * b.m00 + a.m11 * b.m10 + a.m12 * b.m20,
      a.m10 * b.m01 + a.m11 * b.m11 + a.m12 * b.m21,
      a.m10 * b.m02 + a.m11 * b.m12 + a.m12 * b.m22,
      a.m10 * b.m03 + a.m11 * b.m13 + a.m12 * b.m23 + a.m13,
      a.m20 * b.m00 + a.m21 * b.m10 + a.m22 * b.m20,
      a.m20 * b.m01 + a.m21 * b.m11 + a.m22 * b.m21,
      a.m20 * b.m02 + a.m21 * b.m12 + a.m22 * b.m22,
      a.m20 * b.m03 + a.m21 * b.m13 + a.m22 * b.m23 + a.m23,
      a.m30 * b.m00 + a.m31 * b.m10 + a.m32 * b.m20,
      a.m30 * b.m01 + a.m31 * b.m11 + a.m32 * b.m21,
      a.m30 * b.m02 + a.m31 * b.m12 + a.m32 * b.m22,
      a.m30 * b.m03 + a.m31 * b.m13 + a.m32 * b.m23 + a.m33)
  end
  M44.__mul = function(a, b)
    if type(b) == "number" then return m44scalar(a, b) end
    if type(a) == "number" then return m44scalar(b, a) end
    local mb = getmetatable(b)
    if mb == V3 then return m44mulv(a, b) end
    if mb == V4 then return m44mulv4(a, b) end
    if mb == M44 then return m44mul(a, b) end
    if mb == M34 then return m44mul34(a, b) end
    typeError("Matrix4:operator*", a, b)
  end
  local function m44clone(m)
    return newm44(m.m00, m.m01, m.m02, m.m03, m.m10, m.m11, m.m12, m.m13, m.m20, m.m21, m.m22, m.m23,
      m.m30, m.m31, m.m32, m.m33)
  end
  M44.__clone = m44clone
  M44.__concat = concat
  local fmt16 = fmtN(16)
  local function m44str(m)
    return sformat(fmt16, f32(m.m00), f32(m.m01), f32(m.m02), f32(m.m03), f32(m.m10), f32(m.m11), f32(m.m12),
      f32(m.m13), f32(m.m20), f32(m.m21), f32(m.m22), f32(m.m23), f32(m.m30), f32(m.m31), f32(m.m32), f32(m.m33))
  end
  M44.__tostring = m44str
  Matrix4.ToString = m44str
  Matrix4.SetTranslation = setTranslation
  Matrix4.SetRotation = setRotation
  Matrix4.SetScale = setScaleDiag
  Matrix4.ToMatrix3 = toMatrix3
  Matrix4.RotationMatrix = invScaleRot
  Matrix4.Translation = translation
  Matrix4.Rotation = rotationQ
  Matrix4.Scale = colScale
  local function m44transpose(m)
    return newm44(m.m00, m.m10, m.m20, m.m30, m.m01, m.m11, m.m21, m.m31, m.m02, m.m12, m.m22, m.m32,
      m.m03, m.m13, m.m23, m.m33)
  end
  Matrix4.Transpose = m44transpose
  Matrix4.Equals = equalsKeys(K44)
  Matrix4.Decompose = decompose
  Matrix4.IsNaN, Matrix4.IsInf = anyKey(K44, isnan), anyKey(K44, isinf)
  local function m44inverse(m)
    local m00, m01, m02, m03 = m.m00, m.m01, m.m02, m.m03
    local m10, m11, m12, m13 = m.m10, m.m11, m.m12, m.m13
    local m20, m21, m22, m23 = m.m20, m.m21, m.m22, m.m23
    local m30, m31, m32, m33 = m.m30, m.m31, m.m32, m.m33
    local v0 = m20 * m31 - m21 * m30
    local v1 = m20 * m32 - m22 * m30
    local v2 = m20 * m33 - m23 * m30
    local v3 = m21 * m32 - m22 * m31
    local v4 = m21 * m33 - m23 * m31
    local v5 = m22 * m33 - m23 * m32
    local i00 = (v5 * m11 - v4 * m12 + v3 * m13)
    local i10 = -(v5 * m10 - v2 * m12 + v1 * m13)
    local i20 = (v4 * m10 - v2 * m11 + v0 * m13)
    local i30 = -(v3 * m10 - v1 * m11 + v0 * m12)
    local invDet = 1.0 / (i00 * m00 + i10 * m01 + i20 * m02 + i30 * m03)
    i00, i10, i20, i30 = i00 * invDet, i10 * invDet, i20 * invDet, i30 * invDet
    local i01 = -(v5 * m01 - v4 * m02 + v3 * m03) * invDet
    local i11 = (v5 * m00 - v2 * m02 + v1 * m03) * invDet
    local i21 = -(v4 * m00 - v2 * m01 + v0 * m03) * invDet
    local i31 = (v3 * m00 - v1 * m01 + v0 * m02) * invDet
    v0 = m10 * m31 - m11 * m30
    v1 = m10 * m32 - m12 * m30
    v2 = m10 * m33 - m13 * m30
    v3 = m11 * m32 - m12 * m31
    v4 = m11 * m33 - m13 * m31
    v5 = m12 * m33 - m13 * m32
    local i02 = (v5 * m01 - v4 * m02 + v3 * m03) * invDet
    local i12 = -(v5 * m00 - v2 * m02 + v1 * m03) * invDet
    local i22 = (v4 * m00 - v2 * m01 + v0 * m03) * invDet
    local i32 = -(v3 * m00 - v1 * m01 + v0 * m02) * invDet
    v0 = m21 * m10 - m20 * m11
    v1 = m22 * m10 - m20 * m12
    v2 = m23 * m10 - m20 * m13
    v3 = m22 * m11 - m21 * m12
    v4 = m23 * m11 - m21 * m13
    v5 = m23 * m12 - m22 * m13
    local i03 = -(v5 * m01 - v4 * m02 + v3 * m03) * invDet
    local i13 = (v5 * m00 - v2 * m02 + v1 * m03) * invDet
    local i23 = -(v4 * m00 - v2 * m01 + v0 * m03) * invDet
    local i33 = (v3 * m00 - v1 * m01 + v0 * m02) * invDet
    return newm44(i00, i01, i02, i03, i10, i11, i12, i13, i20, i21, i22, i23, i30, i31, i32, i33)
  end
  Matrix4.Inverse = m44inverse
  M44get.rotationMatrix, M44get.translation, M44get.rotation, M44get.scale = invScaleRot, translation, rotationQ, colScale
  M44get.transpose, M44get.inverse = m44transpose, m44inverse
  M44const.ZERO = function()
    return newm44(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
  end
  M44const.IDENTITY = function()
    return newm44(1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0)
  end

  M.m34to44, M.m44inverse, M.m44transpose, M.m3to34 = m34to44, m44inverse, m44transpose, function(m)
    return newm34(m.m00, m.m01, m.m02, 0.0, m.m10, m.m11, m.m12, 0.0, m.m20, m.m21, m.m22, 0.0)
  end
end
