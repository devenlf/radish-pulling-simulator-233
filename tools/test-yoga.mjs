// Yoga host tests (runtime/yoga/dist/fish-yoga.js + assets/scripts/host/yoga + runtime/shim/yoga.lua):
//   (a) the browser bundle: wasm feature scan (Chrome 80 / Safari 15 floor), IIFE global, load()
//   (b) YogaHost: layouts (row/column/percent/auto margins/gap/min-max/absolute/wrap/aspect/display),
//       keyword mapping, tree bookkeeping and the guards that keep yoga asserts from aborting the wasm
//   (c) yoga.lua inside the wasm Lua VM: enums, wrappers, every YG* name urhox-libs uses
//   (d) perf: building / laying out / reading a UI-sized tree through the Lua bridge
//
//   node tools/test-yoga.mjs [--skip-perf]          (needs: node runtime/yoga/build.mjs)
import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { extractWasmFromJs, report, ALLOWED } from '../runtime/yoga/wasm-features.mjs'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const require = createRequire(path.join(ROOT, 'package.json'))
const { build, transform } = require('esbuild')
const BUNDLE = path.join(ROOT, 'runtime/yoga/dist/fish-yoga.js')
const args = process.argv.slice(2)

async function load(entryCode) {
  const out = await build({
    stdin: { contents: entryCode, resolveDir: ROOT, loader: 'ts' },
    bundle: true, format: 'esm', platform: 'neutral', target: ['chrome80', 'safari15'], write: false,
  })
  return import('data:text/javascript;base64,' + Buffer.from(out.outputFiles[0].contents).toString('base64'))
}

const failures = []
async function section(name, fn) {
  try { await fn(); console.log('PASS ' + name) } catch (e) {
    failures.push(name)
    const lines = String(e && e.stack || e).split('\n').map((l) => l.replace(/data:text\/javascript;base64,[A-Za-z0-9+/=]+/g, '<bundle>'))
    console.log('FAIL ' + name + '\n     ' + lines.slice(0, 12).join('\n     ') + (e && e.luaTraceback ? '\n     ' + e.luaTraceback : ''))
  }
}
const near = (a, b, eps = 1e-3, msg = '') => assert.ok(Math.abs(a - b) <= eps, `${msg} expected ${b}, got ${a}`)

if (!existsSync(BUNDLE)) {
  console.log('FAIL runtime/yoga/dist/fish-yoga.js missing — run: node runtime/yoga/build.mjs')
  process.exit(1)
}
const bundleSrc = readFileSync(BUNDLE, 'utf8')

// =====================================================================================
await section('bundle: IIFE for chrome80/safari15, wasm features, window.FishYoga', async () => {
  const wasm = extractWasmFromJs(bundleSrc)
  assert.ok(wasm && wasm.length > 10000, 'embedded wasm found')
  const r = report(wasm)
  console.log(`     wasm ${wasm.length} B: ${r.used.join(', ') || 'MVP only'} (allowed: ${[...ALLOWED].join(', ')})`)
  assert.ok(r.ok, 'not allowed: ' + r.bad.join(', '))
  assert.ok(!/\bimport\.meta\b/.test(bundleSrc), 'no import.meta')
  assert.ok(!/^\s*(import|export)\s/m.test(bundleSrc), 'no ESM syntax')
  // parses as a classic script at the target (esbuild would reject syntax above chrome80)
  await transform(bundleSrc, { loader: 'js', format: 'iife', target: ['chrome80', 'safari15'] })
  delete globalThis.FishYoga
  require(BUNDLE)
  assert.equal(typeof globalThis.FishYoga, 'object')
  assert.equal(globalThis.FishYoga.version, '3.2.1')
  const [a, b] = await Promise.all([globalThis.FishYoga.load(), globalThis.FishYoga.load()])
  assert.equal(a, b, 'load() is cached')
  assert.equal(typeof a.Node.createWithConfig, 'function')
})

