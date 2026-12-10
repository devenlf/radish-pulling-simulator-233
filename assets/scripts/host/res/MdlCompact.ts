// Decoder for the pipeline's compact model container "UMDZ" (written by
// tools/assets/lib/mdl-encode.ts). Decodes to the same MdlModel as a .mdl, in Urho space.
//
// Layout: "UMDZ" u32 version, u32 headerBytes, UTF-8 JSON header (padded to 4),
// then the binary sections listed in header order (each padded to 4 bytes):
//   for each vertex buffer, for each attribute: one section (encoding `e`)
//   for each index buffer: one section
//   for each morph buffer: one section (raw little-endian: u32 indices, then f32 data)
// Encodings (all streams are planar so zip/deflate finds the redundancy):
//   q16   float components quantized to `qb[c]` bits (≤16) over [lo, hi] per component; each
//         component stream is delta coded (wrap mod 2^16) and split in a low-byte + high-byte plane.
//   oct   unit vectors (normals; tangents xyz) octahedral-encoded to 2 signed `bits`-bit values,
//         delta coded + byte planes as q16; tangents add one plane with the w sign (0 = +1, 1 = -1).
//   u8n   blend weights → u8 normalized (sum 255), 4 planes.
//   b4    UBYTE4 / UBYTE4_NORM, 4 planes.
//   f32   raw float32, component planar.   i32  raw int32, component planar.
//   tri   triangle-list indices: per triangle (a,b,c) with a = smallest index (rotation keeps
//         winding), three LEB128 zigzag varint streams [a - prev a] [b - a] [c - a];
//         `parts` = byte length of each stream.
//   idxd  other indices: zigzag(index - previous index), LEB128 varint.

import { MdlError, Reader, utf8, ElementType } from './MdlFormat';
import type { MdlModel, MdlVertexBuffer, MdlAttribute, MdlIndexBuffer, MdlGeometry, MdlMorph, MdlBone, Vec3 } from './MdlFormat';

export const COMPACT_MAGIC = 'UMDZ';
export const COMPACT_VERSION = 1;

export interface CompactAttrHeader {
  /** Urho element type / semantic / index */
  t: number; s: number; i: number;
  e: 'q16' | 'oct' | 'u8n' | 'b4' | 'f32' | 'i32';
  /** q16: per-component min/max and quantization bits */
  lo?: number[]; hi?: number[]; qb?: number[];
  /** oct: bits per component */
  bits?: number;
  bytes: number;
}
export interface CompactHeader {
  v: number;
  vb: Array<{ n: number; mr: [number, number]; a: CompactAttrHeader[] }>;
  ib: Array<{ n: number; sz: number; e: 'tri' | 'idxd'; parts?: number[]; bytes: number }>;
  g: Array<{ bm: number[]; l: Array<[number, number, number, number, number, number]> }>;
  m: Array<{ name: string; b: Array<{ vb: number; mask: number; n: number; bytes: number }> }>;
  b: Array<{ n: string; p: number; t: number[]; r: number[]; s: number[]; o: number[]; c: number; rad: number; bb: number[] }>;
  bb: number[];
  gc: number[][];
}

const f = Math.fround;

function unplane16(src: Uint8Array, count: number, out: Uint16Array, outStride: number, outOffset: number): void {
  // src: [lo bytes (count)] [hi bytes (count)], delta-coded.
  let prev = 0;
  for (let k = 0; k < count; k++) {
    prev = (prev + (src[k] | (src[count + k] << 8))) & 0xffff;
    out[k * outStride + outOffset] = prev;
  }
}

function componentsOf(type: number): number {
  switch (type) {
    case ElementType.VECTOR2: return 2;
    case ElementType.VECTOR3: return 3;
    case ElementType.VECTOR4: case ElementType.UBYTE4: case ElementType.UBYTE4_NORM: return 4;
    default: return 1;
  }
}

