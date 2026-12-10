// Build-time encoder for the compact "UMDZ" model container. The runtime decoder is
// assets/scripts/host/res/MdlCompact.ts (format notes there). Bundled by esbuild from
// tools/assets/build-gamedata.mjs and tools/test-assets.mjs.
//
// Lossy but bounded: positions are quantized to an absolute step (default 0.2 mm, capped at
// 16 bits per axis), texcoords to 1/16384 (≈ 1/8 texel at 2048 px), normals to 10-bit and
// tangents to 8-bit octahedral, blend weights to 1/255. Triangles of a triangle-list index
// range are re-ordered (sorted by smallest vertex index) and rotated so the smallest index
// comes first — winding is preserved. Everything else (bones, bboxes, LODs, morphs) is exact.
import { ElementType, Semantic, PrimitiveType } from '../../../assets/scripts/host/res/MdlFormat'
import type { MdlModel, MdlAttribute } from '../../../assets/scripts/host/res/MdlFormat'
import { COMPACT_MAGIC, COMPACT_VERSION } from '../../../assets/scripts/host/res/MdlCompact'
import type { CompactHeader, CompactAttrHeader } from '../../../assets/scripts/host/res/MdlCompact'

export interface EncodeOptions {
  /** Absolute position quantization step in model units (default 0.0002). */
  posPrecision?: number
  /** Minimum bits per position axis, so tiny (scaled-up) models keep relative precision (default 12). */
  minPosBits?: number
  /** Texcoord quantization step (default 1/16384). Needs > 16 bits → stored as f32. */
  texPrecision?: number
  /** Octahedral bits per component for normals/binormals (default 10). */
  normalBits?: number
  /** Octahedral bits per component for tangents (default 8). */
  tangentBits?: number
  /** Sort + rotate triangles of triangle-list ranges for better index coding (default true). */
  sortTriangles?: boolean
  /** Optional per-stream size probe (e.g. deflate) for measurements. */
  probe?: (bytes: Uint8Array) => number
}

export interface EncodeStats {
  /** raw bytes per stream key ("semantic.index:encoding", "idx") */
  attrs: Record<string, number>
  /** probe() result per stream key */
  probed: Record<string, number>
  sortedRanges: number
}

class Out {
  chunks: Uint8Array[] = []
  length = 0
  push(b: Uint8Array): void {
    this.chunks.push(b)
    this.length += b.length
    const pad = (4 - (this.length & 3)) & 3
    if (pad) { this.chunks.push(new Uint8Array(pad)); this.length += pad }
  }
  concat(): Uint8Array {
    const out = new Uint8Array(this.length)
    let p = 0
    for (const c of this.chunks) { out.set(c, p); p += c.length }
    return out
  }
}

function cat(parts: Uint8Array[]): Uint8Array {
  const out = new Uint8Array(parts.reduce((s, p) => s + p.length, 0))
  let o = 0
  for (const p of parts) { out.set(p, o); o += p.length }
  return out
}

/** u16 values (strided) → delta (mod 2^16) → [lo plane][hi plane] */
function plane16(values: ArrayLike<number>, count: number, stride: number, offset: number): Uint8Array {
  const out = new Uint8Array(count * 2)
  let prev = 0
  for (let k = 0; k < count; k++) {
    const v = values[k * stride + offset] & 0xffff
    const d = (v - prev) & 0xffff
    prev = v
    out[k] = d & 0xff
    out[count + k] = d >> 8
  }
  return out
}

function octWrap(px: number, py: number, z: number): [number, number] {
  if (z >= 0) return [px, py]
  return [(1 - Math.abs(py)) * (px >= 0 ? 1 : -1), (1 - Math.abs(px)) * (py >= 0 ? 1 : -1)]
}

/** Octahedral encode with the best rounding (by angular error) among floor/ceil candidates. */
export function octEncode(x: number, y: number, z: number, max: number): [number, number] {
  const len = Math.hypot(x, y, z)
  if (!(len > 0)) return [0, 0]
  x /= len; y /= len; z /= len
  const l1 = Math.abs(x) + Math.abs(y) + Math.abs(z)
  const [px, py] = octWrap(x / l1, y / l1, z)
  let best: [number, number] = [Math.round(px * max), Math.round(py * max)], bestDot = -2
  for (const fx of [Math.floor(px * max), Math.ceil(px * max)]) {
    for (const fy of [Math.floor(py * max), Math.ceil(py * max)]) {
      const qx0 = fx / max, qy0 = fy / max
      const qz = 1 - Math.abs(qx0) - Math.abs(qy0)
      const [qx, qy] = octWrap(qx0, qy0, qz)
      const l = Math.hypot(qx, qy, qz) || 1
      const dot = (qx * x + qy * y + qz * z) / l
      if (dot > bestDot) { bestDot = dot; best = [fx, fy] }
    }
  }
  return best
}

