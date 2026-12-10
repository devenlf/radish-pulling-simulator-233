// Asset pipeline checks (run after `node tools/assets/build-gamedata.mjs`):
//   node tools/test-assets.mjs [--quick]
// 1. manifest integrity: every in-use path present, ASCII outputs, files exist with the recorded size,
//    no orphans, text pack complete, uuid:// targets present, WebP/MP3/WOFF2 headers match the manifest.
// 2. every in-use .mdl: parse the original and the shipped compact .mdz, print stats, compare them
//    (structure exact; attributes within the quantization bounds from the .mdz header; triangle sets).
// 3. Cocos conversion (MeshData): z mirrored, winding flipped, bounds, skin bind poses consistent.
// 4. .ani parser on a synthesized file; Manifest path resolution; mp3 loop math; MeshBuilder with a `cc` stub.
// Bundles the TS sources with esbuild (like tools/test.mjs); `cc` is replaced by a small stub.
import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { join, dirname, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import { build } from 'esbuild'
import config from './assets/config.mjs'
import { lameGapless } from './assets/lib/media.mjs'
import { matchGlob } from './assets/lib/util.mjs'

const root = join(dirname(fileURLToPath(import.meta.url)), '..')
const abs = p => join(root, p)
const QUICK = process.argv.includes('--quick')
const t0 = Date.now()

const CC_STUB = `
export class Vec3 { constructor(x = 0, y = 0, z = 0) { this.x = x; this.y = y; this.z = z } }
export class Quat { constructor(x = 0, y = 0, z = 0, w = 1) { this.x = x; this.y = y; this.z = z; this.w = w } }
export class Mat4 {
  constructor() { this.m = new Float32Array(16); this.m[0] = this.m[5] = this.m[10] = this.m[15] = 1 }
  static fromArray(out, a, o = 0) { for (let i = 0; i < 16; i++) out.m[i] = a[i + o]; return out }
}
export class Mesh { constructor(name) { this.name = name } reset(info) { this.struct = info.struct; this.data = info.data } }
export class Skeleton { constructor(name) { this.name = name; this.joints = []; this.bindposes = [] } }
export class Node {
  constructor(name) { this.name = name; this.children = []; this._parent = null }
  get parent() { return this._parent }
  set parent(p) { this._parent = p; p.children.push(this) }
  setPosition(x, y, z) { this.position = [x, y, z] }
  setRotation(q) { this.rotation = q }
  setScale(x, y, z) { this.scale = [x, y, z] }
}
class Attribute { constructor(name, format, isNormalized = false) { this.name = name; this.format = format; this.isNormalized = isNormalized } }
export const gfx = {
  Format: { RG32F: 'RG32F', RGB32F: 'RGB32F', RGBA32F: 'RGBA32F', RGBA8: 'RGBA8', RGBA16UI: 'RGBA16UI' },
  PrimitiveMode: { TRIANGLE_LIST: 'TRIANGLE_LIST', LINE_LIST: 'LINE_LIST', POINT_LIST: 'POINT_LIST' },
  Feature: { ELEMENT_INDEX_UINT: 0 },
  Attribute,
}
export const director = { root: null }
export const assetManager = { loadRemote() { throw new Error('cc stub') }, releaseAsset() {} }
export class Texture2D {}
export class ImageAsset {}
export class AudioClip {}
`

async function bundle() {
  const contents = `
    export * from './assets/scripts/host/res/Mdl.ts'
    export { parseAni, AnimChannel } from './assets/scripts/host/res/Ani.ts'
    export * from './assets/scripts/host/res/MeshData.ts'
    export { meshFromData, createBoneNodes } from './assets/scripts/host/res/MeshBuilder.ts'
    export { GameData } from './assets/scripts/host/res/Res.ts'
    export { GameDataIndex, normalizePath, mp3LoopRegion } from './assets/scripts/host/res/Manifest.ts'
    export { Node as CcNode } from 'cc'
  `
  const out = await build({
    stdin: { contents, resolveDir: root, loader: 'ts', sourcefile: 'test-assets-entry.ts' },
    bundle: true, format: 'esm', platform: 'node', write: false,
    plugins: [{
      name: 'cc-stub',
      setup(b) {
        b.onResolve({ filter: /^cc$/ }, () => ({ path: 'cc', namespace: 'cc-stub' }))
        b.onLoad({ filter: /.*/, namespace: 'cc-stub' }, () => ({ contents: CC_STUB, loader: 'js' }))
      },
    }],
  })
  return import('data:text/javascript;base64,' + Buffer.from(out.outputFiles[0].contents).toString('base64'))
}

const R = await bundle()
let failures = 0
function check(cond, msg) { if (!cond) { failures++; if (failures <= 60) console.error('FAIL ' + msg) } }
const fmt = n => n.toLocaleString('en-US')

// ---- 1. manifest integrity -----------------------------------------------------

const outDir = abs(config.out)
const manifest = JSON.parse(readFileSync(join(outDir, 'manifest.json'), 'utf8'))
const files = manifest.files
const inventory = JSON.parse(readFileSync(abs(config.inventory), 'utf8'))
const textPack = manifest.textPack ? JSON.parse(readFileSync(join(outDir, manifest.textPack), 'utf8')) : {}
{
  const ASCII = /^[A-Za-z0-9._\/-]+$/
  const excluded = p => (config.exclude || []).some(g => matchGlob(g, p))
  let missing = 0
  for (const p of Object.keys(inventory.assets)) if (!excluded(p) && !files[p]) { missing++; check(false, `in-use path missing from manifest: ${p}`) }
  const referenced = new Set(['manifest.json', manifest.textPack].filter(Boolean))
  const kinds = {}
  for (const [p, e] of Object.entries(files)) {
    kinds[e.kind] = (kinds[e.kind] || 0) + 1
    check(ASCII.test(e.out), `non-ASCII output ${e.out}`)
    check(typeof e.bytes === 'number' && e.bytes >= 0, `bad bytes for ${p}`)
    if (e.kind === 'text' && e.packed) {
      check(typeof textPack[p] === 'string', `text pack lacks ${p}`)
      if (typeof textPack[p] === 'string') check(Buffer.byteLength(textPack[p], 'utf8') === e.bytes, `text size mismatch ${p}`)
      continue
    }
    referenced.add(e.out)
    const f = join(outDir, e.out)
    if (!existsSync(f)) { check(false, `output missing: ${e.out} (${p})`); continue }
    check(statSync(f).size === e.bytes, `size mismatch ${e.out}: ${statSync(f).size} vs ${e.bytes}`)
  }
  for (const k of Object.keys(textPack)) check(files[k]?.kind === 'text', `text pack has unknown key ${k}`)
  const walk = (d, out = []) => { for (const e of readdirSync(d, { withFileTypes: true })) { const f = join(d, e.name); if (e.isDirectory()) walk(f, out); else out.push(relative(outDir, f).split('\\').join('/')) } return out }
  const onDisk = walk(outDir)
  for (const f of onDisk) check(referenced.has(f), `orphan output file ${f}`)
  for (const f of onDisk) check(ASCII.test(f), `non-ASCII file on disk ${f}`)
  for (const [id, p] of Object.entries(manifest.uuids || {})) check(!!files[p], `uuid ${id} → ${p} not in manifest`)
  // every uuid:// reference in shipped text resolves
  for (const [p, t] of Object.entries(textPack)) for (const m of t.matchAll(/uuid:\/\/([A-Za-z0-9_-]+)/g)) check(!!manifest.uuids[m[1]], `${p}: unresolved uuid://${m[1]}`)
  console.log(`manifest: ${fmt(Object.keys(files).length)} paths (${Object.entries(kinds).map(([k, n]) => `${k} ${n}`).join(', ')}), ${fmt(onDisk.length)} files on disk, ${Object.keys(manifest.uuids || {}).length} uuids, ${missing} in-use missing`)
}

// headers of binary outputs
{
  const webpSize = b => {
    if (b.toString('ascii', 0, 4) !== 'RIFF' || b.toString('ascii', 8, 12) !== 'WEBP') return null
    const chunk = b.toString('ascii', 12, 16)
    if (chunk === 'VP8X') return [1 + b.readUIntLE(24, 3), 1 + b.readUIntLE(27, 3)]
    if (chunk === 'VP8L') { const v = b.readUInt32LE(21); return [1 + (v & 0x3fff), 1 + ((v >> 14) & 0x3fff)] }
    if (chunk === 'VP8 ') return [b.readUInt16LE(26) & 0x3fff, b.readUInt16LE(28) & 0x3fff]
    return null
  }
  const seen = new Set()
  let images = 0, audio = 0, nonPot = 0, downscaled = 0
  const gapNotes = []
  for (const [p, e] of Object.entries(files)) {
    if (seen.has(e.out) || (e.kind !== 'image' && e.kind !== 'audio' && e.kind !== 'font')) continue
    seen.add(e.out)
    const b = readFileSync(join(outDir, e.out))
    if (e.kind === 'image') {
      images++
      const s = webpSize(b)
      check(s && s[0] === e.width && s[1] === e.height, `${e.out}: WebP size ${s} ≠ manifest ${e.width}x${e.height}`)
      check(e.srcWidth > 0 && e.srcHeight > 0, `${p}: no source size`)
      if ((e.width & (e.width - 1)) || (e.height & (e.height - 1))) nonPot++
      if (e.width < e.srcWidth || e.height < e.srcHeight) downscaled++
    } else if (e.kind === 'audio') {
      audio++
      check(b[0] === 0xff && (b[1] & 0xe0) === 0xe0, `${e.out}: not an MPEG audio frame at byte 0 (ID3?)`)
      const g = lameGapless(b)
      check(!!g, `${e.out}: no LAME/Info tag`)
      if (g && e.mp3) {
        check(g.delay === e.mp3.delay && g.padding === e.mp3.padding, `${e.out}: gapless info differs from manifest`)
        const spf = e.sampleRate >= 32000 ? 1152 : 576
        // exact for loops (mp3LoopRegion relies on it); one-shots may be off by a few samples (ffmpeg's tag)
        const diff = g.frames * spf - (g.delay + e.samples + g.padding)
        if (e.loop) check(diff === 0, `${e.out}: loop length in the LAME tag off by ${diff} samples`)
        else if (diff) gapNotes.push(`${p.split('/').pop()} ${diff > 0 ? '+' : ''}${diff}`)
      }
    } else {
      check(b.toString('ascii', 0, 4) === 'wOF2', `${e.out}: not WOFF2`)
    }
  }
  console.log(`binary headers: ${images} WebP (${nonPot} non-POT UI images, ${downscaled} downscaled), ${audio} MP3, font ok${gapNotes.length ? `; one-shot mp3 tag length deviates (samples): ${gapNotes.join(', ')}` : ''}`)
}

// ---- 2. models: original vs shipped -------------------------------------------------

const tolerances = { pos: 0, uv: 0, nrmDeg: 0, tanDeg: 0, w: 0 }
function compactHeader(buf) {
  const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength)
  const n = view.getUint32(8, true)
  return JSON.parse(buf.toString('utf8', 12, 12 + n))
}
const angleDeg = (ax, ay, az, bx, by, bz) => {
  const la = Math.hypot(ax, ay, az), lb = Math.hypot(bx, by, bz)
  if (la < 1e-6 || lb < 1e-6) return 0
  return Math.acos(Math.max(-1, Math.min(1, (ax * bx + ay * by + az * bz) / (la * lb)))) * 180 / Math.PI
}
function triKeys(idx, n) {
  const t = Math.floor(idx.length / 3), keys = new Float64Array(t)
  for (let i = 0; i < t; i++) {
    let a = idx[i * 3], b = idx[i * 3 + 1], c = idx[i * 3 + 2]
    // rotate smallest first, keeping winding
    if (b < a && b <= c) [a, b, c] = [b, c, a]
    else if (c < a && c < b) [a, b, c] = [c, a, b]
    keys[i] = (a * n + b) * n + c
  }
  return keys.sort()
}

