// Urho model (MdlModel, Urho space) → render-ready mesh data in **Cocos space**. No `cc` import:
// MeshBuilder.ts wraps this into cc.Mesh / cc.Skeleton, and tools/test-assets.mjs checks it in Node.
//
// Conversion (docs/port/RUNTIME.md "坐标系"): Urho is left-handed, Cocos right-handed. We mirror z:
//   positions / normals / tangent.xyz:  (x, y, z) → (x, y, -z)
//   triangle winding:                   (a, b, c) → (a, c, b)   (mirroring flips the facing)
//   bone local TRS:                     position (x, y, -z); rotation (w, x, y, z) → (w, -x, -y, z); scale kept
//   matrices (inverse bind poses):      M' = S·M·S with S = diag(1, 1, -1)
//   tangent.w:                          kept (see TangentSign below)
// Hierarchies stay the same, so converting each local transform is enough.
//
// Output layout: one part per geometry (per LOD) with its own compacted vertex bundle, so each part
// gets 16-bit indices whenever it has ≤ 65535 vertices. Parts that exceed that use 32-bit indices
// (needs OES_element_index_uint on WebGL1; WebGL2 always has it) or, with `uint32: false`, are
// split into several parts with the same `geometry`. 0xFFFF is never used as a 16-bit index because
// WebGL2 always has primitive restart enabled for it.

import { ElementType, PrimitiveType, Semantic } from './MdlFormat';
import type { MdlAttribute, MdlModel, MdlVertexBuffer, Vec3 } from './MdlFormat';
import { bonePath, findAttribute } from './Mdl';

/**
 * Multiplier applied to tangent.w. Urho shaders build the bitangent as `cross(T, N) * w`, Cocos
 * (builtin-standard, glTF convention) as `cross(N, T) * w`. Mirroring z flips the sign of the cross
 * product once and the operand order flips it again, so with Cocos shaders w stays as is (+1).
 * Use -1 for a custom shader that keeps Urho's `cross(T, N) * w`.
 */
export type TangentSign = 1 | -1;

export interface MeshDataOptions {
  /** LOD level to build (clamped per geometry). Default 0. */
  lod?: number;
  /** Allow 32-bit index buffers for parts with more than 65535 vertices. Default true. */
  uint32?: boolean;
  /** See TangentSign. Default 1. */
  tangentSign?: TangentSign;
  /** Drop attributes the material does not use (smaller GPU buffers). All default true. */
  normals?: boolean;
  tangents?: boolean;
  colors?: boolean;
  uv1?: boolean;
  skinning?: boolean;
}

/** Names match `gfx.Format` members. */
export type AttrFormat = 'RG32F' | 'RGB32F' | 'RGBA32F' | 'RGBA8' | 'RGBA16UI';

export interface AttrLayout {
  /** Cocos attribute name: a_position, a_normal, a_tangent, a_texCoord, a_texCoord1, a_color, a_joints, a_weights */
  name: string;
  format: AttrFormat;
  normalized: boolean;
  /** byte offset inside the vertex */
  offset: number;
}

export type PartMode = 'triangles' | 'lines' | 'points';

export interface MeshPart {
  /** Urho geometry index (material slot in StaticModel/AnimatedModel). */
  geometry: number;
  /** LOD level actually used for this geometry. */
  lod: number;
  mode: PartMode;
  vertexCount: number;
  /** bytes per vertex (multiple of 4) */
  stride: number;
  attributes: AttrLayout[];
  /** interleaved vertex data, vertexCount * stride bytes */
  vertices: ArrayBuffer;
  /** Uint16Array when vertexCount ≤ 65535, else Uint32Array */
  indices: Uint16Array | Uint32Array;
  min: Vec3;
  max: Vec3;
}

export interface BoneInit {
  name: string;
  /** -1 for the root bone */
  parent: number;
  /** Cocos-space local transform */
  position: Vec3;
  rotation: { x: number; y: number; z: number; w: number };
  scale: Vec3;
}

export interface SkinData {
  /** Joint paths relative to the skinning root (the model node), one per Urho bone, e.g. "Root/Spine/Head". */
  joints: string[];
  /** Inverse bind matrices (model space → bone space), Cocos space, column-major 4x4 (cc.Mat4 order). */
  bindposes: Float32Array[];
  /** Initial (bind) local transforms to create the bone nodes with. */
  bones: BoneInit[];
}

