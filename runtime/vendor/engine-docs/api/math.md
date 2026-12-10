# Math Types

完整签名见 `.emmylua/Vector3.d.lua`、`Quaternion.d.lua`、`Color.d.lua`、`MathDefs.d.lua`。坐标系：Y 轴向上、+Z 向前（`Vector3.FORWARD`）、左手系，单位米。

## Vector2 / Vector3：Lua 原生值类型

赋值和传参都**复制值**；读属性得到副本，改完要整体写回（详见 [lua-scripting-guide.md](../lua-scripting-guide.md) 的「Vector2 / Vector3 是 Lua 原生值类型」）。

```lua
local v = Vector3(1, 2, 3)          -- Vector3(x, y) 时 z = 0；Vector3(vec2, z)
local p = node.position
p.y = p.y + 1
node.position = p                    -- node.position.y = ... 不会生效

v = v:Normalized()                   -- ✅ 返回新值；v:Normalize() 已废弃，只打错误日志、不修改 v
local len = v:Length()               -- 也可用属性 v.length / v.normalized
```

- 运算符：`+ - * /`（与数字或逐分量与向量）、一元 `-`、`==`
- 方法：`DotProduct`、`CrossProduct`、`Lerp(rhs, t)`、`DistanceToPoint`、`Angle(rhs)`（度）、`ProjectOntoAxis`、`ProjectOntoPlane`、`Abs`、`Equals`
- 常量：`Vector3.ZERO`、`ONE`、`UP`、`DOWN`、`LEFT`、`RIGHT`、`FORWARD`、`BACK`
- 全局函数：`VectorLerp`、`VectorMin`、`VectorMax`、`VectorFloor`、`VectorRound`、`VectorCeil`
- `Vector2(IntVector2)` / `Vector3(IntVector3)` 已废弃，按分量构造

## Quaternion、Color 等其他数学类型

它们是普通绑定对象：`local b = a` 后两者指向同一对象，需要副本时写 `Quaternion(a)` / `Color(a)`。

```lua
local q = Quaternion(pitchX, yawY, rollZ)    -- 欧拉角（度），旋转顺序 Z → X → Y
local q2 = Quaternion(90, Vector3.UP)        -- 角度 + 轴
local q3 = Quaternion(Vector3.FORWARD, dir)  -- 从一个方向转到另一个方向
local dirWorld = q * Vector3.FORWARD         -- 旋转向量
local combined = q * q2                      -- 组合旋转
local mid = q:Slerp(q2, 0.5)
local euler = q:EulerAngles()                -- Vector3（度）
```

其他：`Quaternion.IDENTITY`、`Inverse()`、`FromLookRotation(dir, up)`、`YawAngle()`。`Color(r, g, b[, a])` 取值 0~1，常量 `Color.WHITE`、`Color.RED` 等。`IntVector2`、`IntVector3`、`Rect`、`IntRect`、`BoundingBox`、`Ray`（`camera:GetScreenRay(x, y)`，x / y 为 0~1 的归一化屏幕坐标）、`Plane`、`Sphere`、`Matrix3x4` 同样可用。

## 数学函数（全局）

- **引擎三角函数用角度**：`Sin` / `Cos` / `Tan` 接收度，`Asin` / `Acos` / `Atan` / `Atan2` 返回度；Lua 自带的 `math.sin` 等用弧度。换算常量 `M_DEGTORAD`、`M_RADTODEG`、`M_PI`
- 插值与限制：`Lerp`、`InverseLerp`、`Clamp`、`SmoothStep`、`Sign`、`Abs`、`Floor`、`Round`
- 随机：`Random()` 返回 0~1；`Random(min, max)` 返回浮点；`RandomInt(min, max)` 返回 `min`~`max - 1`（**不含 max**，与 `math.random(min, max)` 不同）；`SetRandomSeed(seed)`