await section('wasm-features scanner self-test (hand-built modules)', async () => {
  const HDR = [0x00, 0x61, 0x73, 0x6d, 1, 0, 0, 0]
  const leb = (n) => { const o = []; do { let b = n & 0x7f; n >>>= 7; if (n) b |= 0x80; o.push(b) } while (n); return o }
  const sec = (id, body) => [id, ...leb(body.length), ...body]
  const mem = sec(5, [1, 0, 1])
  const payload = new Array(200).fill(7) // 2-byte LEB size: catches size-skip misalignment
  const active = [0, 0x41, 0, 0x0b, ...leb(200), ...payload]
  const passive = [1, ...leb(200), ...payload]
  const feats = (bytes) => report(Uint8Array.from(bytes)).used.sort().join(',')
  assert.equal(feats([...HDR, ...mem, ...sec(11, [3, ...active, ...active, ...active])]), '', 'active segments are MVP')
  assert.equal(feats([...HDR, ...mem, ...sec(11, [2, ...active, ...passive])]), 'bulk-memory')
  const type0 = sec(1, [1, 0x60, 0, 0]), func0 = sec(3, [1, 0])
  const body = (ops) => { const b = [0, ...ops, 0x0b]; return sec(10, [1, ...leb(b.length), ...b]) }
  assert.equal(feats([...HDR, ...type0, ...func0, ...body([0x41, 1, 0xc0, 0x1a])]), 'sign-ext')
  assert.ok(feats([...HDR, ...type0, ...func0, ...body([0xfd, 0x0c, ...new Array(16).fill(0), 0x1a])]).includes('simd'))
  assert.ok(feats([...HDR, ...type0, ...func0, ...body([0x06, 0x40, 0x0b])]).includes('exceptions'), 'try block')
  const i64type = sec(1, [1, 0x60, 1, 0x7e, 0]), exp = sec(7, [1, 1, 0x66, 0, 0])
  const r = report(Uint8Array.from([...HDR, ...i64type, ...func0, ...exp, ...body([])]))
  assert.equal(r.ok, false, 'i64 in an export signature needs BigInt integration: ' + r.used.join(','))
})

const { YogaHost } = await load(`export { YogaHost } from './assets/scripts/host/yoga/index'`)
const logs = []
const newHost = () => YogaHost.create(undefined, (m) => logs.push(m))

// enum values (yoga-layout 3.2 / YGEnums.h)
const E = {
  LEFT: 0, TOP: 1, RIGHT: 2, BOTTOM: 3, START: 4, END: 5, HORIZONTAL: 6, VERTICAL: 7, ALL: 8,
  COLUMN: 0, ROW: 2, J_CENTER: 1, J_SPACE_BETWEEN: 3, A_CENTER: 2, A_FLEX_END: 3, A_STRETCH: 4,
  ABSOLUTE: 2, WRAP: 1, DISPLAY_NONE: 1, GUTTER_ALL: 2, GUTTER_COLUMN: 0, LTR: 1, RTL: 2,
}

