// NanoVG host tests (assets/scripts/host/nvg + runtime/shim/nanovg.lua):
//   (a) TS front end: text metrics / bounds / break lines (MiSans), paths, state, scissor, recording
//   (b) Canvas2D replay against a recording mock context (gradients, box gradients, images, text, RT)
//   (c) frame skipping + perf numbers
//   (d) Lua shim inside the wasm Lua VM (runtime/vm/dist/luavm.js) and in native lua5.4 with a fake __host
//   (e) end-to-end: urhox-libs UI (UI.Init / widgets / Layout / Render) on the real hosts (with test-yoga's bundle)
//
//   node tools/test-nvg.mjs [--skip-e2e] [--skip-perf]
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { createRequire } from 'node:module'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const require = createRequire(path.join(ROOT, 'package.json'))
const { build } = require('esbuild')
const FONT = path.join(ROOT, 'runtime/vendor/Fonts/MiSans-Regular.ttf')
const NATIVE_LUA = path.join(ROOT, '.cache/bin/lua5.4')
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

// ------------------------------------------------------------------ mock Canvas2D
class MockGradient {
  constructor(kind, args) { this.kind = kind; this.args = args; this.stops = [] }
  addColorStop(o, c) { this.stops.push([o, c]) }
}
class MockPattern {
  constructor(src, rep) { this.src = src; this.rep = rep; this.matrix = null }
  setTransform(m) { this.matrix = m }
}
class MockCtx {
  constructor(canvas) {
    this.canvas = canvas
    this.calls = []
    this.counts = {}
    this.stack = []
    Object.assign(this, MockCtx.defaults())
  }
  static defaults() {
    return { globalAlpha: 1, globalCompositeOperation: 'source-over', fillStyle: '#000', strokeStyle: '#000', lineWidth: 1, lineCap: 'butt',
      lineJoin: 'miter', miterLimit: 10, font: '10px sans-serif', textAlign: 'start', textBaseline: 'alphabetic', shadowBlur: 0,
      shadowColor: 'rgba(0,0,0,0)', shadowOffsetX: 0, shadowOffsetY: 0, imageSmoothingEnabled: true, transform: [1, 0, 0, 1, 0, 0] }
  }
  rec(name, a) {
    this.counts[name] = (this.counts[name] || 0) + 1
    if (this.calls.length < 20000) this.calls.push([name, ...a])
  }
  save() { this.rec('save', []); const s = {}; for (const k of Object.keys(MockCtx.defaults())) s[k] = this[k]; this.stack.push(s) }
  restore() { this.rec('restore', []); const s = this.stack.pop(); if (s) Object.assign(this, s) }
  setTransform(...a) { this.rec('setTransform', a); this.transform = a.length === 1 ? [a[0].a, a[0].b, a[0].c, a[0].d, a[0].e, a[0].f] : a }
  createLinearGradient(...a) { this.rec('createLinearGradient', a); return new MockGradient('linear', a) }
  createRadialGradient(...a) { this.rec('createRadialGradient', a); return new MockGradient('radial', a) }
  createPattern(src, rep) { this.rec('createPattern', [rep]); return new MockPattern(src, rep) }
  createImageData(w, h) { this.rec('createImageData', [w, h]); return { width: w, height: h, data: new Uint8ClampedArray(w * h * 4) } }
  getImageData(x, y, w, h) { return this.canvas.pixels ? { width: w, height: h, data: this.canvas.pixels } : { width: w, height: h, data: new Uint8ClampedArray(w * h * 4) } }
  putImageData(img) { this.rec('putImageData', [img.width, img.height]); this.canvas.pixels = img.data }
  measureText(t) { return { width: t.length * 8 } }
}
for (const m of ['beginPath', 'moveTo', 'lineTo', 'bezierCurveTo', 'closePath', 'rect', 'fill', 'stroke', 'clip', 'fillText',
  'drawImage', 'clearRect', 'fillRect']) {
  MockCtx.prototype[m] = function (...a) { this.rec(m, a) }
}
class MockCanvas {
  constructor(w, h) { this.width = w; this.height = h; this.ctx = new MockCtx(this) }
  getContext() { return this.ctx }
}

function makeHooks(extra = {}) {
  const images = { 'image/a.png': { width: 64, height: 32 }, 'image/b.png': { width: 100, height: 100 } }
  const pendingLoads = []
  const hooks = {
    imageInfo: p => images[p] || null,
    loadImage: p => new Promise(res => pendingLoads.push(() => res({ width: images[p].width, height: images[p].height, tag: p }))),
    fontSource: p => (p.startsWith('Fonts/') && existsSync(path.join(ROOT, 'runtime/vendor', p)) ? path.join(ROOT, 'runtime/vendor', p) : null),
    loadFontData: async url => { const b = readFileSync(url); return b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength) },
    registerFontFace: async () => {},
    createCanvas: (w, h) => new MockCanvas(w, h),
    textureInfo: h => (h === 77 ? { width: 256, height: 128 } : h === 88 ? { width: 32, height: 32 } : null),
    textureSource: h => (h === 88 ? { source: { width: 32, height: 32, tex: 88 }, version: hooks.texVersion } : null),
    texVersion: 1,
    rtEvents: [],
    onRenderTarget: (h, c, v) => hooks.rtEvents.push([h, v]),
    log: m => hooks.logs.push(m),
    logs: [],
    flushImages: () => { while (pendingLoads.length) pendingLoads.shift()() },
    ...extra,
  }
  return hooks
}

const nvgMod = await load(`
export * from './assets/scripts/host/nvg/index'
export * as TL from './assets/scripts/host/nvg/TextLayout'
export * as REC from './assets/scripts/host/nvg/Recording'
export { Renderer } from './assets/scripts/host/nvg/Renderer'
`)
const { NvgHost, TtfFont, TL, REC } = nvgMod

async function newHost(extra) {
  const hooks = makeHooks(extra)
  const host = new NvgHost(hooks)
  await host.preloadFonts(['Fonts/MiSans-Regular.ttf'])
  const H = host.hostFunctions().fns
  return { host, hooks, H }
}