function compareModels(path, A, B, header) {
  const tag = path
  check(A.vertexBuffers.length === B.vertexBuffers.length && A.indexBuffers.length === B.indexBuffers.length && A.geometries.length === B.geometries.length, `${tag}: buffer/geometry counts differ`)
  // vertex buffers
  A.vertexBuffers.forEach((va, vi) => {
    const vb = B.vertexBuffers[vi]
    if (!vb) return
    check(va.vertexCount === vb.vertexCount && va.attributes.length === vb.attributes.length, `${tag} vb${vi}: count/layout differs`)
    check(va.morphRangeStart === vb.morphRangeStart && va.morphRangeCount === vb.morphRangeCount, `${tag} vb${vi}: morph range differs`)
    va.attributes.forEach((aa, ai) => {
      const ab = vb.attributes[ai]
      const h = header.vb[vi].a[ai]
      if (!ab || aa.type !== ab.type || aa.semantic !== ab.semantic || aa.index !== ab.index || aa.components !== ab.components) { check(false, `${tag} vb${vi} attr${ai}: declaration differs`); return }
      const n = va.vertexCount, c = aa.components, x = aa.data, y = ab.data
      if (h.e === 'q16') {
        const tol = h.lo.map((lo, k) => ((h.hi[k] - lo) / (2 ** h.qb[k] - 1)) / 2 * 1.0001 + 4e-7 * Math.max(Math.abs(lo), Math.abs(h.hi[k]), 1))
        let bad = 0
        for (let v = 0; v < n; v++) for (let k = 0; k < c; k++) {
          const d = Math.abs(x[v * c + k] - y[v * c + k])
          if (!(d <= tol[k])) bad++
          if (aa.semantic === 0) tolerances.pos = Math.max(tolerances.pos, d)
          else if (aa.semantic === 4 || aa.semantic === 8) tolerances.uv = Math.max(tolerances.uv, d)
        }
        check(bad === 0, `${tag} vb${vi} attr${ai} (sem ${aa.semantic}): ${bad} components beyond quantization bound`)
      } else if (h.e === 'oct') {
        let worst = 0, wbad = 0
        for (let v = 0; v < n; v++) {
          const o = v * c
          worst = Math.max(worst, angleDeg(x[o], x[o + 1], x[o + 2], y[o], y[o + 1], y[o + 2]))
          if (c === 4 && (x[o + 3] < 0) !== (y[o + 3] < 0)) wbad++
        }
        const lim = c === 4 ? 1.5 : 0.5
        if (c === 4) tolerances.tanDeg = Math.max(tolerances.tanDeg, worst); else tolerances.nrmDeg = Math.max(tolerances.nrmDeg, worst)
        check(worst <= lim, `${tag} vb${vi} attr${ai}: direction error ${worst.toFixed(3)}° > ${lim}°`)
        check(wbad === 0, `${tag} vb${vi} attr${ai}: ${wbad} tangent w signs flipped`)
      } else if (h.e === 'u8n') {
        let worst = 0
        for (let i = 0; i < x.length; i++) worst = Math.max(worst, Math.abs(x[i] - y[i]))
        tolerances.w = Math.max(tolerances.w, worst)
        check(worst <= 2.5 / 255, `${tag} vb${vi} attr${ai}: blend weight error ${worst}`)
      } else {
        let same = x.length === y.length
        for (let i = 0; same && i < x.length; i++) if (x[i] !== y[i] && !(Number.isNaN(x[i]) && Number.isNaN(y[i]))) same = false
        check(same, `${tag} vb${vi} attr${ai} (${h.e}): not bit-exact`)
      }
    })
  })
  // geometry / index ranges
  A.geometries.forEach((ga, gi) => {
    const gb = B.geometries[gi]
    if (!gb) return
    check(JSON.stringify(ga.boneMapping) === JSON.stringify(gb.boneMapping), `${tag} g${gi}: bone mapping differs`)
    check(ga.lods.length === gb.lods.length, `${tag} g${gi}: LOD count differs`)
    ga.lods.forEach((la, li) => {
      const lb = gb.lods[li]
      if (!lb) return
      check(la.distance === lb.distance && la.primitiveType === lb.primitiveType && la.vertexBuffer === lb.vertexBuffer && la.indexCount === lb.indexCount, `${tag} g${gi} l${li}: LOD header differs`)
      const ia = A.indexBuffers[la.indexBuffer].data.subarray(la.indexStart, la.indexStart + la.indexCount)
      const ib = B.indexBuffers[lb.indexBuffer].data.subarray(lb.indexStart, lb.indexStart + lb.indexCount)
      if (la.primitiveType === 0) {
        const n = A.vertexBuffers[la.vertexBuffer].vertexCount + 1
        const ka = triKeys(ia, n), kb = triKeys(ib, n)
        let same = ka.length === kb.length
        for (let i = 0; same && i < ka.length; i++) if (ka[i] !== kb[i]) same = false
        check(same, `${tag} g${gi} l${li}: triangle set differs`)
      } else {
        check(ia.length === ib.length && ia.every((v, i) => v === ib[i]), `${tag} g${gi} l${li}: index sequence differs`)
      }
    })
  })
  // skeleton, bounds
  check(A.bones.length === B.bones.length && A.rootBone === B.rootBone, `${tag}: skeleton differs`)
  A.bones.forEach((ba, i) => {
    const bb = B.bones[i]
    if (!bb) return
    const same = ba.name === bb.name && ba.parentIndex === bb.parentIndex && ba.collisionMask === bb.collisionMask &&
      [...ba.position, ...ba.scale, ba.rotation.w, ba.rotation.x, ba.rotation.y, ba.rotation.z].every((v, k) => Math.abs(v - [...bb.position, ...bb.scale, bb.rotation.w, bb.rotation.x, bb.rotation.y, bb.rotation.z][k]) < 1e-6) &&
      ba.offsetMatrix.every((v, k) => Math.abs(v - bb.offsetMatrix[k]) < 1e-6)
    check(same, `${tag}: bone ${i} (${ba.name}) differs`)
  })
  check([...A.boundingBox.min, ...A.boundingBox.max].every((v, k) => Math.abs(v - [...B.boundingBox.min, ...B.boundingBox.max][k]) < 1e-6), `${tag}: bounding box differs`)
  check(A.morphs.length === B.morphs.length, `${tag}: morph count differs`)
}

