# 资源管线体积报告

由 `node tools/assets/build-gamedata.mjs` 生成（gamedata-1）。zip 估算 = 每个文件 deflate level 9（与 `233 bundle-pack` 相同）+ zip 头，路径前缀 `gamedata/`。

- 在用资源：128 个原路径（另含字体 1 个）；输出文件 70 个（去重后，含 manifest/textpack）
- **原样打包**：45.1 MB，zip ≈ **41.0 MB**
- **管线输出**：2.9 MB，zip ≈ **2.2 MB**

## 按类型

| 类型 | 文件数 | 原始 | 原始 zip | 输出 | 输出 zip |
|---|---:|---:|---:|---:|---:|
| .png | 35 | 33.5 MB | 33.2 MB | 1.2 MB | 1.2 MB |
| font | 1 | 8.1 MB | 5.4 MB | 234 KB | 148 KB |
| .mdl | 22 | 2.6 MB | 1.7 MB | 1.2 MB | 605 KB |
| .wav | 9 | 886 KB | 581 KB | 218 KB | 214 KB |
| text (xml/json/prefab/…) | 62 | 27 KB | 27 KB | 31 KB | 3 KB |
| manifest.json | (1) | 0 KB | 0 KB | 33 KB | 7 KB |

## 输出最大的 30 个文件

| 输出 | 体积 | zip | 原路径（之一） |
|---|---:|---:|---|
| `Textures/Farm/grass.webp` | 414 KB | 414 KB | `Textures/Farm/grass.png` |
| `Textures/Farm/soil.webp` | 311 KB | 311 KB | `Textures/Farm/soil.png` |
| `audio/farm_loop.mp3` | 193 KB | 191 KB | `audio/farm_loop.wav` |
| `Fonts/MiSans-Regular.ttf` | 222 KB | 141 KB | `Fonts/MiSans-Regular.ttf` |
| `models/M19_oak/Meshes/M19_oak_low.mdz.bin` | 158 KB | 100 KB | `models/M19_oak/Meshes/M19_oak_low.mdl` |
| `ui/shared/images/icons-atlas.webp` | 89 KB | 89 KB | `ui/shared/images/icons-atlas.png` |
| `models/M08_crate/Meshes/M08_crate.mdz.bin` | 81 KB | 39 KB | `models/M08_crate/Meshes/M08_crate.mdl` |
| `models/M14_barn/Meshes/M14_barn.mdz.bin` | 74 KB | 38 KB | `models/M14_barn/Meshes/M14_barn.mdl` |
| `models/M09_robot/Meshes/M09_robot.mdz.bin` | 77 KB | 38 KB | `models/M09_robot/Meshes/M09_robot.mdl` |
| `models/M10_station/Meshes/M10_station.mdz.bin` | 72 KB | 36 KB | `models/M10_station/Meshes/M10_station.mdl` |
| `models/M12_fountain/Meshes/M12_fountain.mdz.bin` | 72 KB | 36 KB | `models/M12_fountain/Meshes/M12_fountain.mdl` |
| `models/M17_cliff/Meshes/M17_cliff.mdz.bin` | 69 KB | 36 KB | `models/M17_cliff/Meshes/M17_cliff.mdl` |
| `models/M04_garden_glove/Meshes/M04_garden_glove.mdz.bin` | 76 KB | 35 KB | `models/M04_garden_glove/Meshes/M04_garden_glove.mdl` |
| `models/M13_chest/Meshes/M13_chest.mdz.bin` | 72 KB | 35 KB | `models/M13_chest/Meshes/M13_chest.mdl` |
| `models/M06_vacuum/Meshes/M06_vacuum.mdz.bin` | 70 KB | 34 KB | `models/M06_vacuum/Meshes/M06_vacuum.mdl` |
| `models/M02_living/Meshes/M02_living.mdz.bin` | 68 KB | 33 KB | `models/M02_living/Meshes/M02_living.mdl` |
| `models/M11_totem/Meshes/M11_totem.mdz.bin` | 67 KB | 33 KB | `models/M11_totem/Meshes/M11_totem.mdl` |
| `models/M03_explosive/Meshes/M03_explosive.mdz.bin` | 66 KB | 32 KB | `models/M03_explosive/Meshes/M03_explosive.mdl` |
| `models/M07_launcher/Meshes/M07_launcher.mdz.bin` | 64 KB | 31 KB | `models/M07_launcher/Meshes/M07_launcher.mdl` |
| `models/M19_oak/Textures/tripo_material_4a7b3454-4c49-4d41-b30b-86a98e64fba4_D.webp` | 28 KB | 28 KB | `models/M19_oak/Textures/tripo_material_4a7b3454-4c49-4d41-b30b-86a98e64fba4_D.png` |
| `models/M09_robot/Textures/tripo_material_a661f285-adae-4f66-885d-869fc3ecc6c6_D.webp` | 28 KB | 28 KB | `models/M09_robot/Textures/tripo_material_a661f285-adae-4f66-885d-869fc3ecc6c6_D.png` |
| `models/M08_crate/Textures/tripo_material_c1a1285d-df75-4745-821b-d5ce218d20e5_D.webp` | 27 KB | 27 KB | `models/M08_crate/Textures/tripo_material_c1a1285d-df75-4745-821b-d5ce218d20e5_D.png` |
| `models/M14_barn/Textures/tripo_material_cabb9ffb-1e0b-429b-a975-3d1de24bd601_D.webp` | 24 KB | 24 KB | `models/M14_barn/Textures/tripo_material_cabb9ffb-1e0b-429b-a975-3d1de24bd601_D.png` |
| `models/M06_vacuum/Textures/tripo_material_0e391c15-815b-448d-abf0-bf327afa3bf2_D.webp` | 23 KB | 23 KB | `models/M06_vacuum/Textures/tripo_material_0e391c15-815b-448d-abf0-bf327afa3bf2_D.png` |
| `models/M11_totem/Textures/tripo_material_96101d6b-e3ab-4391-805d-3288e47bdfc9_D.webp` | 22 KB | 22 KB | `models/M11_totem/Textures/tripo_material_96101d6b-e3ab-4391-805d-3288e47bdfc9_D.png` |
| `models/M10_station/Textures/tripo_material_38d88cb9-10ec-4ed9-9526-e81dbfa13280_D.webp` | 21 KB | 21 KB | `models/M10_station/Textures/tripo_material_38d88cb9-10ec-4ed9-9526-e81dbfa13280_D.png` |
| `models/M05_fork/Meshes/M05_fork.mdz.bin` | 42 KB | 20 KB | `models/M05_fork/Meshes/M05_fork.mdl` |
| `models/M13_chest/Textures/tripo_material_8d151862-20c4-4dbb-87fa-9ef3f73a104e_D.webp` | 20 KB | 20 KB | `models/M13_chest/Textures/tripo_material_8d151862-20c4-4dbb-87fa-9ef3f73a104e_D.png` |
| `models/M17_cliff/Textures/tripo_material_9d6916ca-b15b-44e8-9b59-c7fcac5c549e_D.webp` | 19 KB | 19 KB | `models/M17_cliff/Textures/tripo_material_9d6916ca-b15b-44e8-9b59-c7fcac5c549e_D.png` |
| `models/M11_totem/Textures/tripo_material_96101d6b-e3ab-4391-805d-3288e47bdfc9_N.webp` | 17 KB | 17 KB | `models/M11_totem/Textures/tripo_material_96101d6b-e3ab-4391-805d-3288e47bdfc9_N.png` |

