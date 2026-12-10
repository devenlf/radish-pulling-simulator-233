// Physics host tests (runtime/physics/dist/bullet.js + assets/scripts/host/PhysicsHost.ts):
//   (a) KCC settles on a triangle-mesh ground   (b) walk distance   (c) 0.3 m step / 1.0 m wall / ramps
//   (d) jump apex for gravity -14 and -9.81     (e) ray casts: ground hit, masks, KCC ghost never reported
//   (f) perf: 10k physStep with one KCC on a ~5000-triangle mesh, 1000 ray casts   (g) bullet.js size
//   plus handle / refcount / teardown checks and a dynamic-body sanity check.
//
//   node tools/test-physics.mjs [--skip-perf]          (needs: runtime/physics/build.sh)
import assert from 'node:assert/strict'
import { existsSync, readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { gzipSync } from 'node:zlib'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const require = createRequire(path.join(ROOT, 'package.json'))
const { build } = require('esbuild')
const DIST = path.join(ROOT, 'runtime/physics/dist/bullet.js')
const args = process.argv.slice(2)

const failures = []
const results = {}
async function section(name, fn) {
  try { await fn(); console.log('PASS ' + name) } catch (e) {
    failures.push(name)
    const lines = String(e && e.stack || e).split('\n').map(l => l.replace(/data:text\/javascript;base64,[A-Za-z0-9+/=]+/g, '<bundle>'))
    console.log('FAIL ' + name + '\n     ' + lines.slice(0, 10).join('\n     '))
  }
}
const info = msg => console.log('     ' + msg)
const near = (a, b, eps, msg = '') => assert.ok(Math.abs(a - b) <= eps, `${msg} expected ${b} ±${eps}, got ${a}`)
const f3 = v => v.toFixed(3)

if (!existsSync(DIST)) {
  console.log('FAIL runtime/physics/dist/bullet.js missing — run: runtime/physics/build.sh')
  process.exit(1)
}

// ---- load PhysicsHost.ts (esbuild) + bullet.js (require) and register into a fake `reg` ----
const out = await build({
  entryPoints: [path.join(ROOT, 'assets/scripts/host/PhysicsHost.ts')],
  bundle: true, format: 'esm', platform: 'neutral', target: ['chrome80', 'safari15'], write: false,
  logLevel: 'error',   // tsconfig.json extends Cocos' generated temp/ config (absent outside the editor)
})
const { PhysicsHost } = await import('data:text/javascript;base64,' + Buffer.from(out.outputFiles[0].contents).toString('base64'))
const factory = require(DIST)
const host = await PhysicsHost.create(factory)
const fns = new Map()
const fnOpts = new Map()
host.register((name, fn, opts) => { fns.set(name, fn); fnOpts.set(name, opts || {}) })
const H = new Proxy({}, { get: (_, name) => { const f = fns.get(name); if (!f) throw new Error('not registered: ' + String(name)); return f } })

// ---- scene helpers ------------------------------------------------------------------------
const DT = 1 / 60
const LAYER_STATIC = 1, MASK_ALL = 0xffff
const KCC_LAYER = 128, KCC_MASK = 1 | 16
// game capsule: CollisionShape:SetCapsule(0.7, 1.8, (0,0.86,0)) -> r 0.35, cylinder 1.1, offset (0,0.86,0)
const CAPSULE = { r: 0.35, h: 1.1, off: [0, 0.86, 0] }
const KCC_PARAMS = { g: -14, step: 0.35, maxJump: 2, jump: 6, fall: 55, slope: 45, linDamp: 0.2, angDamp: 0.2 }

/** grid of `cells`×`cells` quads of size `cell`, centred on the origin, height h(x,z) */
function gridMesh(cells, cell, h = () => 0) {
  const mid = H.physMeshBegin()
  const o = -cells * cell / 2
  for (let i = 0; i < cells; i++) {
    for (let j = 0; j < cells; j++) {
      const x0 = o + i * cell, x1 = x0 + cell, z0 = o + j * cell, z1 = z0 + cell
      const a = [x0, h(x0, z0), z0], b = [x1, h(x1, z0), z0], c = [x1, h(x1, z1), z1], d = [x0, h(x0, z1), z1]
      H.physMeshTri(mid, ...a, ...c, ...b)
      H.physMeshTri(mid, ...a, ...d, ...c)
    }
  }
  const n = H.physMeshEnd(mid)
  return { mid, n }
}
function staticBody(w, layer = LAYER_STATIC, mask = MASK_ALL) { return H.physBodyNew(w, 0, layer, mask, false) }
function box(w, cx, cy, cz, sx, sy, sz, q = [0, 0, 0, 1]) {
  const b = staticBody(w)
  H.physBodySetTransform(b, cx, cy, cz, ...q)
  assert.equal(H.physBodyAddBox(b, sx, sy, sz, 0, 0, 0, 0, 0, 0, 1, 0.04), true)
  return b
}
function kcc(w, p = KCC_PARAMS) {
  const k = H.physKccNew(w, CAPSULE.r, CAPSULE.h, ...CAPSULE.off, KCC_LAYER, KCC_MASK)
  assert.ok(k > 0)
  H.physKccSetParams(k, 0, p.g, 0, p.step, p.maxJump, p.jump, p.fall, p.slope, p.linDamp, p.angDamp)
  return k
}
const pos = k => H.physKccGetPosition(k)
function steps(w, n, perStep) { for (let i = 0; i < n; i++) { if (perStep) perStep(i); H.physStep(w, DT) } }
function settle(w, k, x, z) {
  H.physKccWarp(k, x, 0.25, z)
  H.physKccSetWalk(k, 0, 0, 0)
  steps(w, 60)
}

/** The test world: 40×40 m ground of 2 m quads, step / wall lane at z=5, ramps at z=-6 / z=-12 */
function makeWorld() {
  const w = H.physWorldNew()
  assert.ok(w > 0)
  const ground = gridMesh(20, 2)
  const gb = staticBody(w)
  H.physBodySetTransform(gb, 0, 0, 0, 0, 0, 0, 1)
  assert.equal(H.physBodyAddTriMesh(gb, ground.mid, 1, 1, 1, 0, 0, 0, 0, 0, 0, 1), true)
  const step = box(w, 3, 0.15, 5, 2, 0.3, 2)       // 0.3 m tall, x 2..4
  const wall = box(w, 9, 0.5, 5, 1, 1.0, 4)        // 1.0 m tall, x 8.5..9.5
  // ramps: one sloped quad each, starting at ground level at x=2
  const ramp = (deg, z) => {
    const len = 6, top = len * Math.tan(deg * Math.PI / 180)
    const mid = H.physMeshBegin()
    H.physMeshTri(mid, 2, 0, z - 1.5, 2 + len, top, z + 1.5, 2 + len, top, z - 1.5)
    H.physMeshTri(mid, 2, 0, z - 1.5, 2, 0, z + 1.5, 2 + len, top, z + 1.5)
    assert.equal(H.physMeshEnd(mid), 2)
    const b = staticBody(w)
    H.physBodySetTransform(b, 0, 0, 0, 0, 0, 0, 1)
    H.physBodyAddTriMesh(b, mid, 1, 1, 1, 0, 0, 0, 0, 0, 0, 1)
    return { b, mid, tan: Math.tan(deg * Math.PI / 180) }
  }
  const ramp30 = ramp(30, -6)
  const ramp60 = ramp(60, -12)
  return { w, gb, ground, step, wall, ramp30, ramp60 }
}

// =====================================================================================
await section('host registration (names, floatResults on vector/ray results)', async () => {
  const names = ['physWorldNew', 'physWorldFree', 'physSetGravity', 'physStep', 'physBodyNew', 'physBodyFree',
    'physBodySetTransform', 'physBodySetLayerMask', 'physBodyClearShapes', 'physBodyAddBox', 'physBodyAddSphere',
    'physBodyAddCapsule', 'physBodyAddCylinder', 'physBodyAddTriMesh', 'physMeshBegin', 'physMeshTri', 'physMeshEnd',
    'physMeshFree', 'physKccNew', 'physKccFree', 'physKccSetParams', 'physKccSetLayerMask', 'physKccSetWalk', 'physKccJump',
    'physKccApplyImpulse', 'physKccOnGround', 'physKccCanJump', 'physKccSetLinearVelocity', 'physKccGetLinearVelocity',
    'physKccSetAngularVelocity', 'physKccGetAngularVelocity', 'physKccWarp', 'physKccGetPosition', 'physRaycastSingle',
    'physRaycastAll', 'physStats']
  for (const n of names) assert.ok(fns.has(n), 'missing ' + n)
  for (const n of ['physKccGetPosition', 'physKccGetLinearVelocity', 'physRaycastSingle', 'physRaycastAll'])
    assert.equal(fnOpts.get(n).floatResults, true, n)
  info(`${fns.size} host functions registered (${[...fns.keys()].filter(n => !names.includes(n)).join(', ')} extra)`)
})

const S = makeWorld()
const K = kcc(S.w)

await section('(a) KCC settles on the ground (warp y=0.25)', async () => {
  assert.deepEqual(H.physStats(S.w), [6, 1])  // ground, step, wall, 2 ramps + ghost; 1 KCC
  assert.equal(S.ground.n, 800)
  H.physKccWarp(K, 0, 0.25, -1)
  let p = pos(K)
  near(p[1], 0.25, 1e-6, 'warp position')
  const ys = []
  steps(S.w, 60, () => ys.push(pos(K)[1]))
  p = pos(K)
  results.settleY = p[1]
  info(`feet y after 1 s: ${p[1].toFixed(4)} (frames to settle: ${ys.findIndex(y => Math.abs(y - p[1]) < 1e-4)})`)
  near(p[1], 0, 0.06, 'feet height')
  near(p[0], 0, 1e-4); near(p[2], -1, 1e-4)
  assert.equal(H.physKccOnGround(K), true)
  assert.equal(H.physKccCanJump(K), true)
  // the 0.04 above is Urho's CollisionShape margin on the btScaledBvhTriangleMeshShape (triangle margin
  // of convex sweeps / contacts); with margin 0 the feet rest on the triangles
  const w0 = H.physWorldNew()
  const g0 = gridMesh(4, 2)
  H.physBodyAddTriMesh(staticBody(w0), g0.mid, 1, 1, 1, 0, 0, 0, 0, 0, 0, 1, 0)
  const k0 = kcc(w0)
  settle(w0, k0, 0, 0)
  results.settleYMargin0 = pos(k0)[1]
  info(`same capsule on a margin-0 mesh: feet y ${pos(k0)[1].toFixed(4)}`)
  near(pos(k0)[1], 0, 0.01)
  H.physWorldFree(w0)
  H.physMeshFree(g0.mid)
})

await section('(b) walk 3.5 m/s for 2 s on flat ground', async () => {
  settle(S.w, K, -15, 0)
  const p0 = pos(K)
  steps(S.w, 120, () => H.physKccSetWalk(K, 3.5 / 60, 0, 0))
  const p1 = pos(K)
  const d = Math.hypot(p1[0] - p0[0], p1[2] - p0[2])
  results.walk = d
  info(`moved ${d.toFixed(4)} m (ideal 7; per-step damping (1-0.2)^(1/60) -> ${(7 * Math.pow(0.8, 1 / 60)).toFixed(4)}), y ${f3(p1[1])}`)
  near(d, 7, 0.1, 'walk distance')
  near(p1[1], results.settleY, 0.01, 'stays on the ground')
  assert.equal(H.physKccOnGround(K), true)
  // walk set once (not refreshed): damping compounds every step
  settle(S.w, K, -15, 0)
  const q0 = pos(K)
  H.physKccSetWalk(K, 3.5 / 60, 0, 0)
  steps(S.w, 120)
  const once = pos(K)[0] - q0[0]
  info(`walkDirection set once, 120 steps: ${once.toFixed(4)} m`)
  H.physKccSetWalk(K, 0, 0, 0)
})

await section('(c) climbs the 0.3 m step, blocked by the 1.0 m wall, ramps', async () => {
  settle(S.w, K, 0, 5)
  let maxOnStep = -1, xMax = -1e9
  steps(S.w, 240, () => {
    H.physKccSetWalk(K, 3.5 / 60, 0, 0)
    const p = pos(K)
    if (p[0] > 2.4 && p[0] < 3.6) maxOnStep = Math.max(maxOnStep, p[1])
    xMax = Math.max(xMax, p[0])
  })
  const p = pos(K)
  results.stepY = maxOnStep
  results.wallX = p[0]
  info(`on step: feet y ${maxOnStep.toFixed(3)}; after 4 s at the wall: x ${p[0].toFixed(3)} (wall face 8.5, radius 0.35), y ${f3(p[1])}`)
  near(maxOnStep, 0.3, 0.07, 'standing on the step')
  assert.ok(p[0] < 8.5 - 0.3 && p[0] > 7.9, 'stopped by the wall, x=' + p[0])
  assert.ok(xMax < 8.5 - 0.3, 'never passed the wall')
  near(p[1], results.settleY, 0.02, 'back on the ground before the wall')
  // 30° ramp (walkable with maxSlope 45)
  settle(S.w, K, 0, -6)
  steps(S.w, 90, () => H.physKccSetWalk(K, 3.5 / 60, 0, 0))
  const r = pos(K)
  const expected = (r[0] - 2) * S.ramp30.tan
  results.ramp30 = [r[0], r[1]]
  info(`30° ramp after 1.5 s: x ${f3(r[0])} y ${f3(r[1])} (surface under feet ≈ ${f3(expected)})`)
  assert.ok(r[1] > 1.0, 'climbed the 30° ramp')
  near(r[1], expected, 0.15, 'feet follow the 30° ramp surface')
  // 60° ramp (steeper than maxSlope): reported only (2.86.1 KCC slides along steep surfaces)
  settle(S.w, K, 0, -12)
  steps(S.w, 90, () => H.physKccSetWalk(K, 3.5 / 60, 0, 0))
  const s = pos(K)
  results.ramp60 = [s[0], s[1]]
  info(`60° ramp after 1.5 s: x ${f3(s[0])} y ${f3(s[1])} (onGround ${H.physKccOnGround(K)})`)
  H.physKccSetWalk(K, 0, 0, 0)
})

await section('(d) jump apex for gravity -14 and -9.81', async () => {
  for (const g of [-14, -9.81]) {
    H.physKccSetParams(K, 0, g, 0, KCC_PARAMS.step, KCC_PARAMS.maxJump, KCC_PARAMS.jump, KCC_PARAMS.fall,
      KCC_PARAMS.slope, KCC_PARAMS.linDamp, KCC_PARAMS.angDamp)
    settle(S.w, K, -10, 10)
    const y0 = pos(K)[1]
    assert.equal(H.physKccCanJump(K), true)
    H.physKccJump(K, 0, 0, 0)
    assert.equal(H.physKccOnGround(K), false)
    const v = H.physKccGetLinearVelocity(K)
    near(v[1], 6, 1e-5, 'jump velocity')
    let apex = y0, frames = 0, apexFrame = 0, landed = -1
    for (let i = 0; i < 180 && landed < 0; i++) {
      H.physStep(S.w, DT)
      const y = pos(K)[1]
      frames++
      if (y > apex) { apex = y; apexFrame = frames }
      if (i > 2 && H.physKccOnGround(K)) landed = frames
    }
    const h = apex - y0
    results['apex' + g] = h
    info(`g=${g}: apex +${h.toFixed(4)} m at frame ${apexFrame}, landed frame ${landed}, ideal v²/2g = ${(36 / (2 * -g)).toFixed(4)}`)
    assert.ok(landed > 0, 'lands again')
    near(pos(K)[1], y0, 0.01, 'lands at the same height')
  }
  H.physKccSetParams(K, 0, KCC_PARAMS.g, 0, KCC_PARAMS.step, KCC_PARAMS.maxJump, KCC_PARAMS.jump, KCC_PARAMS.fall,
    KCC_PARAMS.slope, KCC_PARAMS.linDamp, KCC_PARAMS.angDamp)
  assert.ok(results['apex-14'] > 1.0 && results['apex-14'] < 1.3)
  assert.ok(results['apex-9.81'] > results['apex-14'])
})

await section('KCC velocity / impulse / angular velocity / layer-mask accessors', async () => {
  settle(S.w, K, -10, -16)
  H.physKccSetLinearVelocity(K, 0.1, 0, 0)
  assert.deepEqual(H.physKccGetLinearVelocity(K).map(v => +v.toFixed(5)), [0.1, 0, 0])
  H.physKccSetLinearVelocity(K, 0, 0, 0)
  H.physKccSetAngularVelocity(K, 0, 1.5, 0)
  assert.deepEqual(H.physKccGetAngularVelocity(K), [0, 1.5, 0])
  H.physKccSetAngularVelocity(K, 0, 0, 0)
  H.physKccApplyImpulse(K, 0, 4, 0)  // = jump(v): vertical speed 4
  near(H.physKccGetLinearVelocity(K)[1], 4, 1e-5)
  steps(S.w, 90)
  assert.equal(H.physKccOnGround(K), true)
  // mask without the ground layer: falls through the floor
  H.physKccSetLayerMask(K, KCC_LAYER, 16)
  steps(S.w, 30)
  assert.ok(pos(K)[1] < -0.5, 'falls through when the ground layer is masked out')
  H.physKccSetLayerMask(K, KCC_LAYER, KCC_MASK)
  settle(S.w, K, -10, -16)
  near(pos(K)[1], results.settleY, 0.01)
  assert.equal(H.physKccGetPosition(999), undefined)
  assert.equal(H.physKccOnGround(999), false)
})

await section('(e) ray casts: ground hit, masks, KCC ghost never reported', async () => {
  let r = H.physRaycastSingle(S.w, -7, 16, -3, 0, -1, 0, 40, LAYER_STATIC)
  info(`down from y=16: ${JSON.stringify(r.map(v => +v.toFixed(5)))}`)
  assert.equal(r[0], S.gb, 'ground body id')
  near(r[2], 0, 1e-5, 'hit y'); near(r[1], -7, 1e-5); near(r[3], -3, 1e-5)
  near(r[4], 0, 1e-6); near(r[5], 1, 1e-6); near(r[6], 0, 1e-6)
  near(r[7], 16, 1e-4, 'distance'); near(r[8], 16 / 40, 1e-6, 'hit fraction')
  // unnormalized direction is normalized like Urho's Ray
  r = H.physRaycastSingle(S.w, -7, 16, -3, 0, -5, 0, 40, LAYER_STATIC)
  near(r[7], 16, 1e-4, 'unnormalized dir')
  // mask 2 -> nothing; miss format
  r = H.physRaycastSingle(S.w, -7, 16, -3, 0, -1, 0, 40, 2)
  assert.deepEqual(r, [0, 0, 0, 0, 0, 0, 0, Infinity, 0])
  // too short
  assert.equal(H.physRaycastSingle(S.w, -7, 16, -3, 0, -1, 0, 15.9, LAYER_STATIC)[0], 0)
  // step box top
  r = H.physRaycastSingle(S.w, 3, 16, 5, 0, -1, 0, 40, MASK_ALL)
  assert.equal(r[0], S.step); near(r[2], 0.3, 1e-5)
  // through the character (KCC ghost on layer 128), every mask bit set
  settle(S.w, K, -12, 12)
  const p = pos(K)
  r = H.physRaycastSingle(S.w, p[0], 16, p[2], 0, -1, 0, 40, 0xffff)
  assert.equal(r[0], S.gb, 'vertical ray through the KCC hits the ground, not the ghost')
  r = H.physRaycastSingle(S.w, p[0] - 5, p[1] + 1, p[2], 1, 0, 0, 10, -1)
  assert.equal(r[0], 0, 'horizontal ray through the capsule hits nothing')
  r = H.physRaycastSingle(S.w, p[0] - 5, p[1] + 1, p[2], 1, 0, 0, 10, 128)
  assert.equal(r[0], 0, 'mask = KCC layer only')
  // all hits, sorted
  // (3.3, 4.6) is off the quad diagonals: one ground triangle (on a shared edge AllHits reports both)
  const all = H.physRaycastAll(S.w, 3.3, 16, 4.6, 0, -1, 0, 40, MASK_ALL, 3)
  assert.equal(all.length, 18)
  assert.equal(all[0], S.step); assert.equal(all[9], S.gb)
  assert.ok(all[7] < all[16])
  info(`raycastAll through the step: ${all.length / 9} hits, distances ${f3(all[7])} / ${f3(all[16])}`)
  assert.equal(H.physRaycastAllN(S.w, 3.3, 16, 4.6, 0, -1, 0, 40, MASK_ALL), 2)
  assert.deepEqual(H.physRaycastHit(2), all.slice(9, 18))
  assert.equal(H.physRaycastHit(3), undefined)
  // re-filtered body: step moved to layer 2
  H.physBodySetLayerMask(S.step, 2, MASK_ALL)
  assert.equal(H.physRaycastSingle(S.w, 3, 16, 5, 0, -1, 0, 40, LAYER_STATIC)[0], S.gb)
  assert.equal(H.physRaycastSingle(S.w, 3, 16, 5, 0, -1, 0, 40, 2)[0], S.step)
  H.physBodySetLayerMask(S.step, LAYER_STATIC, MASK_ALL)
})

await section('bodies: transforms, compound offsets, shapes, clear, dynamic sphere', async () => {
  const w = S.w
  // box with a local offset: Urho uses the child directly (shifted by the centre of mass)
  const b = staticBody(w)
  H.physBodySetTransform(b, 15, 0, 15, 0, 0, 0, 1)
  H.physBodyAddBox(b, 1, 1, 1, 0, 2, 0, 0, 0, 0, 1)
  let r = H.physRaycastSingle(S.w, 15, 16, 15, 0, -1, 0, 40, MASK_ALL)
  assert.equal(r[0], b); near(r[2], 2.5, 1e-5, 'offset box top')
  // second shape (compound) + rotation of the body by 90° about Z
  H.physBodyAddSphere(b, 0.5, 0, 4, 0, 0, 0, 0, 1)
  r = H.physRaycastSingle(S.w, 15, 16, 15, 0, -1, 0, 40, MASK_ALL)
  near(r[2], 4.5, 1e-4, 'sphere top')
  const s = Math.SQRT1_2
  H.physBodySetTransform(b, 15, 0, 15, 0, 0, s, s)   // +90° about Z: local +Y -> world -X
  r = H.physRaycastSingle(S.w, 10, 0, 15, 1, 0, 0, 40, MASK_ALL)
  assert.equal(r[0], b); near(r[1], 15 - 4.5, 1e-4, 'rotated compound')
  H.physBodyClearShapes(b)
  assert.equal(H.physRaycastSingle(S.w, 10, 0, 15, 1, 0, 0, 40, MASK_ALL)[0], 0, 'cleared')
  H.physBodyAddCapsule(b, 0.5, 1, 0, 0, 0, 0, 0, 0, 1)
  H.physBodySetTransform(b, 15, 3, 15, 0, 0, 0, 1)
  r = H.physRaycastSingle(S.w, 15, 16, 15, 0, -1, 0, 40, MASK_ALL)
  near(r[2], 4, 1e-4, 'capsule top (3 + 0.5 + 0.5)')
  H.physBodyClearShapes(b)
  H.physBodyAddCylinder(b, 0.5, 2, 0, 0, 0, 0, 0, 0, 1)
  r = H.physRaycastSingle(S.w, 15, 16, 15, 0, -1, 0, 40, MASK_ALL)
  near(r[2], 4, 1e-4, 'cylinder top (3 + 1)')
  H.physBodyFree(b)
  assert.equal(H.physRaycastSingle(S.w, 15, 16, 15, 0, -1, 0, 40, MASK_ALL)[0], S.gb)
  // dynamic sphere falls onto the mesh and rests at y = radius
  const d = H.physBodyNew(w, 1, 4, MASK_ALL, false)
  H.physBodySetTransform(d, 16, 3, -16, 0, 0, 0, 1)
  H.physBodyAddSphere(d, 0.5, 0, 0, 0, 0, 0, 0, 1)
  steps(w, 180)
  const t = H.physBodyGetTransform(d)
  info(`dynamic sphere (r 0.5) after 3 s: y ${t[1].toFixed(4)}`)
  near(t[1], 0.5, 0.05, 'sphere rests on the ground')
  H.physBodyFree(d)
  assert.deepEqual(H.physStats(S.w), [6, 1])
})

await section('meshes: ref-counted free, teardown', async () => {
  const w = H.physWorldNew()
  const m = gridMesh(2, 1)
  assert.equal(m.n, 8)
  const b1 = staticBody(w), b2 = staticBody(w)
  H.physBodyAddTriMesh(b1, m.mid, 1, 1, 1, 0, 0, 0, 0, 0, 0, 1)
  H.physBodyAddTriMesh(b2, m.mid, 2, 1, 2, 0, 1, 0, 0, 0, 0, 1)   // scaled + offset
  H.physMeshFree(m.mid)   // still referenced: deferred
  assert.equal(H.physBodyAddTriMesh(staticBody(w), m.mid, 1, 1, 1, 0, 0, 0, 0, 0, 0, 1), false, 'freed mesh refuses new bodies')
  let r = H.physRaycastSingle(w, 1.5, 5, 1.5, 0, -1, 0, 10, MASK_ALL)
  assert.equal(r[0], b2); near(r[2], 1, 1e-5)
  H.physBodyFree(b2)
  r = H.physRaycastSingle(w, 0.5, 5, 0.5, 0, -1, 0, 10, MASK_ALL)
  assert.equal(r[0], b1, 'mesh alive while b1 uses it')
  H.physBodyFree(b1)
  const k = kcc(w)
  assert.deepEqual(H.physStats(w), [2, 1])
  H.physWorldFree(w)   // frees remaining bodies + KCC
  assert.equal(H.physStats(w), undefined)
  assert.equal(H.physKccGetPosition(k), undefined)
  assert.equal(H.physMeshEnd(12345), 0)
  // empty mesh
  const e = H.physMeshBegin()
  assert.equal(H.physMeshEnd(e), 0)
  H.physMeshFree(e)
})

await section('memory growth: several worlds alive, views refreshed', async () => {
  const heap0 = host.m.HEAPF32.buffer.byteLength
  const ws = []
  for (let i = 0; i < 6; i++) {
    const w = H.physWorldNew()
    const g = gridMesh(30, 1)
    H.physBodyAddTriMesh(staticBody(w), g.mid, 1, 1, 1, 0, 0, 0, 0, 0, 0, 1)
    H.physMeshFree(g.mid)   // deferred until the body goes away
    ws.push(w)
  }
  const heap1 = host.m.HEAPF32.buffer.byteLength
  info(`heap ${heap0 >> 20} MiB -> ${heap1 >> 20} MiB with ${ws.length + 1} worlds`)
  assert.ok(heap1 > heap0, 'memory grew')
  for (const w of ws) {
    const r = H.physRaycastSingle(w, 0.3, 5, 0.6, 0, -1, 0, 10, 1)
    assert.ok(r[0] > 0); near(r[2], 0, 1e-6)
  }
  near(H.physRaycastSingle(S.w, -7, 16, -3, 0, -1, 0, 40, 1)[7], 16, 1e-4)
  near(pos(K)[1], results.settleY, 0.01)
  for (const w of ws) H.physWorldFree(w)
})

if (!args.includes('--skip-perf')) {
  await section('(f) perf: 10k physStep with one KCC on ~5000 triangles; 1000 ray casts', async () => {
    const w = H.physWorldNew()
    const hgt = (x, z) => 0.3 * Math.sin(x * 0.35) * Math.cos(z * 0.27)
    const t0 = performance.now()
    const terrain = gridMesh(50, 1, hgt)
    const tMesh = performance.now() - t0
    assert.equal(terrain.n, 5000)
    const gb = staticBody(w)
    H.physBodyAddTriMesh(gb, terrain.mid, 1, 1, 1, 0, 0, 0, 0, 0, 0, 1)
    // the KCC walks a circle of radius R around (0, R): 3.5 m/s, turning ω = 3.5/R; 0.3 m steps on the path
    const RAD = 8, OMEGA = 3.5 / RAD
    for (let i = 0; i < 6; i++) {
      const a = i * Math.PI / 3 + 0.3
      box(w, RAD * Math.sin(a), 0.15 + hgt(RAD * Math.sin(a), RAD - RAD * Math.cos(a)), RAD - RAD * Math.cos(a), 0.8, 0.3, 0.8)
    }
    // plus 1.0 m walls off the path (broadphase load)
    for (let i = 0; i < 20; i++) box(w, -20 + i * 2, 0.5, (i % 2 ? 1 : -1) * 20, 1, 1, 1)
    const k = kcc(w)
    H.physKccWarp(k, 0, 0.5, 0)
    // warm-up
    for (let i = 0; i < 300; i++) H.physStep(w, DT)
    const N = 10000
    let t = performance.now()
    let minY = 1e9, maxY = -1e9, maxR = 0
    for (let i = 0; i < N; i++) {
      const a = i * OMEGA * DT
      H.physKccSetWalk(k, Math.cos(a) * 3.5 / 60, 0, Math.sin(a) * 3.5 / 60)
      H.physStep(w, DT)
    }
    const msStep = (performance.now() - t) / N
    const p = pos(k)
    // same circle again from the start, sampling the path (not timed)
    H.physKccWarp(k, 0, 0.5, 0)
    for (let i = 0; i < 30; i++) H.physStep(w, DT)
    for (let i = 0; i < 1200; i++) {
      const a = i * OMEGA * DT
      H.physKccSetWalk(k, Math.cos(a) * 3.5 / 60, 0, Math.sin(a) * 3.5 / 60)
      H.physStep(w, DT)
      const q = pos(k)
      minY = Math.min(minY, q[1]); maxY = Math.max(maxY, q[1]); maxR = Math.max(maxR, Math.hypot(q[0], q[2]))
    }
    // pure physStep (character standing)
    H.physKccSetWalk(k, 0, 0, 0)
    t = performance.now()
    for (let i = 0; i < N; i++) H.physStep(w, DT)
    const msIdle = (performance.now() - t) / N
    // ray casts
    let seed = 1
    const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648
    const R = 1000
    let hits = 0
    for (let i = 0; i < 200; i++) H.physRaycastSingle(w, rnd() * 40 - 20, 16, rnd() * 40 - 20, 0, -1, 0, 40, 1)
    t = performance.now()
    for (let i = 0; i < R; i++) {
      const r = H.physRaycastSingle(w, rnd() * 48 - 24, 16, rnd() * 48 - 24, 0, -1, 0, 40, 1)
      if (r[0]) hits++
    }
    const usRay = (performance.now() - t) * 1000 / R
    t = performance.now()
    for (let i = 0; i < R; i++) {
      const a = rnd() * Math.PI * 2
      H.physRaycastSingle(w, 0, 1.2, 0, Math.cos(a), -0.05, Math.sin(a), 30, 1)
    }
    const usRayH = (performance.now() - t) * 1000 / R
    results.perf = { msStep, msIdle, usRay, usRayH, tMesh }
    info(`mesh build (5000 tris incl. 5000 physMeshTri calls, BVH, internal-edge info): ${tMesh.toFixed(1)} ms`)
    info(`physStep walking KCC: ${msStep.toFixed(4)} ms/step; standing: ${msIdle.toFixed(4)} ms/step (KCC at ${p.map(f3).join(', ')}; path y ${f3(minY)}..${f3(maxY)}, max |xz| ${f3(maxR)})`)
    info(`physRaycastSingle down: ${usRay.toFixed(2)} µs/ray (${hits}/${R} hit); near-horizontal 30 m: ${usRayH.toFixed(2)} µs/ray`)
    assert.ok(hits > 900)
    assert.ok(minY > -0.5 && maxY < 1.2 && maxR < 2 * RAD + 1, 'KCC stayed on the terrain, climbing the 0.3 m steps')
    assert.ok(msStep < 1, 'physStep under 1 ms')
    H.physWorldFree(w)
    H.physMeshFree(terrain.mid)
  })
}

await section('(g) bullet.js size', async () => {
  const buf = readFileSync(DIST)
  const gz = gzipSync(buf, { level: 9 }).length
  results.size = [buf.length, gz]
  info(`bullet.js ${buf.length} B (${(buf.length / 1024).toFixed(1)} KiB), gzip -9 ${gz} B (${(gz / 1024).toFixed(1)} KiB)`)
})

console.log('RESULTS ' + JSON.stringify(results, (k, v) => typeof v === 'number' ? +v.toFixed(4) : v))
console.log(failures.length ? `FAILED ${failures.length}: ${failures.join('; ')}` : 'ALL PASS')
process.exit(failures.length ? 1 : 0)