// =====================================================================================
await section('TtfFont: MiSans tables', () => {
  const b = readFileSync(FONT)
  const t0 = performance.now()
  const f = new TtfFont(b.buffer.slice(b.byteOffset, b.byteOffset + b.byteLength))
  const parseMs = performance.now() - t0
  assert.equal(f.unitsPerEm, 1000)
  assert.deepEqual([f.hheaAscender, f.hheaDescender, f.hheaLineGap], [1160, -288, 0])
  const gA = f.glyphIndex(65), gZh = f.glyphIndex(0x4e2d), gComma = f.glyphIndex(0xff0c), gSpace = f.glyphIndex(32)
  assert.ok(gA > 0 && gZh > 0 && gComma > 0 && gSpace > 0)
  assert.equal(f.glyphIndex(0x1f600), 0, 'emoji not in MiSans')
  assert.ok(f.advance(gZh) >= 900 && f.advance(gZh) <= 1100, 'CJK advance ~1em: ' + f.advance(gZh))
  const ink = [0, 0]
  assert.equal(f.inkX(gSpace, ink), false, 'space has no outline')
  assert.equal(f.inkX(gA, ink), true)
  assert.ok(ink[0] >= -50 && ink[1] > ink[0] && ink[1] <= f.advance(gA) + 50)
  console.log(`     MiSans parse ${parseMs.toFixed(1)} ms, ${f.numGlyphs} glyphs, adv('A')=${f.advance(gA)}, adv('中')=${f.advance(gZh)}`)
})

await section('text metrics / nvgText / nvgTextBounds (fontstash semantics)', async () => {
  const { H } = await newHost()
  const c = H.nvg_create(1)
  assert.equal(H.nvg_createFont(c, 'sans', 'Fonts/MiSans-Regular.ttf'), 0)
  assert.equal(H.nvg_createFont(c, 'missing', 'Fonts/Nope.ttf'), -1)
  assert.equal(H.nvg_findFont(c, 'sans'), 0)
  assert.equal(H.nvg_findFont(c, 'nope'), -1)
  H.nvg_fontSize(c, 20)
  const [asc, desc, lh] = H.nvg_textMetrics(c)
  near(asc, 20 * 1160 / 1448, 1e-9, 'ascender')
  near(desc, -20 * 288 / 1448, 1e-9, 'descender')
  near(lh, 20, 1e-9, 'lineh')
  // nvgText returns the pen end (x + advance) for LEFT
  const [adv] = H.nvg_textBounds(c, 0, 0, 'Hello')
  near(H.nvg_text(c, 10, 50, 'Hello'), 10 + adv, 1e-9)
  H.nvg_textAlign(c, 2 | 16) // CENTER|MIDDLE
  near(H.nvg_text(c, 100, 50, 'Hello'), 100 + adv / 2, 1e-9, 'center returns x+adv/2')
  H.nvg_textAlign(c, 4 | 64) // RIGHT|BASELINE
  near(H.nvg_text(c, 100, 50, 'Hello'), 100, 1e-9, 'right returns x')
  // bounds: y range = line bounds (baseline - asc .. + size)
  H.nvg_textAlign(c, 1 | 64)
  const b = H.nvg_textBounds(c, 5, 40, 'Hello')
  near(b[2], 40 - asc, 1e-9); near(b[4], 40 - asc + 20, 1e-9)
  assert.ok(b[1] <= 5 && b[3] >= 5 + adv - 2, 'x bounds cover the run')
  H.nvg_textAlign(c, 1 | 8) // TOP: y offset +asc → bounds start at y
  near(H.nvg_textBounds(c, 0, 40, 'Hi')[2], 40, 1e-9)
  // CJK: ~1em per char
  H.nvg_textAlign(c, 1 | 64)
  const [cjk] = H.nvg_textBounds(c, 0, 0, '中文字')
  assert.ok(cjk > 57 && cjk < 63, 'three CJK ≈ 3em: ' + cjk)
  // letter spacing between glyphs only (n-1 times)
  H.nvg_textLetterSpacing(c, 2)
  near(H.nvg_textBounds(c, 0, 0, '中文字')[0], cjk + 4, 1e-9)
  H.nvg_textLetterSpacing(c, 0)
  // CENTER_VISUAL centres the ink box
  H.nvg_textAlign(c, 128 | 64)
  H.nvg_beginFrame(c, 100, 100, 1)
  const endX = H.nvg_text(c, 50, 50, 'l')
  assert.ok(endX > 50 && endX < 60, 'visual-centred narrow glyph: ' + endX)
  // invalid font → no-op results
  H.nvg_fontFace(c, 'nope')
  assert.equal(H.nvg_text(c, 7, 0, 'x'), 7)
  assert.deepEqual(H.nvg_textBounds(c, 0, 0, 'x'), [0, 0, 0, 0, 0])
  assert.equal(H.nvg_textMetrics(c), undefined)
})

await section('nvgTextBreakLines rules: words, CJK (UrhoX breakWidth fix), punctuation, newlines', async () => {
  const { host, H } = await newHost()
  const c = H.nvg_create(1)
  H.nvg_createFont(c, 'sans', 'Fonts/MiSans-Regular.ttf')
  H.nvg_fontSize(c, 20)
  const ctx = host.context(c)
  const rows = (s, w) => ctx.breakLinesForTest(s, w, 50).map(r => ({ t: s.slice(r.start, r.end), w: r.width, next: r.next }))
  const W = s => H.nvg_textBounds(c, 0, 0, s)[0]
  // English: break at spaces, trailing spaces not in row
  const en = rows('hello world foo bar', W('hello world') + 1)
  assert.deepEqual(en.map(r => r.t), ['hello world', 'foo bar'])
  near(en[0].w, W('hello world'), 1e-6)
  // long word is split
  const lw = rows('abcdefghijklmnop', W('abcde') + 0.5)
  assert.equal(lw[0].t, 'abcde')
  // CJK: every char is a break opportunity; row width excludes the char that overflowed (fix)
  const cjk = '这是一个用于测试中文自动换行的句子'
  const w5 = W('这是一个用') + 0.5
  const cr = rows(cjk, w5)
  assert.equal(cr[0].t, '这是一个用', 'five CJK chars fit')
  near(cr[0].w, W('这是一个用'), 1e-6, 'row width (UrhoX fix)')
  for (const r of cr) assert.ok(r.w <= w5 + 1e-6, 'every row fits ' + r.t)
  assert.equal(cr.map(r => r.t).join(''), cjk)
  // CJK punctuation (U+3000..303F / FF00..FFEF) are CJK break opportunities
  const pr = rows('你好，世界。再见', W('你好，') + 0.5)
  assert.equal(pr[0].t, '你好，')
  // mixed: upstream rules have no break opportunity between a CJK char and a following Latin
  // letter, so the last CJK char travels with the word
  const mx = rows('中文English单词', W('中文Eng') + 0.5)
  assert.equal(mx[0].t, '中')
  assert.deepEqual(mx.map(r => r.t), ['中', '文Engli', 'sh单词'], 'the over-long word is then split at the width')
  // explicit newlines (\n, \r\n) produce rows, empty lines included
  assert.deepEqual(rows('a\nb\r\nc\n\nd', 1000).map(r => r.t), ['a', 'b', 'c', '', 'd'])
  // TextBoxBounds: rows × lineh × lineHeight
  H.nvg_textLineHeight(c, 1.5)
  H.nvg_textAlign(c, 1 | 8)
  const bb = H.nvg_textBoxBounds(c, 0, 0, w5, cjk)
  const n = cr.length
  near(bb[1], 0, 1e-9)
  near(bb[3], (n - 1) * 30 + 20, 1e-6, 'box bottom')
  // CENTER aligned box: minx starts at x (fontstash quirk: bounds always include x)
  H.nvg_textAlign(c, 2 | 8)
  assert.ok(H.nvg_textBoxBounds(c, 10, 0, 300, 'ab')[0] <= 10)
})