## 模型

- 22 个 .mdl；转为 UMDZ（量化 + 三角形重排，见 workstreams/assets.md）。
- 原始 2.6 MB / zip 1.7 MB → 输出 1.2 MB / zip 0.6 MB
- 单个顶点缓冲超过 65535 顶点：无
- 蒙皮模型：无；带 LOD：0 个；morph：0 个

### 面数最高的 30 个（≥ 15000 三角形的共 0 个）

| 模型 | 三角形 | 顶点 | 尺寸 (m) | 输出 |
|---|---:|---:|---|---:|
| `models/M04_garden_glove/Meshes/M04_garden_glove.mdl` | 3274 | 2424 | 0.17×0.34×0.23 | 76 KB |
| `models/M11_totem/Meshes/M11_totem.mdl` | 2974 | 2118 | 0.68×1.80×0.77 | 67 KB |
| `models/M07_launcher/Meshes/M07_launcher.mdl` | 2890 | 2026 | 0.47×0.65×1.21 | 64 KB |
| `models/M12_fountain/Meshes/M12_fountain.mdl` | 2890 | 2329 | 2.14×1.50×2.17 | 72 KB |
| `models/M03_explosive/Meshes/M03_explosive.mdl` | 2855 | 2115 | 0.35×0.80×0.53 | 66 KB |
| `models/M06_vacuum/Meshes/M06_vacuum.mdl` | 2842 | 2258 | 0.56×0.65×0.93 | 70 KB |
| `models/M09_robot/Meshes/M09_robot.mdl` | 2785 | 2517 | 0.88×0.80×0.69 | 77 KB |
| `models/M02_living/Meshes/M02_living.mdl` | 2780 | 2173 | 0.39×0.85×0.54 | 68 KB |
| `models/M17_cliff/Meshes/M17_cliff.mdl` | 2776 | 2202 | 6.62×6.00×6.46 | 69 KB |
| `models/M13_chest/Meshes/M13_chest.mdl` | 2737 | 2346 | 0.65×0.65×0.83 | 72 KB |
| `models/M08_crate/Meshes/M08_crate.mdl` | 2691 | 2658 | 0.67×0.60×0.87 | 81 KB |
| `models/M14_barn/Meshes/M14_barn.mdl` | 2645 | 2404 | 4.93×6.00×6.59 | 74 KB |
| `models/M10_station/Meshes/M10_station.mdl` | 2630 | 2354 | 2.59×3.20×3.09 | 72 KB |
| `models/M19_oak/Meshes/M19_oak_low.mdl` | 2500 | 5533 | 7.20×7.53×7.59 | 158 KB |
| `models/M05_fork/Meshes/M05_fork.mdl` | 1742 | 1321 | 0.57×1.40×1.33 | 42 KB |
| `model/CarrotSoft/Meshes/long.mdl` | 480 | 504 | 0.35×1.39×0.34 | 16 KB |
| `model/CarrotSoft/Meshes/normal.mdl` | 480 | 504 | 0.35×0.91×0.34 | 16 KB |
| `model/CarrotSoft/Meshes/short.mdl` | 480 | 504 | 0.35×0.64×0.34 | 16 KB |
| `model/CarrotSoft/Meshes/long_far.mdl` | 192 | 231 | 0.35×1.38×0.34 | 8 KB |
| `model/CarrotSoft/Meshes/normal_far.mdl` | 192 | 230 | 0.35×0.90×0.34 | 8 KB |
| `model/CarrotSoft/Meshes/short_far.mdl` | 192 | 230 | 0.35×0.63×0.34 | 8 KB |
| `models/M18_grass/Meshes/M18_grass_low.mdl` | 160 | 350 | 0.27×0.41×0.34 | 11 KB |