export interface ModelMeshData {
  parts: MeshPart[];
  /** null when the model has no skeleton or skinning was disabled */
  skin: SkinData | null;
  /** model bounding box (Cocos space) */
  min: Vec3;
  max: Vec3;
  /** Things that were not converted (unknown attributes, morphs, …), for logging. */
  notes: string[];
}

const MAX_U16_VERTICES = 65535; // indices 0..65534; 0xFFFF is the WebGL2 primitive-restart index

/** Mirror an Urho Matrix3x4 (row-major) into a Cocos column-major 4x4. */
export function mirrorMatrix3x4(m: ArrayLike<number>, out = new Float32Array(16)): Float32Array {
  // row r, col c of the Urho matrix = m[r * 4 + c]; S·M·S negates entries where exactly one of r, c is 2.
  const at = (r: number, c: number): number => {
    const v = m[r * 4 + c];
    return (r === 2) !== (c === 2) ? -v : v;
  };
  for (let c = 0; c < 4; c++) {
    for (let r = 0; r < 3; r++) out[c * 4 + r] = at(r, c);
    out[c * 4 + 3] = c === 3 ? 1 : 0;
  }
  return out;
}

/** Urho quaternion (w, x, y, z) → Cocos-space quaternion. */
export function mirrorQuat(q: { w: number; x: number; y: number; z: number }): { x: number; y: number; z: number; w: number } {
  return { x: -q.x, y: -q.y, z: q.z, w: q.w };
}

export function mirrorVec3(v: Vec3): Vec3 {
  return [v[0], v[1], -v[2]];
}

/** Mirror an Urho AABB into Cocos space (z range negated and swapped). */
export function mirrorAabb(min: Vec3, max: Vec3): { min: Vec3; max: Vec3 } {
  return { min: [min[0], min[1], -max[2]], max: [max[0], max[1], -min[2]] };
}

interface Source {
  pos: MdlAttribute;
  normal?: MdlAttribute;
  tangent?: MdlAttribute;
  uv0?: MdlAttribute;
  uv1?: MdlAttribute;
  color?: MdlAttribute;
  weights?: MdlAttribute;
  joints?: MdlAttribute;
}

function isFloatVec(a: MdlAttribute | undefined, components: number): a is MdlAttribute {
  return !!a && a.data instanceof Float32Array && a.components === components;
}

function pickSources(vb: MdlVertexBuffer, o: Required<MeshDataOptions>, skinned: boolean, notes: string[], tag: string): Source {
  const pos = findAttribute(vb, Semantic.POSITION);
  if (!isFloatVec(pos, 3)) throw new Error(`${tag}: vertex buffer has no VECTOR3 position`);
  const s: Source = { pos };
  const used = new Set<MdlAttribute>([pos]);
  const take = (a: MdlAttribute | undefined, ok: boolean): MdlAttribute | undefined => {
    if (a && ok) { used.add(a); return a; }
    return undefined;
  };
  const n = findAttribute(vb, Semantic.NORMAL);
  s.normal = take(n, o.normals && isFloatVec(n, 3));
  const t = findAttribute(vb, Semantic.TANGENT);
  s.tangent = take(t, o.tangents && isFloatVec(t, 4));
  const uv0 = findAttribute(vb, Semantic.TEXCOORD, 0);
  s.uv0 = take(uv0, isFloatVec(uv0, 2));
  // Second UV: TEXCOORD 1, or (as exported by some tools into these files) OBJECTINDEX as VECTOR2.
  let uv1 = findAttribute(vb, Semantic.TEXCOORD, 1);
  if (!isFloatVec(uv1, 2)) uv1 = vb.attributes.find(a => a.semantic === Semantic.OBJECTINDEX && a.type === ElementType.VECTOR2);
  s.uv1 = take(uv1, o.uv1 && isFloatVec(uv1, 2));
  const c = findAttribute(vb, Semantic.COLOR);
  s.color = take(c, o.colors && !!c && c.components === 4);
  if (skinned) {
    const w = findAttribute(vb, Semantic.BLENDWEIGHTS);
    const j = findAttribute(vb, Semantic.BLENDINDICES);
    if (w && j && w.components === 4 && j.components === 4) { s.weights = take(w, true); s.joints = take(j, true); }
  }
  for (const a of vb.attributes) {
    if (!used.has(a)) notes.push(`${tag}: attribute semantic ${a.semantic}/${a.index} type ${a.type} not converted`);
  }
  return s;
}

