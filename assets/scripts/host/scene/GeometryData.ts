// Lua 侧几何数据 → MeshPart（Cocos 空间）：CustomGeometry 浮点流、VertexBuffer/IndexBuffer、three.js 程序化几何体。
// 坐标约定见 docs/port/RUNTIME.md：Urho → Cocos 位置/法线/切线 z 取反、三角形绕序翻转、切线 w 保持。
import type { AttrLayout, MeshPart, PartMode } from '../res/MeshData'
import type { Vec3 } from '../res/MdlFormat'

// Urho PrimitiveType
const TRIANGLE_LIST = 0, LINE_LIST = 1, POINT_LIST = 2, TRIANGLE_STRIP = 3, LINE_STRIP = 4, TRIANGLE_FAN = 5
// CustomGeometry 元素掩码
const MASK_NORMAL = 2, MASK_COLOR = 4, MASK_TEXCOORD1 = 8, MASK_TANGENT = 128

/** 统一的中间格式：Cocos 空间、已翻转绕序的三角形/线/点 */
export interface RawGeometry {
  mode: PartMode
  count: number
  pos: Float32Array
  nrm: Float32Array | null
  uv: Float32Array | null
  col: Uint8Array | null
  tan: Float32Array | null
  idx: Uint32Array
}

const LAYOUT: AttrLayout[] = [
  { name: 'a_position', format: 'RGB32F', normalized: false, offset: 0 },
  { name: 'a_normal', format: 'RGB32F', normalized: false, offset: 12 },
  { name: 'a_texCoord', format: 'RG32F', normalized: false, offset: 24 },
  { name: 'a_tangent', format: 'RGBA32F', normalized: false, offset: 32 },
  { name: 'a_color', format: 'RGBA8', normalized: true, offset: 48 },
]
const STRIDE = 52

/** RawGeometry → MeshPart（固定布局：位置、法线、UV、切线、顶点色；缺的通道补默认值） */
export function toMeshPart(g: RawGeometry, geometry: number): MeshPart {
  const n = g.count
  const buf = new ArrayBuffer(n * STRIDE)
  const f = new Float32Array(buf)
  const u8 = new Uint8Array(buf)
  const min: Vec3 = [Infinity, Infinity, Infinity], max: Vec3 = [-Infinity, -Infinity, -Infinity]
  for (let i = 0; i < n; i++) {
    const o = (i * STRIDE) >> 2
    const x = g.pos[i * 3], y = g.pos[i * 3 + 1], z = g.pos[i * 3 + 2]
    f[o] = x; f[o + 1] = y; f[o + 2] = z
    if (x < min[0]) min[0] = x; if (y < min[1]) min[1] = y; if (z < min[2]) min[2] = z
    if (x > max[0]) max[0] = x; if (y > max[1]) max[1] = y; if (z > max[2]) max[2] = z
    if (g.nrm) { f[o + 3] = g.nrm[i * 3]; f[o + 4] = g.nrm[i * 3 + 1]; f[o + 5] = g.nrm[i * 3 + 2] } else f[o + 4] = 1
    if (g.uv) { f[o + 6] = g.uv[i * 2]; f[o + 7] = g.uv[i * 2 + 1] }
    if (g.tan) { f[o + 8] = g.tan[i * 4]; f[o + 9] = g.tan[i * 4 + 1]; f[o + 10] = g.tan[i * 4 + 2]; f[o + 11] = g.tan[i * 4 + 3] }
    // 没有切线：留 0，着色器用 +X 兜底（与 shaders.md 一致）
    const c = i * STRIDE + 48
    if (g.col) { u8[c] = g.col[i * 4]; u8[c + 1] = g.col[i * 4 + 1]; u8[c + 2] = g.col[i * 4 + 2]; u8[c + 3] = g.col[i * 4 + 3] }
    else { u8[c] = 255; u8[c + 1] = 255; u8[c + 2] = 255; u8[c + 3] = 255 }
  }
  if (n === 0) { min[0] = min[1] = min[2] = 0; max[0] = max[1] = max[2] = 0 }
  const indices = n <= 65535 ? Uint16Array.from(g.idx) : g.idx
  return { geometry, lod: 0, mode: g.mode, vertexCount: n, stride: STRIDE, attributes: LAYOUT, vertices: buf, indices, min, max }
}

