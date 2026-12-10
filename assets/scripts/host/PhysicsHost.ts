// Bullet 2.86.1 物理宿主（runtime/physics/dist/bullet.js，见 docs/port/workstreams/physics.md）。
// 不依赖 cc / Node：Cocos 编译，也可被 esbuild 打包给 Node 测试（tools/test-physics.mjs）。
//
//   浏览器：先用普通 <script> 载入 bullet.js，再 `await PhysicsHost.create(window.createBulletPhysics)`
//   Node：  `await PhysicsHost.create(require('runtime/physics/dist/bullet.js'))`
//
// Lua 调 __host.phys*(...)；句柄是正整数（0 / nil = 失败），向量拆成独立数值参数，四元数 (x,y,z,w)。
// 坐标原样透传（Urho 左手 Y 轴向上）。
import type { Register } from './HostTypes'

/* eslint-disable @typescript-eslint/naming-convention */
interface BulletModule {
  HEAPF32: Float32Array
  HEAP32: Int32Array
  _malloc(n: number): number
  _free(p: number): void
  _phys_scratch(): number
  _phys_hits_ptr(): number
  _phys_world_new(): number
  _phys_world_free(w: number): void
  _phys_set_gravity(w: number, x: number, y: number, z: number): void
  _phys_step(w: number, dt: number): void
  _phys_stats(w: number): number
  _phys_mesh_begin(): number
  _phys_mesh_end(m: number, ptr: number, n: number): number
  _phys_mesh_free(m: number): void
  _phys_body_new(w: number, mass: number, layer: number, mask: number, kinematic: number): number
  _phys_body_free(b: number): void
  _phys_body_set_transform(b: number, px: number, py: number, pz: number, qx: number, qy: number, qz: number, qw: number): void
  _phys_body_get_transform(b: number): number
  _phys_body_set_layer_mask(b: number, layer: number, mask: number): void
  _phys_body_set_factors(b: number, lx: number, ly: number, lz: number, ax: number, ay: number, az: number): void
  _phys_body_clear_shapes(b: number): void
  _phys_body_add_box(b: number, sx: number, sy: number, sz: number, px: number, py: number, pz: number,
    qx: number, qy: number, qz: number, qw: number, margin: number): number
  _phys_body_add_sphere(b: number, r: number, px: number, py: number, pz: number, qx: number, qy: number, qz: number, qw: number): number
  _phys_body_add_capsule(b: number, r: number, h: number, px: number, py: number, pz: number,
    qx: number, qy: number, qz: number, qw: number): number
  _phys_body_add_cylinder(b: number, r: number, h: number, px: number, py: number, pz: number,
    qx: number, qy: number, qz: number, qw: number, margin: number): number
  _phys_body_add_trimesh(b: number, m: number, sx: number, sy: number, sz: number, px: number, py: number, pz: number,
    qx: number, qy: number, qz: number, qw: number, margin: number): number
  _phys_kcc_new(w: number, r: number, h: number, ox: number, oy: number, oz: number, layer: number, mask: number): number
  _phys_kcc_free(k: number): void
  _phys_kcc_set_params(k: number, gx: number, gy: number, gz: number, step: number, maxJump: number, jumpSpeed: number,
    fallSpeed: number, maxSlopeDeg: number, linDamp: number, angDamp: number): void
  _phys_kcc_set_layer_mask(k: number, layer: number, mask: number): void
  _phys_kcc_set_walk(k: number, x: number, y: number, z: number): void
  _phys_kcc_jump(k: number, x: number, y: number, z: number): void
  _phys_kcc_apply_impulse(k: number, x: number, y: number, z: number): void
  _phys_kcc_on_ground(k: number): number
  _phys_kcc_can_jump(k: number): number
  _phys_kcc_set_linear_velocity(k: number, x: number, y: number, z: number): void
  _phys_kcc_get_linear_velocity(k: number): number
  _phys_kcc_set_angular_velocity(k: number, x: number, y: number, z: number): void
  _phys_kcc_get_angular_velocity(k: number): number
  _phys_kcc_warp(k: number, x: number, y: number, z: number): void
  _phys_kcc_get_position(k: number): number
  _phys_raycast_single(w: number, ox: number, oy: number, oz: number, dx: number, dy: number, dz: number,
    maxDist: number, mask: number): number
  _phys_raycast_all(w: number, ox: number, oy: number, oz: number, dx: number, dy: number, dz: number,
    maxDist: number, mask: number): number
}