await section('paths, windings, arcs, state stack, transforms, scissor', async () => {
  const { host, H } = await newHost()
  const c = H.nvg_create(1)
  const ctx = host.context(c)
  H.nvg_beginFrame(c, 200, 100, 2)
  // lineTo before moveTo is dropped (nanovg flattening ignores it)
  H.nvg_beginPath(c); H.nvg_lineTo(c, 5, 5); H.nvg_rect(c, 0, 0, 10, 10); H.nvg_fill(c)
  let r = ctx.rec
  const f = r.f
  assert.equal(f[0], REC.OP_FILL)
  // header: op comp alpha sci=0 | paint kind=0 color | path len
  assert.equal(f[3], 0); assert.equal(f[4], 0); assert.equal(f[5], 0xffffffff)
  assert.equal(f[6], 13, 'rect path = moveTo + 3 lineTo + close')
  // two subpaths: solid circle + hole → hole gets reversed orientation
  const area = (cmds) => { let a = 0; for (let i = 0; i + 1 < cmds.length; i++) a += cmds[i][0] * cmds[i + 1][1] - cmds[i + 1][0] * cmds[i][1]; return a }
  H.nvg_beginPath(c); H.nvg_circle(c, 50, 50, 20); H.nvg_circle(c, 50, 50, 10); H.nvg_pathWinding(c, 2); H.nvg_fill(c)
  r = ctx.rec
  let p = 7 + 13 + 4 + 2 // second op start: after first op (7 + 13)
  p = 20
  assert.equal(r.f[p], REC.OP_FILL)
  const len = r.f[p + 6]
  const cmds = r.f.slice(p + 7, p + 7 + len)
  const pts = [[], []]; let sp = -1
  for (let i = 0; i < cmds.length;) {
    const k = cmds[i]
    if (k === REC.CMD_MOVETO) { sp++; pts[sp].push([cmds[i + 1], cmds[i + 2]]); i += 3 }
    else if (k === REC.CMD_BEZIERTO) { pts[sp].push([cmds[i + 5], cmds[i + 6]]); i += 7 }
    else if (k === REC.CMD_LINETO) { pts[sp].push([cmds[i + 1], cmds[i + 2]]); i += 3 }
    else i++
  }
  assert.ok(Math.sign(area(pts[0])) === -Math.sign(area(pts[1])), 'hole has opposite orientation')
  // transforms
  H.nvg_save(c); H.nvg_translate(c, 10, 20); H.nvg_scale(c, 2, 3); H.nvg_rotate(c, Math.PI / 2)
  const t = H.nvg_currentTransform(c)
  near(t[0], 0, 1e-12); near(t[1], 3, 1e-12); near(t[2], -2, 1e-12); near(t[3], 0, 1e-12); near(t[4], 10); near(t[5], 20)
  H.nvg_restore(c)
  assert.deepEqual(H.nvg_currentTransform(c), [1, 0, 0, 1, 0, 0])
  // state stack limit 32 (beginFrame pushes 1)
  for (let i = 0; i < 40; i++) { H.nvg_save(c); H.nvg_translate(c, 1, 0) }
  assert.equal(ctx.nstates, 32, 'NVG_MAX_STATES')
  near(H.nvg_currentTransform(c)[4], 40, 0, 'failed saves still translate the top state')
  H.nvg_restore(c)
  near(H.nvg_currentTransform(c)[4], 30, 0)
  for (let i = 0; i < 40; i++) H.nvg_restore(c)
  assert.equal(ctx.nstates, 1)
  near(H.nvg_currentTransform(c)[4], 0, 0)
  // scissor intersect (axis aligned)
  H.nvg_scissor(c, 10, 10, 100, 50)
  H.nvg_intersectScissor(c, 50, 0, 100, 30)
  const s = ctx.states[ctx.nstates - 1]
  near(s.sciXf[4], 80); near(s.sciXf[5], 20); near(s.sciEx, 30); near(s.sciEy, 10)
  // intersect under a translated transform keeps screen-space result
  H.nvg_translate(c, 5, 5)
  H.nvg_intersectScissor(c, 45, 5, 100, 100) // = screen x 50.., y 10..
  near(s.sciXf[4], 80); near(s.sciEx, 30)
  H.nvg_resetScissor(c)
  // arc: 4 bezier quarter segments for a full circle via nvgArc
  H.nvg_beginPath(c); H.nvg_arc(c, 0, 0, 10, 0, Math.PI * 2, 2); H.nvg_stroke(c)
  // arcTo degenerate → lineTo
  H.nvg_beginPath(c); H.nvg_moveTo(c, 0, 0); H.nvg_arcTo(c, 0, 0, 10, 10, 5); H.nvg_stroke(c)
  // thin stroke: width < fringe(0.5 @ dpr 2) → alpha scaled by (w/fringe)^2
  const before = ctx.rec.n
  H.nvg_beginPath(c); H.nvg_moveTo(c, 0, 0); H.nvg_lineTo(c, 10, 0); H.nvg_strokeWidth(c, 0.25); H.nvg_stroke(c)
  near(ctx.rec.f[before + 2], 0.25, 1e-12, 'alpha (0.25/0.5)^2')
  // global alpha 0 / transparent fill → nothing recorded
  const n0 = ctx.rec.n
  H.nvg_fillColor(c, 0x00ffffff); H.nvg_beginPath(c); H.nvg_rect(c, 0, 0, 1, 1); H.nvg_fill(c)
  assert.equal(ctx.rec.n, n0)
  H.nvg_endFrame(c)
})