function bitsFor(range: number, step: number): number {
  if (!(range > 0)) return 1
  return Math.max(1, Math.ceil(Math.log2(range / step + 1)))
}

function encodeAttr(a: MdlAttribute, n: number, opt: Required<EncodeOptions>): { h: CompactAttrHeader, bytes: Uint8Array } {
  const base = { t: a.type, s: a.semantic, i: a.index }
  const isFloat = a.type >= ElementType.FLOAT && a.type <= ElementType.VECTOR4
  const d = a.data
  const c = a.components
  if (isFloat) {
    let finite = true
    for (let k = 0; k < d.length; k++) if (!Number.isFinite(d[k])) { finite = false; break }
    const unit = a.semantic === Semantic.NORMAL || a.semantic === Semantic.BINORMAL || a.semantic === Semantic.TANGENT
    if (finite && unit && c >= 3) {
      const bits = a.semantic === Semantic.TANGENT ? opt.tangentBits : opt.normalBits
      const max = (1 << (bits - 1)) - 1
      const q = new Int16Array(n * 2)
      for (let v = 0; v < n; v++) {
        const [x, y] = octEncode(d[v * c], d[v * c + 1], d[v * c + 2], max)
        q[v * 2] = x; q[v * 2 + 1] = y
      }
      const parts = [plane16(q, n, 2, 0), plane16(q, n, 2, 1)]
      if (c === 4) {
        const s = new Uint8Array(n)
        for (let v = 0; v < n; v++) s[v] = d[v * 4 + 3] < 0 ? 1 : 0
        parts.push(s)
      }
      return { h: { ...base, e: 'oct', bits, bytes: 0 }, bytes: cat(parts) }
    }
    if (finite && a.semantic === Semantic.BLENDWEIGHTS && c === 4) {
      const out = new Uint8Array(n * 4)
      for (let v = 0; v < n; v++) {
        const w = [d[v * 4], d[v * 4 + 1], d[v * 4 + 2], d[v * 4 + 3]].map(x => Math.max(0, x))
        const sum = w[0] + w[1] + w[2] + w[3]
        if (!(sum > 0)) continue
        const q = w.map(x => Math.round(x / sum * 255))
        let big = 0
        for (let j = 1; j < 4; j++) if (q[j] > q[big]) big = j
        q[big] += 255 - (q[0] + q[1] + q[2] + q[3]) // keep the sum exactly 255
        for (let j = 0; j < 4; j++) out[j * n + v] = q[j]
      }
      return { h: { ...base, e: 'u8n', bytes: 0 }, bytes: out }
    }
    if (finite) {
      const lo: number[] = [], hi: number[] = []
      for (let j = 0; j < c; j++) { lo.push(n ? Infinity : 0); hi.push(n ? -Infinity : 0) }
      for (let k = 0; k < d.length; k++) { const j = k % c; if (d[k] < lo[j]) lo[j] = d[k]; if (d[k] > hi[j]) hi[j] = d[k] }
      const step = a.semantic === Semantic.POSITION ? opt.posPrecision : opt.texPrecision
      const minBits = a.semantic === Semantic.POSITION ? opt.minPosBits : 1
      const qb = lo.map((l, j) => Math.min(16, Math.max(minBits, bitsFor(hi[j] - l, step))))
      const tooCoarse = a.semantic !== Semantic.POSITION && lo.some((l, j) => (hi[j] - l) / 65535 > step)
      if (!tooCoarse) {
        const q = new Uint16Array(n * c)
        for (let k = 0; k < d.length; k++) {
          const j = k % c
          const range = hi[j] - lo[j]
          const qmax = 2 ** qb[j] - 1
          q[k] = range > 0 ? Math.round((d[k] - lo[j]) / range * qmax) : 0
        }
        const parts: Uint8Array[] = []
        for (let j = 0; j < c; j++) parts.push(plane16(q, n, c, j))
        return { h: { ...base, e: 'q16', lo, hi, qb, bytes: 0 }, bytes: cat(parts) }
      }
    }
    const out = new Uint8Array(n * c * 4)
    const view = new DataView(out.buffer)
    for (let j = 0; j < c; j++) for (let v = 0; v < n; v++) view.setFloat32((j * n + v) * 4, d[v * c + j], true)
    return { h: { ...base, e: 'f32', bytes: 0 }, bytes: out }
  }
  if (a.type === ElementType.UBYTE4 || a.type === ElementType.UBYTE4_NORM) {
    const out = new Uint8Array(n * 4)
    for (let j = 0; j < 4; j++) for (let v = 0; v < n; v++) out[j * n + v] = d[v * 4 + j]
    return { h: { ...base, e: 'b4', bytes: 0 }, bytes: out }
  }
  const out = new Uint8Array(n * c * 4)
  const view = new DataView(out.buffer)
  for (let j = 0; j < c; j++) for (let v = 0; v < n; v++) view.setInt32((j * n + v) * 4, d[v * c + j], true)
  return { h: { ...base, e: 'i32', bytes: 0 }, bytes: out }
}