await section('YogaHost: flex layouts (row, column, padding, gap, percent, auto margins, min/max, absolute, wrap)', async () => {
  const y = await newHost()
  const { fns: f } = y.hostFunctions()
  const rect = (n) => f.yg_layoutRect(n)

  // row with padding + gap, flexGrow children
  const root = f.yg_nodeNew()
  f.yg_setFlexDirection(root, E.ROW)
  f.yg_setWidth(root, 320); f.yg_setHeight(root, 100)
  f.yg_setPadding(root, E.ALL, 10)
  f.yg_setGap(root, E.GUTTER_ALL, 5)
  const kids = [0, 1, 2].map((i) => { const c = f.yg_nodeNew(); f.yg_setFlexGrow(c, 1); f.yg_insertChild(root, c, i); return c })
  f.yg_calculateLayout(root, NaN, NaN, E.LTR)
  // default point scale factor 1 → yoga rounds edges to whole points
  near(f.yg_layoutWidth(kids[0]), (300 - 10) / 3, 0.5, 'grow width')
  near(f.yg_layoutLeft(kids[1]), 10 + (300 - 10) / 3 + 5, 0.5, 'gap')
  near(f.yg_layoutLeft(kids[2]) + f.yg_layoutWidth(kids[2]), 310, 1e-6, 'last edge')
  near(f.yg_layoutHeight(kids[2]), 80, 1e-3, 'stretch')
  near(f.yg_layoutPadding(root, E.LEFT), 10)
  assert.equal(f.yg_getChildCount(root), 3)
  assert.equal(f.yg_getChild(root, 1), kids[1])
  assert.equal(f.yg_getChild(root, 9), 0)
  assert.equal(f.yg_getParent(kids[2]), root)

  // column + justify/align center, percent sizes, auto margin
  const col = f.yg_nodeNew()
  f.yg_setWidth(col, 400); f.yg_setHeight(col, 600)
  f.yg_setJustifyContent(col, E.J_CENTER); f.yg_setAlignItems(col, E.A_CENTER)
  const a = f.yg_nodeNew(); f.yg_setWidthPercent(a, 50); f.yg_setHeightPercent(a, 10); f.yg_insertChild(col, a, 0)
  const b = f.yg_nodeNew(); f.yg_setWidth(b, 100); f.yg_setHeight(b, 40); f.yg_setMarginAuto(b, E.LEFT); f.yg_setAlignSelf(b, E.A_STRETCH)
  f.yg_insertChild(col, b, 1)
  f.yg_calculateLayout(col, NaN, NaN, E.LTR)
  assert.deepEqual(rect(a), [100, (600 - 100) / 2, 200, 60])
  assert.deepEqual(rect(b), [300, (600 - 100) / 2 + 60, 100, 40], 'margin-left auto pushes to the right')

  // min/max clamp, aspect ratio, absolute with percent position, display none
  const box = f.yg_nodeNew()
  f.yg_setWidth(box, 200); f.yg_setHeight(box, 200); f.yg_setFlexDirection(box, E.ROW)
  const g = f.yg_nodeNew(); f.yg_setFlexGrow(g, 1); f.yg_setMaxWidth(g, 50); f.yg_setMinHeight(g, 30); f.yg_setAlignSelf(g, 1)
  const ar = f.yg_nodeNew(); f.yg_setWidth(ar, 40); f.yg_setAspectRatio(ar, 2); f.yg_setAlignSelf(ar, 1)
  const abs = f.yg_nodeNew(); f.yg_setPositionType(abs, E.ABSOLUTE); f.yg_setPositionPercent(abs, E.LEFT, 25); f.yg_setPosition(abs, E.BOTTOM, 10)
  f.yg_setWidth(abs, 20); f.yg_setHeight(abs, 20)
  const hidden = f.yg_nodeNew(); f.yg_setWidth(hidden, 70); f.yg_setDisplay(hidden, E.DISPLAY_NONE)
  for (const [i, n] of [g, ar, abs, hidden].entries()) f.yg_insertChild(box, n, i)
  f.yg_calculateLayout(box, NaN, NaN, E.LTR)
  assert.deepEqual(rect(g), [0, 0, 50, 30], 'maxWidth / minHeight')
  assert.deepEqual(rect(ar), [50, 0, 40, 20], 'aspect ratio = w/h')
  assert.deepEqual(rect(abs), [50, 170, 20, 20], 'absolute left 25% / bottom 10')
  assert.deepEqual(rect(hidden), [0, 0, 0, 0], 'display none')

  // wrap
  const wr = f.yg_nodeNew(); f.yg_setFlexDirection(wr, E.ROW); f.yg_setFlexWrap(wr, E.WRAP); f.yg_setWidth(wr, 100)
  f.yg_setGap(wr, E.GUTTER_ALL, 4)
  const cells = [0, 1, 2].map((i) => { const c = f.yg_nodeNew(); f.yg_setWidth(c, 45); f.yg_setHeight(c, 10); f.yg_insertChild(wr, c, i); return c })
  f.yg_calculateLayout(wr, NaN, NaN, E.LTR)
  assert.deepEqual(cells.map(rect), [[0, 0, 45, 10], [49, 0, 45, 10], [0, 14, 45, 10]])
  near(f.yg_layoutHeight(wr), 24)

  // RTL + layout right/bottom, border
  const rtl = f.yg_nodeNew(); f.yg_setFlexDirection(rtl, E.ROW); f.yg_setWidth(rtl, 100); f.yg_setHeight(rtl, 50); f.yg_setBorder(rtl, E.ALL, 2)
  const r1 = f.yg_nodeNew(); f.yg_setWidth(r1, 30); f.yg_setMargin(r1, E.START, 5); f.yg_insertChild(rtl, r1, 0)
  f.yg_calculateLayout(rtl, NaN, NaN, E.RTL)
  assert.deepEqual(rect(r1), [100 - 2 - 5 - 30, 2, 30, 46])
  near(f.yg_layoutMargin(r1, E.RIGHT), 5, 1e-6, 'start margin resolves to right in RTL')
  near(f.yg_layoutBorder(rtl, E.TOP), 2)

  // point scale factor (pixel grid rounding)
  const ps = f.yg_nodeNew(); f.yg_setFlexDirection(ps, E.ROW); f.yg_setWidth(ps, 100)
  const p3 = [0, 1, 2].map((i) => { const c = f.yg_nodeNew(); f.yg_setFlexGrow(c, 1); f.yg_insertChild(ps, c, i); return c })
  f.yg_configSetPointScaleFactor(1, 2)
  assert.equal(f.yg_configGetPointScaleFactor(), 2)
  f.yg_calculateLayout(ps, NaN, NaN, E.LTR)
  for (const c of p3) { const w = f.yg_layoutWidth(c); assert.equal(w * 2, Math.round(w * 2), 'rounded to 0.5 px: ' + w) }
  f.yg_configSetPointScaleFactor(1, 0)
})

