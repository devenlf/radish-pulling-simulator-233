// Shared Urho model data types, enums and a little-endian reader (no `cc`).

/** Urho VertexElementType */
export const ElementType = {
  INT: 0, FLOAT: 1, VECTOR2: 2, VECTOR3: 3, VECTOR4: 4, UBYTE4: 5, UBYTE4_NORM: 6,
} as const;
/** Urho VertexElementSemantic */
export const Semantic = {
  POSITION: 0, NORMAL: 1, BINORMAL: 2, TANGENT: 3, TEXCOORD: 4, COLOR: 5,
  BLENDWEIGHTS: 6, BLENDINDICES: 7, OBJECTINDEX: 8,
} as const;
/** Urho PrimitiveType */
export const PrimitiveType = {
  TRIANGLE_LIST: 0, LINE_LIST: 1, POINT_LIST: 2, TRIANGLE_STRIP: 3, LINE_STRIP: 4, TRIANGLE_FAN: 5,
} as const;
/** Urho morph / legacy element mask bits used by morph buffers */
export const MorphMask = { POSITION: 0x1, NORMAL: 0x2, TANGENT: 0x80 } as const;

export const ELEMENT_TYPE_SIZE = [4, 4, 8, 12, 16, 4, 4];
export const ELEMENT_TYPE_COMPONENTS = [1, 1, 2, 3, 4, 4, 4];

/** Legacy (UMDL) element mask bit → element, in Urho's LEGACY_VERTEXELEMENTS order. */
export const LEGACY_ELEMENTS: ReadonlyArray<readonly [number, number, number]> = [
  [ElementType.VECTOR3, Semantic.POSITION, 0],
  [ElementType.VECTOR3, Semantic.NORMAL, 0],
  [ElementType.UBYTE4_NORM, Semantic.COLOR, 0],
  [ElementType.VECTOR2, Semantic.TEXCOORD, 0],
  [ElementType.VECTOR2, Semantic.TEXCOORD, 1],
  [ElementType.VECTOR3, Semantic.TEXCOORD, 0], // cube texcoord 1
  [ElementType.VECTOR3, Semantic.TEXCOORD, 1], // cube texcoord 2
  [ElementType.VECTOR4, Semantic.TANGENT, 0],
  [ElementType.VECTOR4, Semantic.BLENDWEIGHTS, 0],
  [ElementType.UBYTE4, Semantic.BLENDINDICES, 0],
  [ElementType.VECTOR4, Semantic.TEXCOORD, 4], // instance matrix rows (per-instance; never in files)
  [ElementType.VECTOR4, Semantic.TEXCOORD, 5],
  [ElementType.VECTOR4, Semantic.TEXCOORD, 6],
  [ElementType.INT, Semantic.OBJECTINDEX, 0],
];

export type Vec3 = [number, number, number];
export interface Quat { w: number; x: number; y: number; z: number }
export interface Aabb { min: Vec3; max: Vec3 }

/** One vertex element, de-interleaved. Float types → Float32Array, UBYTE4(_NORM) → Uint8Array, INT → Int32Array. */
export interface MdlAttribute {
  type: number;
  semantic: number;
  index: number;
  /** components per vertex (1..4) */
  components: number;
  data: Float32Array | Uint8Array | Int32Array;
}

export interface MdlVertexBuffer {
  vertexCount: number;
  /** In original declaration order. */
  attributes: MdlAttribute[];
  morphRangeStart: number;
  morphRangeCount: number;
}

export interface MdlIndexBuffer {
  /** 2 or 4 (as stored in the source file) */
  indexSize: number;
  data: Uint16Array | Uint32Array;
}

export interface MdlLod {
  distance: number;
  primitiveType: number;
  vertexBuffer: number;
  indexBuffer: number;
  indexStart: number;
  indexCount: number;
}

export interface MdlGeometry {
  /** Geometry-local blend index → global bone index. Empty = indices are global. */
  boneMapping: number[];
  lods: MdlLod[];
}