await section('replay: colours, gradients (premultiplied stops), box gradient textures, images, text, scissor', async () => {
  const { host, hooks, H } = await newHost()
  const surface = new MockCanvas(400, 200)
  host.setSurface(surface)
  const c = H.nvg_create(1)
  H.nvg_createFont(c, 'sans', 'Fonts/MiSans-Regular.ttf')
  const img = H.nvg_createImage(c, 'image/a.png', 0)
  assert.ok(img > 0)
  assert.equal(H.nvg_createImage(c, 'image/missing.png', 0), -1)
  assert.deepEqual(H.nvg_imageSize(c, img), [64, 32])
  const frame = () => {
    H.nvg_beginFrame(c, 200, 100, 2)
    H.nvg_beginPath(c); H.nvg_rect(c, 0, 0, 200, 100); H.nvg_fillColor(c, 0xff102030); H.nvg_fill(c)
    H.nvg_beginPath(c); H.nvg_rect(c, 0, 0, 100, 10)
    H.nvg_fillPaint(c, 1, 0, 0, 100, 0, 0xffffffff, 0x00000000); H.nvg_fill(c) // white → transparent
    H.nvg_beginPath(c); H.nvg_circle(c, 50, 50, 20)
    H.nvg_fillPaint(c, 4, 50, 50, 5, 20, 0xff0000ff, 0x80ff0000); H.nvg_fill(c)
    H.nvg_beginPath(c); H.nvg_rect(c, 0, 0, 200, 100)
    H.nvg_fillPaint(c, 3, 50, 30, 60, 40, 8, 12, 0x80000000, 0x00000000); H.nvg_fill(c) // gaussian shadow
    H.nvg_save(c); H.nvg_scissor(c, 10, 10, 50, 50)
    H.nvg_beginPath(c); H.nvg_rect(c, 20, 20, 64, 32)
    H.nvg_fillPaint(c, 5, 20, 20, 64, 32, 0, img, 0.5); H.nvg_fill(c) // image fast path
    H.nvg_beginPath(c); H.nvg_roundedRect(c, 20, 20, 64, 32, 6)
    H.nvg_fillPaint(c, 6, 20, 20, 64, 32, 0, img, 1, 0xff00ff00); H.nvg_fill(c) // tinted pattern path
    H.nvg_restore(c)
    H.nvg_fontSize(c, 16); H.nvg_fillColor(c, 0xffffffff)
    H.nvg_text(c, 10, 90, '你好 nvg')
    H.nvg_fontBlur(c, 2); H.nvg_text(c, 10, 90, 'glow')
    H.nvg_endFrame(c)
  }
  frame()
  assert.equal(host.present(), true)
  const m = surface.ctx
  // image not loaded yet → no drawImage
  assert.equal(m.counts.drawImage || 0, 1, 'only the box-gradient texture is drawn before the image loads')
  const lin = m.calls.find(x => x[0] === 'createLinearGradient')
  assert.deepEqual(lin.slice(1), [0, 0, 100, 0])
  const rad = m.calls.find(x => x[0] === 'createRadialGradient')
  assert.deepEqual(rad.slice(1), [50, 50, 5, 50, 50, 20])
  assert.equal(host.renderer.stats.boxTexturesBuilt, 1)
  assert.ok(m.calls.some(x => x[0] === 'fillText' && x[1] === '你好 nvg'))
  assert.ok(m.calls.some(x => x[0] === 'clip'), 'scissor → clip')
  // second identical frame → skipped
  frame()
  assert.equal(host.present(), false, 'identical frame skipped')
  // image finishes loading → epoch change → re-raster with drawImage fast path
  hooks.flushImages(); await new Promise(r => setTimeout(r, 0))
  frame()
  m.calls.length = 0; m.counts = {}
  assert.equal(host.present(), true, 'image load forces re-raster')
  const di = m.calls.filter(x => x[0] === 'drawImage')
  assert.ok(di.length >= 2, 'box texture + image fast path')
  const fast = di.find(x => x.length === 10)
  assert.deepEqual(fast.slice(2, 6), [0, 0, 64, 32], 'whole image source rect')
  assert.deepEqual(fast.slice(6, 10), [40, 40, 128, 64], 'device rect (×2)')
  assert.ok(m.calls.some(x => x[0] === 'createPattern'), 'rounded rect image uses a pattern')
  assert.equal(host.renderer.stats.boxTexturesBuilt, 1, 'box texture cached')
  // changed frame → re-raster
  frame(); assert.equal(host.present(), false)
  H.nvg_beginFrame(c, 200, 100, 2); H.nvg_endFrame(c)
  assert.equal(host.present(), true)
})

await section('images: ids, sizes before decode, unknown paths, delete + releaseUnusedImages', async () => {
  const { host, hooks, H } = await newHost()
  const vg = H.nvg_create(1)
  const a1 = H.nvg_createImage(vg, 'image/a.png', 0), a2 = H.nvg_createImage(vg, 'image/a.png', 1)
  assert.ok(a1 > 0 && a2 > a1, 'distinct ids per create')
  assert.deepEqual(H.nvg_imageSize(vg, a2), [64, 32], 'size known synchronously (imageInfo)')
  assert.equal(H.nvg_createImage(vg, 'image/missing.png', 0), -1)
  assert.equal(host.pendingImages(), 1, 'one decode per path')
  hooks.flushImages(); await new Promise(r => setTimeout(r, 0))
  assert.equal(host.pendingImages(), 0)
  H.nvg_deleteImage(vg, a1)
  assert.equal(host.releaseUnusedImages(), 0, 'a2 still uses the path')
  assert.deepEqual(H.nvg_imageSize(vg, a1), [0, 0], 'deleted id')
  H.nvg_deleteImage(vg, a2)
  assert.equal(host.releaseUnusedImages(), 1)
  H.nvg_createImage(vg, 'image/a.png', 0)
  assert.equal(host.pendingImages(), 1, 'reloaded after release')
})