await section('YogaHost: value getters, keyword mapping, baseline, dirty state', async () => {
  const y = await newHost()
  const { fns: f } = y.hostFunctions()
  const n = f.yg_nodeNew()
  assert.deepEqual(f.yg_getWidth(n), [NaN, 3], 'default width = auto')
  f.yg_setWidth(n, 12.5)
  assert.deepEqual(f.yg_getWidth(n), [12.5, 1])
  f.yg_setWidthPercent(n, 50)
  assert.deepEqual(f.yg_getWidth(n), [50, 2])
  f.yg_setWidthAuto(n)
  assert.deepEqual(f.yg_getWidth(n), [NaN, 3])
  f.yg_setMinWidth(n, NaN)
  assert.deepEqual(f.yg_getMinWidth(n), [NaN, 0], 'NaN → undefined (what *MaxContent/FitContent/Stretch map to)')
  f.yg_setFlexBasisAuto(n)
  assert.deepEqual(f.yg_getFlexBasis(n), [NaN, 3])
  f.yg_setFlexBasis(n, 30)
  assert.deepEqual(f.yg_getFlexBasis(n), [30, 1])
  f.yg_setMargin(n, E.TOP, 4); f.yg_setMarginPercent(n, E.LEFT, 10)
  assert.deepEqual(f.yg_getMargin(n, E.TOP), [4, 1])
  assert.deepEqual(f.yg_getMargin(n, E.LEFT), [10, 2])
  f.yg_setGap(n, E.GUTTER_COLUMN, 6)
  assert.deepEqual(f.yg_getGap(n, E.GUTTER_COLUMN), [6, 1])
  f.yg_setFlexDirection(n, E.ROW); f.yg_setFlexGrow(n, 2.5); f.yg_setFlexShrink(n, 0)
  assert.deepEqual([f.yg_getFlexDirection(n), f.yg_getFlexGrow(n), f.yg_getFlexShrink(n)], [E.ROW, 2.5, 0])
  // missing argument (nil from Lua) → NaN, never a throw
  f.yg_setHeight(n, undefined)
  assert.deepEqual(f.yg_getHeight(n), [NaN, 0])
  // baseline is stored only (UrhoX extension; yoga has no per-node baseline value)
  assert.equal(f.yg_getBaseline(n), undefined)
  f.yg_setBaseline(n, 17); assert.equal(f.yg_getBaseline(n), 17)
  f.yg_clearBaseline(n); assert.equal(f.yg_getBaseline(n), undefined)
  // dirty tracking
  assert.equal(f.yg_isDirty(n), true)
  f.yg_calculateLayout(n, 100, 100, E.LTR)
  assert.equal(f.yg_isDirty(n), false)
  f.yg_setPadding(n, E.ALL, 3)
  assert.equal(f.yg_isDirty(n), true)
})

