-- 纯数字的变换运算（热路径不分配对象）。矩阵 3x4 行主序存在长度 12 的表：
-- {m00,m01,m02,m03, m10,m11,m12,m13, m20,m21,m22,m23}
local X = {}
local sqrt = math.sqrt

function X.qmul(aw, ax, ay, az, bw, bx, by, bz)
    return aw * bw - ax * bx - ay * by - az * bz,
        aw * bx + ax * bw + ay * bz - az * by,
        aw * by + ay * bw + az * bx - ax * bz,
        aw * bz + az * bw + ax * by - ay * bx
end

function X.qnormalize(w, x, y, z)
    local len = w * w + x * x + y * y + z * z
    if len ~= 1 and len > 0 then
        local inv = 1 / sqrt(len)
        return w * inv, x * inv, y * inv, z * inv
    end
    return w, x, y, z
end

-- Urho Quaternion::Inverse
function X.qinverse(w, x, y, z)
    local len = w * w + x * x + y * y + z * z
    if len == 1 then return w, -x, -y, -z end
    if len >= 1e-6 then
        local inv = 1 / len
        return w * inv, -x * inv, -y * inv, -z * inv
    end
    return 1, 0, 0, 0
end

-- q * v（Urho Quaternion::operator*(Vector3)）
function X.qrot(w, x, y, z, vx, vy, vz)
    -- cross1 = q.xyz × v ; cross2 = q.xyz × cross1 ; v + 2 * (cross1 * w + cross2)
    local c1x = y * vz - z * vy
    local c1y = z * vx - x * vz
    local c1z = x * vy - y * vx
    local c2x = y * c1z - z * c1y
    local c2y = z * c1x - x * c1z
    local c2z = x * c1y - y * c1x
    return vx + 2 * (c1x * w + c2x), vy + 2 * (c1y * w + c2y), vz + 2 * (c1z * w + c2z)
end

-- 由 TRS 生成 3x4（Urho Matrix3x4(translation, rotation, scale)）
function X.compose(m, px, py, pz, w, x, y, z, sx, sy, sz)
    local x2, y2, z2 = x * x, y * y, z * z
    local xy, xz, yz = x * y, x * z, y * z
    local wx, wy, wz = w * x, w * y, w * z
    m[1] = (1 - 2 * y2 - 2 * z2) * sx; m[2] = (2 * xy - 2 * wz) * sy; m[3] = (2 * xz + 2 * wy) * sz; m[4] = px
    m[5] = (2 * xy + 2 * wz) * sx; m[6] = (1 - 2 * x2 - 2 * z2) * sy; m[7] = (2 * yz - 2 * wx) * sz; m[8] = py
    m[9] = (2 * xz - 2 * wy) * sx; m[10] = (2 * yz + 2 * wx) * sy; m[11] = (1 - 2 * x2 - 2 * y2) * sz; m[12] = pz
    return m
end

-- out = a * b（3x4 仿射）
function X.mul(out, a, b)
    local a00, a01, a02, a03 = a[1], a[2], a[3], a[4]
    local a10, a11, a12, a13 = a[5], a[6], a[7], a[8]
    local a20, a21, a22, a23 = a[9], a[10], a[11], a[12]
    local b00, b01, b02, b03 = b[1], b[2], b[3], b[4]
    local b10, b11, b12, b13 = b[5], b[6], b[7], b[8]
    local b20, b21, b22, b23 = b[9], b[10], b[11], b[12]
    out[1] = a00 * b00 + a01 * b10 + a02 * b20
    out[2] = a00 * b01 + a01 * b11 + a02 * b21
    out[3] = a00 * b02 + a01 * b12 + a02 * b22
    out[4] = a00 * b03 + a01 * b13 + a02 * b23 + a03
    out[5] = a10 * b00 + a11 * b10 + a12 * b20
    out[6] = a10 * b01 + a11 * b11 + a12 * b21
    out[7] = a10 * b02 + a11 * b12 + a12 * b22
    out[8] = a10 * b03 + a11 * b13 + a12 * b23 + a13
    out[9] = a20 * b00 + a21 * b10 + a22 * b20
    out[10] = a20 * b01 + a21 * b11 + a22 * b21
    out[11] = a20 * b02 + a21 * b12 + a22 * b22
    out[12] = a20 * b03 + a21 * b13 + a22 * b23 + a23
    return out
end

function X.point(m, x, y, z)
    return m[1] * x + m[2] * y + m[3] * z + m[4],
        m[5] * x + m[6] * y + m[7] * z + m[8],
        m[9] * x + m[10] * y + m[11] * z + m[12]
end

function X.vector(m, x, y, z)
    return m[1] * x + m[2] * y + m[3] * z,
        m[5] * x + m[6] * y + m[7] * z,
        m[9] * x + m[10] * y + m[11] * z
end

-- Urho Matrix3x4::Inverse
function X.inverse(out, m)
    local m00, m01, m02, m03 = m[1], m[2], m[3], m[4]
    local m10, m11, m12, m13 = m[5], m[6], m[7], m[8]
    local m20, m21, m22, m23 = m[9], m[10], m[11], m[12]
    local det = m00 * m11 * m22 + m10 * m21 * m02 + m20 * m01 * m12
        - m20 * m11 * m02 - m10 * m01 * m22 - m00 * m21 * m12
    local invDet = 1 / det
    local r00 = (m11 * m22 - m21 * m12) * invDet
    local r01 = -(m01 * m22 - m21 * m02) * invDet
    local r02 = (m01 * m12 - m11 * m02) * invDet
    local r10 = -(m10 * m22 - m20 * m12) * invDet
    local r11 = (m00 * m22 - m20 * m02) * invDet
    local r12 = -(m00 * m12 - m10 * m02) * invDet
    local r20 = (m10 * m21 - m20 * m11) * invDet
    local r21 = -(m00 * m21 - m20 * m01) * invDet
    local r22 = (m00 * m11 - m10 * m01) * invDet
    out[1], out[2], out[3] = r00, r01, r02
    out[5], out[6], out[7] = r10, r11, r12
    out[9], out[10], out[11] = r20, r21, r22
    out[4] = -m03 * r00 - m13 * r01 - m23 * r02
    out[8] = -m03 * r10 - m13 * r11 - m23 * r12
    out[12] = -m03 * r20 - m13 * r21 - m23 * r22
    return out