await section('render targets, nvgCreateVideo, render order compositing', async () => {
  const { host, hooks, H } = await newHost()
  const surface = new MockCanvas(100, 100)
  host.setSurface(surface)
  const rt = H.nvg_create(1)
  H.nvg_setRenderTarget(rt, 77)
  H.nvg_beginFrame(rt, 128, 64, 1)
  H.nvg_beginPath(rt); H.nvg_rect(rt, 0, 0, 10, 10); H.nvg_fill(rt)
  H.nvg_endFrame(rt)
  assert.deepEqual(hooks.rtEvents, [[77, 1]])
  const cv = host.renderTargetCanvas(77)
  assert.equal(cv.width, 256, 'RT canvas uses the texture size')
  assert.ok(cv.ctx.calls.some(x => x[0] === 'setTransform' && x.slice(1).join() === '2,0,0,2,0,0'), 'RT base transform = texture / frame size')
  // identical RT frame → not re-rendered
  H.nvg_beginFrame(rt, 128, 64, 1); H.nvg_beginPath(rt); H.nvg_rect(rt, 0, 0, 10, 10); H.nvg_fill(rt); H.nvg_endFrame(rt)
  assert.equal(hooks.rtEvents.length, 1)
  const a = H.nvg_create(1), b = H.nvg_create(1)
  H.nvg_setRenderOrder(a, 999990); H.nvg_setRenderOrder(b, -1)
  const vid = H.nvg_createVideo(a, 77)
  assert.ok(vid > 0)
  assert.deepEqual(H.nvg_imageSize(a, vid), [256, 128])
  assert.equal(H.nvg_createVideo(a, 12345), 0, 'unknown texture → 0')
  const tex = H.nvg_createVideo(a, 88)
  for (const id of [a, b]) {
    H.nvg_beginFrame(id, 100, 100, 1)
    H.nvg_beginPath(id); H.nvg_rect(id, 0, 0, 100, 100)
    H.nvg_fillPaint(id, 5, 0, 0, 100, 100, 0, id === a ? vid : tex, 1); H.nvg_fill(id)
    H.nvg_endFrame(id)
  }
  assert.equal(host.present(), true)
  const draws = surface.ctx.calls.filter(x => x[0] === 'drawImage')
  assert.equal(draws.length, 2)
  assert.equal(draws[0][1].tex, 88, 'render order: b (-1) first')
  assert.equal(draws[1][1], cv, 'a draws the RT canvas')
  // texture content version change → frame differs → re-raster
  for (const id of [a, b]) { H.nvg_beginFrame(id, 100, 100, 1); H.nvg_beginPath(id); H.nvg_rect(id, 0, 0, 100, 100); H.nvg_fillPaint(id, 5, 0, 0, 100, 100, 0, id === a ? vid : tex, 1); H.nvg_fill(id); H.nvg_endFrame(id) }
  assert.equal(host.present(), false)
  hooks.texVersion++
  for (const id of [a, b]) { H.nvg_beginFrame(id, 100, 100, 1); H.nvg_beginPath(id); H.nvg_rect(id, 0, 0, 100, 100); H.nvg_fillPaint(id, 5, 0, 0, 100, 100, 0, id === a ? vid : tex, 1); H.nvg_fill(id); H.nvg_endFrame(id) }
  assert.equal(host.present(), true, 'texture version bump re-rasterises')
  // a context that did not draw this tick is not composited; cancelled frames neither
  H.nvg_beginFrame(a, 100, 100, 1); H.nvg_cancelFrame(a)
  surface.ctx.calls.length = 0
  assert.equal(host.present(), true)
  assert.equal(surface.ctx.calls.filter(x => x[0] === 'drawImage').length, 0)
  H.nvg_delete(rt)
  assert.equal(host.renderTargetCanvas(77), null)
})

// =====================================================================================
// perf
if (!args.includes('--skip-perf')) await section('perf: record / compare / replay (synthetic UI frame)', async () => {
  const { host, H } = await newHost()
  const surface = new MockCanvas(1080, 1920)
  host.setSurface(surface)
  const c = H.nvg_create(1)
  H.nvg_createFont(c, 'sans', 'Fonts/MiSans-Regular.ttf')
  const draw = (k) => {
    H.nvg_beginFrame(c, 360, 640, 3)
    for (let i = 0; i < 300; i++) {
      H.nvg_save(c)
      H.nvg_translate(c, (i % 10) * 36, Math.floor(i / 10) * 20)
      if (i % 6 === 0) H.nvg_intersectScissor(c, 0, 0, 34, 18)
      H.nvg_beginPath(c); H.nvg_roundedRect(c, 0, 0, 34, 18, 4)
      H.nvg_fillColor(c, 0xff203040 + (i & 15)); H.nvg_fill(c)
      if (i % 2 === 0) { H.nvg_strokeColor(c, 0xffffffff); H.nvg_strokeWidth(c, 1); H.nvg_stroke(c) }
      if (i % 2 === 1) { H.nvg_fontSize(c, 12); H.nvg_textAlign(c, 2 | 16); H.nvg_text(c, 17, 9, '按钮' + (i + k)) }
      H.nvg_restore(c)
    }
    H.nvg_endFrame(c)
  }
  const N = 200
  draw(0); host.present()
  let t0 = performance.now()
  for (let i = 0; i < N; i++) { draw(0); host.present() }
  const same = (performance.now() - t0) / N
  t0 = performance.now()
  for (let i = 0; i < N; i++) { draw(i + 1); host.present() }
  const changed = (performance.now() - t0) / N
  t0 = performance.now()
  for (let i = 0; i < N; i++) draw(i + 1)
  const recOnly = (performance.now() - t0) / N
  const ctx = host.context(c)
  const values = ctx.last.n
  t0 = performance.now()
  for (let i = 0; i < 2000; i++) ctx.last.equals(ctx.last)
  const cmp = (performance.now() - t0) / 2000
  console.log(`     frame: 300 rounded rects, 150 strokes, 150 texts, 50 scissors → ${values} values (${(values * 8 / 1024).toFixed(0)} KB), ${ctx.last.ns} strings`)
  console.log(`     record ${recOnly.toFixed(3)} ms/frame (JS calls, ~${Math.round(recOnly * 1e6 / 1500)} ns/call); compare ${cmp.toFixed(3)} ms; ` +
    `record+compare+skip ${same.toFixed(3)} ms; record+replay(mock ctx) ${changed.toFixed(3)} ms; skipped ${host.stats.skipped}/${host.stats.presents}`)
  assert.ok(host.stats.skipped >= N)
})

