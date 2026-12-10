-- Quaternion (Urho3D 1.8 Quaternion.h/.cpp, native non-SSE code path).
-- Fields w, x, y, z stored raw. Euler order Z, then X, then Y; angles in
-- degrees; left-handed (+X right, +Y up, +Z forward).
return function(M)
  local setmetatable, getmetatable, type = setmetatable, getmetatable, type
  local sqrt, sin, cos, acos, asin, atan = math.sqrt, math.sin, math.cos, math.acos, math.asin, math.atan
  local sformat = string.format
  local f32, feq, typeError = M.f32, M.feq, M.typeError
  local DEG2RAD_2, RAD2DEG, EPSILON = M.DEG2RAD_2, M.RAD2DEG, M.EPSILON
  local new3 = M.newVector3
  local V3 = M.mt.Vector3

  local Quaternion, Q, Qget, _, Qconst, Qclsmt = M.defineClass("Quaternion")
  local function newq(w, x, y, z) return setmetatable({ w = w, x = x, y = y, z = z }, Q) end
  M.newQuaternion = newq

  -- In-place "From*" helpers (also used by the constructor) ---------------
  local function nlen3(x, y, z) -- Vector3::Normalized() components
    local lsq = x * x + y * y + z * z
    if not feq(lsq, 1.0) and lsq > 0.0 then
      local inv = 1.0 / sqrt(lsq)
      return x * inv, y * inv, z * inv
    end
    return x, y, z
  end

  local function fromAngleAxis(q, angle, ax, ay, az)
    ax, ay, az = nlen3(ax, ay, az)
    angle = angle * DEG2RAD_2
    local s, c = sin(angle), cos(angle)
    q.w, q.x, q.y, q.z = c, ax * s, ay * s, az * s
    return q
  end

  local function fromEuler(q, x, y, z)
    x, y, z = x * DEG2RAD_2, y * DEG2RAD_2, z * DEG2RAD_2
    local sinX, cosX = sin(x), cos(x)
    local sinY, cosY = sin(y), cos(y)
    local sinZ, cosZ = sin(z), cos(z)
    q.w = cosY * cosX * cosZ + sinY * sinX * sinZ
    q.x = cosY * sinX * cosZ + sinY * cosX * sinZ
    q.y = sinY * cosX * cosZ - cosY * sinX * sinZ
    q.z = cosY * cosX * sinZ - sinY * sinX * cosZ
    return q
  end

  local function fromRotationTo(q, start, finish)
    local sx, sy, sz = nlen3(start.x, start.y, start.z)
    local ex, ey, ez = nlen3(finish.x, finish.y, finish.z)
    local d = sx * ex + sy * ey + sz * ez
    if d > -1.0 + EPSILON then
      local cx, cy, cz = sy * ez - sz * ey, sz * ex - sx * ez, sx * ey - sy * ex
      local s = sqrt((1.0 + d) * 2.0)
      local invS = 1.0 / s
      q.x, q.y, q.z, q.w = cx * invS, cy * invS, cz * invS, 0.5 * s
    else
      -- axis = Vector3::RIGHT.CrossProduct(normStart)
      local ax, ay, az = 0.0, -sz, sy
      if sqrt(ax * ax + ay * ay + az * az) < EPSILON then
        -- axis = Vector3::UP.CrossProduct(normStart)
        ax, ay, az = sz, 0.0, -sx
      end
      fromAngleAxis(q, 180.0, ax, ay, az)
    end
    return q
  end

  local function fromMatrixComponents(q, m00, m01, m02, m10, m11, m12, m20, m21, m22)
    local t = m00 + m11 + m22
    if t > 0.0 then
      local invS = 0.5 / sqrt(1.0 + t)
      q.x = (m21 - m12) * invS
      q.y = (m02 - m20) * invS
      q.z = (m10 - m01) * invS
      q.w = 0.25 / invS
    elseif m00 > m11 and m00 > m22 then
      local invS = 0.5 / sqrt(1.0 + m00 - m11 - m22)
      q.x = 0.25 / invS
      q.y = (m01 + m10) * invS
      q.z = (m20 + m02) * invS
      q.w = (m21 - m12) * invS
    elseif m11 > m22 then
      local invS = 0.5 / sqrt(1.0 + m11 - m00 - m22)
      q.x = (m01 + m10) * invS
      q.y = 0.25 / invS
      q.z = (m12 + m21) * invS
      q.w = (m02 - m20) * invS
    else
      local invS = 0.5 / sqrt(1.0 + m22 - m00 - m11)
      q.x = (m02 + m20) * invS
      q.y = (m12 + m21) * invS
      q.z = 0.25 / invS
      q.w = (m10 - m01) * invS
    end
    return q
  end
  local function fromRotationMatrix(q, m)
    return fromMatrixComponents(q, m.m00, m.m01, m.m02, m.m10, m.m11, m.m12, m.m20, m.m21, m.m22)
  end
  M.quatFromMatrixComponents = fromMatrixComponents

  local function fromAxes(q, xa, ya, za)
    return fromMatrixComponents(q, xa.x, ya.x, za.x, xa.y, ya.y, za.y, xa.z, ya.z, za.z)
  end

  -- Constructor overloads (see Quaternion.d.lua) ---------------------------
  M.setConstructor(Quaternion, Qclsmt, function(_, a, b, c, d)
    if d ~= nil then
      return setmetatable({ w = a - 0.0, x = b - 0.0, y = c - 0.0, z = d - 0.0 }, Q)
    end
    local q = setmetatable({ w = 1.0, x = 0.0, y = 0.0, z = 0.0 }, Q)
    if c ~= nil then
      if type(a) == "number" then return fromEuler(q, a, b, c) end
      if getmetatable(a) == V3 and getmetatable(b) == V3 and getmetatable(c) == V3 then
        return fromAxes(q, a, b, c)
      end
      typeError("Quaternion:new", a, b, c)
    elseif b ~= nil then
      local mb = getmetatable(b)
      if type(a) == "number" and mb == V3 then return fromAngleAxis(q, a, b.x, b.y, b.z) end
      if getmetatable(a) == V3 and mb == V3 then return fromRotationTo(q, a, b) end
      typeError("Quaternion:new", a, b)
    elseif a ~= nil then
      if type(a) == "number" then return fromAngleAxis(q, a, 0.0, 0.0, 1.0) end
      local mt = getmetatable(a)
      if mt == Q then q.w, q.x, q.y, q.z = a.w, a.x, a.y, a.z return q end
      if mt == V3 then return fromEuler(q, a.x, a.y, a.z) end
      if mt == M.mt.Matrix3 then return fromRotationMatrix(q, a) end
      typeError("Quaternion:new", a)
    end
    return q
  end)

  -- Operators --------------------------------------------------------------
  local function rotate(q, v)
    local qx, qy, qz, qw = q.x, q.y, q.z, q.w
    local vx, vy, vz = v.x, v.y, v.z
    local c1x, c1y, c1z = qy * vz - qz * vy, qz * vx - qx * vz, qx * vy - qy * vx
    local c2x, c2y, c2z = qy * c1z - qz * c1y, qz * c1x - qx * c1z, qx * c1y - qy * c1x
    return setmetatable({ x = vx + 2.0 * (c1x * qw + c2x), y = vy + 2.0 * (c1y * qw + c2y),
      z = vz + 2.0 * (c1z * qw + c2z) }, V3)
  end
  local function qmul(a, b)
    local aw, ax, ay, az = a.w, a.x, a.y, a.z
    local bw, bx, by, bz = b.w, b.x, b.y, b.z
    return setmetatable({
      w = aw * bw - ax * bx - ay * by - az * bz,
      x = aw * bx + ax * bw + ay * bz - az * by,
      y = aw * by + ay * bw + az * bx - ax * bz,
      z = aw * bz + az * bw + ax * by - ay * bx }, Q)
  end
  Q.__mul = function(a, b)
    local mb = getmetatable(b)
    if mb == V3 then return rotate(a, b) end
    if mb == Q then
      if getmetatable(a) == Q then return qmul(a, b) end
      if type(a) == "number" then return newq(b.w * a, b.x * a, b.y * a, b.z * a) end
    elseif type(b) == "number" then
      return newq(a.w * b, a.x * b, a.y * b, a.z * b)
    end
    typeError("Quaternion:operator*", a, b)
  end
  Q.__add = function(a, b) return newq(a.w + b.w, a.x + b.x, a.y + b.y, a.z + b.z) end
  Q.__sub = function(a, b) return newq(a.w - b.w, a.x - b.x, a.y - b.y, a.z - b.z) end
  Q.__unm = function(a) return newq(-a.w, -a.x, -a.y, -a.z) end
  Q.__eq = function(a, b)
    return getmetatable(a) == Q and getmetatable(b) == Q
      and a.w == b.w and a.x == b.x and a.y == b.y and a.z == b.z
  end
  Q.__clone = function(a) return newq(a.w, a.x, a.y, a.z) end
  Q.__concat = function(a, b) return tostring(a) .. tostring(b) end
  local function toString(q) return sformat("%g %g %g %g", f32(q.w), f32(q.x), f32(q.y), f32(q.z)) end
  Q.__tostring = toString

  -- Methods -----------------------------------------------------------------
  function Quaternion.FromAngleAxis(q, angle, axis) fromAngleAxis(q, angle, axis.x, axis.y, axis.z) end
  function Quaternion.FromEulerAngles(q, x, y, z) fromEuler(q, x, y, z) end
  function Quaternion.FromRotationTo(q, start, finish) fromRotationTo(q, start, finish) end
  function Quaternion.FromAxes(q, xa, ya, za) fromAxes(q, xa, ya, za) end
  function Quaternion.FromRotationMatrix(q, m) fromRotationMatrix(q, m) end

  local function isNaN(q) return q.w ~= q.w or q.x ~= q.x or q.y ~= q.y or q.z ~= q.z end

  function Quaternion.FromLookRotation(q, direction, up)
    local ux, uy, uz = 0.0, 1.0, 0.0
    if up ~= nil then ux, uy, uz = up.x, up.y, up.z end
    local ret = newq(1.0, 0.0, 0.0, 0.0)
    local fx, fy, fz = nlen3(direction.x, direction.y, direction.z)
    -- v = forward x up
    local vx, vy, vz = fy * uz - fz * uy, fz * ux - fx * uz, fx * uy - fy * ux
    if vx * vx + vy * vy + vz * vz >= EPSILON then
      vx, vy, vz = nlen3(vx, vy, vz) -- v.Normalize()
      -- up' = v x forward ; right = up' x forward
      local upx, upy, upz = vy * fz - vz * fy, vz * fx - vx * fz, vx * fy - vy * fx
      local rx, ry, rz = upy * fz - upz * fy, upz * fx - upx * fz, upx * fy - upy * fx
      fromMatrixComponents(ret, rx, upx, fx, ry, upy, fy, rz, upz, fz)
    else
      fromRotationTo(ret, new3(0.0, 0.0, 1.0), new3(fx, fy, fz))
    end
    if not isNaN(ret) then
      q.w, q.x, q.y, q.z = ret.w, ret.x, ret.y, ret.z
      return true
    end
    return false
  end

  local function lengthSquared(q) return q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z end
  Quaternion.LengthSquared = lengthSquared
  function Quaternion.Normalize(q)
    local lsq = lengthSquared(q)
    if not feq(lsq, 1.0) and lsq > 0.0 then
      local inv = 1.0 / sqrt(lsq)
      q.w, q.x, q.y, q.z = q.w * inv, q.x * inv, q.y * inv, q.z * inv
    end
  end
  local function normalized(q)
    local lsq = lengthSquared(q)
    if not feq(lsq, 1.0) and lsq > 0.0 then
      local inv = 1.0 / sqrt(lsq)
      return newq(q.w * inv, q.x * inv, q.y * inv, q.z * inv)
    end
    return newq(q.w, q.x, q.y, q.z)
  end
  Quaternion.Normalized = normalized
  function Quaternion.Inverse(q)
    local lsq = lengthSquared(q)
    if lsq == 1.0 then
      return newq(q.w, -q.x, -q.y, -q.z)
    elseif lsq >= EPSILON then
      local k = 1.0 / lsq
      return newq(q.w * k, -q.x * k, -q.y * k, -q.z * k)
    end
    return newq(1.0, 0.0, 0.0, 0.0)
  end
  function Quaternion.DotProduct(a, b) return a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z end
  function Quaternion.Equals(a, b) return feq(a.w, b.w) and feq(a.x, b.x) and feq(a.y, b.y) and feq(a.z, b.z) end
  Quaternion.IsNaN = isNaN
  function Quaternion.IsInf(q)
    local h = math.huge
    return q.w == h or q.w == -h or q.x == h or q.x == -h or q.y == h or q.y == -h or q.z == h or q.z == -h
  end
  local function conjugate(q) return newq(q.w, -q.x, -q.y, -q.z) end
  Quaternion.Conjugate = conjugate

  local function eulerAngles(q)
    local w, x, y, z = q.w, q.x, q.y, q.z
    local check = 2.0 * (-y * z + w * x)
    if check < -0.995 then
      return new3(-90.0, 0.0, -atan(2.0 * (x * z - w * y), 1.0 - 2.0 * (y * y + z * z)) * RAD2DEG)
    elseif check > 0.995 then
      return new3(90.0, 0.0, atan(2.0 * (x * z - w * y), 1.0 - 2.0 * (y * y + z * z)) * RAD2DEG)
    end
    return new3(
      asin(check) * RAD2DEG,
      atan(2.0 * (x * z + w * y), 1.0 - 2.0 * (x * x + y * y)) * RAD2DEG,
      atan(2.0 * (x * y + w * z), 1.0 - 2.0 * (x * x + z * z)) * RAD2DEG)
  end
  Quaternion.EulerAngles = eulerAngles
  local function yaw(q) return eulerAngles(q).y end
  local function pitch(q) return eulerAngles(q).x end
  local function roll(q) return eulerAngles(q).z end
  Quaternion.YawAngle, Quaternion.PitchAngle, Quaternion.RollAngle = yaw, pitch, roll
  local function axis(q)
    local k = sqrt(1.0 - q.w * q.w)
    return new3(q.x / k, q.y / k, q.z / k)
  end
  Quaternion.Axis = axis
  local function angle(q) -- 2 * Urho3D::Acos(w) (degrees, clamped)
    local w = q.w
    if w < -1.0 then w = -1.0 elseif w > 1.0 then w = 1.0 end
    return 2.0 * (RAD2DEG * acos(w))
  end
  Quaternion.Angle = angle
  local function rotationMatrix(q)
    local w, x, y, z = q.w, q.x, q.y, q.z
    return M.newMatrix3(
      1.0 - 2.0 * y * y - 2.0 * z * z, 2.0 * x * y - 2.0 * w * z, 2.0 * x * z + 2.0 * w * y,
      2.0 * x * y + 2.0 * w * z, 1.0 - 2.0 * x * x - 2.0 * z * z, 2.0 * y * z - 2.0 * w * x,
      2.0 * x * z - 2.0 * w * y, 2.0 * y * z + 2.0 * w * x, 1.0 - 2.0 * x * x - 2.0 * y * y)
  end
  Quaternion.RotationMatrix = rotationMatrix

  -- Native (non-Emscripten) Slerp: exact acos/sin formulation.
  function Quaternion.Slerp(a, b, t)
    local cosAngle = a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z
    local sign = 1.0
    if cosAngle < 0.0 then cosAngle = -cosAngle; sign = -1.0 end
    local ang = acos(cosAngle)
    local sinAngle = sin(ang)
    local t1, t2
    if sinAngle > 0.001 then
      local inv = 1.0 / sinAngle
      t1 = sin((1.0 - t) * ang) * inv
      t2 = sin(t * ang) * inv
    else
      t1 = 1.0 - t
      t2 = t
    end
    local s2 = sign * t2
    return newq(a.w * t1 + b.w * s2, a.x * t1 + b.x * s2, a.y * t1 + b.y * s2, a.z * t1 + b.z * s2)
  end
  function Quaternion.Nlerp(a, b, t, shortestPath)
    local fCos = a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z
    local r
    if fCos < 0.0 and shortestPath then
      r = newq(a.w + (-b.w - a.w) * t, a.x + (-b.x - a.x) * t, a.y + (-b.y - a.y) * t, a.z + (-b.z - a.z) * t)
    else
      r = newq(a.w + (b.w - a.w) * t, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t)
    end
    Quaternion.Normalize(r)
    return r
  end
  Quaternion.ToString = toString

  Qget.lengthSquared = lengthSquared
  Qget.normalized = normalized
  Qget.conjugate = conjugate
  Qget.eulerAngles = eulerAngles
  Qget.yawAngle = yaw
  Qget.pitchAngle = pitch
  Qget.rollAngle = roll
  Qget.axis = axis
  Qget.angle = angle
  Qget.rotationMatrix = rotationMatrix

  Qconst.IDENTITY = function() return newq(1.0, 0.0, 0.0, 0.0) end
end