function decodeAttr(h: CompactAttrHeader, n: number, sec: Uint8Array): MdlAttribute {
  const { t: type, s: semantic, i: index } = h;
  const components = componentsOf(type);
  switch (h.e) {
    case 'q16': {
      const q = new Uint16Array(n * components);
      for (let c = 0; c < components; c++) unplane16(sec.subarray(c * 2 * n, (c + 1) * 2 * n), n, q, components, c);
      const data = new Float32Array(n * components);
      const lo = h.lo!, hi = h.hi!, qb = h.qb!;
      for (let c = 0; c < components; c++) {
        const qmax = Math.pow(2, qb[c]) - 1;
        const scale = (hi[c] - lo[c]) / qmax;
        for (let v = 0; v < n; v++) {
          const k = v * components + c;
          data[k] = q[k] === qmax ? hi[c] : lo[c] + q[k] * scale;
        }
      }
      return { type, semantic, index, components, data };
    }
    case 'oct': {
      const max = (1 << ((h.bits || 8) - 1)) - 1;
      const q = new Uint16Array(n * 2);
      unplane16(sec.subarray(0, 2 * n), n, q, 2, 0);
      unplane16(sec.subarray(2 * n, 4 * n), n, q, 2, 1);
      const data = new Float32Array(n * components);
      for (let v = 0; v < n; v++) {
        let x = ((q[v * 2] << 16) >> 16) / max;
        let y = ((q[v * 2 + 1] << 16) >> 16) / max;
        const z = 1 - Math.abs(x) - Math.abs(y);
        if (z < 0) {
          const ox = x;
          x = (1 - Math.abs(y)) * (ox >= 0 ? 1 : -1);
          y = (1 - Math.abs(ox)) * (y >= 0 ? 1 : -1);
        }
        const len = Math.sqrt(x * x + y * y + z * z) || 1;
        const o = v * components;
        data[o] = x / len; data[o + 1] = y / len; data[o + 2] = z / len;
        if (components === 4) data[o + 3] = sec[4 * n + v] ? -1 : 1;
      }
      return { type, semantic, index, components, data };
    }
    case 'u8n': {
      const data = new Float32Array(n * 4);
      for (let c = 0; c < 4; c++) for (let v = 0; v < n; v++) data[v * 4 + c] = sec[c * n + v] / 255;
      return { type, semantic, index, components, data };
    }
    case 'b4': {
      const data = new Uint8Array(n * 4);
      for (let c = 0; c < 4; c++) for (let v = 0; v < n; v++) data[v * 4 + c] = sec[c * n + v];
      return { type, semantic, index, components, data };
    }
    case 'f32':
    case 'i32': {
      const view = new DataView(sec.buffer, sec.byteOffset, sec.byteLength);
      const float = h.e === 'f32';
      const data = float ? new Float32Array(n * components) : new Int32Array(n * components);
      for (let c = 0; c < components; c++) {
        for (let v = 0; v < n; v++) {
          const p = (c * n + v) * 4;
          data[v * components + c] = float ? view.getFloat32(p, true) : view.getInt32(p, true);
        }
      }
      return { type, semantic, index, components, data };
    }
  }
  throw new MdlError(`unknown attribute encoding ${String((h as { e: unknown }).e)}`);
}

/** Zigzag LEB128 varint stream reader. */
class Varints {
  p = 0;
  constructor(readonly b: Uint8Array) {}
  next(): number {
    let shift = 1, z = 0, byte = 0;
    do {
      if (this.p >= this.b.length) throw new MdlError('index stream truncated');
      byte = this.b[this.p++];
      z += (byte & 0x7f) * shift;
      shift *= 128;
    } while (byte & 0x80);
    return z % 2 ? -(z + 1) / 2 : z / 2;
  }
}