function layoutFor(s: Source): { attributes: AttrLayout[]; stride: number } {
  const attributes: AttrLayout[] = [];
  let offset = 0;
  const add = (name: string, format: AttrFormat, bytes: number, normalized = false): void => {
    attributes.push({ name, format, normalized, offset });
    offset += bytes;
  };
  add('a_position', 'RGB32F', 12);
  if (s.normal) add('a_normal', 'RGB32F', 12);
  if (s.tangent) add('a_tangent', 'RGBA32F', 16);
  if (s.uv0) add('a_texCoord', 'RG32F', 8);
  if (s.uv1) add('a_texCoord1', 'RG32F', 8);
  if (s.color) add('a_color', 'RGBA8', 4, true);
  if (s.joints) add('a_joints', 'RGBA16UI', 8);
  if (s.weights) add('a_weights', 'RGBA32F', 16);
  return { attributes, stride: offset };
}

/** Component k of vertex v as a number (UBYTE4_NORM → 0..1). */
function comp(a: MdlAttribute, v: number, k: number): number {
  const x = a.data[v * a.components + k];
  return a.type === ElementType.UBYTE4_NORM ? x / 255 : x;
}

/** Expand the LOD's index range into a primitive list in Cocos winding. */
function primitiveList(prim: number, idx: ArrayLike<number>): { mode: PartMode; group: number; list: Uint32Array } {
  const n = idx.length;
  switch (prim) {
    case PrimitiveType.TRIANGLE_LIST: {
      const t = Math.floor(n / 3);
      const out = new Uint32Array(t * 3);
      for (let i = 0; i < t; i++) {
        out[i * 3] = idx[i * 3]; out[i * 3 + 1] = idx[i * 3 + 2]; out[i * 3 + 2] = idx[i * 3 + 1];
      }
      return { mode: 'triangles', group: 3, list: out };
    }
    case PrimitiveType.TRIANGLE_STRIP:
    case PrimitiveType.TRIANGLE_FAN: {
      const tris: number[] = [];
      for (let i = 0; i + 2 < n; i++) {
        let a: number, b: number, c: number;
        if (prim === PrimitiveType.TRIANGLE_FAN) { a = idx[0]; b = idx[i + 1]; c = idx[i + 2]; }
        else if (i % 2 === 0) { a = idx[i]; b = idx[i + 1]; c = idx[i + 2]; }
        else { a = idx[i + 1]; b = idx[i]; c = idx[i + 2]; }
        if (a === b || b === c || a === c) continue; // degenerate (strip joins)
        tris.push(a, c, b);
      }
      return { mode: 'triangles', group: 3, list: Uint32Array.from(tris) };
    }
    case PrimitiveType.LINE_LIST:
      return { mode: 'lines', group: 2, list: Uint32Array.from(Array.prototype.slice.call(idx, 0, n - (n % 2)) as number[]) };
    case PrimitiveType.LINE_STRIP: {
      const out = new Uint32Array(Math.max(0, n - 1) * 2);
      for (let i = 0; i + 1 < n; i++) { out[i * 2] = idx[i]; out[i * 2 + 1] = idx[i + 1]; }
      return { mode: 'lines', group: 2, list: out };
    }
    case PrimitiveType.POINT_LIST:
      return { mode: 'points', group: 1, list: Uint32Array.from(Array.prototype.slice.call(idx) as number[]) };
    default:
      throw new Error(`unknown primitive type ${prim}`);
  }
}