/** Urho 图元 → 三角形/线列表索引（Cocos 绕序：三角形翻转） */
function listIndices(prim: number, verts: number, src: ArrayLike<number> | null): { mode: PartMode; idx: Uint32Array } {
  const at = (i: number): number => (src ? src[i] : i)
  const len = src ? src.length : verts
  const out: number[] = []
  let mode: PartMode = 'triangles'
  switch (prim) {
    case TRIANGLE_LIST:
      for (let i = 0; i + 2 < len; i += 3) out.push(at(i), at(i + 2), at(i + 1))
      break
    case TRIANGLE_STRIP:
      for (let i = 0; i + 2 < len; i++) {
        if (i & 1) out.push(at(i + 1), at(i + 2), at(i))
        else out.push(at(i), at(i + 2), at(i + 1))
      }
      break
    case TRIANGLE_FAN:
      for (let i = 1; i + 1 < len; i++) out.push(at(0), at(i + 1), at(i))
      break
    case LINE_LIST:
      mode = 'lines'
      for (let i = 0; i + 1 < len; i += 2) out.push(at(i), at(i + 1))
      break
    case LINE_STRIP:
      mode = 'lines'
      for (let i = 0; i + 1 < len; i++) out.push(at(i), at(i + 1))
      break
    case POINT_LIST:
      mode = 'points'
      for (let i = 0; i < len; i++) out.push(at(i))
      break
  }
  return { mode, idx: Uint32Array.from(out) }
}

/**
 * CustomGeometry 一个几何体：float32 流，每顶点依次 pos3 [nrm3] [col4] [uv2] [tan4]（按 mask），Urho 空间。
 */
export function fromCustomFloats(prim: number, count: number, mask: number, bytes: Uint8Array): RawGeometry {
  const src = new Float32Array(bytes.buffer, bytes.byteOffset, bytes.byteLength >> 2)
  const per = 3 + (mask & MASK_NORMAL ? 3 : 0) + (mask & MASK_COLOR ? 4 : 0) + (mask & MASK_TEXCOORD1 ? 2 : 0) + (mask & MASK_TANGENT ? 4 : 0)
  count = Math.min(count, Math.floor(src.length / per))
  const pos = new Float32Array(count * 3)
  const nrm = mask & MASK_NORMAL ? new Float32Array(count * 3) : null
  const col = mask & MASK_COLOR ? new Uint8Array(count * 4) : null
  const uv = mask & MASK_TEXCOORD1 ? new Float32Array(count * 2) : null
  const tan = mask & MASK_TANGENT ? new Float32Array(count * 4) : null
  for (let i = 0; i < count; i++) {
    let k = i * per
    pos[i * 3] = src[k]; pos[i * 3 + 1] = src[k + 1]; pos[i * 3 + 2] = -src[k + 2]; k += 3
    if (nrm) { nrm[i * 3] = src[k]; nrm[i * 3 + 1] = src[k + 1]; nrm[i * 3 + 2] = -src[k + 2]; k += 3 }
    if (col) { for (let c = 0; c < 4; c++) col[i * 4 + c] = Math.max(0, Math.min(255, Math.round(src[k + c] * 255))); k += 4 }
    if (uv) { uv[i * 2] = src[k]; uv[i * 2 + 1] = src[k + 1]; k += 2 }
    if (tan) { tan[i * 4] = src[k]; tan[i * 4 + 1] = src[k + 1]; tan[i * 4 + 2] = -src[k + 2]; tan[i * 4 + 3] = src[k + 3] }
  }
  const { mode, idx } = listIndices(prim, count, null)
  return { mode, count, pos, nrm, uv, col, tan, idx }
}

// VertexBuffer 布局 "sem:type:index,..."
const TYPE_SIZE = [4, 4, 8, 12, 16, 4, 4]
const SEM_POSITION = 0, SEM_NORMAL = 1, SEM_TANGENT = 3, SEM_TEXCOORD = 4, SEM_COLOR = 5
const TYPE_VECTOR2 = 2, TYPE_VECTOR3 = 3, TYPE_VECTOR4 = 4, TYPE_UBYTE4 = 5, TYPE_UBYTE4_NORM = 6

export interface VertexLayout { stride: number; elements: Array<{ sem: number; type: number; index: number; offset: number }> }

export function parseLayout(layout: string): VertexLayout {
  const elements: VertexLayout['elements'] = []
  let offset = 0
  for (const part of layout.split(',')) {
    if (!part) continue
    const [sem, type, index] = part.split(':').map(Number)
    elements.push({ sem, type, index: index || 0, offset })
    offset += TYPE_SIZE[type] ?? 0
  }
  return { stride: offset, elements }
}