## 音频

- 9 个 wav → mp3（单声道；音乐 96 kbps，音效 64 kbps）。循环：`audio/farm_loop.wav`（16.00 s，705600 样本）

## 字体

- `Fonts/MiSans-Regular.ttf` → `Fonts/MiSans-Regular.ttf`：1141 字符 / 1338 字形（原 29758），8.1 MB → 222 KB。字符表：`.cache/gamedata-cache/font-chars.txt`。字体缺字：`‑‒‗‛‟‣․‧‸⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳▢▣▤▥▦▧▨▩▪▫▬▭▮▯▰▱▴▵▶▷▸▹►▻▾▿◀◁◂◃◄◅◈◉◌◍⚠⚡✗❌❤⭐〄〘〙〚〛〜〟〠〪〭〮〯〫〬〰〱〲〳〴〵〶〷〸〹〺〻〼〽〿️￦�🎬🎵👍👤👥💾📁📂📄📅📈📊📋📦🔄🔥🕐🖨🖼🗑😂😊😠😢`

## 其他

- 非 ASCII 原路径 → ASCII 输出：0 个（manifest 里查）
- 额外加入（非清单）：`Shaders/BLGL/CarrotSoft.shader`（config.include）、`Shaders/BLGL/FarmGround.shader`（config.include）、`audio/farm_loop.wav`（config.include）、`audio/jump.wav`（config.include）、`audio/pickup.wav`（config.include）、`audio/pull.wav`（config.include）、`audio/sale.wav`（config.include）、`audio/blast_boom.wav`（config.include）、`audio/blast_launch.wav`（config.include）、`Techniques/DiffSkybox.xml`（engine:runtime/vendor/CoreData (Lua literal)）、`Techniques/DiffUnlit.xml`（engine:runtime/vendor/CoreData (Lua literal)）、`Techniques/DiffVCol.xml`（engine:runtime/vendor/CoreData (Lua literal)）、`Techniques/NoTextureUnlit.xml`（engine:runtime/vendor/CoreData (Lua literal)）、`Techniques/NoTextureVColAddAlpha.xml`（engine:runtime/vendor/CoreData (Lua literal)）、`Techniques/PBR/PBRDiffNormal.xml`（engine:runtime/vendor/CoreData (referenced by text asset)）、`Techniques/PBR/PBRNoTexture.xml`（engine:runtime/vendor/CoreData (Lua literal)）、`Techniques/PBR/PBRNoTextureAlpha.xml`（engine:runtime/vendor/CoreData (Lua literal)）、`Textures/Farm/grass.xml`（texture parameters of Textures/Farm/grass.png）、`Textures/Farm/soil.xml`（texture parameters of Textures/Farm/soil.png）、`models/M02_living/Textures/tripo_material_abbd3fc8-6b36-4e93-9e56-204bf2aeaadc_D.xml`（texture parameters of models/M02_living/Textures/tripo_material_abbd3fc8-6b36-4e93-9e56-204bf2aeaadc_D.png）、`models/M02_living/Textures/tripo_material_abbd3fc8-6b36-4e93-9e56-204bf2aeaadc_N.xml`（texture parameters of models/M02_living/Textures/tripo_material_abbd3fc8-6b36-4e93-9e56-204bf2aeaadc_N.png）、`models/M03_explosive/Textures/tripo_material_f2d7ef6b-423b-4f99-a645-abb67aa50eb3_D.xml`（texture parameters of models/M03_explosive/Textures/tripo_material_f2d7ef6b-423b-4f99-a645-abb67aa50eb3_D.png）、`models/M03_explosive/Textures/tripo_material_f2d7ef6b-423b-4f99-a645-abb67aa50eb3_N.xml`（texture parameters of models/M03_explosive/Textures/tripo_material_f2d7ef6b-423b-4f99-a645-abb67aa50eb3_N.png）、`models/M04_garden_glove/Textures/tripo_material_38d849cb-238d-4d8b-acf0-b9352ee5cb7d_D.xml`（texture parameters of models/M04_garden_glove/Textures/tripo_material_38d849cb-238d-4d8b-acf0-b9352ee5cb7d_D.png）、`models/M04_garden_glove/Textures/tripo_material_38d849cb-238d-4d8b-acf0-b9352ee5cb7d_N.xml`（texture parameters of models/M04_garden_glove/Textures/tripo_material_38d849cb-238d-4d8b-acf0-b9352ee5cb7d_N.png）、`models/M05_fork/Textures/tripo_material_22e8732b-8ddd-4e83-bd0e-e12cf8428169_D.xml`（texture parameters of models/M05_fork/Textures/tripo_material_22e8732b-8ddd-4e83-bd0e-e12cf8428169_D.png）、`models/M05_fork/Textures/tripo_material_22e8732b-8ddd-4e83-bd0e-e12cf8428169_N.xml`（texture parameters of models/M05_fork/Textures/tripo_material_22e8732b-8ddd-4e83-bd0e-e12cf8428169_N.png）、`models/M06_vacuum/Textures/tripo_material_0e391c15-815b-448d-abf0-bf327afa3bf2_D.xml`（texture parameters of models/M06_vacuum/Textures/tripo_material_0e391c15-815b-448d-abf0-bf327afa3bf2_D.png）、`models/M06_vacuum/Textures/tripo_material_0e391c15-815b-448d-abf0-bf327afa3bf2_N.xml`（texture parameters of models/M06_vacuum/Textures/tripo_material_0e391c15-815b-448d-abf0-bf327afa3bf2_N.png）、`models/M07_launcher/Textures/tripo_material_ed816e48-faf5-473d-9463-a9b4f4e48129_D.xml`（texture parameters of models/M07_launcher/Textures/tripo_material_ed816e48-faf5-473d-9463-a9b4f4e48129_D.png）、`models/M07_launcher/Textures/tripo_material_ed816e48-faf5-473d-9463-a9b4f4e48129_N.xml`（texture parameters of models/M07_launcher/Textures/tripo_material_ed816e48-faf5-473d-9463-a9b4f4e48129_N.png）、`models/M08_crate/Textures/tripo_material_c1a1285d-df75-4745-821b-d5ce218d20e5_D.xml`（texture parameters of models/M08_crate/Textures/tripo_material_c1a1285d-df75-4745-821b-d5ce218d20e5_D.png）、`models/M08_crate/Textures/tripo_material_c1a1285d-df75-4745-821b-d5ce218d20e5_N.xml`（texture parameters of models/M08_crate/Textures/tripo_material_c1a1285d-df75-4745-821b-d5ce218d20e5_N.png）、`models/M09_robot/Textures/tripo_material_a661f285-adae-4f66-885d-869fc3ecc6c6_D.xml`（texture parameters of models/M09_robot/Textures/tripo_material_a661f285-adae-4f66-885d-869fc3ecc6c6_D.png）、`models/M09_robot/Textures/tripo_material_a661f285-adae-4f66-885d-869fc3ecc6c6_N.xml`（texture parameters of models/M09_robot/Textures/tripo_material_a661f285-adae-4f66-885d-869fc3ecc6c6_N.png）、`models/M10_station/Textures/tripo_material_38d88cb9-10ec-4ed9-9526-e81dbfa13280_D.xml`（texture parameters of models/M10_station/Textures/tripo_material_38d88cb9-10ec-4ed9-9526-e81dbfa13280_D.png）、`models/M10_station/Textures/tripo_material_38d88cb9-10ec-4ed9-9526-e81dbfa13280_N.xml`（texture parameters of models/M10_station/Textures/tripo_material_38d88cb9-10ec-4ed9-9526-e81dbfa13280_N.png）、`models/M11_totem/Textures/tripo_material_96101d6b-e3ab-4391-805d-3288e47bdfc9_D.xml`（texture parameters of models/M11_totem/Textures/tripo_material_96101d6b-e3ab-4391-805d-3288e47bdfc9_D.png）、`models/M11_totem/Textures/tripo_material_96101d6b-e3ab-4391-805d-3288e47bdfc9_N.xml`（texture parameters of models/M11_totem/Textures/tripo_material_96101d6b-e3ab-4391-805d-3288e47bdfc9_N.png）、`models/M12_fountain/Textures/tripo_material_6da9755b-f4dd-4c4c-93a5-8dc5b22fe100_D.xml`（texture parameters of models/M12_fountain/Textures/tripo_material_6da9755b-f4dd-4c4c-93a5-8dc5b22fe100_D.png）、`models/M12_fountain/Textures/tripo_material_6da9755b-f4dd-4c4c-93a5-8dc5b22fe100_N.xml`（texture parameters of models/M12_fountain/Textures/tripo_material_6da9755b-f4dd-4c4c-93a5-8dc5b22fe100_N.png）、`models/M13_chest/Textures/tripo_material_8d151862-20c4-4dbb-87fa-9ef3f73a104e_D.xml`（texture parameters of models/M13_chest/Textures/tripo_material_8d151862-20c4-4dbb-87fa-9ef3f73a104e_D.png）、`models/M13_chest/Textures/tripo_material_8d151862-20c4-4dbb-87fa-9ef3f73a104e_N.xml`（texture parameters of models/M13_chest/Textures/tripo_material_8d151862-20c4-4dbb-87fa-9ef3f73a104e_N.png）、`models/M14_barn/Textures/tripo_material_cabb9ffb-1e0b-429b-a975-3d1de24bd601_D.xml`（texture parameters of models/M14_barn/Textures/tripo_material_cabb9ffb-1e0b-429b-a975-3d1de24bd601_D.png）、`models/M14_barn/Textures/tripo_material_cabb9ffb-1e0b-429b-a975-3d1de24bd601_N.xml`（texture parameters of models/M14_barn/Textures/tripo_material_cabb9ffb-1e0b-429b-a975-3d1de24bd601_N.png）、`models/M17_cliff/Textures/tripo_material_9d6916ca-b15b-44e8-9b59-c7fcac5c549e_D.xml`（texture parameters of models/M17_cliff/Textures/tripo_material_9d6916ca-b15b-44e8-9b59-c7fcac5c549e_D.png）、`models/M17_cliff/Textures/tripo_material_9d6916ca-b15b-44e8-9b59-c7fcac5c549e_N.xml`（texture parameters of models/M17_cliff/Textures/tripo_material_9d6916ca-b15b-44e8-9b59-c7fcac5c549e_N.png）、`models/M18_grass/Textures/tripo_material_d93e5fcd-16b2-4333-a8ea-d8400be34f65_D.xml`（texture parameters of models/M18_grass/Textures/tripo_material_d93e5fcd-16b2-4333-a8ea-d8400be34f65_D.png）、`models/M18_grass/Textures/tripo_material_d93e5fcd-16b2-4333-a8ea-d8400be34f65_N.xml`（texture parameters of models/M18_grass/Textures/tripo_material_d93e5fcd-16b2-4333-a8ea-d8400be34f65_N.png）、`models/M19_oak/Textures/tripo_material_4a7b3454-4c49-4d41-b30b-86a98e64fba4_D.xml`（texture parameters of models/M19_oak/Textures/tripo_material_4a7b3454-4c49-4d41-b30b-86a98e64fba4_D.png）、`models/M19_oak/Textures/tripo_material_4a7b3454-4c49-4d41-b30b-86a98e64fba4_N.xml`（texture parameters of models/M19_oak/Textures/tripo_material_4a7b3454-4c49-4d41-b30b-86a98e64fba4_N.png）
- 去重：0 个文件与其他文件内容相同，只发一份
- 配置排除：10 个