function writePart(
  s: Source, boneMapping: number[], tangentSign: number,
  verts: Uint32Array, vertexCount: number, indices: Uint32Array,
  geometry: number, lod: number, mode: PartMode,
): MeshPart {
  const { attributes, stride } = layoutFor(s);
  const buf = new ArrayBuffer(vertexCount * stride);
  const f32 = new Float32Array(buf);
  const u16 = new Uint16Array(buf);
  const u8 = new Uint8Array(buf);
  const off = (name: string): number => attributes.find(a => a.name === name)!.offset;
  const min: Vec3 = [Infinity, Infinity, Infinity];
  const max: Vec3 = [-Infinity, -Infinity, -Infinity];
  const P = s.pos.data as Float32Array;
  const N = s.normal?.data as Float32Array | undefined;
  const T = s.tangent?.data as Float32Array | undefined;
  const U0 = s.uv0?.data as Float32Array | undefined;
  const U1 = s.uv1?.data as Float32Array | undefined;
  const oN = N ? off('a_normal') : 0, oT = T ? off('a_tangent') : 0, oU0 = U0 ? off('a_texCoord') : 0;
  const oU1 = U1 ? off('a_texCoord1') : 0, oC = s.color ? off('a_color') : 0;
  const oJ = s.joints ? off('a_joints') : 0, oW = s.weights ? off('a_weights') : 0;
  const nb = boneMapping.length;
  for (let v = 0; v < vertexCount; v++) {
    const src = verts[v];
    const base = v * stride;
    const fb = base >> 2;
    const x = P[src * 3], y = P[src * 3 + 1], z = -P[src * 3 + 2];
    f32[fb] = x; f32[fb + 1] = y; f32[fb + 2] = z;
    if (x < min[0]) min[0] = x; if (x > max[0]) max[0] = x;
    if (y < min[1]) min[1] = y; if (y > max[1]) max[1] = y;
    if (z < min[2]) min[2] = z; if (z > max[2]) max[2] = z;
    if (N) { const o = (base + oN) >> 2; f32[o] = N[src * 3]; f32[o + 1] = N[src * 3 + 1]; f32[o + 2] = -N[src * 3 + 2]; }
    if (T) {
      const o = (base + oT) >> 2;
      f32[o] = T[src * 4]; f32[o + 1] = T[src * 4 + 1]; f32[o + 2] = -T[src * 4 + 2];
      f32[o + 3] = (T[src * 4 + 3] < 0 ? -1 : 1) * tangentSign;
    }
    if (U0) { const o = (base + oU0) >> 2; f32[o] = U0[src * 2]; f32[o + 1] = U0[src * 2 + 1]; }
    if (U1) { const o = (base + oU1) >> 2; f32[o] = U1[src * 2]; f32[o + 1] = U1[src * 2 + 1]; }
    if (s.color) {
      const c = s.color;
      for (let k = 0; k < 4; k++) {
        const val = c.data instanceof Uint8Array ? c.data[src * 4 + k] : Math.round(Math.min(1, Math.max(0, c.data[src * 4 + k])) * 255);
        u8[base + oC + k] = val;
      }
    }
    if (s.joints && s.weights) {
      const jo = (base + oJ) >> 1, wo = (base + oW) >> 2;
      for (let k = 0; k < 4; k++) {
        const local = comp(s.joints, src, k) | 0;
        u16[jo + k] = nb ? (local < nb ? boneMapping[local] : 0) : local;
        f32[wo + k] = comp(s.weights, src, k);
      }
    }
  }
  if (vertexCount === 0) { min.fill(0); max.fill(0); }
  const out = vertexCount <= MAX_U16_VERTICES ? new Uint16Array(indices) : new Uint32Array(indices);
  return { geometry, lod, mode, vertexCount, stride, attributes, vertices: buf, indices: out, min, max };
}

/**
 * Build Cocos-space mesh parts (+ skin data) from a parsed model.
 * Parts come out in geometry order; `part.geometry` is the Urho material slot.
 */