// =====================================================================================
// Lua shim
const luaFiles = (dir, prefix, map) => {
  for (const name of readdirSync(dir)) {
    const p = path.join(dir, name)
    if (statSync(p).isDirectory()) luaFiles(p, prefix + name + '/', map)
    else if (name.endsWith('.lua')) map[prefix + name] = readFileSync(p, 'utf8')
  }
  return map
}

const vmMod = await load(`export { LuaVM, LuaError } from './assets/scripts/vm/LuaVM'`)
const createLuaVM = require(path.join(ROOT, 'runtime/vm/dist/luavm.js'))

async function newVM(host, extraModules = {}) {
  const printed = []
  const vm = await vmMod.LuaVM.create(createLuaVM, { print: s => printed.push(s), printErr: s => printed.push('ERR:' + s) })
  if (host) host.register(vm)
  vm.setModules({ 'shim/nanovg.lua': readFileSync(path.join(ROOT, 'runtime/shim/nanovg.lua'), 'utf8'), ...extraModules })
  return { vm, printed, lua: (code) => vm.doString(code, '=test') }
}

await section('Lua shim in the wasm VM: values, colours, contexts, text, dispatchRender', async () => {
  const { host } = await newHost()
  const { lua, printed } = await newVM(host)
  lua('require("shim.nanovg")')
  // colours: packed integers (tolua unsigned-char truncation)
  assert.deepEqual(lua('return nvgRGBA(255, 128, 0, 255), nvgRGBA(1.9, -5, 300, 127.7), nvgRGB(1,2,3), nvgRGBAf(1, 0.5, 0, 1)'),
    [0xff0080ff, (127 << 24 >>> 0) + (255 << 16) + 1, 0xff030201, 0xff0080ff])
  assert.deepEqual(lua('return math.type(nvgRGBA(1,2,3,4)), type(nvgRGBA(1,2,3,4))'), ['integer', 'number'])
  assert.deepEqual(lua('return nvgTransRGBA(nvgRGB(10,20,30), 7), nvgTransRGBAf(nvgRGB(10,20,30), 0.5)'), [0x071e140a, 0x801e140a])
  assert.deepEqual(lua('return nvgLerpRGBA(nvgRGBA(0,0,0,0), nvgRGBA(255,255,255,255), 0.5)'), [0x80808080])
  assert.deepEqual(lua('return nvgHSL(0, 1, 0.5), nvgHSLA(1/3, 1, 0.5, 128)'), [0xff0000ff, 0x8000ff00])
  // context object
  assert.deepEqual(lua(`local vg = nvgCreate(1)
    return type(vg), getmetatable(vg).__name, vg:GetTypeName(), math.type(vg[1]), tostring(vg):match("^NVGContextWrapper") ~= nil`),
  ['table', 'NVGContextWrapper', 'NVGContextWrapper', 'integer', true])
  lua(`vg = nvgCreate(1)
    assert(nvgCreateFont(vg, "sans", "Fonts/MiSans-Regular.ttf") == 0)
    assert(nvgCreateFont(vg, "x", "Fonts/none.ttf") == -1)
    nvgFontSize(vg, 20)`)
  const [adv, b1, b2, same] = lua(`local b = {}
    local adv, bb = nvgTextBounds(vg, 0, 0, "Hello", nil, b, false)
    return adv, bb[2], bb[4], bb == b`)
  near(b2 - b1, 20, 1e-9); assert.equal(same, true); assert.ok(adv > 30)
  assert.deepEqual(lua('local a, b = nvgTextBounds(vg, 0, 0, 123); return type(a), #b'), ['number', 4])
  assert.deepEqual(lua('local box = nvgTextBoxBounds(vg, 0, 0, 100, "中文自动换行测试一下", nil, nil, false); return #box, box[4] > 20'), [4, true])
  const m = lua('return nvgTextMetrics(vg)')
  near(m[0], 20 * 1160 / 1448, 1e-9); near(m[2], 20, 0)
  assert.deepEqual(lua('return math.type(nvgText(vg, 0, 0, "abc"))'), ['float'])
  assert.deepEqual(lua('nvgTranslate(vg, 3, 4); local t = nvgCurrentTransform(vg); nvgResetTransform(vg); return #t, t[5], t[6]'), [6, 3, 4])
  assert.deepEqual(lua('local t = nvgTransformRotate(math.pi); return #t, nvgTransformTranslate(5, 6)[5]'), [6, 5])
  assert.deepEqual(lua('return nvgCreateImage(vg, "image/a.png", 0), nvgCreateImage(vg, "nope.png"), nvgImageSize(vg, 1)'), [1, -1, 64, 32])
  assert.deepEqual(lua('return nvgCreateVideo(vg, nil), nvgCreateVideo(vg, { _hid = 88 }) > 0'), [0, true])
  assert.deepEqual(lua('return nvgTextGlyphPositions, nvgTextBreakLines, nvgTransformPoint, nvgCreateImageMem, nvgSvgCreate'), [undefined, undefined, undefined, undefined, undefined])
  assert.deepEqual(lua('local p = nvgLinearGradient(vg, 0, 0, 1, 1, nvgRGB(1,1,1), nvgRGBA(0,0,0,0)); nvgFillPaint(vg, p); return #p, p[1]'), [7, 1])
  assert.deepEqual(lua('return GetNanoVGContext() == GetNanoVGContext(), getmetatable(GetNanoVGContext()).__name'), [true, 'NVGContextWrapper'])
  // dispatchRender: per-context sends in render order; SetRenderOrder blocked inside
  const out = lua(`local order = {}
    local a, b = nvgCreate(1), nvgCreate(1)
    nvgSetRenderOrder(a, 999990); nvgSetRenderOrder(b, -5)
    local names = { [a] = "a", [b] = "b" }
    __nvg.dispatchRender(nil, function(sender, name)
      if names[sender] then order[#order + 1] = names[sender] .. ":" .. name end
      nvgSetRenderOrder(sender, 1)
    end)
    nvgDelete(a); nvgDelete(b)
    return table.concat(order, ",")`)
  assert.equal(out[0], 'b:NanoVGRender,a:NanoVGRender')
  assert.ok(printed.some(s => s.includes('Cannot modify render order during rendering callback')))
})