await section('YogaHost: tree bookkeeping + guards (no wasm aborts)', async () => {
  logs.length = 0
  const y = await newHost()
  const { fns: f } = y.hostFunctions()
  const a = f.yg_nodeNew(), b = f.yg_nodeNew(), c = f.yg_nodeNew(), d = f.yg_nodeNew()
  assert.deepEqual([a, b, c, d], [1, 2, 3, 4], 'integer handles from 1')
  f.yg_insertChild(a, c, 0)
  f.yg_insertChild(a, d, 99) // index clamped to the end
  assert.deepEqual([f.yg_getChild(a, 0), f.yg_getChild(a, 1)], [c, d])
  // inserting a child that already has an owner: yoga asserts → we move it
  f.yg_insertChild(b, c, 0)
  assert.equal(y.stats.guarded, 1)
  assert.equal(f.yg_getParent(c), b)
  assert.deepEqual([f.yg_getChildCount(a), f.yg_getChild(a, 0)], [1, d])
  // re-insert into the same parent at another index
  f.yg_insertChild(b, d, 0)
  assert.equal(y.stats.guarded, 2)
  assert.deepEqual([f.yg_getChild(b, 0), f.yg_getChild(b, 1), f.yg_getChildCount(a)], [d, c, 0])
  // removing a node that is not a child is ignored
  f.yg_removeChild(a, c)
  assert.equal(f.yg_getParent(c), b)
  f.yg_removeChild(b, c)
  assert.equal(f.yg_getParent(c), 0)
  // self-insert ignored
  f.yg_insertChild(a, a, 0)
  assert.equal(f.yg_getChildCount(a), 0)
  // reset of an attached node: yoga asserts → ignored + logged; detached node resets styles
  f.yg_nodeReset(d)
  assert.equal(y.stats.guarded, 3)
  assert.ok(logs.some((m) => m.includes('YGNodeReset')))
  f.yg_setWidth(c, 10); f.yg_nodeReset(c)
  assert.deepEqual(f.yg_getWidth(c), [NaN, 3])
  // markDirty: yoga asserts without a measure function → no-op
  f.yg_markDirty(a)
  assert.equal(y.stats.guarded, 4)
  // layout edge guard (Horizontal/Vertical/All assert in yoga's layout getters)
  assert.equal(f.yg_layoutMargin(a, E.ALL), 0)
  assert.equal(f.yg_layoutPadding(a, E.HORIZONTAL), 0)
  assert.equal(f.yg_layoutBorder(a, -1), 0)
  // free: orphans children; freeRecursive: whole subtree
  const p = f.yg_nodeNew(), q = f.yg_nodeNew(), r = f.yg_nodeNew()
  f.yg_insertChild(p, q, 0); f.yg_insertChild(q, r, 0)
  assert.equal(f.yg_liveCount(), 7)
  f.yg_nodeFree(q)
  assert.deepEqual([f.yg_getChildCount(p), f.yg_getParent(r), f.yg_liveCount()], [0, 0, 6])
  f.yg_insertChild(p, r, 0)
  f.yg_nodeFreeRecursive(b) // b → d
  assert.equal(f.yg_liveCount(), 4)
  f.yg_nodeFreeRecursive(p)
  assert.equal(f.yg_liveCount(), 2)
  // invalid / freed handles: counted, harmless, getters return 0
  const before = y.stats.invalidHandles
  f.yg_setWidth(q, 5); f.yg_insertChild(a, q, 0); f.yg_nodeFree(q)
  assert.equal(f.yg_layoutWidth(q), 0)
  assert.deepEqual(f.yg_layoutRect(q), [0, 0, 0, 0])
  assert.equal(f.yg_getChild(q, 0), 0)
  assert.ok(y.stats.invalidHandles >= before + 4)
  assert.equal(f.yg_nodeNew(), 8, 'handles are never reused')
  // the wasm instance is still healthy after all of the above
  const n = f.yg_nodeNew(); f.yg_setWidth(n, 9); f.yg_calculateLayout(n, NaN, NaN, E.LTR)
  assert.equal(f.yg_layoutWidth(n), 9)
})

