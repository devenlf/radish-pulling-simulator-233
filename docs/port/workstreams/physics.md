# 物理模块：Bullet 2.86.1 → wasm + PhysicsHost

原版 UrhoX 的 PhysicsWorld / RigidBody / CollisionShape / KinematicCharacterController 由 Lua shim 调
`__host.phys*`，宿主是 `assets/scripts/host/PhysicsHost.ts`，底层是 Bullet 2.86.1（Urho3D 1.8 自带的版本，
官方 tarball，未打补丁，单精度）编成的 `runtime/physics/dist/bullet.js`。

| 文件 | 作用 |
|---|---|
| `runtime/physics/build.sh` | 下载/校验 Bullet、编译、链接、写 `dist/BUILD.txt`、跑 verify |
| `runtime/physics/glue.cpp` | `extern "C"` 扁平 API（整数句柄、float 参数） |
| `runtime/physics/post.js` | 普通 `<script>` 载入时发布 `window.createBulletPhysics` |
| `runtime/physics/verify.mjs` | 浏览器底线检查（同 `runtime/vm/verify.mjs`） |
| `runtime/physics/dist/bullet.js` / `BUILD.txt` | 产物与构建记录（版本、sha256、参数、大小） |
| `assets/scripts/host/PhysicsHost.ts` | 注册 `phys*` 宿主函数（无 cc / Node 依赖） |
| `tools/test-physics.mjs` | Node 测试（esbuild 现场打包 PhysicsHost.ts） |

## 构建与测试

```sh
runtime/physics/build.sh            # 下载 → 编译 → 链接 → verify（约 20 s）
runtime/physics/build.sh --verify   # 只验已有产物
node tools/test-physics.mjs         # [--skip-perf]
```

- 源码：`https://github.com/bulletphysics/bullet3/archive/refs/tags/2.86.1.tar.gz`，
  sha256 `c058b2e4321ba6adaa656976c1a138c07b18fc03b29f5b82880d5d8228fbf059`，下载到 `.cache/download`，解到 `.cache/bullet`。
- 只编 LinearMath、BulletCollision（Broadphase / CollisionDispatch 含 btGhostObject、btInternalEdgeUtility / Shapes /
  NarrowPhase）、BulletDynamics（Dynamics / ConstraintSolver / Character），打成静态库再链接（只拉用到的成员，
  wasm-ld gc-sections）。不编 Gimpact、SoftBody、Featherstone、Vehicle、MLCP、InverseDynamics、Bullet3*、Extras、*Mt。
- emsdk 5.0.7（`.cache/emsdk`，激活方式同 `runtime/vm/build.sh`）。**另外**设置了
  `EM_CACHE=.cache/emcache` 和 `PYTHONDONTWRITEBYTECODE=1`：`.cache/emsdk` 是指向 fish-pond-233 的软链，
  emscripten 默认把系统库缓存和 sanity 戳（内含本工程路径）写进 emsdk 目录，路径不一致时会清空重建该缓存。
  `runtime/vm/build.sh` 仍有这个问题，再跑它之前应同样加上 `EM_CACHE`。
- 参数：`-Os -std=c++11 -DNDEBUG -DBT_NO_PROFILE=1 -fno-exceptions -fno-rtti -mno-simd128`；链接
  `MODULARIZE EXPORT_NAME=createBulletPhysics SINGLE_FILE（base64）ENVIRONMENT=web,node MIN_CHROME_VERSION=80
  MIN_SAFARI_VERSION=150000 MIN_FIREFOX_VERSION=68 WASM_BIGINT=0 SUPPORT_LONGJMP=0 ALLOW_MEMORY_GROWTH
  INITIAL_MEMORY=16MB STACK_SIZE=512KB FILESYSTEM=0 DYNAMIC_EXECUTION=0 TEXTDECODER=2`，不输出 ES module。