// Cocos conversion checks on one model; returns face/normal agreement counts.
function checkMirror(path, M) {
  const d = R.buildMeshData(M)
  const agree = [0, 0]
  for (const part of d.parts) {
    const g = M.geometries[part.geometry], l = g.lods[part.lod]
    const vb = M.vertexBuffers[l.vertexBuffer]
    const srcP = R.findAttribute(vb, R.Semantic.POSITION).data
    const srcN = R.findAttribute(vb, R.Semantic.NORMAL)?.data
    const src = M.indexBuffers[l.indexBuffer].data.subarray(l.indexStart, l.indexStart + l.indexCount)
    const f = new Float32Array(part.vertices)
    const s = part.stride / 4
    const oN = part.attributes.find(a => a.name === 'a_normal')?.offset / 4
    const P = (o, k) => f[o * s + k]
    // bounds of the referenced source vertices, mirrored
    const used = new Set(src)
    const mn = [Infinity, Infinity, Infinity], mx = [-Infinity, -Infinity, -Infinity]
    for (const v of used) for (let k = 0; k < 3; k++) { const x = k === 2 ? -srcP[v * 3 + 2] : srcP[v * 3 + k]; mn[k] = Math.min(mn[k], x); mx[k] = Math.max(mx[k], x) }
    check(part.vertexCount === used.size, `${path} g${part.geometry}: ${part.vertexCount} vertices out vs ${used.size} referenced`)
    check(mn.every((v, k) => v === part.min[k]) && mx.every((v, k) => v === part.max[k]), `${path} g${part.geometry}: part bounds not the mirrored source bounds`)
    if (part.mode !== 'triangles' || l.primitiveType !== 0) continue
    const t = part.indices.length / 3
    check(t === Math.floor(src.length / 3), `${path} g${part.geometry}: triangle count changed`)
    let posBad = 0, nBad = 0
    for (let i = 0; i < t; i++) {
      const o = [part.indices[i * 3], part.indices[i * 3 + 1], part.indices[i * 3 + 2]]
      const sv = [src[i * 3], src[i * 3 + 2], src[i * 3 + 1]] // winding flipped
      for (let k = 0; k < 3; k++) {
        if (P(o[k], 0) !== srcP[sv[k] * 3] || P(o[k], 1) !== srcP[sv[k] * 3 + 1] || P(o[k], 2) !== -srcP[sv[k] * 3 + 2]) posBad++
        if (srcN && oN !== undefined && (P(o[k], oN) !== srcN[sv[k] * 3] || P(o[k], oN + 2) !== -srcN[sv[k] * 3 + 2])) nBad++
      }
      if (srcN && oN !== undefined) {
        // geometric face normal (right-hand rule, Cocos front = CCW) vs. the mean vertex normal
        const ax = P(o[1], 0) - P(o[0], 0), ay = P(o[1], 1) - P(o[0], 1), az = P(o[1], 2) - P(o[0], 2)
        const bx = P(o[2], 0) - P(o[0], 0), by = P(o[2], 1) - P(o[0], 1), bz = P(o[2], 2) - P(o[0], 2)
        const fx = ay * bz - az * by, fy = az * bx - ax * bz, fz = ax * by - ay * bx
        let nx = 0, ny = 0, nz = 0
        for (let k = 0; k < 3; k++) { nx += P(o[k], oN); ny += P(o[k], oN + 1); nz += P(o[k], oN + 2) }
        const dot = fx * nx + fy * ny + fz * nz
        if (dot > 0) agree[0]++
        else if (dot < 0) agree[1]++
      }
    }
    check(posBad === 0, `${path} g${part.geometry}: ${posBad} vertices not (x, y, -z) of the flipped source triangle`)
    check(nBad === 0, `${path} g${part.geometry}: ${nBad} normals not mirrored`)
    const jA = part.attributes.find(a => a.name === 'a_joints')
    if (jA) {
      const u16 = new Uint16Array(part.vertices)
      let bad = 0
      for (let v = 0; v < part.vertexCount; v++) for (let k = 0; k < 4; k++) if (u16[(v * part.stride + jA.offset) / 2 + k] >= M.bones.length) bad++
      check(bad === 0, `${path}: ${bad} joint indices out of range`)
    }
  }
  check(d.min[2] === -M.boundingBox.max[2] && d.max[2] === -M.boundingBox.min[2] && d.min[0] === M.boundingBox.min[0], `${path}: model bounds not mirrored`)
  if (d.skin) checkSkin(path, d.skin)
  return { agree, data: d }
}