// =====================================================================================
// Lua shim inside the wasm VM
const vmMod = await load(`export { LuaVM, LuaError } from './assets/scripts/vm/LuaVM'`)
const createLuaVM = require(path.join(ROOT, 'runtime/vm/dist/luavm.js'))
async function newVM(host) {
  const printed = []
  const vm = await vmMod.LuaVM.create(createLuaVM, { print: (s) => printed.push(s), printErr: (s) => printed.push('ERR:' + s) })
  if (host) host.register(vm)
  vm.setModules({ 'shim/yoga.lua': readFileSync(path.join(ROOT, 'runtime/shim/yoga.lua'), 'utf8') })
  return { vm, printed, lua: (code) => vm.doString(code, '=test') }
}

const luaSources = (dir, out = []) => {
  for (const name of readdirSync(dir)) {
    const p = path.join(dir, name)
    if (statSync(p).isDirectory()) luaSources(p, out)
    else if (name.endsWith('.lua')) out.push(p)
  }
  return out
}

await section('yoga.lua in the wasm VM: enums, wrappers, layout, nil conventions, fail-fast', async () => {
  {
    const { lua } = await newVM(null)
    assert.throws(() => lua('require("shim.yoga")'), /yg_\* host functions are not registered/)
  }
  const y = await newHost()
  const { lua } = await newVM(y)
  lua('require("shim.yoga")')
  assert.deepEqual(lua('return YGUndefined ~= YGUndefined, YGGetUndefined() ~= YGGetUndefined(), YGEdgeAll, YGGutterRow, YGAlignSpaceEvenly, YGUnitAuto, YGDirectionLTR'),
    [true, true, 8, 1, 8, 3, 1])
  assert.deepEqual(lua('local n = YGNodeNew(); local t = math.type(n); YGNodeFree(n); return YGConfigGetDefault(), t, YGNodeGetLiveCount()'), [1, 'integer', 0])
  const r = lua(`
    local root = YGNodeNew()
    ROOT = root
    YGNodeStyleSetFlexDirection(root, YGFlexDirectionRow)
    YGNodeStyleSetWidth(root, 300); YGNodeStyleSetHeight(root, 80)
    YGNodeStyleSetPadding(root, YGEdgeAll, 10)
    YGNodeStyleSetGap(root, YGGutterColumn, 10)
    local a, b = YGNodeNew(), YGNodeNew()
    YGNodeStyleSetFlexGrow(a, 1)
    YGNodeStyleSetWidthPercent(b, 50)
    YGNodeStyleSetMarginAuto(b, YGEdgeTop)
    YGNodeStyleSetHeight(b, 20)
    YGNodeInsertChild(root, a, 0)
    YGNodeInsertChild(root, b, 1)
    YGNodeStyleSetMinWidthMaxContent(a)          -- keyword → undefined
    YGNodeStyleSetFlexBasisFitContent(a)         -- keyword → auto
    YGNodeCalculateLayout(root, YGUndefined, YGUndefined)   -- direction defaults to LTR
    local w = YGNodeStyleGetWidth(b)
    return YGNodeLayoutGetLeft(a), YGNodeLayoutGetWidth(a), YGNodeLayoutGetLeft(b), YGNodeLayoutGetTop(b),
      YGNodeLayoutGetWidth(b), YGNodeLayoutGetHeight(b), w.value, w.unit, YGNodeStyleGetMinWidth(a).unit,
      YGNodeStyleGetFlexBasis(a).unit, YGNodeGetParent(root), YGNodeGetChild(root, 5), YGNodeGetChild(root, 1) == b,
      YGNodeGetChildCount(root), YGNodeLayoutGetMargin(b, YGEdgeTop), YGNodeIsDirty(root), YGNodeGetLiveCount()`)
  // percent widths resolve against the parent's content box (280)
  // (computed margins report auto margins as 0 — yoga semantics; the auto space moves the position)
  assert.deepEqual(r, [10, 280 - 140 - 10, 10 + 130 + 10, 10 + 60 - 20, 140, 20, 50, 2, 0, 3, undefined, undefined, true, 2, 0, false, 3])
  // float results stay floats; integers from getters are Lua integers
  assert.deepEqual(lua('return math.type(YGNodeLayoutGetWidth(YGNodeGetChild(ROOT, 0))), math.type(YGNodeStyleGetFlexDirection(ROOT)), math.type(YGNodeStyleGetFlexGrow(YGNodeGetChild(ROOT, 0)))'),
    ['float', 'integer', 'float'])
  // nil-tolerant free, remove, guards
  assert.deepEqual(lua(`YGNodeFree(nil); YGNodeFreeRecursive(nil)
    YGNodeRemoveChild(ROOT, YGNodeGetChild(ROOT, 1))
    YGNodeMarkDirty(ROOT)
    YGNodeFreeRecursive(ROOT)
    return YGNodeGetLiveCount()`), [1], 'removed child survives FreeRecursive of its old parent')
  // baseline + point scale
  assert.deepEqual(lua(`local n = YGNodeNew(); YGNodeSetBaselineValue(n, 12); YGNodeClearBaselineValue(n)
    YGConfigSetPointScaleFactor(YGConfigGetDefault(), 3)
    return YGConfigGetPointScaleFactor(YGConfigGetDefault())`), [3])
})