- 优化级别实测（KCC 在 5000 三角形上绕圈，Node/V8）：

  | | bullet.js | gzip -9 | µs/步 |
  |---|---|---|---|
  | -O3 | 532 655 B | 214 352 B | ~12.9 |
  | **-Os（采用）** | 428 907 B | 184 094 B | ~11.7 |
  | -Oz（仅参考） | 345 899 B | 150 992 B | ~18.5（慢约 55%） |
  | -Os -flto | 428 294 B | — | — |

  三者结果逐位一致（同一终点坐标）。

## 浏览器 / Node 载入

```ts
// 浏览器：先用普通 <script src="bullet.js"> 载入（会设置 window.createBulletPhysics）
const physics = await PhysicsHost.create((window as any).createBulletPhysics)
physics.register((name, fn, opts) => vm.registerHost(name, fn, opts))
// Node：PhysicsHost.create(require('runtime/physics/dist/bullet.js'))
```

wasm 只导入 `abort` 和 `emscripten_resize_heap`。每个 world 约占 1.5 MB（btDefaultCollisionConfiguration 的池）。

## 宿主函数（Lua：`__host.<名字>`）

句柄是正整数，0 / nil 表示失败；向量拆成独立数值；四元数 (x,y,z,w)；坐标原样透传（Urho 左手 Y 向上）。
"F" = `floatResults`（数值一律作 Lua 浮点返回，bid 也是浮点，作表键时 Lua 会规整成整数）。

| 函数 | 返回 | 说明 |
|---|---|---|
| `physWorldNew()` | wid | Urho PhysicsWorld 构造：默认碰撞配置 / Dispatcher / DbvtBroadphase / SI 求解器 / DiscreteDynamicsWorld，重力 (0,-9.81,0)，`m_useContinuous=true`，`m_splitImpulse=false`，`setSynchronizeAllMotionStates(true)`，pair cache 上装 btGhostPairCallback |
| `physWorldFree(wid)` | | 连同其中所有刚体、KCC 一起释放 |
| `physSetGravity(wid,x,y,z)` | | |
| `physStep(wid,dt)` | | 恰好一步 `stepSimulation(dt,0,dt)`；KCC（action）在这一步内更新 |
| `physStats(wid)` | [对象数, KCC 数] | |
| `physMeshBegin()` | mid | |
| `physMeshTri(mid, x1,y1,z1, x2,y2,z2, x3,y3,z3)` | | 只追加到 JS 侧 Float32Array |
| `physMeshEnd(mid)` | 三角形数 | 一次拷进 wasm：btTriangleMesh（32 位索引、不焊接，同 Urho CustomGeometry）+ btBvhTriangleMeshShape(量化, 建 BVH) + btGenerateInternalEdgeInfo |
| `physMeshFree(mid)` | | 引用计数：仍被刚体使用时推迟到最后一个刚体释放 |
| `physBodyNew(wid, mass, layer, mask, kinematic)` | bid | 立即入世界（`addRigidBody(body,(short)layer,(short)mask)`） |
| `physBodyFree(bid)` | | |
| `physBodySetTransform(bid, px,py,pz, qx,qy,qz,qw)` | | 节点世界变换；随后 updateSingleAabb |
| `physBodySetLayerMask(bid, layer, mask)` | | 移出再加入 |
| `physBodyClearShapes(bid)` | | |
| `physBodyAddBox(bid, sx,sy,sz, px,py,pz, qx,qy,qz,qw, margin)` | bool | sx..sz 为已乘世界缩放的全尺寸；margin 缺省 0.04 |
| `physBodyAddSphere(bid, r, p…, q…)` | bool | |
| `physBodyAddCapsule(bid, r, cylH, p…, q…)` | bool | Y 轴 |
| `physBodyAddCylinder(bid, r, h, p…, q…, margin)` | bool | 半尺寸 (r, h/2, r) |
| `physBodyAddTriMesh(bid, mid, sx,sy,sz, p…, q…, margin)` | bool | btScaledBvhTriangleMeshShape；**margin 为扩展的可选参数，缺省 0.04**（Urho 对所有形状 `setMargin(margin_)`） |
| `physKccNew(wid, r, cylH, offX,offY,offZ, layer, mask)` | kid | 见下 |
| `physKccFree(kid)` | | |
| `physKccSetParams(kid, gx,gy,gz, step, maxJump, jumpSpeed, fallSpeed, maxSlopeDeg, linDamp, angDamp)` | | 顺序同 rbfx ApplySettings |
| `physKccSetLayerMask(kid, layer, mask)` | | 移出 ghost 再加入 |
| `physKccSetWalk(kid,x,y,z)` | | setWalkDirection（每步位移） |
| `physKccJump(kid,x,y,z)` | | jump(v)，零向量 = 默认跳速 / up 轴 |
| `physKccApplyImpulse(kid,x,y,z)` | | = jump(v) |
| `physKccOnGround(kid)` / `physKccCanJump(kid)` | bool | |
| `physKccSetLinearVelocity` / `physKccGetLinearVelocity` | F [x,y,z] | |
| `physKccSetAngularVelocity` / `physKccGetAngularVelocity` | F [x,y,z] | |
| `physKccWarp(kid,x,y,z)` | | `warp(pos + offset)` |
| `physKccGetPosition(kid)` | F [x,y,z] | ghost 原点 − offset |
| `physRaycastSingle(wid, o…, d…, maxDist, mask)` | F [bid, px,py,pz, nx,ny,nz, distance, hitFraction] | 未命中 `[0,0,0,0,0,0,0,inf,0]`（同 Urho） |
| `physRaycastAll(wid, o…, d…, maxDist, mask, maxResults)` | F 平铺 9 元组 | 按距离排序；**LuaVM 一次最多返回 32 个值 → 最多 3 个命中** |
| 扩展：`physRaycastAllN(wid, o…, d…, maxDist, mask)` | 命中总数 | 配合 `physRaycastHit(i)`（1 起）逐个取 9 元组 |
| 扩展：`physBodyGetTransform(bid)` | F [px,py,pz,qx,qy,qz,qw] | 动态刚体由 Bullet 同步的节点变换 |
| 扩展：`physBodySetFactors(bid, lx,ly,lz, ax,ay,az)` | | linear / angular factor（玩家刚体用 0） |

