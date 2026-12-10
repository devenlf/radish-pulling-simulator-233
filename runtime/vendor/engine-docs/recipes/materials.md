# 材质系统

> 材质选择、预制材质库（35+，按 `uuid://` 加载）、程序化纯色材质的完整指南都在 **`materials` Skill**，这里不重复。
> 需要自定义 shader 效果（溶解、流光、卡通、描边、顶点形变）见 [surface-shader.md](surface-shader.md)。

## 纯色（无贴图）材质：只用这三个 Technique

不要猜测其他路径。`PBRMetallicRough*` / `PBRDiff*` 系列都需要贴图，不能用于纯色材质。

| 效果 | Technique 路径 |
|------|---------------|
| 不透明 PBR（默认首选） | `Techniques/PBR/PBRNoTexture.xml` |
| 透明 PBR（玻璃/冰/水晶） | `Techniques/PBR/PBRNoTextureAlpha.xml` |
| 无光照（卡通/UI/线框） | `Techniques/NoTextureUnlit.xml` |

```lua
local mat = Material:new()
mat:SetTechnique(0, cache:GetResource("Technique", "Techniques/PBR/PBRNoTexture.xml"))
mat:SetShaderParameter("MatDiffColor", Variant(Color(0.8, 0.2, 0.2, 1.0)))
mat:SetShaderParameter("Metallic", Variant(0.0))    -- 0=非金属, 1=金属
mat:SetShaderParameter("Roughness", Variant(0.5))   -- 0=光滑, 1=粗糙
mat:SetShaderParameter("MatEmissiveColor", Variant(Color(1.0, 0.5, 0.2)))  -- 可选自发光，>1 更亮
```

## 带贴图的无光照四边形（贴花 / 脸 / 贴纸 / 告示牌）

不受灯光影响、直接显示图片：不透明用 `Techniques/DiffUnlit.xml`，带透明通道用 `Techniques/DiffUnlitAlpha.xml`。模型用 `Models/Plane.mdl`，旋转方法见 [built-in-models.md](built-in-models.md)。

```lua
local mat = Material:new()
mat:SetTechnique(0, cache:GetResource("Technique", "Techniques/DiffUnlitAlpha.xml"))
mat:SetTexture(TU_DIFFUSE, cache:GetResource("Texture2D", "Textures/Sticker.png"))
mat:SetShaderParameter("MatDiffColor", Variant(Color(1, 1, 1, 1)))  -- Technique 默认 0.6，会压暗贴图
mat.cullMode = CULL_NONE   -- 单片四边形正反两面都可见
```

## 自己的颜色贴图要标 sRGB

颜色贴图（漫反射/反照率、自发光）要标成 sRGB，否则画面发灰、偏亮。导入技能（`import-glb` / `import-fbx`）
会自动生成同名配置；自己放进 `assets/` 的 PNG 默认**不是** sRGB，要在旁边放一个同名 `.xml`
（`Textures/Leaf.png` 对应 `Textures/Leaf.xml`）：

```xml
<texture>
    <srgb enable="true" />
</texture>
```

`tex:SetSRGB(true)` 只在创建 GPU 纹理时生效：`cache:GetResource` 返回的贴图已经创建，之后再调不起作用，所以文件贴图要用上面的同名 `.xml`；
代码里新建的纹理要在 `SetSize` / `SetData` 之前调用。粗糙度、金属度、法线等数据贴图保持默认（非 sRGB）。