await section('yoga.lua covers every YG* name used by urhox-libs and the game scripts', async () => {
  const y = await newHost()
  const { lua } = await newVM(y)
  lua('require("shim.yoga")')
  const files = [
    ...luaSources(path.join(ROOT, 'runtime/vendor/urhox-libs')),
    ...(existsSync(path.join(ROOT, '../TapTap/原版/scripts')) ? luaSources(path.join(ROOT, '../TapTap/原版/scripts')) : []),
  ]
  const names = new Set()
  for (const file of files) {
    const src = readFileSync(file, 'utf8')
      .replace(/--\[(=*)\[[\s\S]*?\]\1\]/g, '') // block comments
      .replace(/--.*$/gm, '')                   // line comments (incl. ---@type YGNodeRef annotations)
    for (const m of src.matchAll(/\bYG[A-Za-z]+\b/g)) names.add(m[0])
  }
  const list = [...names].sort()
  const missing = lua(`local out = {}
    for name in string.gmatch(..., "%S+") do if _G[name] == nil then out[#out + 1] = name end end
    return table.concat(out, " ")`.replace('...', JSON.stringify(list.join(' '))))[0]
  console.log(`     ${list.length} distinct YG* names in ${files.length} Lua files; missing: ${missing || 'none'}`)
  assert.equal(missing, '')
  assert.ok(list.length > 80)
})