## 语义要点（对齐 Urho3D 1.8 / rbfx）

- **刚体 = Urho RigidBody**：形状挂在 compound 上（局部偏移），另有按等权质心平移的 shifted compound；
  只有一个形状且平移后位于原点、旋转为单位时直接用该子形状（Urho `UpdateMass` 的 useCompound 规则），
  刚体原点 = 节点位置 + 旋转·质心；形状指针变化时移出再加入世界。
- **三角网格内部边**：同 Urho，网格生成 btTriangleInfoMap；刚体只有一个三角网格形状时置
  `CF_CUSTOM_MATERIAL_CALLBACK`，全局 `gContactAddedCallback` = Urho 的 CustomMaterialCombinerCallback
  （btAdjustInternalEdgeContacts + 摩擦/弹性相乘）。
- **margin**：三角网格的 0.04 margin 是凸体扫掠 / 接触的三角形 margin，所以胶囊脚底停在网格上方 0.04 m
  （margin 0 时为 0.000）；盒子的 margin 在尺寸之内，站在 0.3 m 台阶上脚底正好 0.300。
- **过滤**：刚体与射线按 Urho 做 `(short)` 转换（0xffff → -1）；射线 group = (short)0xffff；KCC ghost 直接用 int。
- **射线**：方向按 Urho `Ray` 归一化；distance = |命中点 − 起点|；只报告刚体，ghost（KCC）在 needsCollision
  里过滤，既不会出现也不会挡住射线。AllHits 对同一网格每个命中三角形各报一次（射线恰在共边上会报两次，同 Urho）。
- **运动学刚体**：设置变换时立即写入刚体并更新 AABB；首次模拟后保留 interpolation 变换，由 motion state
  在下一步给 Bullet，从而算出速度（同 Urho 由节点拉取）。
