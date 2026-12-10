# 内置模型尺寸参考

**引擎基础模型的精确尺寸数据**

---

## 📏 长度单位

**UrhoX 引擎的长度单位是米（meter）**

所有尺寸数据单位均为米。

---

## ⚠️ 重要

**在使用基础模型时，绝不要猜测尺寸！**

两种获取尺寸的正确方法：
1. ✅ 查看本文档的尺寸表
2. ✅ 使用 `model.boundingBox` 动态获取

---

## 📐 基础模型尺寸表

| 模型 | 路径 | 包围盒尺寸 (X × Y × Z) | 说明 |
|------|------|------------------|------|
| **Box** | `Models/Box.mdl` | 1.0 × 1.0 × 1.0 | 标准立方体 |
| **Sphere** | `Models/Sphere.mdl` | 1.0 × 1.0 × 1.0 | 直径1.0，半径0.5 |
| **Cylinder** | `Models/Cylinder.mdl` | 1.0 × 1.0 × 1.0 | 高度1.0 |
| **Cone** | `Models/Cone.mdl` | 0.9958 × 1.0 × 0.9958 | ⚠️ 底面略小 |
| **Plane** | `Models/Plane.mdl` | 1.0 × 0.002 × 1.0 | ⚠️ 几乎无厚度 |
| **Pyramid** | `Models/Pyramid.mdl` | 1.0 × 1.0 × 1.0 | 四棱锥 |
| **Torus** | `Models/Torus.mdl` | 1.2776 × 0.2555 × 1.2776 | ⚠️ 扁平且宽 |

---

## 💡 动态获取尺寸，推荐使用 boundingBox

### 使用 boundingBox 获取模型尺寸

```lua
local model = node:CreateComponent("StaticModel")
model:SetModel(cache:GetResource("Model", "Models/Box.mdl"))

-- 获取模型边界框
local bbox = model.boundingBox
local size = bbox.size  -- Vector3(宽, 高, 深)

print("Model size:", size.x, size.y, size.z)
```


---

## ⚠️ 特别注意

### Torus（最不规则）
- 宽度 1.2776（超过1.0）
- 高度 0.2555（很小）
- 贴地: `y = 0.128`

### Plane（几乎无厚度）
- 高度仅 0.002
- 作地面: `y = 0`
- 单面，法线 +Y，背面被剔除。作墙壁时旋转到**法线指向相机**：相机在 −Z 往 +Z 看用 `Quaternion(-90, 0, 0)`（法线 → −Z）；`Quaternion(90, 0, 0)` 法线朝 +Z，从这个相机看不见

### Cone（底面略小）
- 底面 0.9958（不是1.0）
- 碰撞检测要用实际值

---

## 🔍 调试验证

```lua
-- 绘制模型边界框
function DebugDrawBounds(node)
    local model = node:GetComponent("StaticModel")
    local debugRenderer = scene_:GetComponent("DebugRenderer")
    
    if model and debugRenderer then
        debugRenderer:AddBoundingBox(
            model.worldBoundingBox,
            Color(1, 1, 0),
            false
        )
    end
end
```

---

## 🔧 缺失形状：用程序化几何体 API

内置模型没有的形状，用 three.js 兼容的程序化几何体（**不要手写顶点循环**），详见 **[procedural-geometry.md](procedural-geometry.md)**：

```lua
obj.model = CapsuleGeometry(0.5, 1.0):ToModel()
obj.model = RoundedBoxGeometry(1, 1, 1, 4, 0.15):ToModel()
```

| 需求形状 | 用法 |
|---|---|
| 半球 | `SphereGeometry(r, 32, 16, 0, math.pi * 2, 0, math.pi / 2)`（上半球，切面敞口；要封口再加一个 `CircleGeometry` 并旋转到切面） |
| 圆锥台/截锥体 | `CylinderGeometry(radiusTop, radiusBottom, height, radialSegments)` |
| 楔形/斜面 | `ExtrudeGeometry({ Vector2(..), .. }, depth)` 挤出三角形轮廓 |
| 扇形/弧形 | `CircleGeometry(r, seg, thetaStart, thetaLength)` / `RingGeometry` |
| 胶囊体 | `CapsuleGeometry` |
| 任意多边形柱体 | `CylinderGeometry(r, r, h, N)`（N 边）或 `ExtrudeGeometry(轮廓, h)` |

只有上述 API 都做不到时才手写 `CustomGeometry`。手写时：

- **绕序**：默认背面剔除（`Material` 的 cull 默认 `CULL_CCW`，即剔除逆时针面），所以**从物体外侧看顶点应为顺时针**；等价说法：`(v1-v0)×(v2-v0)` 指向外侧。反了会看到里外翻转。
- **法线**必须指向外部，否则光照错误。
- 带法线贴图的材质要在 `Commit()` 前调 `geom:GenerateTangents()`。
- 大规模使用示例：`examples/07-minecraft-voxel-world/`。