/** Urho3D CollisionShape 默认 margin */
const DEFAULT_MARGIN = 0.04
/** LuaVM 一次最多返回 32 个值 → 平铺的 9 元组最多 3 个 */
const MAX_FLAT_HITS = 3
const HIT_WORDS = 9

type Num = number | undefined | null

/** nil → 默认值（只用于非热路径的可选参数） */
function opt(v: Num, d: number): number { return v === undefined || v === null ? d : v }

/** 三角形累积缓冲（JS 侧，physMeshEnd 时一次性拷进 wasm） */
class TriBuffer {
  data = new Float32Array(9 * 256)
  n = 0
  push(a: number, b: number, c: number, d: number, e: number, f: number, g: number, h: number, i: number): void {
    let o = this.n * 9
    if (o + 9 > this.data.length) {
      const next = new Float32Array(this.data.length * 2)
      next.set(this.data)
      this.data = next
    }
    const t = this.data
    t[o++] = a; t[o++] = b; t[o++] = c; t[o++] = d; t[o++] = e; t[o++] = f; t[o++] = g; t[o++] = h; t[o] = i
    this.n++
  }
}

export class PhysicsHost {
  /** scratch 区在 HEAPF32 中的下标（静态数据，地址不变） */
  private readonly s: number
  private readonly building = new Map<number, TriBuffer>()
  private lastMid = 0
  private lastBuf: TriBuffer | null = null
  /** physRaycastAllN 的结果数（供 physRaycastHit 读取） */
  private hitCount = 0

  private constructor(readonly m: BulletModule) {
    this.s = m._phys_scratch() >> 2
  }

  /** factory = createBulletPhysics（浏览器 window.createBulletPhysics，Node require(bullet.js)） */
  static async create(factory: (opts?: object) => Promise<any>): Promise<PhysicsHost> {
    const m = (await factory({})) as BulletModule
    return new PhysicsHost(m)
  }

  /** 第 i 个（0 起）射线结果写进 out（9 个数），bid 为 0 表示未命中 */
  private hit(i: number, out: number[], o: number): void {
    const base = (this.m._phys_hits_ptr() >> 2) + i * HIT_WORDS
    const f = this.m.HEAPF32
    out[o] = this.m.HEAP32[base]
    for (let k = 1; k < HIT_WORDS; k++) out[o + k] = f[base + k]
  }