// bindpose(i) · bindWorld(i) ≈ I, with bindWorld from the (mirrored) bone TRS chain
function checkSkin(path, skin) {
  const mul = (a, b) => { const o = new Float64Array(16); for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) { let s = 0; for (let k = 0; k < 4; k++) s += a[k * 4 + r] * b[c * 4 + k]; o[c * 4 + r] = s } return o }
  const trs = b => {
    const { x, y, z, w } = b.rotation, [sx, sy, sz] = b.scale
    const m = new Float64Array(16)
    m[0] = (1 - 2 * (y * y + z * z)) * sx; m[1] = 2 * (x * y + w * z) * sx; m[2] = 2 * (x * z - w * y) * sx
    m[4] = 2 * (x * y - w * z) * sy; m[5] = (1 - 2 * (x * x + z * z)) * sy; m[6] = 2 * (y * z + w * x) * sy
    m[8] = 2 * (x * z + w * y) * sz; m[9] = 2 * (y * z - w * x) * sz; m[10] = (1 - 2 * (x * x + y * y)) * sz
    m[12] = b.position[0]; m[13] = b.position[1]; m[14] = b.position[2]; m[15] = 1
    return m
  }
  const world = []
  const get = i => world[i] ??= (skin.bones[i].parent < 0 ? trs(skin.bones[i]) : mul(get(skin.bones[i].parent), trs(skin.bones[i])))
  let worst = 0
  skin.bones.forEach((_, i) => { const p = mul(skin.bindposes[i], get(i)); for (let k = 0; k < 16; k++) worst = Math.max(worst, Math.abs(p[k] - (k % 5 === 0 ? 1 : 0))) })
  check(worst < 2e-3, `${path}: bindpose·bindWorld deviates from identity by ${worst}`)
  check(skin.joints.length === skin.bones.length && new Set(skin.joints).size === skin.joints.length, `${path}: joint paths not unique`)
  return worst
}

