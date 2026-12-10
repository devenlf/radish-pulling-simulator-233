-- Rect, IntRect, BoundingBox, Sphere, Plane, Ray, Frustum, Polyhedron
-- (Urho3D 1.8). Compound types store their Vector members flat in private
-- fields (e.g. BoundingBox _minx.._maxz) and expose them through copying
-- getters/setters, mirroring UrhoX's value-type Vector2/Vector3: `box.min`
-- returns a fresh Vector3, `box.min = v` copies v in.
return function(M)
  local setmetatable, getmetatable, type, rawset = setmetatable, getmetatable, type, rawset
  local sqrt, sin, cos = math.sqrt, math.sin, math.cos
  local huge = math.huge
  local sformat = string.format
  local f32, feq, typeError, toint = M.f32, M.feq, M.typeError, M.toint
  local EPSILON, MIN_NEARCLIP, DEG2RAD = M.EPSILON, M.MIN_NEARCLIP, M.DEG2RAD
  local DEG2RAD_2 = M.DEG2RAD_2
  local OUTSIDE, INTERSECTS, INSIDE = M.OUTSIDE, M.INTERSECTS, M.INSIDE
  local new2, new3, new4, newi2 = M.newVector2, M.newVector3, M.newVector4, M.newIntVector2
  local V2, V3, V4, IV2 = M.mt.Vector2, M.mt.Vector3, M.mt.Vector4, M.mt.IntVector2
  local M3, M34, M44 = M.mt.Matrix3, M.mt.Matrix3x4, M.mt.Matrix4
  local m34mulv, m34mulv4, m44mulv = M.m34mulv, M.m34mulv4, M.m44mulv
  local function fabs(x) if x >= 0.0 then return x end return -x end
  local function concat(a, b) return tostring(a) .. tostring(b) end
  local function v3str(x, y, z) return sformat("%g %g %g", f32(x), f32(y), f32(z)) end

  local Rect, R, Rget, Rset, Rconst, Rclsmt = M.defineClass("Rect")
  local IntRect, IR, IRget, _, IRconst, IRclsmt = M.defineClass("IntRect")
  local BoundingBox, BB, BBget, BBset, _, BBclsmt = M.defineClass("BoundingBox")
  local Sphere, SP, SPget, SPset, _, SPclsmt = M.defineClass("Sphere")
  local Plane, PL, PLget, PLset, PLconst, PLclsmt = M.defineClass("Plane")
  local Ray, RY, RYget, RYset, _, RYclsmt = M.defineClass("Ray")
  local Frustum, FR, _, _, _, FRclsmt = M.defineClass("Frustum")
  local Polyhedron, PH, PHget, _, _, PHclsmt = M.defineClass("Polyhedron")
  M.enableSetters(R, Rset)
  M.enableSetters(BB, BBset)
  M.enableSetters(SP, SPset)
  M.enableSetters(PL, PLset)
  M.enableSetters(RY, RYset)

  ---------------------------------------------------------------------------
  -- Rect
  ---------------------------------------------------------------------------
  local function newRect(x0, y0, x1, y1) return setmetatable({ _minx = x0, _miny = y0, _maxx = x1, _maxy = y1 }, R) end
  M.newRect = newRect
  M.setConstructor(Rect, Rclsmt, function(_, a, b, c, d)
    if d ~= nil then return newRect(a - 0.0, b - 0.0, c - 0.0, d - 0.0) end
    if b ~= nil then
      if getmetatable(a) ~= V2 or getmetatable(b) ~= V2 then typeError("Rect:new", a, b, c) end
      return newRect(a.x, a.y, b.x, b.y)
    end
    if a ~= nil then
      local mt = getmetatable(a)
      if mt == R then return newRect(a._minx, a._miny, a._maxx, a._maxy) end
      if mt == V4 then return newRect(a.x, a.y, a.z, a.w) end
      typeError("Rect:new", a)
    end
    return newRect(huge, huge, -huge, -huge)
  end)
  R.__eq = function(a, b)
    return getmetatable(a) == R and getmetatable(b) == R and a._minx == b._minx and a._miny == b._miny
      and a._maxx == b._maxx and a._maxy == b._maxy
  end
  R.__add = function(a, b) return newRect(a._minx + b._minx, a._miny + b._miny, a._maxx + b._maxx, a._maxy + b._maxy) end
  R.__sub = function(a, b) return newRect(a._minx - b._minx, a._miny - b._miny, a._maxx - b._maxx, a._maxy - b._maxy) end
  R.__mul = function(a, s)
    if type(a) == "number" then a, s = s, a end
    return newRect(a._minx * s, a._miny * s, a._maxx * s, a._maxy * s)
  end
  R.__div = function(a, s) return newRect(a._minx / s, a._miny / s, a._maxx / s, a._maxy / s) end
  R.__clone = function(a) return newRect(a._minx, a._miny, a._maxx, a._maxy) end
  R.__concat = concat
  local function rectStr(r) return sformat("%g %g %g %g", f32(r._minx), f32(r._miny), f32(r._maxx), f32(r._maxy)) end
  R.__tostring = rectStr
  Rect.ToString = rectStr
  Rget.min = function(r) return new2(r._minx, r._miny) end
  Rget.max = function(r) return new2(r._maxx, r._maxy) end
  Rset.min = function(r, v) r._minx, r._miny = v.x, v.y end
  Rset.max = function(r, v) r._maxx, r._maxy = v.x, v.y end
  Rect.Min, Rect.Max = Rget.min, Rget.max
  function Rect.Left(r) return r._minx end
  function Rect.Top(r) return r._miny end
  function Rect.Right(r) return r._maxx end
  function Rect.Bottom(r) return r._maxy end
  function Rect.Define(r, a, b)
    if b ~= nil then r._minx, r._miny, r._maxx, r._maxy = a.x, a.y, b.x, b.y return end
    local mt = getmetatable(a)
    if mt == R then r._minx, r._miny, r._maxx, r._maxy = a._minx, a._miny, a._maxx, a._maxy
    elseif mt == V2 then r._minx, r._miny, r._maxx, r._maxy = a.x, a.y, a.x, a.y
    else typeError("Rect:Define", a) end
  end
  local function rectMergePoint(r, x, y)
    if x < r._minx then r._minx = x end
    if x > r._maxx then r._maxx = x end
    if y < r._miny then r._miny = y end
    if y > r._maxy then r._maxy = y end
  end
  function Rect.Merge(r, a)
    local mt = getmetatable(a)
    if mt == V2 then rectMergePoint(r, a.x, a.y)
    elseif mt == R then
      if a._minx < r._minx then r._minx = a._minx end
      if a._miny < r._miny then r._miny = a._miny end
      if a._maxx > r._maxx then r._maxx = a._maxx end
      if a._maxy > r._maxy then r._maxy = a._maxy end
    else typeError("Rect:Merge", a) end
  end
  function Rect.Clear(r) r._minx, r._miny, r._maxx, r._maxy = huge, huge, -huge, -huge end
  function Rect.Clip(r, o)
    if o._minx > r._minx then r._minx = o._minx end
    if o._maxx < r._maxx then r._maxx = o._maxx end
    if o._miny > r._miny then r._miny = o._miny end
    if o._maxy < r._maxy then r._maxy = o._maxy end
    if r._minx > r._maxx or r._miny > r._maxy then
      r._minx, r._miny, r._maxx, r._maxy = huge, huge, -huge, -huge
    end
  end
  function Rect.Defined(r) return r._minx ~= huge end
  local function rcenter(r) return new2((r._maxx + r._minx) * 0.5, (r._maxy + r._miny) * 0.5) end
  local function rsize(r) return new2(r._maxx - r._minx, r._maxy - r._miny) end
  local function rhalf(r) return new2((r._maxx - r._minx) * 0.5, (r._maxy - r._miny) * 0.5) end
  Rect.Center, Rect.Size, Rect.HalfSize = rcenter, rsize, rhalf
  Rget.center, Rget.size, Rget.halfSize = rcenter, rsize, rhalf
  function Rect.Equals(a, b)
    return feq(a._minx, b._minx) and feq(a._miny, b._miny) and feq(a._maxx, b._maxx) and feq(a._maxy, b._maxy)
  end
  function Rect.IsInside(r, a)
    local mt = getmetatable(a)
    if mt == V2 then
      if a.x < r._minx or a.y < r._miny or a.x > r._maxx or a.y > r._maxy then return OUTSIDE end
      return INSIDE
    elseif mt == R then
      if a._maxx < r._minx or a._minx > r._maxx or a._maxy < r._miny or a._miny > r._maxy then return OUTSIDE end
      if a._minx < r._minx or a._maxx > r._maxx or a._miny < r._miny or a._maxy > r._maxy then return INTERSECTS end
      return INSIDE
    end
    typeError("Rect:IsInside", a)
  end
  function Rect.ToVector4(r) return new4(r._minx, r._miny, r._maxx, r._maxy) end
  Rconst.FULL = function() return newRect(-1.0, -1.0, 1.0, 1.0) end
  Rconst.POSITIVE = function() return newRect(0.0, 0.0, 1.0, 1.0) end
  Rconst.ZERO = function() return newRect(0.0, 0.0, 0.0, 0.0) end

  ---------------------------------------------------------------------------
  -- IntRect (raw integer fields left/top/right/bottom)
  ---------------------------------------------------------------------------
  local function newIR(l, t, r, b) return setmetatable({ left = l, top = t, right = r, bottom = b }, IR) end
  M.newIntRect = newIR
  M.setConstructor(IntRect, IRclsmt, function(_, a, b, c, d)
    if d ~= nil then return newIR(toint(a), toint(b), toint(c), toint(d)) end
    if b ~= nil then
      if getmetatable(a) ~= IV2 or getmetatable(b) ~= IV2 then typeError("IntRect:new", a, b, c) end
      return newIR(a.x, a.y, b.x, b.y)
    end
    if a ~= nil then
      if getmetatable(a) ~= IR then typeError("IntRect:new", a) end
      return newIR(a.left, a.top, a.right, a.bottom)
    end
    return newIR(0, 0, 0, 0)
  end)
  IR.__eq = function(a, b)
    return getmetatable(a) == IR and getmetatable(b) == IR and a.left == b.left and a.top == b.top
      and a.right == b.right and a.bottom == b.bottom
  end
  IR.__add = function(a, b) return newIR(a.left + b.left, a.top + b.top, a.right + b.right, a.bottom + b.bottom) end
  IR.__sub = function(a, b) return newIR(a.left - b.left, a.top - b.top, a.right - b.right, a.bottom - b.bottom) end

  IR.__mul = function(a, s)
    if type(a) == "number" then a, s = s, a end
    s = f32(s)
    return newIR(toint(f32(a.left * s)), toint(f32(a.top * s)), toint(f32(a.right * s)), toint(f32(a.bottom * s)))
  end
  IR.__div = function(a, s)
    s = f32(s)
    return newIR(toint(f32(a.left / s)), toint(f32(a.top / s)), toint(f32(a.right / s)), toint(f32(a.bottom / s)))
  end
  IR.__clone = function(a) return newIR(a.left, a.top, a.right, a.bottom) end
  IR.__concat = concat
  local function irStr(r) return sformat("%d %d %d %d", r.left, r.top, r.right, r.bottom) end
  IR.__tostring = irStr
  IntRect.ToString = irStr
  local function irw(r) return r.right - r.left end
  local function irh(r) return r.bottom - r.top end
  local function irsize(r) return newi2(r.right - r.left, r.bottom - r.top) end
  IntRect.Width, IntRect.Height, IntRect.Size = irw, irh, irsize
  IRget.width, IRget.height, IRget.size = irw, irh, irsize
  function IntRect.Min(r) return newi2(r.left, r.top) end
  function IntRect.Max(r) return newi2(r.right, r.bottom) end
  function IntRect.Left(r) return r.left end
  function IntRect.Top(r) return r.top end
  function IntRect.Right(r) return r.right end
  function IntRect.Bottom(r) return r.bottom end
  function IntRect.IsInside(r, a)
    local mt = getmetatable(a)
    if mt == IV2 then
      if a.x < r.left or a.y < r.top or a.x >= r.right or a.y >= r.bottom then return OUTSIDE end
      return INSIDE
    elseif mt == IR then
      if a.right < r.left or a.left >= r.right or a.bottom < r.top or a.top >= r.bottom then return OUTSIDE end
      if a.left < r.left or a.right > r.right or a.top < r.top or a.bottom > r.bottom then return INTERSECTS end
      return INSIDE
    end
    typeError("IntRect:IsInside", a)
  end
  function IntRect.Clip(r, o)
    if o.left > r.left then r.left = o.left end
    if o.right < r.right then r.right = o.right end
    if o.top > r.top then r.top = o.top end
    if o.bottom < r.bottom then r.bottom = o.bottom end
    if r.left >= r.right or r.top >= r.bottom then r.left, r.top, r.right, r.bottom = 0, 0, 0, 0 end
  end
  function IntRect.Merge(r, o)
    if irw(r) <= 0 or irh(r) <= 0 then
      r.left, r.top, r.right, r.bottom = o.left, o.top, o.right, o.bottom
    elseif irw(o) > 0 and irh(o) > 0 then
      if o.left < r.left then r.left = o.left end
      if o.top < r.top then r.top = o.top end
      if o.right > r.right then r.right = o.right end
      if o.bottom > r.bottom then r.bottom = o.bottom end
    end
  end
  IRconst.ZERO = function() return newIR(0, 0, 0, 0) end

  ---------------------------------------------------------------------------
  -- BoundingBox
  ---------------------------------------------------------------------------
  local function newBB(x0, y0, z0, x1, y1, z1)
    return setmetatable({ _minx = x0, _miny = y0, _minz = z0, _maxx = x1, _maxy = y1, _maxz = z1 }, BB)
  end
  M.newBoundingBox = newBB
  local function bbSet(b, x0, y0, z0, x1, y1, z1)
    b._minx, b._miny, b._minz, b._maxx, b._maxy, b._maxz = x0, y0, z0, x1, y1, z1
  end
  local function bbClear(b) bbSet(b, huge, huge, huge, -huge, -huge, -huge) end
  local function bbMergePoint(b, x, y, z)
    if x < b._minx then b._minx = x end
    if y < b._miny then b._miny = y end
    if z < b._minz then b._minz = z end
    if x > b._maxx then b._maxx = x end
    if y > b._maxy then b._maxy = y end
    if z > b._maxz then b._maxz = z end
  end
  local function bbMergeBox(b, o)
    if o._minx < b._minx then b._minx = o._minx end
    if o._miny < b._miny then b._miny = o._miny end
    if o._minz < b._minz then b._minz = o._minz end
    if o._maxx > b._maxx then b._maxx = o._maxx end
    if o._maxy > b._maxy then b._maxy = o._maxy end
    if o._maxz > b._maxz then b._maxz = o._maxz end
  end
  local function bbMergeVerts(b, verts, n)
    for i = 1, n do local v = verts[i] bbMergePoint(b, v.x, v.y, v.z) end
  end
  local function bbMergePoly(b, p)
    local faces = p._faces
    for i = 1, #faces do bbMergeVerts(b, faces[i], #faces[i]) end
  end
  local function bbMergeSphere(b, s)
    local r = s.radius
    bbMergePoint(b, s._cx + r, s._cy + r, s._cz + r)
    bbMergePoint(b, s._cx - r, s._cy - r, s._cz - r)
  end
  local function bbDefine(b, a, c)
    if c ~= nil then
      if type(a) == "number" then
        a, c = a - 0.0, c - 0.0
        return bbSet(b, a, a, a, c, c, c)
      end
      return bbSet(b, a.x, a.y, a.z, c.x, c.y, c.z)
    end
    local mt = getmetatable(a)
    if mt == BB then return bbSet(b, a._minx, a._miny, a._minz, a._maxx, a._maxy, a._maxz)
    elseif mt == V3 then return bbSet(b, a.x, a.y, a.z, a.x, a.y, a.z)
    elseif mt == R then return bbSet(b, a._minx, a._miny, 0.0, a._maxx, a._maxy, 0.0)
    elseif mt == FR then bbClear(b) return bbMergeVerts(b, a._v, 8)
    elseif mt == PH then bbClear(b) return bbMergePoly(b, a)
    elseif mt == SP then
      local r = a.radius
      return bbSet(b, a._cx - r, a._cy - r, a._cz - r, a._cx + r, a._cy + r, a._cz + r)
    end
    typeError("BoundingBox:Define", a, c)
  end
  M.setConstructor(BoundingBox, BBclsmt, function(_, a, c)
    local b = newBB(huge, huge, huge, -huge, -huge, -huge)
    if a ~= nil then
      if c ~= nil then
        local ta = type(a)
        if not ((ta == "number" and type(c) == "number") or (getmetatable(a) == V3 and getmetatable(c) == V3)) then
          typeError("BoundingBox:new", a, c)
        end
      end
      bbDefine(b, a, c)
    end
    return b
  end)
  BB.__eq = function(a, b)
    return getmetatable(a) == BB and getmetatable(b) == BB and a._minx == b._minx and a._miny == b._miny
      and a._minz == b._minz and a._maxx == b._maxx and a._maxy == b._maxy and a._maxz == b._maxz
  end
  BB.__clone = function(a) return newBB(a._minx, a._miny, a._minz, a._maxx, a._maxy, a._maxz) end
  BB.__concat = concat
  local function bbStr(b) return v3str(b._minx, b._miny, b._minz) .. " - " .. v3str(b._maxx, b._maxy, b._maxz) end
  BB.__tostring = bbStr
  BoundingBox.ToString = bbStr
  BBget.min = function(b) return new3(b._minx, b._miny, b._minz) end
  BBget.max = function(b) return new3(b._maxx, b._maxy, b._maxz) end
  BBset.min = function(b, v) b._minx, b._miny, b._minz = v.x, v.y, v.z end
  BBset.max = function(b, v) b._maxx, b._maxy, b._maxz = v.x, v.y, v.z end
  local function bbCenter(b) return new3((b._maxx + b._minx) * 0.5, (b._maxy + b._miny) * 0.5, (b._maxz + b._minz) * 0.5) end
  local function bbSize(b) return new3(b._maxx - b._minx, b._maxy - b._miny, b._maxz - b._minz) end
  local function bbHalf(b) return new3((b._maxx - b._minx) * 0.5, (b._maxy - b._miny) * 0.5, (b._maxz - b._minz) * 0.5) end
  BoundingBox.Center, BoundingBox.Size, BoundingBox.HalfSize = bbCenter, bbSize, bbHalf
  BBget.center, BBget.size, BBget.halfSize = bbCenter, bbSize, bbHalf
  BoundingBox.Define = bbDefine
  function BoundingBox.Merge(b, a)
    local mt = getmetatable(a)
    if mt == V3 then bbMergePoint(b, a.x, a.y, a.z)
    elseif mt == BB then bbMergeBox(b, a)
    elseif mt == FR then bbMergeVerts(b, a._v, 8)
    elseif mt == PH then bbMergePoly(b, a)
    elseif mt == SP then bbMergeSphere(b, a)
    else typeError("BoundingBox:Merge", a) end
  end
  function BoundingBox.Clip(b, o)
    if o._minx > b._minx then b._minx = o._minx end
    if o._maxx < b._maxx then b._maxx = o._maxx end
    if o._miny > b._miny then b._miny = o._miny end
    if o._maxy < b._maxy then b._maxy = o._maxy end
    if o._minz > b._minz then b._minz = o._minz end
    if o._maxz < b._maxz then b._maxz = o._maxz end
    if b._minx > b._maxx or b._miny > b._maxy or b._minz > b._maxz then bbClear(b) end
  end
  local function bbTransformed(b, t)
    local mt = getmetatable(t)
    if mt ~= M34 and mt ~= M3 then typeError("BoundingBox:Transformed", t) end
    local t03, t13, t23 = 0.0, 0.0, 0.0
    if mt == M34 then t03, t13, t23 = t.m03, t.m13, t.m23 end
    local cx, cy, cz = (b._maxx + b._minx) * 0.5, (b._maxy + b._miny) * 0.5, (b._maxz + b._minz) * 0.5
    local ncx = t.m00 * cx + t.m01 * cy + t.m02 * cz + t03
    local ncy = t.m10 * cx + t.m11 * cy + t.m12 * cz + t13
    local ncz = t.m20 * cx + t.m21 * cy + t.m22 * cz + t23
    local ex, ey, ez = (b._maxx - b._minx) * 0.5, (b._maxy - b._miny) * 0.5, (b._maxz - b._minz) * 0.5
    local nx = fabs(t.m00) * ex + fabs(t.m01) * ey + fabs(t.m02) * ez
    local ny = fabs(t.m10) * ex + fabs(t.m11) * ey + fabs(t.m12) * ez
    local nz = fabs(t.m20) * ex + fabs(t.m21) * ey + fabs(t.m22) * ez
    return newBB(ncx - nx, ncy - ny, ncz - nz, ncx + nx, ncy + ny, ncz + nz)
  end
  BoundingBox.Transformed = bbTransformed
  function BoundingBox.Transform(b, t)
    local r = bbTransformed(b, t)
    bbSet(b, r._minx, r._miny, r._minz, r._maxx, r._maxy, r._maxz)
  end
  function BoundingBox.Clear(b) bbClear(b) end
  function BoundingBox.Defined(b) return b._minx ~= huge end
  function BoundingBox.Projected(b, projection)
    local x0, y0, z0, x1, y1, z1 = b._minx, b._miny, b._minz, b._maxx, b._maxy, b._maxz
    if z0 < MIN_NEARCLIP then z0 = MIN_NEARCLIP end
    if z1 < MIN_NEARCLIP then z1 = MIN_NEARCLIP end
    local verts = { new3(x0, y0, z0), new3(x1, y0, z0), new3(x0, y1, z0), new3(x1, y1, z0),
      new3(x0, y0, z1), new3(x1, y0, z1), new3(x0, y1, z1), new3(x1, y1, z1) }
    local rect = newRect(huge, huge, -huge, -huge)
    for i = 1, 8 do
      local p = m44mulv(projection, verts[i])
      rectMergePoint(rect, p.x, p.y)
    end
    return rect
  end
  function BoundingBox.DistanceToPoint(b, p)
    local ox = fabs((b._maxx + b._minx) * 0.5 - p.x) - (b._maxx - b._minx) * 0.5
    local oy = fabs((b._maxy + b._miny) * 0.5 - p.y) - (b._maxy - b._miny) * 0.5
    local oz = fabs((b._maxz + b._minz) * 0.5 - p.z) - (b._maxz - b._minz) * 0.5
    if ox < 0.0 then ox = 0.0 end
    if oy < 0.0 then oy = 0.0 end
    if oz < 0.0 then oz = 0.0 end
    return sqrt(ox * ox + oy * oy + oz * oz)
  end
  local function bbSphereDist2(b, s)
    local d, t = 0.0, 0.0
    local cx, cy, cz = s._cx, s._cy, s._cz
    if cx < b._minx then t = cx - b._minx; d = d + t * t elseif cx > b._maxx then t = cx - b._maxx; d = d + t * t end
    if cy < b._miny then t = cy - b._miny; d = d + t * t elseif cy > b._maxy then t = cy - b._maxy; d = d + t * t end
    if cz < b._minz then t = cz - b._minz; d = d + t * t elseif cz > b._maxz then t = cz - b._maxz; d = d + t * t end
    return d
  end
  local function bbOutsideBox(b, o)
    return o._maxx < b._minx or o._minx > b._maxx or o._maxy < b._miny or o._miny > b._maxy
      or o._maxz < b._minz or o._minz > b._maxz
  end
  function BoundingBox.IsInside(b, a)
    local mt = getmetatable(a)
    if mt == V3 then
      if a.x < b._minx or a.x > b._maxx or a.y < b._miny or a.y > b._maxy or a.z < b._minz or a.z > b._maxz then
        return OUTSIDE
      end
      return INSIDE
    elseif mt == BB then
      if bbOutsideBox(b, a) then return OUTSIDE end
      if a._minx < b._minx or a._maxx > b._maxx or a._miny < b._miny or a._maxy > b._maxy
        or a._minz < b._minz or a._maxz > b._maxz then
        return INTERSECTS
      end
      return INSIDE
    elseif mt == SP then
      local r = a.radius
      if bbSphereDist2(b, a) >= r * r then return OUTSIDE end
      local cx, cy, cz = a._cx, a._cy, a._cz
      if cx - r < b._minx or cx + r > b._maxx or cy - r < b._miny or cy + r > b._maxy
        or cz - r < b._minz or cz + r > b._maxz then
        return INTERSECTS
      end
      return INSIDE
    end
    typeError("BoundingBox:IsInside", a)
  end
  function BoundingBox.IsInsideFast(b, a)
    local mt = getmetatable(a)
    if mt == BB then
      if bbOutsideBox(b, a) then return OUTSIDE end
      return INSIDE
    elseif mt == SP then
      if bbSphereDist2(b, a) >= a.radius * a.radius then return OUTSIDE end
      return INSIDE
    end
    typeError("BoundingBox:IsInsideFast", a)
  end

  ---------------------------------------------------------------------------
  -- Sphere (center flat in _cx/_cy/_cz, radius raw)
  ---------------------------------------------------------------------------
  local function newSP(cx, cy, cz, r) return setmetatable({ _cx = cx, _cy = cy, _cz = cz, radius = r }, SP) end
  M.newSphere = newSP
  local function spMergePoint(s, x, y, z)
    if s.radius < 0.0 then
      s._cx, s._cy, s._cz, s.radius = x, y, z, 0.0
      return
    end
    local ox, oy, oz = x - s._cx, y - s._cy, z - s._cz
    local dist = sqrt(ox * ox + oy * oy + oz * oz)
    if dist > s.radius then
      local half = (dist - s.radius) * 0.5
      s.radius = s.radius + half
      local k = half / dist
      s._cx, s._cy, s._cz = s._cx + k * ox, s._cy + k * oy, s._cz + k * oz
    end
  end
  local function spMergeVerts(s, verts, n)
    for i = 1, n do local v = verts[i] spMergePoint(s, v.x, v.y, v.z) end
  end
  local function spMergeBox(s, b)
    local x0, y0, z0, x1, y1, z1 = b._minx, b._miny, b._minz, b._maxx, b._maxy, b._maxz
    spMergePoint(s, x0, y0, z0); spMergePoint(s, x1, y0, z0)
    spMergePoint(s, x0, y1, z0); spMergePoint(s, x1, y1, z0)
    spMergePoint(s, x0, y0, z1); spMergePoint(s, x1, y0, z1)
    spMergePoint(s, x0, y1, z1); spMergePoint(s, x1, y1, z1)
  end
  local function spMergePoly(s, p)
    local faces = p._faces
    for i = 1, #faces do spMergeVerts(s, faces[i], #faces[i]) end
  end
  local function spClear(s) s._cx, s._cy, s._cz, s.radius = 0.0, 0.0, 0.0, -huge end
  local function spDefine(s, a, r)
    if r ~= nil then s._cx, s._cy, s._cz, s.radius = a.x, a.y, a.z, r - 0.0 return end
    local mt = getmetatable(a)
    if mt == SP then s._cx, s._cy, s._cz, s.radius = a._cx, a._cy, a._cz, a.radius
    elseif mt == BB then spClear(s) spMergeBox(s, a)
    elseif mt == FR then spClear(s) spMergeVerts(s, a._v, 8)
    elseif mt == PH then spClear(s) spMergePoly(s, a)
    else typeError("Sphere:Define", a) end
  end
  M.setConstructor(Sphere, SPclsmt, function(_, a, r)
    local s = newSP(0.0, 0.0, 0.0, -huge)
    if a ~= nil then
      if r ~= nil and (getmetatable(a) ~= V3 or type(r) ~= "number") then typeError("Sphere:new", a, r) end
      spDefine(s, a, r)
    end
    return s
  end)
  SP.__eq = function(a, b)
    return getmetatable(a) == SP and getmetatable(b) == SP and a._cx == b._cx and a._cy == b._cy
      and a._cz == b._cz and a.radius == b.radius
  end
  SP.__clone = function(a) return newSP(a._cx, a._cy, a._cz, a.radius) end
  SP.__concat = concat
  SP.__tostring = function(s) return "Sphere(" .. v3str(s._cx, s._cy, s._cz) .. ", " .. sformat("%g", f32(s.radius)) .. ")" end
  SPget.center = function(s) return new3(s._cx, s._cy, s._cz) end
  SPset.center = function(s, v) s._cx, s._cy, s._cz = v.x, v.y, v.z end
  Sphere.Define = spDefine
  function Sphere.Merge(s, a)
    local mt = getmetatable(a)
    if mt == V3 then spMergePoint(s, a.x, a.y, a.z)
    elseif mt == BB then spMergeBox(s, a)
    elseif mt == FR then spMergeVerts(s, a._v, 8)
    elseif mt == PH then spMergePoly(s, a)
    elseif mt == SP then
      if s.radius < 0.0 then s._cx, s._cy, s._cz, s.radius = a._cx, a._cy, a._cz, a.radius return end
      local ox, oy, oz = a._cx - s._cx, a._cy - s._cy, a._cz - s._cz
      local dist = sqrt(ox * ox + oy * oy + oz * oz)
      if dist + a.radius < s.radius then return end
      if dist + s.radius < a.radius then
        s._cx, s._cy, s._cz, s.radius = a._cx, a._cy, a._cz, a.radius
      else
        local nx, ny, nz = ox / dist, oy / dist, oz / dist
        local mnx, mny, mnz = s._cx - s.radius * nx, s._cy - s.radius * ny, s._cz - s.radius * nz
        local mxx, mxy, mxz = a._cx + a.radius * nx, a._cy + a.radius * ny, a._cz + a.radius * nz
        local cx, cy, cz = (mnx + mxx) * 0.5, (mny + mxy) * 0.5, (mnz + mxz) * 0.5
        local dx, dy, dz = mxx - cx, mxy - cy, mxz - cz
        s._cx, s._cy, s._cz, s.radius = cx, cy, cz, sqrt(dx * dx + dy * dy + dz * dz)
      end
    else typeError("Sphere:Merge", a) end
  end
  Sphere.Clear = spClear
  function Sphere.Defined(s) return s.radius >= 0.0 end
  local function spBoxDist2(s, b)
    local d, t = 0.0, 0.0
    local cx, cy, cz = s._cx, s._cy, s._cz
    if cx < b._minx then t = cx - b._minx; d = d + t * t elseif cx > b._maxx then t = cx - b._maxx; d = d + t * t end
    if cy < b._miny then t = cy - b._miny; d = d + t * t elseif cy > b._maxy then t = cy - b._maxy; d = d + t * t end
    if cz < b._minz then t = cz - b._minz; d = d + t * t elseif cz > b._maxz then t = cz - b._maxz; d = d + t * t end
    return d
  end
  function Sphere.IsInside(s, a)
    local mt = getmetatable(a)
    if mt == V3 then
      local dx, dy, dz = a.x - s._cx, a.y - s._cy, a.z - s._cz
      if dx * dx + dy * dy + dz * dz < s.radius * s.radius then return INSIDE end
      return OUTSIDE
    elseif mt == SP then
      local dx, dy, dz = a._cx - s._cx, a._cy - s._cy, a._cz - s._cz
      local dist = sqrt(dx * dx + dy * dy + dz * dz)
      if dist >= a.radius + s.radius then return OUTSIDE
      elseif dist + a.radius < s.radius then return INSIDE end
      return INTERSECTS
    elseif mt == BB then
      local r2 = s.radius * s.radius
      if spBoxDist2(s, a) >= r2 then return OUTSIDE end
      local x0, y0, z0 = a._minx - s._cx, a._miny - s._cy, a._minz - s._cz
      local x1, y1, z1 = a._maxx - s._cx, a._maxy - s._cy, a._maxz - s._cz
      -- same corner order as Sphere.cpp
      local corners = { x0, y0, z0, x1, y0, z0, x1, y1, z0, x0, y1, z0, x0, y1, z1, x0, y0, z1, x1, y0, z1, x1, y1, z1 }
      for i = 1, 24, 3 do
        local x, y, z = corners[i], corners[i + 1], corners[i + 2]
        if x * x + y * y + z * z >= r2 then return INTERSECTS end
      end
      return INSIDE
    end
    typeError("Sphere:IsInside", a)
  end
  function Sphere.IsInsideFast(s, a)
    local mt = getmetatable(a)
    if mt == SP then
      local dx, dy, dz = a._cx - s._cx, a._cy - s._cy, a._cz - s._cz
      local combined = a.radius + s.radius
      if dx * dx + dy * dy + dz * dz >= combined * combined then return OUTSIDE end
      return INSIDE
    elseif mt == BB then
      if spBoxDist2(s, a) >= s.radius * s.radius then return OUTSIDE end
      return INSIDE
    end
    typeError("Sphere:IsInsideFast", a)
  end
  function Sphere.Distance(s, p)
    local dx, dy, dz = p.x - s._cx, p.y - s._cy, p.z - s._cz
    local d = sqrt(dx * dx + dy * dy + dz * dz) - s.radius
    if d > 0.0 then return d end
    return 0.0
  end
  local function spLocal(s, theta, phi)
    local st, ct = sin(theta * DEG2RAD), cos(theta * DEG2RAD)
    local sp, cp = sin(phi * DEG2RAD), cos(phi * DEG2RAD)
    return s.radius * st * sp, s.radius * cp, s.radius * ct * sp
  end
  function Sphere.GetLocalPoint(s, theta, phi) return new3(spLocal(s, theta, phi)) end
  function Sphere.GetPoint(s, theta, phi)
    local x, y, z = spLocal(s, theta, phi)
    return new3(s._cx + x, s._cy + y, s._cz + z)
  end

  ---------------------------------------------------------------------------
  -- Plane (normal _nx/_ny/_nz, absNormal _ax/_ay/_az, d raw)
  ---------------------------------------------------------------------------
  local function newPL() return setmetatable({ _nx = 0.0, _ny = 0.0, _nz = 0.0, _ax = 0.0, _ay = 0.0, _az = 0.0, d = 0.0 }, PL) end
  local function plDefineNP(p, nx, ny, nz, px, py, pz)
    local lsq = nx * nx + ny * ny + nz * nz
    if not feq(lsq, 1.0) and lsq > 0.0 then
      local inv = 1.0 / sqrt(lsq)
      nx, ny, nz = nx * inv, ny * inv, nz * inv
    end
    p._nx, p._ny, p._nz = nx, ny, nz
    p._ax, p._ay, p._az = fabs(nx), fabs(ny), fabs(nz)
    p.d = -(nx * px + ny * py + nz * pz)
  end
  local function plDefine3(p, v0, v1, v2)
    local ax, ay, az = v1.x - v0.x, v1.y - v0.y, v1.z - v0.z
    local bx, by, bz = v2.x - v0.x, v2.y - v0.y, v2.z - v0.z
    plDefineNP(p, ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx, v0.x, v0.y, v0.z)
  end
  local function plDefineV4(p, x, y, z, w)
    p._nx, p._ny, p._nz = x, y, z
    p._ax, p._ay, p._az = fabs(x), fabs(y), fabs(z)
    p.d = w
  end
  local function plDefine(p, a, b, c)
    if c ~= nil then return plDefine3(p, a, b, c) end
    if b ~= nil then return plDefineNP(p, a.x, a.y, a.z, b.x, b.y, b.z) end
    local mt = getmetatable(a)
    if mt == PL then
      p._nx, p._ny, p._nz, p._ax, p._ay, p._az, p.d = a._nx, a._ny, a._nz, a._ax, a._ay, a._az, a.d
    elseif mt == V4 then plDefineV4(p, a.x, a.y, a.z, a.w)
    else typeError("Plane:Define", a) end
  end
  M.setConstructor(Plane, PLclsmt, function(_, a, b, c)
    local p = newPL()
    if a ~= nil then
      if c ~= nil and not (getmetatable(a) == V3 and getmetatable(b) == V3 and getmetatable(c) == V3) then
        typeError("Plane:new", a, b, c)
      elseif b ~= nil and c == nil and not (getmetatable(a) == V3 and getmetatable(b) == V3) then
        typeError("Plane:new", a, b)
      end
      plDefine(p, a, b, c)
    end
    return p
  end)
  M.newPlane = function(a, b, c) local p = newPL() plDefine(p, a, b, c) return p end
  PL.__clone = function(a)
    return setmetatable({ _nx = a._nx, _ny = a._ny, _nz = a._nz, _ax = a._ax, _ay = a._ay, _az = a._az, d = a.d }, PL)
  end
  PL.__concat = concat
  PL.__tostring = function(p) return "Plane(" .. v3str(p._nx, p._ny, p._nz) .. ", " .. sformat("%g", f32(p.d)) .. ")" end
  PLget.normal = function(p) return new3(p._nx, p._ny, p._nz) end
  PLget.absNormal = function(p) return new3(p._ax, p._ay, p._az) end
  PLset.normal = function(p, v) p._nx, p._ny, p._nz = v.x, v.y, v.z end
  PLset.absNormal = function(p, v) p._ax, p._ay, p._az = v.x, v.y, v.z end
  Plane.Define = plDefine
  local function plDist(p, x, y, z) return p._nx * x + p._ny * y + p._nz * z + p.d end
  function Plane.Distance(p, v) return plDist(p, v.x, v.y, v.z) end
  function Plane.Project(p, v)
    local k = p._nx * v.x + p._ny * v.y + p._nz * v.z + p.d
    return new3(v.x - p._nx * k, v.y - p._ny * k, v.z - p._nz * k)
  end
  function Plane.Reflect(p, v)
    local k = 2.0 * (p._nx * v.x + p._ny * v.y + p._nz * v.z)
    return new3(v.x - k * p._nx, v.y - k * p._ny, v.z - k * p._nz)
  end
  local function plReflectionMatrix(p)
    local nx, ny, nz, d = p._nx, p._ny, p._nz, p.d
    return M.newMatrix3x4(
      -2.0 * nx * nx + 1.0, -2.0 * nx * ny, -2.0 * nx * nz, -2.0 * nx * d,
      -2.0 * ny * nx, -2.0 * ny * ny + 1.0, -2.0 * ny * nz, -2.0 * ny * d,
      -2.0 * nz * nx, -2.0 * nz * ny, -2.0 * nz * nz + 1.0, -2.0 * nz * d)
  end
  Plane.ReflectionMatrix = plReflectionMatrix
  PLget.reflectionMatrix = plReflectionMatrix
  local function toM4(t, fname)
    local mt = getmetatable(t)
    if mt == M44 then return t end
    if mt == M34 then return M.m34to44(t) end
    if mt == M3 then return M.class.Matrix4(t) end
    typeError(fname, t)
  end
  local function plTransformedV4(p, t, fname)
    local m = M.m44transpose(M.m44inverse(toM4(t, fname)))
    return M.m44mulv4(m, new4(p._nx, p._ny, p._nz, p.d))
  end
  function Plane.Transform(p, t)
    local v = plTransformedV4(p, t, "Plane:Transform")
    plDefineV4(p, v.x, v.y, v.z, v.w)
  end
  function Plane.Transformed(p, t)
    local v = plTransformedV4(p, t, "Plane:Transformed")
    local r = newPL()
    plDefineV4(r, v.x, v.y, v.z, v.w)
    return r
  end
  function Plane.ToVector4(p) return new4(p._nx, p._ny, p._nz, p.d) end
  PLconst.UP = function() local p = newPL() plDefineNP(p, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0) return p end

  ---------------------------------------------------------------------------
  -- Ray (origin _ox/_oy/_oz, direction _dx/_dy/_dz)
  ---------------------------------------------------------------------------
  local function rayDefine(r, o, d)
    r._ox, r._oy, r._oz = o.x, o.y, o.z
    local x, y, z = d.x, d.y, d.z
    local lsq = x * x + y * y + z * z
    if not feq(lsq, 1.0) and lsq > 0.0 then
      local inv = 1.0 / sqrt(lsq)
      x, y, z = x * inv, y * inv, z * inv
    end
    r._dx, r._dy, r._dz = x, y, z
  end
  local function newRY(ox, oy, oz, dx, dy, dz)
    return setmetatable({ _ox = ox, _oy = oy, _oz = oz, _dx = dx, _dy = dy, _dz = dz }, RY)
  end
  M.setConstructor(Ray, RYclsmt, function(_, o, d)
    local r = newRY(0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
    if d ~= nil then
      if getmetatable(o) ~= V3 or getmetatable(d) ~= V3 then typeError("Ray:new", o, d) end
      rayDefine(r, o, d)
    elseif o ~= nil then
      if getmetatable(o) ~= RY then typeError("Ray:new", o) end
      r._ox, r._oy, r._oz, r._dx, r._dy, r._dz = o._ox, o._oy, o._oz, o._dx, o._dy, o._dz
    end
    return r
  end)
  RY.__eq = function(a, b)
    return getmetatable(a) == RY and getmetatable(b) == RY and a._ox == b._ox and a._oy == b._oy and a._oz == b._oz
      and a._dx == b._dx and a._dy == b._dy and a._dz == b._dz
  end
  RY.__clone = function(a) return newRY(a._ox, a._oy, a._oz, a._dx, a._dy, a._dz) end
  RY.__concat = concat
  RY.__tostring = function(r) return "Ray(" .. v3str(r._ox, r._oy, r._oz) .. ", " .. v3str(r._dx, r._dy, r._dz) .. ")" end
  RYget.origin = function(r) return new3(r._ox, r._oy, r._oz) end
  RYget.direction = function(r) return new3(r._dx, r._dy, r._dz) end
  RYset.origin = function(r, v) r._ox, r._oy, r._oz = v.x, v.y, v.z end
  RYset.direction = function(r, v) r._dx, r._dy, r._dz = v.x, v.y, v.z end
  Ray.Define = rayDefine
  local function rayProject(r, p)
    local k = (p.x - r._ox) * r._dx + (p.y - r._oy) * r._dy + (p.z - r._oz) * r._dz
    return r._ox + k * r._dx, r._oy + k * r._dy, r._oz + k * r._dz
  end
  function Ray.Project(r, p) return new3(rayProject(r, p)) end
  function Ray.Distance(r, p)
    local x, y, z = rayProject(r, p)
    x, y, z = p.x - x, p.y - y, p.z - z
    return sqrt(x * x + y * y + z * z)
  end
  function Ray.ClosestPoint(r, o)
    local p13x, p13y, p13z = r._ox - o._ox, r._oy - o._oy, r._oz - o._oz
    local p43x, p43y, p43z = o._dx, o._dy, o._dz
    local p21x, p21y, p21z = r._dx, r._dy, r._dz
    local d1343 = p13x * p43x + p13y * p43y + p13z * p43z
    local d4321 = p43x * p21x + p43y * p21y + p43z * p21z
    local d1321 = p13x * p21x + p13y * p21y + p13z * p21z
    local d4343 = p43x * p43x + p43y * p43y + p43z * p43z
    local d2121 = p21x * p21x + p21y * p21y + p21z * p21z
    local d = d2121 * d4343 - d4321 * d4321
    if fabs(d) < EPSILON then return new3(r._ox, r._oy, r._oz) end
    local a = (d1343 * d4321 - d1321 * d4343) / d
    return new3(r._ox + a * r._dx, r._oy + a * r._dy, r._oz + a * r._dz)
  end
  local function hitPlane(r, p)
    local d = p._nx * r._dx + p._ny * r._dy + p._nz * r._dz
    if fabs(d) >= EPSILON then
      local t = -(p._nx * r._ox + p._ny * r._oy + p._nz * r._oz + p.d) / d
      if t >= 0.0 then return t end
      return huge
    end
    return huge
  end
  local function hitBox(r, b)
    if b._minx == huge then return huge end
    local ox, oy, oz, dx, dy, dz = r._ox, r._oy, r._oz, r._dx, r._dy, r._dz
    local x0, y0, z0, x1, y1, z1 = b._minx, b._miny, b._minz, b._maxx, b._maxy, b._maxz
    if not (ox < x0 or ox > x1 or oy < y0 or oy > y1 or oz < z0 or oz > z1) then return 0.0 end
    local dist = huge
    local function tryX(bound)
      local t = (bound - ox) / dx
      if t < dist then
        local py, pz = oy + t * dy, oz + t * dz
        if py >= y0 and py <= y1 and pz >= z0 and pz <= z1 then dist = t end
      end
    end
    local function tryY(bound)
      local t = (bound - oy) / dy
      if t < dist then
        local px, pz = ox + t * dx, oz + t * dz
        if px >= x0 and px <= x1 and pz >= z0 and pz <= z1 then dist = t end
      end
    end
    local function tryZ(bound)
      local t = (bound - oz) / dz
      if t < dist then
        local px, py = ox + t * dx, oy + t * dy
        if px >= x0 and px <= x1 and py >= y0 and py <= y1 then dist = t end
      end
    end
    if ox < x0 and dx > 0.0 then tryX(x0) end
    if ox > x1 and dx < 0.0 then tryX(x1) end
    if oy < y0 and dy > 0.0 then tryY(y0) end
    if oy > y1 and dy < 0.0 then tryY(y1) end
    if oz < z0 and dz > 0.0 then tryZ(z0) end
    if oz > z1 and dz < 0.0 then tryZ(z1) end
    return dist
  end
  local function hitSphere(r, s)
    local cx, cy, cz = r._ox - s._cx, r._oy - s._cy, r._oz - s._cz
    local r2 = s.radius * s.radius
    if cx * cx + cy * cy + cz * cz <= r2 then return 0.0 end
    local dx, dy, dz = r._dx, r._dy, r._dz
    local a = dx * dx + dy * dy + dz * dz
    local b = 2.0 * (cx * dx + cy * dy + cz * dz)
    local c = (cx * cx + cy * cy + cz * cz) - r2
    local d = b * b - 4.0 * a * c
    if d < 0.0 then return huge end
    local dSqrt = sqrt(d)
    local dist = (-b - dSqrt) / (2.0 * a)
    if dist >= 0.0 then return dist end
    return (-b + dSqrt) / (2.0 * a)
  end
  local function hitFrustum(r, f, solidInside)
    if solidInside == nil then solidInside = true end
    local maxOutside, minInside, allInside = 0.0, huge, true
    for i = 1, 6 do
      local p = f._p[i]
      local distance = hitPlane(r, p)
      if plDist(p, r._ox, r._oy, r._oz) < 0.0 then
        if distance > maxOutside then maxOutside = distance end
        allInside = false
      elseif distance < minInside then
        minInside = distance
      end
    end
    if allInside then return solidInside and 0.0 or minInside end
    if maxOutside <= minInside then return maxOutside end
    return huge
  end
  local function hitTriangle(r, v0, v1, v2)
    local e1x, e1y, e1z = v1.x - v0.x, v1.y - v0.y, v1.z - v0.z
    local e2x, e2y, e2z = v2.x - v0.x, v2.y - v0.y, v2.z - v0.z
    local dx, dy, dz = r._dx, r._dy, r._dz
    local px, py, pz = dy * e2z - dz * e2y, dz * e2x - dx * e2z, dx * e2y - dy * e2x
    local det = e1x * px + e1y * py + e1z * pz
    if det >= EPSILON then
      local tx, ty, tz = r._ox - v0.x, r._oy - v0.y, r._oz - v0.z
      local u = tx * px + ty * py + tz * pz
      if u >= 0.0 and u <= det then
        local qx, qy, qz = ty * e1z - tz * e1y, tz * e1x - tx * e1z, tx * e1y - ty * e1x
        local v = dx * qx + dy * qy + dz * qz
        if v >= 0.0 and u + v <= det then
          local distance = (e2x * qx + e2y * qy + e2z * qz) / det
          if distance >= 0.0 then return distance end
        end
      end
    end
    return huge
  end
  function Ray.HitDistance(r, a, b, c)
    local mt = getmetatable(a)
    if mt == PL then return hitPlane(r, a)
    elseif mt == BB then return hitBox(r, a)
    elseif mt == SP then return hitSphere(r, a)
    elseif mt == FR then return hitFrustum(r, a, b)
    elseif mt == V3 and getmetatable(b) == V3 and getmetatable(c) == V3 then return hitTriangle(r, a, b, c)
    end
    typeError("Ray:HitDistance", a, b, c)
  end
  function Ray.Transformed(r, t)
    local o = m34mulv(t, new3(r._ox, r._oy, r._oz))
    local d = m34mulv4(t, new4(r._dx, r._dy, r._dz, 0.0))
    return newRY(o.x, o.y, o.z, d.x, d.y, d.z)
  end

  ---------------------------------------------------------------------------
  -- Frustum (_p[1..6] Planes, _v[1..8] Vector3; PLANE_NEAR == _p[1])
  ---------------------------------------------------------------------------
  local function newFR()
    local f = setmetatable({ _p = {}, _v = {} }, FR)
    for i = 1, 6 do f._p[i] = newPL() end
    for i = 1, 8 do f._v[i] = new3(0.0, 0.0, 0.0) end
    return f
  end
  local function frUpdatePlanes(f)
    local v, p = f._v, f._p
    plDefine3(p[1], v[3], v[2], v[1]) -- NEAR
    plDefine3(p[2], v[4], v[8], v[7]) -- LEFT
    plDefine3(p[3], v[2], v[6], v[5]) -- RIGHT
    plDefine3(p[4], v[1], v[5], v[8]) -- UP
    plDefine3(p[5], v[7], v[6], v[2]) -- DOWN
    plDefine3(p[6], v[6], v[7], v[8]) -- FAR
    local v5 = v[6]
    if plDist(p[1], v5.x, v5.y, v5.z) < 0.0 then
      for i = 1, 6 do
        local q = p[i]
        q._nx, q._ny, q._nz, q.d = -q._nx, -q._ny, -q._nz, -q.d
      end
    end
  end
  local function frCopyFrom(f, o)
    for i = 1, 6 do f._p[i] = PL.__clone(o._p[i]) end
    for i = 1, 8 do local v = o._v[i] f._v[i] = new3(v.x, v.y, v.z) end
  end
  local IDENT34 = nil
  local function ident34()
    IDENT34 = IDENT34 or M.newMatrix3x4(1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0)
    return IDENT34
  end
  local function frDefineNearFar(f, nx, ny, nz, fx, fy, fz, t)
    local v = f._v
    v[1] = m34mulv(t, new3(nx, ny, nz))
    v[2] = m34mulv(t, new3(nx, -ny, nz))
    v[3] = m34mulv(t, new3(-nx, -ny, nz))
    v[4] = m34mulv(t, new3(-nx, ny, nz))
    v[5] = m34mulv(t, new3(fx, fy, fz))
    v[6] = m34mulv(t, new3(fx, -fy, fz))
    v[7] = m34mulv(t, new3(-fx, -fy, fz))
    v[8] = m34mulv(t, new3(-fx, fy, fz))
    frUpdatePlanes(f)
  end
  local function frDefineProj(f, projection, nearZ, farZ)
    local inv = M.m44inverse(projection)
    local v = f._v
    v[1] = m44mulv(inv, new3(1.0, 1.0, nearZ))
    v[2] = m44mulv(inv, new3(1.0, -1.0, nearZ))
    v[3] = m44mulv(inv, new3(-1.0, -1.0, nearZ))
    v[4] = m44mulv(inv, new3(-1.0, 1.0, nearZ))
    v[5] = m44mulv(inv, new3(1.0, 1.0, farZ))
    v[6] = m44mulv(inv, new3(1.0, -1.0, farZ))
    v[7] = m44mulv(inv, new3(-1.0, -1.0, farZ))
    v[8] = m44mulv(inv, new3(-1.0, 1.0, farZ))
    frUpdatePlanes(f)
  end
  M.setConstructor(Frustum, FRclsmt, function(_, o)
    local f = newFR()
    if o ~= nil then
      if getmetatable(o) ~= FR then typeError("Frustum:new", o) end
      frCopyFrom(f, o)
    end
    return f
  end)
  FR.__clone = function(o) local f = newFR() frCopyFrom(f, o) return f end
  FR.__concat = concat
  FR.__tostring = function() return "Frustum" end
  function Frustum.Define(f, a, b, c, d, e, t)
    if type(a) == "number" then -- (fov, aspectRatio, zoom, nearZ, farZ, transform)
      local nearZ = d > 0.0 and d or 0.0
      local farZ = e > nearZ and e or nearZ
      local half = math.tan(a * DEG2RAD_2) / c
      local ny = nearZ * half
      local fy = farZ * half
      return frDefineNearFar(f, ny * b, ny, nearZ, fy * b, fy, farZ, t or ident34())
    end
    local mt = getmetatable(a)
    if mt == V3 then return frDefineNearFar(f, a.x, a.y, a.z, b.x, b.y, b.z, c or ident34()) end
    if mt == BB then
      local tr = b or ident34()
      local v = f._v
      v[1] = m34mulv(tr, new3(a._maxx, a._maxy, a._minz))
      v[2] = m34mulv(tr, new3(a._maxx, a._miny, a._minz))
      v[3] = m34mulv(tr, new3(a._minx, a._miny, a._minz))
      v[4] = m34mulv(tr, new3(a._minx, a._maxy, a._minz))
      v[5] = m34mulv(tr, new3(a._maxx, a._maxy, a._maxz))
      v[6] = m34mulv(tr, new3(a._maxx, a._miny, a._maxz))
      v[7] = m34mulv(tr, new3(a._minx, a._miny, a._maxz))
      v[8] = m34mulv(tr, new3(a._minx, a._maxy, a._maxz))
      return frUpdatePlanes(f)
    end
    if mt == M44 then return frDefineProj(f, a, 0.0, 1.0) end
    typeError("Frustum:Define", a, b, c)
  end
  function Frustum.DefineOrtho(f, orthoSize, aspectRatio, zoom, nearZ, farZ, t)
    nearZ = nearZ > 0.0 and nearZ or 0.0
    farZ = farZ > nearZ and farZ or nearZ
    local half = orthoSize * 0.5 / zoom
    frDefineNearFar(f, half * aspectRatio, half, nearZ, half * aspectRatio, half, farZ, t or ident34())
  end
  function Frustum.DefineSplit(f, projection, near, far)
    local nt = M.m44mulv4(projection, new4(0.0, 0.0, near, 1.0))
    local ft = M.m44mulv4(projection, new4(0.0, 0.0, far, 1.0))
    frDefineProj(f, projection, nt.z / nt.w, ft.z / ft.w)
  end
  local function xform(t)
    local mt = getmetatable(t)
    if mt == M34 then return m34mulv end
    if mt == M3 then return M.m3mulv end
    typeError("transform", t)
  end
  function Frustum.Transform(f, t)
    local mul = xform(t)
    for i = 1, 8 do f._v[i] = mul(t, f._v[i]) end
    frUpdatePlanes(f)
  end
  function Frustum.Transformed(f, t)
    local mul = xform(t)
    local r = newFR()
    for i = 1, 8 do r._v[i] = mul(t, f._v[i]) end
    frUpdatePlanes(r)
    return r
  end
  function Frustum.IsInside(f, a)
    local mt = getmetatable(a)
    if mt == V3 then
      for i = 1, 6 do if plDist(f._p[i], a.x, a.y, a.z) < 0.0 then return OUTSIDE end end
      return INSIDE
    elseif mt == SP then
      local allInside = true
      for i = 1, 6 do
        local dist = plDist(f._p[i], a._cx, a._cy, a._cz)
        if dist < -a.radius then return OUTSIDE elseif dist < a.radius then allInside = false end
      end
      return allInside and INSIDE or INTERSECTS
    elseif mt == BB then
      local cx, cy, cz = (a._maxx + a._minx) * 0.5, (a._maxy + a._miny) * 0.5, (a._maxz + a._minz) * 0.5
      local ex, ey, ez = cx - a._minx, cy - a._miny, cz - a._minz
      local allInside = true
      for i = 1, 6 do
        local p = f._p[i]
        local dist = p._nx * cx + p._ny * cy + p._nz * cz + p.d
        local absDist = p._ax * ex + p._ay * ey + p._az * ez
        if dist < -absDist then return OUTSIDE elseif dist < absDist then allInside = false end
      end
      return allInside and INSIDE or INTERSECTS
    end
    typeError("Frustum:IsInside", a)
  end
  function Frustum.IsInsideFast(f, a)
    local mt = getmetatable(a)
    if mt == SP then
      for i = 1, 6 do if plDist(f._p[i], a._cx, a._cy, a._cz) < -a.radius then return OUTSIDE end end
      return INSIDE
    elseif mt == BB then
      local cx, cy, cz = (a._maxx + a._minx) * 0.5, (a._maxy + a._miny) * 0.5, (a._maxz + a._minz) * 0.5
      local ex, ey, ez = cx - a._minx, cy - a._miny, cz - a._minz
      for i = 1, 6 do
        local p = f._p[i]
        local dist = p._nx * cx + p._ny * cy + p._nz * cz + p.d
        if dist < -(p._ax * ex + p._ay * ey + p._az * ez) then return OUTSIDE end
      end
      return INSIDE
    end
    typeError("Frustum:IsInsideFast", a)
  end
  function Frustum.Distance(f, p)
    local distance = 0.0
    for i = 1, 6 do
      local d = -plDist(f._p[i], p.x, p.y, p.z)
      if d > distance then distance = d end
    end
    return distance
  end
  local function clipEdgeZ(v0, v1, clipZ)
    local k = (clipZ - v1.z) / (v0.z - v1.z)
    return new3(v1.x + (v0.x - v1.x) * k, v1.y + (v0.y - v1.y) * k, clipZ)
  end
  local function projectMergeEdge(v0, v1, rect, projection)
    if v0.z < MIN_NEARCLIP and v1.z < MIN_NEARCLIP then return end
    if v1.z < MIN_NEARCLIP then v1 = clipEdgeZ(v1, v0, MIN_NEARCLIP)
    elseif v0.z < MIN_NEARCLIP then v0 = clipEdgeZ(v0, v1, MIN_NEARCLIP) end
    local t0, t1 = m44mulv(projection, v0), m44mulv(projection, v1)
    rectMergePoint(rect, t0.x, t0.y)
    rectMergePoint(rect, t1.x, t1.y)
  end
  function Frustum.Projected(f, projection)
    local v, rect = f._v, newRect(huge, huge, -huge, -huge)
    projectMergeEdge(v[1], v[5], rect, projection)
    projectMergeEdge(v[2], v[6], rect, projection)
    projectMergeEdge(v[3], v[7], rect, projection)
    projectMergeEdge(v[4], v[8], rect, projection)
    projectMergeEdge(v[5], v[6], rect, projection)
    projectMergeEdge(v[6], v[7], rect, projection)
    projectMergeEdge(v[7], v[8], rect, projection)
    projectMergeEdge(v[8], v[5], rect, projection)
    return rect
  end
  Frustum.UpdatePlanes = frUpdatePlanes
  -- Lua-side accessors (not in the d.lua surface; for tests / integrators)
  function Frustum.GetPlane(f, i) return PL.__clone(f._p[i + 1]) end
  function Frustum.GetVertex(f, i) local v = f._v[i + 1] return new3(v.x, v.y, v.z) end

  ---------------------------------------------------------------------------
  -- Polyhedron (_faces = { {Vector3...}, ... })
  ---------------------------------------------------------------------------
  local function newPH() return setmetatable({ _faces = {} }, PH) end
  local function copyFace(face)
    local r = {}
    for i = 1, #face do local v = face[i] r[i] = new3(v.x, v.y, v.z) end
    return r
  end
  local function phDefineBox(p, b)
    local x0, y0, z0, x1, y1, z1 = b._minx, b._miny, b._minz, b._maxx, b._maxy, b._maxz
    local v = { new3(x0, y0, z0), new3(x1, y0, z0), new3(x0, y1, z0), new3(x1, y1, z0),
      new3(x0, y0, z1), new3(x1, y0, z1), new3(x0, y1, z1), new3(x1, y1, z1) }
    local function F(a, b2, c, d) return copyFace({ v[a + 1], v[b2 + 1], v[c + 1], v[d + 1] }) end
    p._faces = { F(3, 7, 5, 1), F(6, 2, 0, 4), F(6, 7, 3, 2), F(1, 5, 4, 0), F(7, 6, 4, 5), F(2, 3, 1, 0) }
  end
  local function phDefineFrustum(p, f)
    local v = f._v
    local function F(a, b2, c, d) return copyFace({ v[a + 1], v[b2 + 1], v[c + 1], v[d + 1] }) end
    p._faces = { F(0, 4, 5, 1), F(7, 3, 2, 6), F(7, 4, 0, 3), F(1, 5, 6, 2), F(4, 7, 6, 5), F(3, 0, 1, 2) }
  end
  M.setConstructor(Polyhedron, PHclsmt, function(_, a)
    local p = newPH()
    if a ~= nil then
      local mt = getmetatable(a)
      if mt == PH then for i = 1, #a._faces do p._faces[i] = copyFace(a._faces[i]) end
      elseif mt == BB then phDefineBox(p, a)
      elseif mt == FR then phDefineFrustum(p, a)
      else typeError("Polyhedron:new", a) end
    end
    return p
  end)
  PH.__clone = function(a)
    local p = newPH()
    for i = 1, #a._faces do p._faces[i] = copyFace(a._faces[i]) end
    return p
  end
  PH.__concat = concat
  PH.__tostring = function(p) return "Polyhedron(" .. #p._faces .. " faces)" end
  function Polyhedron.Define(p, a)
    local mt = getmetatable(a)
    if mt == BB then phDefineBox(p, a) elseif mt == FR then phDefineFrustum(p, a)
    else typeError("Polyhedron:Define", a) end
  end
  function Polyhedron.AddFace(p, v0, v1, v2, v3)
    if v3 ~= nil then p._faces[#p._faces + 1] = copyFace({ v0, v1, v2, v3 })
    else p._faces[#p._faces + 1] = copyFace({ v0, v1, v2 }) end
  end
  local function lerpV(a, b, t) return new3(a.x + t * (b.x - a.x), a.y + t * (b.y - a.y), a.z + t * (b.z - a.z)) end
  local function phClipPlane(p, plane)
    local clipped = {}
    local faces = p._faces
    for i = 1, #faces do
      local face = faces[i]
      local out = {}
      local lastVertex, lastDistance = new3(0.0, 0.0, 0.0), 0.0
      for j = 1, #face do
        local fv = face[j]
        local distance = plDist(plane, fv.x, fv.y, fv.z)
        if distance >= 0.0 then
          if lastDistance < 0.0 then
            local cv = lerpV(lastVertex, fv, lastDistance / (lastDistance - distance))
            out[#out + 1] = cv; clipped[#clipped + 1] = cv
          end
          out[#out + 1] = fv
        else
          if lastDistance >= 0.0 and j ~= 1 then
            local cv = lerpV(lastVertex, fv, lastDistance / (lastDistance - distance))
            out[#out + 1] = cv; clipped[#clipped + 1] = cv
          end
        end
        lastVertex, lastDistance = fv, distance
      end
      local f0 = face[1]
      local distance = plDist(plane, f0.x, f0.y, f0.z)
      if (lastDistance < 0.0 and distance >= 0.0) or (lastDistance >= 0.0 and distance < 0.0) then
        local cv = lerpV(lastVertex, f0, lastDistance / (lastDistance - distance))
        out[#out + 1] = cv; clipped[#clipped + 1] = cv
      end
      if #out < 3 then out = {} end
      faces[i] = out
    end
    for i = #faces, 1, -1 do if #faces[i] == 0 then table.remove(faces, i) end end
    -- remove duplicate clipped vertices (Vector3::Equals)
    local i = 1
    while i <= #clipped do
      for j = #clipped, i + 1, -1 do
        local a, b = clipped[j], clipped[i]
        if feq(a.x, b.x) and feq(a.y, b.y) and feq(a.z, b.z) then table.remove(clipped, j) end
      end
      i = i + 1
    end
    if #clipped > 3 then
      local out = { table.remove(clipped, 1) }
      while #clipped > 0 do
        local last = out[#out]
        local best, bestIndex = huge, 1
        for k = 1, #clipped do
          local c = clipped[k]
          local dx, dy, dz = c.x - last.x, c.y - last.y, c.z - last.z
          local d = dx * dx + dy * dy + dz * dz
          if d < best then best, bestIndex = d, k end
        end
        out[#out + 1] = table.remove(clipped, bestIndex)
      end
      faces[#faces + 1] = out
    end
  end
  function Polyhedron.Clip(p, a)
    local mt = getmetatable(a)
    if mt == PL then phClipPlane(p, a)
    elseif mt == FR then for i = 1, 6 do phClipPlane(p, a._p[i]) end
    elseif mt == BB then
      local x0, y0, z0, x1, y1, z1 = a._minx, a._miny, a._minz, a._maxx, a._maxy, a._maxz
      local v = { new3(x0, y0, z0), new3(x1, y0, z0), new3(x0, y1, z0), new3(x1, y1, z0),
        new3(x0, y0, z1), new3(x1, y0, z1), new3(x0, y1, z1), new3(x1, y1, z1) }
      local function C(i0, i1, i2)
        local pl = newPL()
        plDefine3(pl, v[i0 + 1], v[i1 + 1], v[i2 + 1])
        phClipPlane(p, pl)
      end
      C(5, 7, 3); C(0, 2, 6); C(3, 7, 6); C(4, 5, 1); C(4, 6, 7); C(1, 3, 2)
    else typeError("Polyhedron:Clip", a) end
  end
  function Polyhedron.Clear(p) p._faces = {} end
  function Polyhedron.Transform(p, t)
    local mul = xform(t)
    for i = 1, #p._faces do
      local face = p._faces[i]
      for j = 1, #face do face[j] = mul(t, face[j]) end
    end
  end
  function Polyhedron.Transformed(p, t)
    local mul = xform(t)
    local r = newPH()
    for i = 1, #p._faces do
      local face, nf = p._faces[i], {}
      for j = 1, #face do nf[j] = mul(t, face[j]) end
      r._faces[i] = nf
    end
    return r
  end
  local function phEmpty(p) return #p._faces == 0 end
  Polyhedron.Empty = phEmpty
  PHget.empty = phEmpty
  -- Lua-side accessors (not in the d.lua surface)
  function Polyhedron.GetNumFaces(p) return #p._faces end
  function Polyhedron.GetFace(p, i) return copyFace(p._faces[i + 1] or {}) end
end