export function buildMeshData(model: MdlModel, options: MeshDataOptions = {}): ModelMeshData {
  const o: Required<MeshDataOptions> = {
    lod: 0, uint32: true, tangentSign: 1, normals: true, tangents: true, colors: true, uv1: true, skinning: true, ...options,
  };
  const notes: string[] = [];
  const skinned = o.skinning && model.bones.length > 0;
  const parts: MeshPart[] = [];
  const stamp = new Int32Array(model.vertexBuffers.reduce((m, vb) => Math.max(m, vb.vertexCount), 0));
  const remap = new Int32Array(stamp.length);
  let gen = 0;

  model.geometries.forEach((g, gi) => {
    if (!g.lods.length) return;
    const li = Math.min(o.lod, g.lods.length - 1);
    const l = g.lods[li];
    const vb = model.vertexBuffers[l.vertexBuffer];
    const ib = model.indexBuffers[l.indexBuffer];
    if (!vb || !ib) { notes.push(`geometry ${gi}: missing vertex/index buffer`); return; }
    const tag = `geometry ${gi} lod ${li}`;
    const src = pickSources(vb, o, skinned, notes, tag);
    const { mode, group, list } = primitiveList(l.primitiveType, ib.data.subarray(l.indexStart, l.indexStart + l.indexCount));
    const limit = o.uint32 ? Infinity : MAX_U16_VERTICES;

    // Compact (and, if needed, split) by first use; keeps the source's triangle order.
    let start = 0;
    while (start < list.length || (start === 0 && list.length === 0)) {
      gen++;
      const verts: number[] = [];
      const idx: number[] = [];
      let i = start;
      for (; i < list.length; i += group) {
        let fresh = 0;
        for (let k = 0; k < group; k++) if (stamp[list[i + k]] !== gen) fresh++;
        if (verts.length + fresh > limit) break;
        for (let k = 0; k < group; k++) {
          const v = list[i + k];
          if (v >= vb.vertexCount) throw new Error(`${tag}: index ${v} out of range (${vb.vertexCount} vertices)`);
          if (stamp[v] !== gen) { stamp[v] = gen; remap[v] = verts.length; verts.push(v); }
          idx.push(remap[v]);
        }
      }
      if (i === start && list.length) throw new Error(`${tag}: cannot fit a primitive`);
      parts.push(writePart(src, g.boneMapping, o.tangentSign, Uint32Array.from(verts), verts.length, Uint32Array.from(idx), gi, li, mode));
      if (list.length === 0) break;
      start = i;
    }
  });

  let skin: SkinData | null = null;
  if (skinned) {
    skin = {
      joints: model.bones.map((_, i) => bonePath(model, i)),
      bindposes: model.bones.map(b => mirrorMatrix3x4(b.offsetMatrix)),
      bones: model.bones.map((b, i) => ({
        name: b.name,
        parent: b.parentIndex === i || b.parentIndex < 0 || b.parentIndex >= model.bones.length ? -1 : b.parentIndex,
        position: mirrorVec3(b.position),
        rotation: mirrorQuat(b.rotation),
        scale: [b.scale[0], b.scale[1], b.scale[2]],
      })),
    };
    const roots = skin.bones.filter(b => b.parent < 0).length;
    if (roots !== 1) notes.push(`skeleton has ${roots} root bones`);
  }
  if (model.morphs.length) notes.push(`${model.morphs.length} morphs ignored (no vertex morph support)`);

  const bb = mirrorAabb(model.boundingBox.min, model.boundingBox.max);
  return { parts, skin, min: bb.min, max: bb.max, notes };
}

export interface PackedView { offset: number; length: number; count: number; stride: number }
export interface PackedMesh {
  /** One vertex bundle per part. */
  bundles: Array<{ view: PackedView; attributes: AttrLayout[] }>;
  /** One primitive (sub-mesh) per part, same order as `parts`. */
  primitives: Array<{ bundle: number; mode: PartMode; indexView: PackedView }>;
  data: Uint8Array;
  min: Vec3;
  max: Vec3;
}

/** Lay out all parts in one buffer the way cc.Mesh.reset() expects (4-byte aligned views). */
export function packMeshData(d: { parts: MeshPart[]; min: Vec3; max: Vec3 }): PackedMesh {
  let size = 0;
  const align = (n: number): number => (n + 3) & ~3;
  const vOff: number[] = [], iOff: number[] = [];
  for (const p of d.parts) { vOff.push(size); size = align(size + p.vertices.byteLength); }
  for (const p of d.parts) { iOff.push(size); size = align(size + p.indices.byteLength); }
  const data = new Uint8Array(size);
  const bundles: PackedMesh['bundles'] = [];
  const primitives: PackedMesh['primitives'] = [];
  d.parts.forEach((p, i) => {
    data.set(new Uint8Array(p.vertices), vOff[i]);
    data.set(new Uint8Array(p.indices.buffer, p.indices.byteOffset, p.indices.byteLength), iOff[i]);
    bundles.push({ view: { offset: vOff[i], length: p.vertices.byteLength, count: p.vertexCount, stride: p.stride }, attributes: p.attributes });
    primitives.push({
      bundle: i, mode: p.mode,
      indexView: { offset: iOff[i], length: p.indices.byteLength, count: p.indices.length, stride: p.indices.BYTES_PER_ELEMENT },
    });
  });
  return { bundles, primitives, data, min: d.min, max: d.max };
}