const models = Object.entries(files).filter(([, e]) => e.kind === 'model')
const stats = { n: 0, verts: 0, tris: 0, rawBytes: 0, mdzBytes: 0, formats: {}, layouts: {}, lods: 0, skinned: [], agree: [0, 0], parts: 0, u32: 0, notes: new Set(), perModel: [] }
const layoutName = vb => vb.attributes.map(a => ['P', 'N', 'B', 'T', 'UV', 'C', 'W', 'J', 'O'][a.semantic] + (a.index || '') + ':' + ['i', 'f', 'v2', 'v3', 'v4', 'u4', 'u4n'][a.type]).join(' ')
const t1 = Date.now()
for (const [p, e] of (QUICK ? models.slice(0, 25) : models)) {
  const srcFile = join(abs(config.source), p)
  if (!existsSync(srcFile)) { check(false, `${p}: original not found`); continue }
  const raw = readFileSync(srcFile)
  const mdz = readFileSync(join(outDir, e.out))
  let A, B
  try { A = R.parseMdl(raw) } catch (err) { check(false, `${p}: original does not parse: ${err.message}`); continue }
  try { B = R.parseMdl(mdz) } catch (err) { check(false, `${p}: shipped .mdz does not parse: ${err.message}`); continue }
  stats.n++; stats.rawBytes += raw.length; stats.mdzBytes += mdz.length
  stats.formats[A.format] = (stats.formats[A.format] || 0) + 1
  for (const vb of A.vertexBuffers) { const k = layoutName(vb); stats.layouts[k] = (stats.layouts[k] || 0) + 1; stats.verts += vb.vertexCount }
  const tris = R.triangleCount(A)
  stats.tris += tris
  if (A.geometries.some(g => g.lods.length > 1)) stats.lods++
  if (R.isSkinned(A)) stats.skinned.push(`${p} (${A.bones.length} bones)`)
  check(e.triangles === tris && e.bones === A.bones.length && e.skinned === R.isSkinned(A), `${p}: manifest model stats differ`)
  if (B.format === 'UMDZ') compareModels(p, A, B, compactHeader(mdz))
  const { agree, data } = checkMirror(p, B)
  stats.agree[0] += agree[0]; stats.agree[1] += agree[1]
  stats.parts += data.parts.length
  stats.u32 += data.parts.filter(x => x.indices instanceof Uint32Array).length
  for (const n of data.notes) stats.notes.add(n.replace(/^geometry \d+ lod \d+: /, ''))
  stats.perModel.push([p, tris, raw.length, mdz.length])
}
console.log(`models: ${stats.n} checked in ${((Date.now() - t1) / 1000).toFixed(1)} s — ${fmt(stats.verts)} vertices, ${fmt(stats.tris)} triangles (LOD 0), formats ${JSON.stringify(stats.formats)}, ${stats.lods} with LODs`)
console.log(`  bytes: ${(stats.rawBytes / 1e6).toFixed(1)} MB .mdl → ${(stats.mdzBytes / 1e6).toFixed(1)} MB .mdz`)
console.log(`  skinned: ${stats.skinned.join(', ') || 'none'}`)
console.log('  vertex layouts:'); for (const [k, n] of Object.entries(stats.layouts).sort((a, b) => b[1] - a[1])) console.log(`    ${String(n).padStart(4)} × ${k}`)
console.log(`  max error: position ${tolerances.pos.toExponential(2)}, uv ${tolerances.uv.toExponential(2)}, normal ${tolerances.nrmDeg.toFixed(3)}°, tangent ${tolerances.tanDeg.toFixed(3)}°, weights ${(tolerances.w * 255).toFixed(2)}/255`)
const agreeRatio = stats.agree[0] / Math.max(1, stats.agree[0] + stats.agree[1])
console.log(`  Cocos mesh parts: ${stats.parts} (${stats.u32} with 32-bit indices); faces whose CCW normal agrees with vertex normals: ${(agreeRatio * 100).toFixed(2)}%`)
check(agreeRatio > 0.9, `winding vs normals agreement only ${(agreeRatio * 100).toFixed(1)}%`)
if (stats.notes.size) console.log(`  not converted: ${[...stats.notes].join('; ')}`)
console.log('  largest (LOD0 tris):'); for (const [p, t, r, z] of stats.perModel.sort((a, b) => b[1] - a[1]).slice(0, 5)) console.log(`    ${fmt(t).padStart(7)}  ${(r / 1e3).toFixed(0)} KB → ${(z / 1e3).toFixed(0)} KB  ${p}`)