- **KCC（rbfx/Lumak 设计）**：btPairCachingGhostObject + `CF_CHARACTER_OBJECT`，btCapsuleShape(r, cylH)，
  `new btKinematicCharacterController(ghost, capsule, 0.4, (0,1,0))`，`addCollisionObject(ghost, layer, mask)` +
  `addAction`。创建时套用 rbfx 默认值：重力 (0,-14,0)、step 0.4、maxJump 2、jump 6、fall 55、slope 45°、阻尼 0.2/0.2。
  - 2.86.1 构造函数在初始化 `m_gravity` 之前调用 `setUp()`：在清零的内存里构造，使其确定；
    `setUp()` 会把 ghost 从默认 Z-up 旋到 Y-up（胶囊横躺），创建后重设为单位旋转（rbfx 创建后 SetTransform，Warp 同样重置旋转）。
  - 2.86.1 中 ApplySettings 用到的 setter 全部存在（setGravity(btVector3)、setLinear/AngularDamping、setStepHeight、
    setMaxJumpHeight、setMaxSlope、setJumpSpeed、setFallSpeed）。**setMaxJumpHeight 只存值，2.86.1 中相关逻辑被注释掉，无效果。**
  - 阻尼按步作用于 walkDirection：0.2 时每步 ×0.8^(1/60)；walkDirection 若只设一次不刷新会持续衰减（2 s 只走 5.64 m）。

## 验证结果（2026-12-05）

`verify.mjs`：wasm 仅需 MVP + sign-ext、nontrapping-fptoint（允许集合内）；导入导出无 i64；无 EH、无 SIMD；
无 invoke_/longjmp 辅助；JS 胶水对 chrome80/safari15 无需降级（esbuild 恒等）；无 post-Chrome-80 API、无 ESM 语法；
发布 window.createBulletPhysics —— VERIFY PASSED。

`tools/test-physics.mjs`（全部 PASS；胶囊 r 0.35 / cylH 1.1 / offset (0,0.86,0)，step 0.35，jump 6，fall 55，
slope 45，阻尼 0.2，layer 128 / mask 17，地面 40×40 m 的 2 m 网格，1/60 s）：

| 项 | 结果 |
|---|---|
| (a) y=0.25 落地 | 脚底 0.0400（8 帧稳定；margin 0 时 0.0000），onGround / canJump = true |
| (b) 3.5 m/s × 2 s | 6.9740 m（= 7 × 0.8^(1/60)） |
| (c) 0.3 m 台阶 / 1.0 m 墙 | 台阶上脚底 0.300；墙前停在 x = 8.136（墙面 8.5、半径 0.35）；30° 坡 1.5 s 爬到 y 1.96；60° 坡上不去（y 0.06） |
| (d) 跳跃顶点 | g = -14：+1.1576 m（第 24 帧，49 帧落地）；g = -9.81：+1.6308 m（第 34 帧，70 帧落地） |
| (e) 射线 | y=16 向下命中地面 y=0、法线 (0,1,0)、bid = 地面、距离 16、fraction 0.4；mask 2 不命中；穿过角色的射线不报告 ghost |
| (f) 性能（5000 三角形 + 26 个盒子，Node/V8） | 走动 KCC ≈ 0.011–0.013 ms/步；向下射线 ≈ 1 µs；30 m 近水平射线 ≈ 19–20 µs；建 5000 三角形网格 ≈ 10 ms |
| (g) 大小 | bullet.js 428 919 B（gzip -9 约 184 KB）；其中 wasm 约 312 KB，JS 胶水 13 KB |

另测：刚体偏移 / compound / 旋转、胶囊 / 圆柱、清空形状、动态球落地（y 0.5000）、网格引用计数、
world 释放、内存增长（16 → 27 MiB，视图刷新正常）。

## 释放与句柄

- 句柄按类型各自从 1 递增，不复用；无效句柄调用为空操作（取值类返回 nil / false）。
- `physBodyFree` 释放刚体和它的形状并对网格减引用；`physMeshFree` 在仍被引用时延后；
  `physKccFree` 移除 action 与 ghost；`physWorldFree` 释放该世界内全部刚体与 KCC（网格是全局的，需单独 Free）。