class Varints {
  bytes: number[] = []
  zz(value: number): void {
    let z = value >= 0 ? value * 2 : -value * 2 - 1
    while (z >= 0x80) { this.bytes.push((z % 0x80) | 0x80); z = Math.floor(z / 0x80) }
    this.bytes.push(z)
  }
  done(): Uint8Array { return Uint8Array.from(this.bytes) }
}

/**
 * Index buffer is triangle-codable when every LOD range using it is a triangle list aligned to
 * whole triangles. Sorting is allowed when those ranges are pairwise disjoint or identical.
 */
function triangleRanges(m: MdlModel, ibi: number): { ok: boolean, sortable: Array<[number, number]> } {
  const ib = m.indexBuffers[ibi].data
  if (ib.length % 3) return { ok: false, sortable: [] }
  const ranges = new Map<string, [number, number]>()
  for (const g of m.geometries) for (const l of g.lods) {
    if (l.indexBuffer !== ibi) continue
    if (l.primitiveType !== PrimitiveType.TRIANGLE_LIST || l.indexStart % 3 || l.indexCount % 3) return { ok: false, sortable: [] }
    ranges.set(`${l.indexStart}:${l.indexCount}`, [l.indexStart, l.indexStart + l.indexCount])
  }
  const list = [...ranges.values()].sort((x, y) => x[0] - y[0])
  for (let k = 1; k < list.length; k++) if (list[k][0] < list[k - 1][1]) return { ok: true, sortable: [] }
  return { ok: true, sortable: list }
}

/** Rotate each triangle so its smallest index comes first (winding preserved); sort ranges by it. */
function prepareTriangles(ib: Uint16Array | Uint32Array, sortable: Array<[number, number]>, sort: boolean): number {
  for (let t = 0; t < ib.length; t += 3) {
    const a = ib[t], b = ib[t + 1], c = ib[t + 2]
    if (b < a && b <= c) { ib[t] = b; ib[t + 1] = c; ib[t + 2] = a } else if (c < a && c < b) { ib[t] = c; ib[t + 1] = a; ib[t + 2] = b }
  }
  if (!sort) return 0
  for (const [s, e] of sortable) {
    const tris: number[][] = []
    for (let t = s; t < e; t += 3) tris.push([ib[t], ib[t + 1], ib[t + 2], t])
    tris.sort((x, y) => x[0] - y[0] || x[3] - y[3])
    tris.forEach((tri, k) => { ib[s + k * 3] = tri[0]; ib[s + k * 3 + 1] = tri[1]; ib[s + k * 3 + 2] = tri[2] })
  }
  return sortable.length
}