/** VertexBuffer + IndexBuffer + draw range → RawGeometry（Urho → Cocos） */
export function fromBuffers(layout: VertexLayout, vdata: Uint8Array, vcount: number, idata: Uint8Array | null, isize: number,
  prim: number, indexStart: number, indexCount: number, vertexStart: number, vertexCount: number): RawGeometry {
  const dv = new DataView(vdata.buffer, vdata.byteOffset, vdata.byteLength)
  const vs = Math.max(0, vertexStart), ve = Math.min(vcount, vertexStart + (vertexCount || vcount))
  const n = Math.max(0, ve - vs)
  const pos = new Float32Array(n * 3)
  let nrm: Float32Array | null = null, uv: Float32Array | null = null, col: Uint8Array | null = null, tan: Float32Array | null = null
  const find = (sem: number, index = 0) => layout.elements.find(e => e.sem === sem && e.index === index)
  const eP = find(SEM_POSITION), eN = find(SEM_NORMAL), eT = find(SEM_TEXCOORD), eC = find(SEM_COLOR), eG = find(SEM_TANGENT)
  if (eN) nrm = new Float32Array(n * 3)
  if (eT) uv = new Float32Array(n * 2)
  if (eC) col = new Uint8Array(n * 4)
  if (eG) tan = new Float32Array(n * 4)
  const S = layout.stride
  for (let i = 0; i < n; i++) {
    const base = (vs + i) * S
    if (base + S > vdata.byteLength) break
    if (eP) { const o = base + eP.offset; pos[i * 3] = dv.getFloat32(o, true); pos[i * 3 + 1] = dv.getFloat32(o + 4, true); pos[i * 3 + 2] = -dv.getFloat32(o + 8, true) }
    if (eN && nrm) { const o = base + eN.offset; nrm[i * 3] = dv.getFloat32(o, true); nrm[i * 3 + 1] = dv.getFloat32(o + 4, true); nrm[i * 3 + 2] = -dv.getFloat32(o + 8, true) }
    if (eT && uv && (eT.type === TYPE_VECTOR2 || eT.type === TYPE_VECTOR3 || eT.type === TYPE_VECTOR4)) {
      const o = base + eT.offset; uv[i * 2] = dv.getFloat32(o, true); uv[i * 2 + 1] = dv.getFloat32(o + 4, true)
    }
    if (eC && col) {
      const o = base + eC.offset
      if (eC.type === TYPE_UBYTE4 || eC.type === TYPE_UBYTE4_NORM) for (let c = 0; c < 4; c++) col[i * 4 + c] = vdata[o + c]
      else if (eC.type === TYPE_VECTOR4) for (let c = 0; c < 4; c++) col[i * 4 + c] = Math.max(0, Math.min(255, Math.round(dv.getFloat32(o + c * 4, true) * 255)))
    }
    if (eG && tan && eG.type === TYPE_VECTOR4) {
      const o = base + eG.offset
      tan[i * 4] = dv.getFloat32(o, true); tan[i * 4 + 1] = dv.getFloat32(o + 4, true)
      tan[i * 4 + 2] = -dv.getFloat32(o + 8, true); tan[i * 4 + 3] = dv.getFloat32(o + 12, true)
    }
  }
  let src: Uint32Array | null = null
  if (idata && isize) {
    const total = Math.floor(idata.byteLength / isize)
    const s = Math.max(0, indexStart), e = Math.min(total, s + indexCount)
    src = new Uint32Array(Math.max(0, e - s))
    const idv = new DataView(idata.buffer, idata.byteOffset, idata.byteLength)
    for (let i = 0; i < src.length; i++) {
      const v = isize === 4 ? idv.getUint32((s + i) * 4, true) : idv.getUint16((s + i) * 2, true)
      src[i] = Math.max(0, Math.min(n - 1, v - vs))
    }
  }
  const { mode, idx } = listIndices(prim, n, src)
  return { mode, count: n, pos, nrm, uv, col, tan, idx }
}

/**
 * three.js 几何体输出 → RawGeometry。
 * 参数化形体：three 渲染效果 = Cocos 直接使用（不镜像）；UV v 翻转（three 贴图 flipY）。
 * 显式坐标形体（EXPLICIT）：坐标就是 Urho 世界坐标 → 按常规 Urho→Cocos 转换。
 */