end

function X.scale(m)
    return sqrt(m[1] * m[1] + m[5] * m[5] + m[9] * m[9]),
        sqrt(m[2] * m[2] + m[6] * m[6] + m[10] * m[10]),
        sqrt(m[3] * m[3] + m[7] * m[7] + m[11] * m[11])
end

-- Urho Quaternion::FromRotationMatrix
function X.qFromMatrix(m00, m01, m02, m10, m11, m12, m20, m21, m22)
    local t = m00 + m11 + m22
    local w, x, y, z
    if t > 0 then
        local invS = 0.5 / sqrt(1 + t)
        x = (m21 - m12) * invS
        y = (m02 - m20) * invS
        z = (m10 - m01) * invS
        w = 0.25 / invS
    else
        if m00 > m11 and m00 > m22 then
            local invS = 0.5 / sqrt(1 + m00 - m11 - m22)
            x = 0.25 / invS
            y = (m01 + m10) * invS
            z = (m20 + m02) * invS
            w = (m21 - m12) * invS
        elseif m11 > m22 then
            local invS = 0.5 / sqrt(1 + m11 - m00 - m22)
            x = (m01 + m10) * invS
            y = 0.25 / invS
            z = (m12 + m21) * invS
            w = (m02 - m20) * invS
        else
            local invS = 0.5 / sqrt(1 + m22 - m00 - m11)
            x = (m02 + m20) * invS
            y = (m12 + m21) * invS
            z = 0.25 / invS
            w = (m10 - m01) * invS
        end
    end
    return w, x, y, z
end

-- Urho Quaternion::FromRotationTo(start, end)
function X.qFromRotationTo(ax, ay, az, bx, by, bz)
    local la = sqrt(ax * ax + ay * ay + az * az); local lb = sqrt(bx * bx + by * by + bz * bz)
    if la > 0 then ax, ay, az = ax / la, ay / la, az / la end
    if lb > 0 then bx, by, bz = bx / lb, by / lb, bz / lb end
    local d = ax * bx + ay * by + az * bz
    if d > -1 + 1e-6 then
        local s = sqrt((1 + d) * 2)
        local invS = 1 / s
        local cx = ay * bz - az * by
        local cy = az * bx - ax * bz
        local cz = ax * by - ay * bx
        return 0.5 * s, cx * invS, cy * invS, cz * invS
    else
        -- 反向：绕任意垂直轴转 180°
        local axx, axy, axz = 1 * 0, 0, 0
        -- axis = RIGHT × start
        axx, axy, axz = 0 * az - 0 * ay, 0 * ax - 1 * az, 1 * ay - 0 * ax
        if axx * axx + axy * axy + axz * axz < 1e-6 then
            -- UP × start
            axx, axy, axz = 1 * az - 0 * ay, 0 * ax - 0 * az, 0 * ay - 1 * ax
        end
        local l = sqrt(axx * axx + axy * axy + axz * axz)
        axx, axy, axz = axx / l, axy / l, axz / l
        -- FromAngleAxis(180, axis)
        return 0, axx, axy, axz
    end
end

-- Urho Quaternion::FromLookRotation(direction, up)；返回 nil 表示失败
function X.qLookRotation(dx, dy, dz, ux, uy, uz)
    local l = sqrt(dx * dx + dy * dy + dz * dz)
    if l == 0 then return nil end
    local fx, fy, fz = dx / l, dy / l, dz / l
    local vx = fy * uz - fz * uy
    local vy = fz * ux - fx * uz
    local vz = fx * uy - fy * ux
    local w, x, y, z
    if vx * vx + vy * vy + vz * vz >= 1e-6 then
        local vl = sqrt(vx * vx + vy * vy + vz * vz)
        vx, vy, vz = vx / vl, vy / vl, vz / vl
        -- up = v × forward
        local upx = vy * fz - vz * fy
        local upy = vz * fx - vx * fz
        local upz = vx * fy - vy * fx
        -- right = up × forward
        local rx = upy * fz - upz * fy
        local ry = upz * fx - upx * fz
        local rz = upx * fy - upy * fx
        -- FromAxes(right, up, forward)：列向量
        w, x, y, z = X.qFromMatrix(rx, upx, fx, ry, upy, fy, rz, upz, fz)
    else
        w, x, y, z = X.qFromRotationTo(0, 0, 1, fx, fy, fz)
    end
    if w ~= w or x ~= x or y ~= y or z ~= z then return nil end
    return w, x, y, z
end

-- Urho Quaternion(angle, axis)
function X.qAngleAxis(angle, ax, ay, az)
    local l = sqrt(ax * ax + ay * ay + az * az)
    if l > 0 then ax, ay, az = ax / l, ay / l, az / l end
    local half = angle * math.pi / 360
    local s = math.sin(half)
    return math.cos(half), ax * s, ay * s, az * s
end

return X