export function encodeCompactModel(model: MdlModel, options: EncodeOptions = {}): { bytes: Uint8Array, stats: EncodeStats } {
  const opt: Required<EncodeOptions> = {
    posPrecision: options.posPrecision ?? 0.0002,
    minPosBits: options.minPosBits ?? 12,
    texPrecision: options.texPrecision ?? 1 / 16384,
    normalBits: options.normalBits ?? 10,
    tangentBits: options.tangentBits ?? 8,
    sortTriangles: options.sortTriangles ?? true,
    probe: options.probe ?? (() => 0),
  }
  const m = model
  const stats: EncodeStats = { attrs: {}, probed: {}, sortedRanges: 0 }
  const note = (key: string, bytes: Uint8Array): void => {
    stats.attrs[key] = (stats.attrs[key] || 0) + bytes.length
    stats.probed[key] = (stats.probed[key] || 0) + opt.probe(bytes)
  }
  const body = new Out()
  const header: CompactHeader = { v: COMPACT_VERSION, vb: [], ib: [], g: [], m: [], b: [], bb: [], gc: [] }
  for (const vb of m.vertexBuffers) {
    const attrs: CompactAttrHeader[] = []
    for (const a of vb.attributes) {
      const { h, bytes } = encodeAttr(a, vb.vertexCount, opt)
      h.bytes = bytes.length
      attrs.push(h)
      body.push(bytes)
      note(`${a.semantic}.${a.index}:${h.e}`, bytes)
    }
    header.vb.push({ n: vb.vertexCount, mr: [vb.morphRangeStart, vb.morphRangeCount], a: attrs })
  }
  m.indexBuffers.forEach((ib, ibi) => {
    let max = 0
    for (let k = 0; k < ib.data.length; k++) if (ib.data[k] > max) max = ib.data[k]
    const sz = max < 65536 ? 2 : 4
    const { ok, sortable } = triangleRanges(m, ibi)
    if (ok) {
      stats.sortedRanges += prepareTriangles(ib.data, sortable, opt.sortTriangles)
      const s0 = new Varints(), s1 = new Varints(), s2 = new Varints()
      let prevA = 0
      for (let t = 0; t < ib.data.length; t += 3) {
        const a = ib.data[t]
        s0.zz(a - prevA); prevA = a
        s1.zz(ib.data[t + 1] - a)
        s2.zz(ib.data[t + 2] - a)
      }
      const parts = [s0.done(), s1.done(), s2.done()]
      const bytes = cat(parts)
      header.ib.push({ n: ib.data.length, sz, e: 'tri', parts: parts.map(p => p.length), bytes: bytes.length })
      body.push(bytes)
      note('idx', bytes)
    } else {
      const s = new Varints()
      let prev = 0
      for (let k = 0; k < ib.data.length; k++) { s.zz(ib.data[k] - prev); prev = ib.data[k] }
      const bytes = s.done()
      header.ib.push({ n: ib.data.length, sz, e: 'idxd', bytes: bytes.length })
      body.push(bytes)
      note('idx', bytes)
    }
  })
  for (const g of m.geometries) {
    header.g.push({ bm: g.boneMapping.slice(), l: g.lods.map(l => [l.distance, l.primitiveType, l.vertexBuffer, l.indexBuffer, l.indexStart, l.indexCount]) })
  }
  for (const mo of m.morphs) {
    const b = mo.buffers.map(buf => {
      const parts = [buf.positions, buf.normals, buf.tangents].filter((x): x is Float32Array => !!x)
      const out = new Uint8Array(buf.vertexCount * 4 + parts.reduce((s, p) => s + p.length * 4, 0))
      const view = new DataView(out.buffer)
      let p = 0
      for (let k = 0; k < buf.vertexCount; k++, p += 4) view.setUint32(p, buf.indices[k], true)
      for (const arr of parts) for (let k = 0; k < arr.length; k++, p += 4) view.setFloat32(p, arr[k], true)
      body.push(out)
      note('morph', out)
      return { vb: buf.vertexBuffer, mask: buf.elementMask, n: buf.vertexCount, bytes: out.length }
    })
    header.m.push({ name: mo.name, b })
  }
  header.b = m.bones.map(b => ({
    n: b.name, p: b.parentIndex,
    t: [...b.position], r: [b.rotation.w, b.rotation.x, b.rotation.y, b.rotation.z], s: [...b.scale],
    o: Array.from(b.offsetMatrix), c: b.collisionMask, rad: b.radius,
    bb: [...b.boundingBox.min, ...b.boundingBox.max],
  }))
  header.bb = [...m.boundingBox.min, ...m.boundingBox.max]
  header.gc = m.geometryCenters.map(c => [...c])

  const json = new TextEncoder().encode(JSON.stringify(header))
  const pre = new Uint8Array(12)
  const pv = new DataView(pre.buffer)
  for (let k = 0; k < 4; k++) pre[k] = COMPACT_MAGIC.charCodeAt(k)
  pv.setUint32(4, COMPACT_VERSION, true)
  pv.setUint32(8, json.length, true)
  const out = new Out()
  out.push(pre)
  out.push(json)
  const bodyBytes = body.concat()
  return { bytes: cat([out.concat(), bodyBytes]), stats }
}