export interface MdlMorphBuffer {
  vertexBuffer: number;
  elementMask: number;
  vertexCount: number;
  /** vertex indices into the vertex buffer */
  indices: Uint32Array;
  positions?: Float32Array;
  normals?: Float32Array;
  tangents?: Float32Array;
}

export interface MdlMorph { name: string; buffers: MdlMorphBuffer[] }

export interface MdlBone {
  name: string;
  /** Root bone has parentIndex === its own index. */
  parentIndex: number;
  position: Vec3;
  rotation: Quat;
  scale: Vec3;
  /** Matrix3x4 row-major (m00 m01 m02 m03 m10 … m23): model space → bone space (inverse bind). */
  offsetMatrix: Float32Array;
  collisionMask: number;
  radius: number;
  boundingBox: Aabb;
}

export interface MdlModel {
  /** Source container: 'UMDL' | 'UMD2' | 'UMDZ' */
  format: string;
  vertexBuffers: MdlVertexBuffer[];
  indexBuffers: MdlIndexBuffer[];
  geometries: MdlGeometry[];
  morphs: MdlMorph[];
  bones: MdlBone[];
  /** Index of the root bone (parentIndex === index), -1 if no skeleton. */
  rootBone: number;
  boundingBox: Aabb;
  geometryCenters: Vec3[];
}

export class MdlError extends Error {}

/** Little-endian cursor over an ArrayBuffer view. */
export class Reader {
  readonly view: DataView;
  readonly bytes: Uint8Array;
  pos = 0;
  constructor(src: ArrayBuffer | ArrayBufferView) {
    this.bytes = src instanceof ArrayBuffer ? new Uint8Array(src) : new Uint8Array(src.buffer, src.byteOffset, src.byteLength);
    this.view = new DataView(this.bytes.buffer, this.bytes.byteOffset, this.bytes.byteLength);
  }
  get eof(): boolean { return this.pos >= this.bytes.length; }
  get remaining(): number { return this.bytes.length - this.pos; }
  need(n: number): void {
    if (this.pos + n > this.bytes.length) throw new MdlError(`unexpected end of file at ${this.pos} (+${n})`);
  }
  u8(): number { this.need(1); return this.view.getUint8(this.pos++); }
  u16(): number { this.need(2); const v = this.view.getUint16(this.pos, true); this.pos += 2; return v; }
  u32(): number { this.need(4); const v = this.view.getUint32(this.pos, true); this.pos += 4; return v; }
  i32(): number { this.need(4); const v = this.view.getInt32(this.pos, true); this.pos += 4; return v; }
  f32(): number { this.need(4); const v = this.view.getFloat32(this.pos, true); this.pos += 4; return v; }
  vec3(): Vec3 { return [this.f32(), this.f32(), this.f32()]; }
  id(): string { this.need(4); const b = this.bytes; const s = String.fromCharCode(b[this.pos], b[this.pos + 1], b[this.pos + 2], b[this.pos + 3]); this.pos += 4; return s; }
  /** Null-terminated UTF-8 string. */
  cstring(): string {
    const start = this.pos;
    const b = this.bytes;
    while (this.pos < b.length && b[this.pos] !== 0) this.pos++;
    if (this.pos >= b.length) throw new MdlError('unterminated string');
    const s = utf8(b.subarray(start, this.pos));
    this.pos++;
    return s;
  }
  /** Copy n bytes (aligned, independent buffer). */
  take(n: number): Uint8Array { this.need(n); const out = this.bytes.slice(this.pos, this.pos + n); this.pos += n; return out; }
  skip(n: number): void { this.need(n); this.pos += n; }
}

export function utf8(bytes: Uint8Array): string {
  if (typeof TextDecoder !== 'undefined') return new TextDecoder('utf-8').decode(bytes);
  let s = '';
  for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
  try { return decodeURIComponent(escape(s)); } catch { return s; }
}