// ---- 3. small unit checks ----------------------------------------------------------

// MeshData edge cases on a synthetic model: strip → list, split without uint32, bounds.
{
  const verts = 70000
  const pos = new Float32Array(verts * 3)
  for (let i = 0; i < verts; i++) { pos[i * 3] = i % 300; pos[i * 3 + 1] = Math.floor(i / 300); pos[i * 3 + 2] = (i % 7) - 3 }
  const idx = new Uint32Array((verts - 2) * 3)
  for (let i = 0; i < verts - 2; i++) { idx[i * 3] = i; idx[i * 3 + 1] = i + 1; idx[i * 3 + 2] = i + 2 }
  const model = {
    format: 'TEST',
    vertexBuffers: [{ vertexCount: verts, attributes: [{ type: 3, semantic: 0, index: 0, components: 3, data: pos }], morphRangeStart: 0, morphRangeCount: 0 }],
    indexBuffers: [{ indexSize: 4, data: idx }, { indexSize: 2, data: new Uint16Array([0, 1, 2, 3, 4]) }],
    geometries: [
      { boneMapping: [], lods: [{ distance: 0, primitiveType: 0, vertexBuffer: 0, indexBuffer: 0, indexStart: 0, indexCount: idx.length }] },
      { boneMapping: [], lods: [{ distance: 0, primitiveType: 3, vertexBuffer: 0, indexBuffer: 1, indexStart: 0, indexCount: 5 }] },
    ],
    morphs: [], bones: [], rootBone: -1,
    boundingBox: { min: [0, 0, -3], max: [299, 233, 3] }, geometryCenters: [],
  }
  const a = R.buildMeshData(model, { uint32: true })
  assert.equal(a.parts.length, 2)
  assert.ok(a.parts[0].indices instanceof Uint32Array)
  // strip 0..4 → Urho triangles (0,1,2) (2,1,3) (2,3,4) → flipped (0,2,1) (2,3,1) (2,4,3)
  assert.equal(a.parts[1].indices.length, 9)
  {
    const f = new Float32Array(a.parts[1].vertices), s = a.parts[1].stride / 4
    const got = [...a.parts[1].indices].map(o => [f[o * s], f[o * s + 1], f[o * s + 2]])
    const want = [0, 2, 1, 2, 3, 1, 2, 4, 3].map(v => [pos[v * 3], pos[v * 3 + 1], -pos[v * 3 + 2]])
    assert.deepEqual(got, want)
  }
  const b = R.buildMeshData(model, { uint32: false })
  const g0 = b.parts.filter(x => x.geometry === 0)
  assert.ok(g0.length >= 2 && g0.every(x => x.indices instanceof Uint16Array && x.vertexCount <= 65535))
  assert.equal(g0.reduce((s, x) => s + x.indices.length, 0), idx.length)
  const packed = R.packMeshData(b)
  for (const bd of packed.bundles) assert.equal(bd.view.offset % 4, 0)
  for (const pr of packed.primitives) assert.equal(pr.indexView.offset % 4, 0)
  // cc wrapper (stubbed cc): structure + skeleton
  const built = R.meshFromData(b, 't')
  assert.equal(built.mesh.struct.primitives.length, b.parts.length)
  assert.equal(built.mesh.struct.vertexBundles[0].attributes[0].name, 'a_position')
  assert.deepEqual(built.parts, b.parts.map(x => x.geometry))
  console.log('PASS MeshData synthetic (strip→list, 16-bit split, packing, meshFromData)')
}