  register(reg: Register): void {
    const m = this.m
    const s = this.s
    const vec3 = (ok: number): number[] | undefined => {
      if (!ok) return undefined
      const f = m.HEAPF32
      return [f[s], f[s + 1], f[s + 2]]
    }
    const float = { floatResults: true }

    // ---- world ----
    reg('physWorldNew', () => m._phys_world_new())
    reg('physWorldFree', (w: number) => { m._phys_world_free(w) })
    reg('physSetGravity', (w: number, x: number, y: number, z: number) => { m._phys_set_gravity(w, x, y, z) })
    reg('physStep', (w: number, dt: number) => { m._phys_step(w, dt) })
    reg('physStats', (w: number) => {
      if (!m._phys_stats(w)) return undefined
      const f = m.HEAPF32
      return [f[s], f[s + 1]]
    })

    // ---- triangle meshes ----
    reg('physMeshBegin', () => {
      const mid = m._phys_mesh_begin()
      const buf = new TriBuffer()
      this.building.set(mid, buf)
      this.lastMid = mid
      this.lastBuf = buf
      return mid
    })
    reg('physMeshTri', (mid: number, x1: number, y1: number, z1: number, x2: number, y2: number, z2: number,
      x3: number, y3: number, z3: number) => {
      let b = this.lastBuf
      if (mid !== this.lastMid || !b) {
        b = this.building.get(mid) || null
        if (!b) throw new Error('physMeshTri: mesh ' + mid + ' is not being built')
        this.lastMid = mid
        this.lastBuf = b
      }
      b.push(x1, y1, z1, x2, y2, z2, x3, y3, z3)
    })
    reg('physMeshEnd', (mid: number) => {
      const b = this.building.get(mid)
      if (!b) return 0
      this.building.delete(mid)
      if (this.lastMid === mid) { this.lastMid = 0; this.lastBuf = null }
      const bytes = b.n * 36
      const ptr = bytes ? m._malloc(bytes) : 0
      if (bytes) m.HEAPF32.set(b.data.subarray(0, b.n * 9), ptr >> 2)
      const n = m._phys_mesh_end(mid, ptr, b.n)
      if (ptr) m._free(ptr)
      return n < 0 ? 0 : n
    })
    reg('physMeshFree', (mid: number) => {
      this.building.delete(mid)
      if (this.lastMid === mid) { this.lastMid = 0; this.lastBuf = null }
      m._phys_mesh_free(mid)
    })

    // ---- rigid bodies ----
    reg('physBodyNew', (w: number, mass: Num, layer: Num, mask: Num, kinematic: unknown) =>
      m._phys_body_new(w, opt(mass, 0), opt(layer, 1), opt(mask, 0xffff), kinematic ? 1 : 0))
    reg('physBodyFree', (b: number) => { m._phys_body_free(b) })
    reg('physBodySetTransform', (b: number, px: number, py: number, pz: number, qx: number, qy: number, qz: number, qw: number) => {
      m._phys_body_set_transform(b, px, py, pz, qx, qy, qz, qw)
    })
    reg('physBodyGetTransform', (b: number) => {
      if (!m._phys_body_get_transform(b)) return undefined
      const f = m.HEAPF32
      return [f[s], f[s + 1], f[s + 2], f[s + 3], f[s + 4], f[s + 5], f[s + 6]]
    }, float)
    reg('physBodySetLayerMask', (b: number, layer: number, mask: number) => { m._phys_body_set_layer_mask(b, layer, mask) })
    reg('physBodySetFactors', (b: number, lx: number, ly: number, lz: number, ax: number, ay: number, az: number) => {
      m._phys_body_set_factors(b, lx, ly, lz, ax, ay, az)
    })
    reg('physBodyClearShapes', (b: number) => { m._phys_body_clear_shapes(b) })
    reg('physBodyAddBox', (b: number, sx: number, sy: number, sz: number, px: number, py: number, pz: number,
      qx: number, qy: number, qz: number, qw: number, margin: Num) =>
      !!m._phys_body_add_box(b, sx, sy, sz, px, py, pz, qx, qy, qz, qw, opt(margin, DEFAULT_MARGIN)))
    reg('physBodyAddSphere', (b: number, r: number, px: number, py: number, pz: number, qx: number, qy: number, qz: number, qw: number) =>
      !!m._phys_body_add_sphere(b, r, px, py, pz, qx, qy, qz, qw))
    reg('physBodyAddCapsule', (b: number, r: number, h: number, px: number, py: number, pz: number,
      qx: number, qy: number, qz: number, qw: number) =>
      !!m._phys_body_add_capsule(b, r, h, px, py, pz, qx, qy, qz, qw))
    reg('physBodyAddCylinder', (b: number, r: number, h: number, px: number, py: number, pz: number,
      qx: number, qy: number, qz: number, qw: number, margin: Num) =>
      !!m._phys_body_add_cylinder(b, r, h, px, py, pz, qx, qy, qz, qw, opt(margin, DEFAULT_MARGIN)))
    reg('physBodyAddTriMesh', (b: number, mid: number, sx: number, sy: number, sz: number, px: number, py: number, pz: number,
      qx: number, qy: number, qz: number, qw: number, margin: Num) =>
      !!m._phys_body_add_trimesh(b, mid, sx, sy, sz, px, py, pz, qx, qy, qz, qw, opt(margin, DEFAULT_MARGIN)))

    // ---- kinematic character controller ----
    reg('physKccNew', (w: number, r: number, h: number, ox: number, oy: number, oz: number, layer: Num, mask: Num) =>
      m._phys_kcc_new(w, r, h, ox, oy, oz, opt(layer, 1), opt(mask, 0xffff)))
    reg('physKccFree', (k: number) => { m._phys_kcc_free(k) })
    reg('physKccSetParams', (k: number, gx: number, gy: number, gz: number, step: number, maxJump: number, jumpSpeed: number,
      fallSpeed: number, maxSlopeDeg: number, linDamp: number, angDamp: number) => {
      m._phys_kcc_set_params(k, gx, gy, gz, step, maxJump, jumpSpeed, fallSpeed, maxSlopeDeg, linDamp, angDamp)
    })
    reg('physKccSetLayerMask', (k: number, layer: number, mask: number) => { m._phys_kcc_set_layer_mask(k, layer, mask) })
    reg('physKccSetWalk', (k: number, x: number, y: number, z: number) => { m._phys_kcc_set_walk(k, x, y, z) })
    reg('physKccJump', (k: number, x: Num, y: Num, z: Num) => { m._phys_kcc_jump(k, opt(x, 0), opt(y, 0), opt(z, 0)) })
    reg('physKccApplyImpulse', (k: number, x: number, y: number, z: number) => { m._phys_kcc_apply_impulse(k, x, y, z) })
    reg('physKccOnGround', (k: number) => m._phys_kcc_on_ground(k) > 0)
    reg('physKccCanJump', (k: number) => m._phys_kcc_can_jump(k) > 0)
    reg('physKccSetLinearVelocity', (k: number, x: number, y: number, z: number) => { m._phys_kcc_set_linear_velocity(k, x, y, z) })
    reg('physKccGetLinearVelocity', (k: number) => vec3(m._phys_kcc_get_linear_velocity(k)), float)
    reg('physKccSetAngularVelocity', (k: number, x: number, y: number, z: number) => { m._phys_kcc_set_angular_velocity(k, x, y, z) })
    reg('physKccGetAngularVelocity', (k: number) => vec3(m._phys_kcc_get_angular_velocity(k)), float)
    reg('physKccWarp', (k: number, x: number, y: number, z: number) => { m._phys_kcc_warp(k, x, y, z) })
    reg('physKccGetPosition', (k: number) => vec3(m._phys_kcc_get_position(k)), float)

    // ---- ray casts (Urho PhysicsWorld::RaycastSingle / Raycast) ----
    reg('physRaycastSingle', (w: number, ox: number, oy: number, oz: number, dx: number, dy: number, dz: number,
      maxDist: number, mask: number) => {
      const bid = m._phys_raycast_single(w, ox, oy, oz, dx, dy, dz, maxDist, mask)
      if (!bid) return [0, 0, 0, 0, 0, 0, 0, Infinity, 0]
      const f = m.HEAPF32
      return [bid, f[s], f[s + 1], f[s + 2], f[s + 3], f[s + 4], f[s + 5], f[s + 6], f[s + 7]]
    }, float)
    reg('physRaycastAll', (w: number, ox: number, oy: number, oz: number, dx: number, dy: number, dz: number,
      maxDist: number, mask: number, maxResults: Num) => {
      const n = m._phys_raycast_all(w, ox, oy, oz, dx, dy, dz, maxDist, mask)
      this.hitCount = n
      const count = Math.min(n, opt(maxResults, MAX_FLAT_HITS), MAX_FLAT_HITS)
      const out: number[] = new Array(count * HIT_WORDS)
      for (let i = 0; i < count; i++) this.hit(i, out, i * HIT_WORDS)
      return out
    }, float)
    // 命中数超过 3 个时：physRaycastAllN 返回总数，physRaycastHit(i)（1 起）逐个取 9 元组
    reg('physRaycastAllN', (w: number, ox: number, oy: number, oz: number, dx: number, dy: number, dz: number,
      maxDist: number, mask: number) => {
      this.hitCount = m._phys_raycast_all(w, ox, oy, oz, dx, dy, dz, maxDist, mask)
      return this.hitCount
    })
    reg('physRaycastHit', (i: number) => {
      if (!(i >= 1 && i <= this.hitCount)) return undefined
      const out: number[] = new Array(HIT_WORDS)
      this.hit(i - 1, out, 0)
      return out
    }, float)
  }
}