// =====================================================================================
if (!args.includes('--skip-perf')) await section('perf: UI-sized tree through the Lua bridge', async () => {
  const y = await newHost()
  const { lua } = await newVM(y)
  lua('require("shim.yoga")')
  // ~ a busy urhox-libs screen: 6 panels × 8 rows × 6 cells (≈ 340 nodes), ~6 style calls per node
  lua(`
    function BUILD()
      local root = YGNodeNew()
      YGNodeStyleSetWidth(root, 360); YGNodeStyleSetHeight(root, 640); YGNodeStyleSetPadding(root, YGEdgeAll, 8)
      local all = { root }
      for p = 1, 6 do
        local panel = YGNodeNew(); all[#all + 1] = panel
        YGNodeStyleSetFlexDirection(panel, YGFlexDirectionColumn); YGNodeStyleSetPadding(panel, YGEdgeAll, 4)
        YGNodeStyleSetGap(panel, YGGutterRow, 2); YGNodeStyleSetFlexShrink(panel, 1); YGNodeStyleSetMarginPercent(panel, YGEdgeBottom, 1)
        YGNodeInsertChild(root, panel, p - 1)
        for r = 1, 8 do
          local row = YGNodeNew(); all[#all + 1] = row
          YGNodeStyleSetFlexDirection(row, YGFlexDirectionRow); YGNodeStyleSetAlignItems(row, YGAlignCenter)
          YGNodeStyleSetJustifyContent(row, YGJustifySpaceBetween); YGNodeStyleSetHeight(row, 12); YGNodeStyleSetGap(row, YGGutterColumn, 3)
          YGNodeInsertChild(panel, row, r - 1)
          for c = 1, 6 do
            local cell = YGNodeNew(); all[#all + 1] = cell
            YGNodeStyleSetFlexGrow(cell, c % 2); YGNodeStyleSetWidth(cell, 20 + c); YGNodeStyleSetHeightPercent(cell, 80)
            YGNodeStyleSetMinWidth(cell, 10); YGNodeStyleSetMargin(cell, YGEdgeHorizontal, 1)
            YGNodeInsertChild(row, cell, c - 1)
          end
        end
      end
      NODES = all
      return root, #all
    end
    function LAYOUT(root) YGNodeCalculateLayout(root, 360, 640, YGDirectionLTR) end
    function READ()
      local s = 0
      for i = 1, #NODES do
        local n = NODES[i]
        s = s + YGNodeLayoutGetLeft(n) + YGNodeLayoutGetTop(n) + YGNodeLayoutGetWidth(n) + YGNodeLayoutGetHeight(n)
      end
      return s
    end
    function TOUCH(n) for i = 2, #NODES, 7 do YGNodeStyleSetWidth(NODES[i], 20 + n % 3) end end
    function FREE(root) YGNodeFreeRecursive(root) end
  `)
  const time = (fn, n) => { fn(); const t0 = performance.now(); for (let i = 0; i < n; i++) fn(); return (performance.now() - t0) / n }
  let root = 0, count = 0
  const buildMs = time(() => { if (root) lua(`FREE(${root})`); [root, count] = lua('return BUILD()') }, 20)
  const fullMs = time(() => { lua('TOUCH(math.random(1, 1000))'); lua(`LAYOUT(${root})`) }, 50)
  const cleanMs = time(() => lua(`LAYOUT(${root})`), 200)
  const readMs = time(() => lua('READ()'), 100)
  // JS → yoga directly for the same tree (no Lua bridge)
  const { fns: f } = y.hostFunctions()
  const jsRead = time(() => { for (let i = 1; i <= count + 1; i++) { f.yg_layoutLeft(i); f.yg_layoutTop(i); f.yg_layoutWidth(i); f.yg_layoutHeight(i) } }, 100)
  const calls = count * 4
  console.log(`     tree: ${count} nodes; build (new + ~6 style calls + insert per node) ${buildMs.toFixed(2)} ms`)
  console.log(`     calculateLayout: after style changes ${fullMs.toFixed(3)} ms, clean ${cleanMs.toFixed(4)} ms`)
  console.log(`     read 4 layout values/node: Lua ${readMs.toFixed(3)} ms (${Math.round(readMs * 1e6 / calls)} ns/call), JS direct ${jsRead.toFixed(3)} ms (${Math.round(jsRead * 1e6 / calls)} ns/call)`)
  assert.ok(count > 300)
  assert.ok(fullMs < 50, 'layout budget')
})

console.log(failures.length ? `\nFAIL (${failures.length}): ${failures.join(', ')}` : '\nALL PASS')
process.exit(failures.length ? 1 : 0)