// keeper skeleton through the cc wrapper
{
  const keeper = models.find(([, e]) => e.skinned)
  if (keeper) {
    const M = R.parseMdl(readFileSync(join(outDir, keeper[1].out)))
    const built = R.meshFromData(R.buildMeshData(M), 'keeper')
    assert.equal(built.skeleton.joints.length, M.bones.length)
    const rootNode = new R.CcNode('model')
    const nodes = R.createBoneNodes(built, rootNode)
    // every joint path resolves from the skinning root
    const byPath = p => p.split('/').reduce((n, name) => n && n.children.find(c => c.name === name), rootNode)
    for (let i = 0; i < nodes.length; i++) assert.equal(byPath(built.skeleton.joints[i]), nodes[i])
    console.log(`PASS skeleton (${keeper[0]}: ${nodes.length} bones, joint paths resolve, bindposes·bind pose = I)`)
  }
}

// .ani on a synthesized file
{
  const parts = []
  const str = s => parts.push(Buffer.from(s + '\0', 'utf8'))
  const f32 = (...v) => { const b = Buffer.alloc(4 * v.length); v.forEach((x, i) => b.writeFloatLE(x, i * 4)); parts.push(b) }
  const u32 = v => { const b = Buffer.alloc(4); b.writeUInt32LE(v); parts.push(b) }
  const u8 = v => parts.push(Buffer.from([v]))
  parts.push(Buffer.from('UANI')); str('Wave'); f32(1.5); u32(2)
  str('Root'); u8(3); u32(2); f32(0, 1, 2, 3, 1, 0, 0, 0); f32(1.5, 4, 5, 6, 0.5, 0.5, 0.5, 0.5)
  str('Head'); u8(4); u32(1); f32(0.25, 2, 2, 2)
  const ani = R.parseAni(Buffer.concat(parts))
  assert.equal(ani.name, 'Wave'); assert.equal(ani.length, 1.5); assert.equal(ani.tracks.length, 2)
  assert.deepEqual(ani.tracks[0].keyFrames[1].position, [4, 5, 6])
  assert.deepEqual(ani.tracks[0].keyFrames[1].rotation, { w: 0.5, x: 0.5, y: 0.5, z: 0.5 })
  assert.deepEqual(ani.tracks[1].keyFrames[0], { time: 0.25, scale: [2, 2, 2] })
  assert.throws(() => R.parseAni(Buffer.from('UMDL0000')))
  const anis = Object.keys(files).filter(p => p.toLowerCase().endsWith('.ani'))
  console.log(`PASS Ani (synthetic); in-use .ani files: ${anis.length}`)
}