export function fromThree(g: { positions: Float32Array; normals: Float32Array; uvs: Float32Array | null; indices: Uint32Array }, explicit: boolean): RawGeometry {
  const n = g.positions.length / 3
  const pos = new Float32Array(g.positions)
  const nrm = new Float32Array(g.normals)
  const uv = g.uvs ? new Float32Array(g.uvs) : null
  const idx = new Uint32Array(g.indices.length)
  if (explicit) {
    for (let i = 0; i < n; i++) { pos[i * 3 + 2] = -pos[i * 3 + 2]; nrm[i * 3 + 2] = -nrm[i * 3 + 2] }
    for (let i = 0; i + 2 < idx.length; i += 3) { idx[i] = g.indices[i]; idx[i + 1] = g.indices[i + 2]; idx[i + 2] = g.indices[i + 1] }
  } else {
    idx.set(g.indices)
    if (uv) for (let i = 0; i < n; i++) uv[i * 2 + 1] = 1 - uv[i * 2 + 1]
  }
  const tan = uv ? computeTangents(pos, nrm, uv, idx) : null
  return { mode: 'triangles', count: n, pos, nrm, uv, col: null, tan, idx }
}

/** Cocos 约定（bitangent = cross(N, T) · w）的切线 */
export function computeTangents(pos: Float32Array, nrm: Float32Array, uv: Float32Array, idx: Uint32Array): Float32Array {
  const n = pos.length / 3
  const t1 = new Float32Array(n * 3), t2 = new Float32Array(n * 3)
  for (let i = 0; i + 2 < idx.length; i += 3) {
    const a = idx[i], b = idx[i + 1], c = idx[i + 2]
    const x1 = pos[b * 3] - pos[a * 3], y1 = pos[b * 3 + 1] - pos[a * 3 + 1], z1 = pos[b * 3 + 2] - pos[a * 3 + 2]
    const x2 = pos[c * 3] - pos[a * 3], y2 = pos[c * 3 + 1] - pos[a * 3 + 1], z2 = pos[c * 3 + 2] - pos[a * 3 + 2]
    const s1 = uv[b * 2] - uv[a * 2], v1 = uv[b * 2 + 1] - uv[a * 2 + 1]
    const s2 = uv[c * 2] - uv[a * 2], v2 = uv[c * 2 + 1] - uv[a * 2 + 1]
    const d = s1 * v2 - s2 * v1
    const r = Math.abs(d) < 1e-12 ? 0 : 1 / d
    const sx = (v2 * x1 - v1 * x2) * r, sy = (v2 * y1 - v1 * y2) * r, sz = (v2 * z1 - v1 * z2) * r
    const tx = (s1 * x2 - s2 * x1) * r, ty = (s1 * y2 - s2 * y1) * r, tz = (s1 * z2 - s2 * z1) * r
    for (const v of [a, b, c]) {
      t1[v * 3] += sx; t1[v * 3 + 1] += sy; t1[v * 3 + 2] += sz
      t2[v * 3] += tx; t2[v * 3 + 1] += ty; t2[v * 3 + 2] += tz
    }
  }
  const out = new Float32Array(n * 4)
  for (let i = 0; i < n; i++) {
    const nx = nrm[i * 3], ny = nrm[i * 3 + 1], nz = nrm[i * 3 + 2]
    let tx = t1[i * 3], ty = t1[i * 3 + 1], tz = t1[i * 3 + 2]
    const d = nx * tx + ny * ty + nz * tz
    tx -= nx * d; ty -= ny * d; tz -= nz * d
    let l = Math.hypot(tx, ty, tz)
    if (l < 1e-12) { tx = 1; ty = 0; tz = 0; l = 1 }
    tx /= l; ty /= l; tz /= l
    // Cocos：B = cross(N, T) · w
    const bx = ny * tz - nz * ty, by = nz * tx - nx * tz, bz = nx * ty - ny * tx
    const w = bx * t2[i * 3] + by * t2[i * 3 + 1] + bz * t2[i * 3 + 2] < 0 ? -1 : 1
    out[i * 4] = tx; out[i * 4 + 1] = ty; out[i * 4 + 2] = tz; out[i * 4 + 3] = w
  }
  return out
}

/** Cocos 空间包围盒 → Urho 空间 [minx,miny,minz,maxx,maxy,maxz] */
export function urhoBox(min: Vec3, max: Vec3): number[] {
  return [min[0], min[1], -max[2], max[0], max[1], -min[2]]
}
