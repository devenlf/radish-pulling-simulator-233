# Graphics Module

图形相关类型的速查入口。签名以 `.emmylua/<类名>.d.lua` 为准；用法看下表对应的 recipe。

| 想做什么 | 关键类 | 先读 |
|---|---|---|
| 相机、视口 | `Camera` `Viewport` `Renderer` | [camera.md](../recipes/camera.md) |
| 灯光预设、雾、环境光、后效开关 | `Zone` `Light` | [rendering.md](../recipes/rendering.md) |
| 灯光类型、阴影 | `Light` | [lights-and-shadows.md](../recipes/lights-and-shadows.md) |
| 天空、昼夜、环境光跟随天空 | `Skybox` `ProceduralSky` `SkyLightCapture` `SkyAtmosphere` `VolumetricCloud` | [sky-and-environment-lighting.md](../recipes/sky-and-environment-lighting.md) |
| 体积雾 / 光柱 / 局部雾团 | `Zone` `LocalFogVolume` | [volumetric-fog.md](../recipes/volumetric-fog.md) |
| 延迟管线、SSR / SSGI / GTAO / 景深 | `Renderer` `Viewport` `RenderPath` | [deferred-rendering.md](../recipes/deferred-rendering.md)、[post-processing.md](../recipes/post-processing.md) |
| 内置模型尺寸、程序化几何体 | `StaticModel` `Model` `CustomGeometry` | [built-in-models.md](../recipes/built-in-models.md)、[procedural-geometry.md](../recipes/procedural-geometry.md) |
| 材质、Technique、纹理 | `Material` `Technique` `Texture2D` `TextureCube` | `materials` Skill、[materials.md](../recipes/materials.md) |
| 自定义 shader 材质 | `Material:SetSurfaceShader` | [surface-shader.md](../recipes/surface-shader.md) |
| 骨骼动画 | `AnimatedModel` `Skeleton` `Bone` | 下方 |
| GPU 计算 | `ComputeDispatch` `ComputeBuffer` `ComputeReadback` | [Compute addon](../recipes/surface-shader-addons/compute.md) |

其他常用类型：`Graphics` `Drawable` `Octree` `StaticModelGroup` `BillboardSet` `DecalSet` `RibbonTrail` `Terrain` `VideoPlayer`。`Bone` 与 `Skeleton` 定义在 `.emmylua/Skeleton.d.lua`，`ComputeBuffer` / `ComputeReadback` 在 `.emmylua/ComputeDispatch.d.lua`。

## AnimatedModel / Skeleton / Bone

```lua
local model = node:GetComponent("AnimatedModel")
local bone = model:GetSkeleton():GetBone("p_weapon_r")
local finalBoneWorld = bone:GetFinalWorldTransform()
```

`Bone:GetFinalWorldTransform()` 包含本帧 `AnimationPostProcess` 修正，但不包含蒙皮 inverse bind 矩阵，适合驱动武器、特效等骨骼挂点。需要读取同帧最终结果时，应在 `SceneDrawableUpdateFinished` 事件中调用；procedural AimOffset 还要求挂点 handler 在 AimOffset handler 之后订阅。不要跨模型替换缓存 `Bone` 裸指针。完整时序约束、生命周期、offset 计算和 `Node:SetWorldTransform` 示例见 [动画状态机指南：后处理骨骼挂点](../recipes/state-machine.md#后处理骨骼挂点)。