// Manifest path resolution + mp3 loop math
{
  const idx = new R.GameDataIndex(manifest)
  idx.setTextPack(textPack)
  const someImage = Object.keys(files).find(p => files[p].kind === 'image')
  assert.equal(idx.resolve(someImage), someImage)
  assert.equal(idx.resolve('./' + someImage.replace(/\//g, '\\')), someImage)
  assert.equal(idx.resolve(someImage.toUpperCase()), someImage)
  assert.equal(idx.url(someImage), 'gamedata/' + files[someImage].out)
  const [uuid, target] = Object.entries(manifest.uuids)[0] || []
  if (uuid) assert.equal(idx.resolve('uuid://' + uuid), target)
  const someText = Object.keys(textPack)[0]
  assert.equal(idx.text(someText), textPack[someText])
  assert.equal(idx.url(someText), null)
  assert.equal(idx.resolve('does/not/exist.png'), null)
  assert.equal(R.normalizePath('a/./b/../c//d.png'), 'a/c/d.png')
  assert.ok(idx.list('Textures').every(p => p.startsWith('Textures/') && p.split('/').length === 2))
  const loop = Object.values(files).find(e => e.kind === 'audio' && e.loop && e.mp3)
  if (loop) {
    const { delay, padding } = loop.mp3
    assert.deepEqual(R.mp3LoopRegion(loop, loop.samples), { start: 0, end: loop.samples })
    const untrimmed = delay + loop.samples + padding
    assert.deepEqual(R.mp3LoopRegion(loop, untrimmed), { start: delay + 529, end: delay + 529 + loop.samples })
  }
  console.log('PASS Manifest (resolve, case/backslash/uuid fallback, text pack, loop region)')
}

if (failures) { console.error(`\n${failures} check(s) failed`); process.exit(1) }
console.log(`\nall asset checks passed (${((Date.now() - t0) / 1000).toFixed(1)} s)`)