function decodeIndices(h: CompactHeader['ib'][number], sec: Uint8Array): MdlIndexBuffer {
  const n = h.n;
  const data = h.sz === 2 ? new Uint16Array(n) : new Uint32Array(n);
  if (h.e === 'tri') {
    const [l0, l1] = h.parts!;
    const s0 = new Varints(sec.subarray(0, l0)), s1 = new Varints(sec.subarray(l0, l0 + l1)), s2 = new Varints(sec.subarray(l0 + l1));
    let a = 0;
    for (let t = 0; t < n; t += 3) {
      a += s0.next();
      data[t] = a; data[t + 1] = a + s1.next(); data[t + 2] = a + s2.next();
    }
  } else {
    const s = new Varints(sec);
    let prev = 0;
    for (let k = 0; k < n; k++) { prev += s.next(); data[k] = prev; }
  }
  return { indexSize: h.sz, data };
}

export function decodeCompactModel(r: Reader): MdlModel {
  const version = r.u32();
  if (version !== COMPACT_VERSION) throw new MdlError(`unsupported UMDZ version ${version}`);
  const headerBytes = r.u32();
  r.need(headerBytes);
  const h = JSON.parse(utf8(r.bytes.subarray(r.pos, r.pos + headerBytes))) as CompactHeader;
  r.skip(headerBytes);
  const section = (bytes: number): Uint8Array => {
    r.pos = (r.pos + 3) & ~3;
    r.need(bytes);
    const s = r.bytes.subarray(r.pos, r.pos + bytes);
    r.pos += bytes;
    return s;
  };

  const vertexBuffers: MdlVertexBuffer[] = h.vb.map(vb => ({
    vertexCount: vb.n,
    morphRangeStart: vb.mr[0],
    morphRangeCount: vb.mr[1],
    attributes: vb.a.map(a => decodeAttr(a, vb.n, section(a.bytes))),
  }));
  const indexBuffers: MdlIndexBuffer[] = h.ib.map(ib => decodeIndices(ib, section(ib.bytes)));
  const geometries: MdlGeometry[] = h.g.map(g => ({
    boneMapping: g.bm.slice(),
    lods: g.l.map(l => ({ distance: l[0], primitiveType: l[1], vertexBuffer: l[2], indexBuffer: l[3], indexStart: l[4], indexCount: l[5] })),
  }));
  const morphs: MdlMorph[] = h.m.map(m => ({
    name: m.name,
    buffers: m.b.map(b => {
      const sec = section(b.bytes);
      const view = new DataView(sec.buffer, sec.byteOffset, sec.byteLength);
      const indices = new Uint32Array(b.n);
      let p = 0;
      for (let k = 0; k < b.n; k++, p += 4) indices[k] = view.getUint32(p, true);
      const read = (bit: number): Float32Array | undefined => {
        if (!(b.mask & bit)) return undefined;
        const out = new Float32Array(b.n * 3);
        for (let k = 0; k < out.length; k++, p += 4) out[k] = view.getFloat32(p, true);
        return out;
      };
      const positions = read(1), normals = read(2), tangents = read(0x80);
      return { vertexBuffer: b.vb, elementMask: b.mask, vertexCount: b.n, indices, positions, normals, tangents };
    }),
  }));
  let rootBone = -1;
  const bones: MdlBone[] = h.b.map((b, i) => {
    if (b.p === i) rootBone = i;
    return {
      name: b.n, parentIndex: b.p,
      position: [f(b.t[0]), f(b.t[1]), f(b.t[2])],
      rotation: { w: f(b.r[0]), x: f(b.r[1]), y: f(b.r[2]), z: f(b.r[3]) },
      scale: [f(b.s[0]), f(b.s[1]), f(b.s[2])],
      offsetMatrix: Float32Array.from(b.o),
      collisionMask: b.c, radius: f(b.rad),
      boundingBox: { min: [f(b.bb[0]), f(b.bb[1]), f(b.bb[2])], max: [f(b.bb[3]), f(b.bb[4]), f(b.bb[5])] },
    };
  });
  const v3 = (a: number[], o = 0): Vec3 => [f(a[o]), f(a[o + 1]), f(a[o + 2])];
  return {
    format: 'UMDZ',
    vertexBuffers, indexBuffers, geometries, morphs, bones, rootBone,
    boundingBox: { min: v3(h.bb, 0), max: v3(h.bb, 3) },
    geometryCenters: h.gc.map(c => v3(c)),
  };
}