await section('nanovg.lua defines every nvg*/NVG_* global used by urhox-libs and the game scripts', async () => {
  const files = []
  const walk = (dir) => { for (const n of readdirSync(dir)) { const p = path.join(dir, n); if (statSync(p).isDirectory()) walk(p); else if (n.endsWith('.lua')) files.push(p) } }
  walk(path.join(ROOT, 'runtime/vendor/urhox-libs'))
  const game = path.join(ROOT, '../TapTap/原版/scripts')
  if (existsSync(game)) walk(game)
  const used = new Set(), locals = new Set()
  for (const f of files) {
    const src = readFileSync(f, 'utf8')
      .replace(/--\[(=*)\[[\s\S]*?\]\1\]/g, '')
      .replace(/"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'/g, '""')
      .replace(/--.*$/gm, '')
    for (const m of src.matchAll(/\blocal\s+(?:function\s+)?([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)/g)) for (const n of m[1].split(',')) locals.add(n.trim())
    for (const m of src.matchAll(/\bfunction\b[^(\n]*\(([^)]*)\)/g)) for (const n of m[1].split(',')) locals.add(n.trim())
    for (const m of src.matchAll(/\bfor\s+([\w\s,]+?)\s+(?:=|in)\b/g)) for (const n of m[1].split(',')) locals.add(n.trim())
    for (const m of src.matchAll(/(?<![.:\w])(nvg[A-Z]\w*|NVG_[A-Z0-9_]+)\b/g)) used.add(m[1])
  }
  const names = [...used].filter((n) => !locals.has(n)).sort()
  const { host } = await newHost()
  const { lua } = await newVM(host)
  lua('require("shim.nanovg")')
  const missing = lua(`local out = {}
    for name in string.gmatch(${JSON.stringify(names.join(' '))}, "%S+") do if _G[name] == nil then out[#out + 1] = name end end
    return table.concat(out, " ")`)[0]
  console.log(`     ${names.length} distinct global nvg*/NVG_* names in ${files.length} Lua files; unbound: ${missing || 'none'}`)
  // Svg / Spine widgets are not used by the game (see docs/port/workstreams/2d.md)
  assert.deepEqual(missing.split(' ').filter(Boolean).filter((n) => !/^nvg(Svg|Spine)/.test(n)), [])
  assert.ok(names.length > 90)
})

await section('Lua shim in native lua5.4 with a recording fake __host', () => {
  if (!existsSync(NATIVE_LUA)) { console.log('     skipped: .cache/bin/lua5.4 missing'); return }
  const code = `
    local calls = {}
    __host = setmetatable({}, { __index = function(t, k)
      local f = function(...) calls[#calls + 1] = k .. "(" .. table.concat((function(...) local r = {} for i = 1, select("#", ...) do r[i] = tostring((select(i, ...))) end return r end)(...), ",") .. ")"
        if k == "nvg_create" then return 7 end
        if k == "nvg_textBounds" then return 10, 0, -8, 10, 2 end
        if k == "nvg_getRenderOrder" then return 0 end
      end
      rawset(t, k, f); return f end })
    dofile(${JSON.stringify(path.join(ROOT, 'runtime/shim/nanovg.lua'))})
    local vg = nvgCreate(1)
    nvgBeginFrame(vg, 100, 50, 2)
    nvgFillPaint(vg, nvgImagePatternTinted(vg, 1, 2, 3, 4, 0.5, 9, nvgRGBA(1, 2, 3, 4)))
    nvgFillPaint(vg, nvgBoxGradient(vg, 1, 2, 3, 4, 5, 6, 7, 8))
    nvgRoundedRect(vg, 1, 2, 3, 4, 5)
    local adv, b = nvgTextBounds(vg, 0, 0, 42)
    nvgSetRenderTarget(vg, nil)
    nvgSetRenderTarget(vg, { _hid = 5 })
    nvgEndFrame(vg)
    for _, c in ipairs(calls) do print(c) end
    print(adv, b[1], b[2], b[3], b[4])`
  const out = execFileSync(NATIVE_LUA, ['-'], { input: code }).toString().trim().split('\n')
  assert.deepEqual(out, [
    'nvg_create(1)', 'nvg_beginFrame(7,100,50,2)',
    `nvg_fillPaint(7,6,1,2,3,4,0.5,9,1,${(4 << 24) + (3 << 16) + (2 << 8) + 1})`,
    'nvg_fillPaint(7,2,1,2,3,4,5,6,7,8)',
    'nvg_roundedRect(7,1,2,3,4,5)', 'nvg_textBounds(7,0,0,42)', 'nvg_setRenderTarget(7,0)', 'nvg_setRenderTarget(7,5)',
    'nvg_endFrame(7)', '10\t0\t-8\t10\t2',
  ])
})

if (!args.includes('--skip-perf')) await section('perf: Lua → host bridge through the shim (wasm VM)', async () => {
  const { host } = await newHost()
  host.setSurface(new MockCanvas(1080, 1920))
  const { lua } = await newVM(host)
  lua('require("shim.nanovg"); vg = nvgCreate(1); nvgCreateFont(vg, "sans", "Fonts/MiSans-Regular.ttf")')
  const r = lua(`local t0 = os.clock()
    local N = 200
    for f = 1, N do
      nvgBeginFrame(vg, 360, 640, 3)
      for i = 0, 299 do
        nvgSave(vg)
        nvgTranslate(vg, (i % 10) * 36, (i // 10) * 20)
        nvgBeginPath(vg); nvgRoundedRect(vg, 0, 0, 34, 18, 4)
        nvgFillColor(vg, nvgRGBA(32, 48, 64, 255)); nvgFill(vg)
        if i % 2 == 1 then nvgFontSize(vg, 12); nvgTextAlign(vg, NVG_ALIGN_CENTER | NVG_ALIGN_MIDDLE); nvgText(vg, 17, 9, "按钮") end
        nvgRestore(vg)
      end
      nvgEndFrame(vg)
    end
    return (os.clock() - t0) / N * 1000`)
  const calls = 2 + 300 * 7 + 150 * 3
  console.log(`     Lua frame (300 rounded rects + 150 texts, ${calls} nvg calls): ${r[0].toFixed(3)} ms/frame ≈ ${Math.round(r[0] * 1e6 / calls)} ns per nvg* call (Lua + bridge + record)`)
})

// =====================================================================================
// end-to-end: urhox-libs UI on both hosts
// Minimal engine stubs (graphics/log/cache/Node/ScriptObject) — everything 2D goes through the
// real shims and hosts.
const E2E_PRELUDE = `
for k, v in pairs(require("shim.constants")) do _G[k] = v end
LOG_DEBUG, LOG_INFO, LOG_WARNING, LOG_ERROR, LOG_NONE = 0, 1, 2, 3, 4
log = { Write = function(_, lvl, msg) if lvl >= LOG_WARNING then print("[log] " .. tostring(msg)) end end }
graphics = { width = 720, height = 1280 }
function graphics:GetDPR() return 2 end
function graphics:GetWidth() return self.width end
function graphics:GetHeight() return self.height end
cache = { Exists = function() return true end, GetResource = function() return nil end }
time = { GetElapsedTime = function() return 0 end, GetTimeStep = function() return 1 / 60 end }
fileSystem = { FileExists = function() return false end }
function SubscribeToEvent() end
function UnsubscribeFromEvent() end
local ScriptObject = { SubscribeToEvent = function() end, UnsubscribeFromEvent = function() end }
function Node() return { CreateScriptObject = function() return ScriptObject end, Remove = function() end } end
require("shim.nanovg")
require("shim.yoga")

function E2E_RENDER() UI.Render() end

function E2E_RUN()
  UI = require("urhox-libs/UI")
  UI.Init({ theme = "default-dark", scale = 2, autoEvents = false,
    fonts = { { family = "sans", weights = { normal = "Fonts/MiSans-Regular.ttf", bold = "Fonts/MiSans-Regular.ttf" } } } })
  local title = UI.Label { text = "钓鱼塘", fontSize = 24 }
  local button = UI.Button { text = "开始游戏", width = 200, height = 54, borderRadius = 16,
    boxShadow = { { x = 0, y = 4, blur = 12, color = { 0, 0, 0, 90 } } } }
  local para = UI.Label { text = "这是一段很长的说明文字，用来测试中文自动换行是否正确。", width = 220, fontSize = 14,
    whiteSpace = "normal" }
  local root = UI.Panel { width = "100%", height = "100%", alignItems = "center", justifyContent = "center", gap = 12,
    backgroundColor = { 20, 30, 40, 255 }, children = { title, button, para } }
  UI.SetRoot(root)
  -- multiline Labels compute their height while rendering and re-layout on the next frame
  UI.Render(); UI.Render(); UI.Render()
  local bl = button:GetLayout()
  local pl = para:GetLayout()
  assert(math.abs(bl.w - 200) < 0.01 and math.abs(bl.h - 54) < 0.01, "button size " .. bl.w .. "x" .. bl.h)
  assert(math.abs(bl.x - (360 - 200) / 2) < 0.6, "button centred: x=" .. bl.x)
  assert(pl.h > 14 * 1.4 * 1.5, "paragraph wrapped to several lines: h=" .. pl.h)
  return string.format("ok: button %.1f,%.1f %.0fx%.0f; paragraph %.0fx%.1f; %d live yoga nodes",
    bl.x, bl.y, bl.w, bl.h, pl.w, pl.h, YGNodeGetLiveCount())
end
`

if (!args.includes('--skip-e2e')) await section('E2E: urhox-libs UI (Init → widgets → Layout → Render) on NvgHost + YogaHost', async () => {
  const yogaPath = path.join(ROOT, 'runtime/yoga/dist/fish-yoga.js')
  if (!existsSync(yogaPath)) throw new Error('run node runtime/yoga/build.mjs first')
  require(yogaPath)
  const { YogaHost } = await load(`export { YogaHost } from './assets/scripts/host/yoga/index'`)
  const yoga = await YogaHost.create()
  const { host } = await newHost()
  const surface = new MockCanvas(720, 1280)
  host.setSurface(surface)
  const mods = luaFiles(path.join(ROOT, 'runtime/vendor/urhox-libs'), 'urhox-libs/', {})
  mods['shim/yoga.lua'] = readFileSync(path.join(ROOT, 'runtime/shim/yoga.lua'), 'utf8')
  // engine enum constants (owned by the core shim workstream; used read-only here)
  mods['shim/constants.lua'] = readFileSync(path.join(ROOT, 'runtime/shim/constants.lua'), 'utf8')
  const { vm, lua, printed } = await newVM(host, mods)
  yoga.register(vm)
  lua(E2E_PRELUDE)
  const t0 = performance.now()
  const res = lua(`return E2E_RUN()`)
  const ms = performance.now() - t0
  console.log(`     ${res[0]} (Lua ${ms.toFixed(0)} ms incl. module loading)`)
  assert.ok(String(res[0]).startsWith('ok'), String(res[0]) + '\n' + printed.slice(-20).join('\n'))
  assert.equal(host.present(), true)
  const m = surface.ctx
  console.log(`     raster calls: fill ${m.counts.fill || 0}, stroke ${m.counts.stroke || 0}, fillText ${m.counts.fillText || 0}, clip ${m.counts.clip || 0}, drawImage ${m.counts.drawImage || 0}`)
  assert.ok((m.counts.fillText || 0) >= 2, 'labels drawn')
  const texts = m.calls.filter(x => x[0] === 'fillText').map(x => x[1])
  assert.ok(texts.includes('钓鱼塘') && texts.some(t => t.includes('开始')), 'texts: ' + texts.join('|'))
  // second render without changes → skipped
  lua('E2E_RENDER()')
  assert.equal(host.present(), false, 'static UI frame skipped')
})

console.log(failures.length ? `\nFAIL (${failures.length}): ${failures.join(', ')}` : '\nALL PASS')
process.exit(failures.length ? 1 : 0)
