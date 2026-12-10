// Urho3D model (.mdl) parser: "UMDL" (legacy element masks), "UMD2" (vertex element
// declarations) and the pipeline's compact "UMDZ" variant (see MdlCompact.ts).
// Output is plain data in **Urho space** (left-handed, Y up, Z forward) — no mirroring.
// MeshBuilder.ts converts to Cocos space. No `cc` import: runs in Node tests too.
//
// Format reference: Urho3D Model::BeginLoad / Skeleton::Load (1.8):
//   id[4]
//   u32 numVertexBuffers; per buffer:
//     u32 vertexCount
//     UMDL: u32 elementMask (legacy bit order, see LEGACY_ELEMENTS)
//     UMD2: u32 numElements; per element u32 (type | semantic << 8 | index << 16)
//     u32 morphRangeStart, u32 morphRangeCount
//     vertexCount * vertexSize bytes (interleaved, element order as declared)
//   u32 numIndexBuffers; per buffer: u32 indexCount, u32 indexSize (2|4), data
//   u32 numGeometries; per geometry:
//     u32 boneMappingCount, u32[boneMappingCount]
//     u32 numLodLevels; per LOD: f32 distance, u32 primitiveType, u32 vbRef, u32 ibRef,
//                               u32 indexStart, u32 indexCount
//   u32 numMorphs; per morph: cstring name, u32 numBuffers; per buffer:
//     u32 vbIndex, u32 elementMask, u32 vertexCount,
//     per vertex: u32 index, [vec3 pos], [vec3 normal], [vec3 tangent] (by mask bits 1/2/0x80)
//   skeleton: u32 numBones; per bone: cstring name, u32 parentIndex, vec3 position,
//     quat rotation (w,x,y,z), vec3 scale, f32[12] offsetMatrix (Matrix3x4 row-major),
//     u8 collisionMask; [f32 radius if mask&1]; [vec3 min, vec3 max if mask&2]
//   vec3 bboxMin, vec3 bboxMax
//   vec3 geometryCenter per geometry (may be truncated at EOF → zero)

import { decodeCompactModel, COMPACT_MAGIC } from './MdlCompact';
import { ElementType, Semantic, PrimitiveType, MorphMask, ELEMENT_TYPE_SIZE, ELEMENT_TYPE_COMPONENTS, LEGACY_ELEMENTS, MdlError, Reader, utf8 } from './MdlFormat';
import type { Vec3, Aabb, MdlAttribute, MdlVertexBuffer, MdlIndexBuffer, MdlLod, MdlGeometry, MdlMorph, MdlMorphBuffer, MdlBone, MdlModel } from './MdlFormat';

export * from './MdlFormat';

function elementSize(type: number): number {
  const s = ELEMENT_TYPE_SIZE[type];
  if (s === undefined) throw new MdlError(`unknown vertex element type ${type}`);
  return s;
}

/** De-interleave one Urho vertex buffer. */
function readVertexData(r: Reader, vertexCount: number, decl: Array<[number, number, number]>): MdlAttribute[] {
  let stride = 0;
  const offsets: number[] = [];
  for (const [type] of decl) { offsets.push(stride); stride += elementSize(type); }
  r.need(vertexCount * stride);
  const base = r.pos;
  const view = r.view;
  const attrs: MdlAttribute[] = decl.map(([type, semantic, index], k) => {
    const components = ELEMENT_TYPE_COMPONENTS[type];
    const n = vertexCount * components;
    const off = offsets[k];
    if (type === ElementType.UBYTE4 || type === ElementType.UBYTE4_NORM) {
      const data = new Uint8Array(n);
      const src = r.bytes;
      for (let v = 0; v < vertexCount; v++) {
        const p = base + v * stride + off;
        data[v * 4] = src[p]; data[v * 4 + 1] = src[p + 1]; data[v * 4 + 2] = src[p + 2]; data[v * 4 + 3] = src[p + 3];
      }
      return { type, semantic, index, components, data };
    }
    if (type === ElementType.INT) {
      const data = new Int32Array(n);
      for (let v = 0; v < vertexCount; v++) data[v] = view.getInt32(base + v * stride + off, true);
      return { type, semantic, index, components, data };
    }
    const data = new Float32Array(n);
    for (let v = 0; v < vertexCount; v++) {
      const p = base + v * stride + off;
      for (let c = 0; c < components; c++) data[v * components + c] = view.getFloat32(p + c * 4, true);
    }
    return { type, semantic, index, components, data };
  });
  r.pos = base + vertexCount * stride;
  return attrs;
}

function readUrho(r: Reader, format: string): MdlModel {
  const declarations = format === 'UMD2';
  const vertexBuffers: MdlVertexBuffer[] = [];
  const numVB = r.u32();
  for (let i = 0; i < numVB; i++) {
    const vertexCount = r.u32();
    const decl: Array<[number, number, number]> = [];
    if (!declarations) {
      const mask = r.u32();
      LEGACY_ELEMENTS.forEach((e, bit) => { if (mask & (1 << bit)) decl.push([e[0], e[1], e[2]]); });
    } else {
      const n = r.u32();
      for (let j = 0; j < n; j++) {
        const d = r.u32();
        decl.push([d & 0xff, (d >>> 8) & 0xff, (d >>> 16) & 0xff]);
      }
    }
    const morphRangeStart = r.u32();
    const morphRangeCount = r.u32();
    const attributes = readVertexData(r, vertexCount, decl);
    vertexBuffers.push({ vertexCount, attributes, morphRangeStart, morphRangeCount });
  }

  const indexBuffers: MdlIndexBuffer[] = [];
  const numIB = r.u32();
  for (let i = 0; i < numIB; i++) {
    const count = r.u32();
    const indexSize = r.u32();
    if (indexSize !== 2 && indexSize !== 4) throw new MdlError(`bad index size ${indexSize}`);
    const raw = r.take(count * indexSize);
    const data = indexSize === 2 ? new Uint16Array(raw.buffer, 0, count) : new Uint32Array(raw.buffer, 0, count);
    indexBuffers.push({ indexSize, data });
  }

  const geometries: MdlGeometry[] = [];
  const numGeom = r.u32();
  for (let i = 0; i < numGeom; i++) {
    const boneMapping: number[] = [];
    const nMap = r.u32();
    for (let j = 0; j < nMap; j++) boneMapping.push(r.u32());
    const lods: MdlLod[] = [];
    const nLod = r.u32();
    for (let j = 0; j < nLod; j++) {
      lods.push({
        distance: r.f32(), primitiveType: r.u32(), vertexBuffer: r.u32(), indexBuffer: r.u32(),
        indexStart: r.u32(), indexCount: r.u32(),
      });
    }
    geometries.push({ boneMapping, lods });
  }

  const morphs: MdlMorph[] = [];
  const numMorphs = r.u32();
  for (let i = 0; i < numMorphs; i++) {
    const name = r.cstring();
    const buffers: MdlMorphBuffer[] = [];
    const nBuf = r.u32();
    for (let j = 0; j < nBuf; j++) {
      const vertexBuffer = r.u32();
      const elementMask = r.u32();
      const vertexCount = r.u32();
      const indices = new Uint32Array(vertexCount);
      const hasP = (elementMask & MorphMask.POSITION) !== 0;
      const hasN = (elementMask & MorphMask.NORMAL) !== 0;
      const hasT = (elementMask & MorphMask.TANGENT) !== 0;
      const positions = hasP ? new Float32Array(vertexCount * 3) : undefined;
      const normals = hasN ? new Float32Array(vertexCount * 3) : undefined;
      const tangents = hasT ? new Float32Array(vertexCount * 3) : undefined;
      for (let v = 0; v < vertexCount; v++) {
        indices[v] = r.u32();
        if (positions) { positions[v * 3] = r.f32(); positions[v * 3 + 1] = r.f32(); positions[v * 3 + 2] = r.f32(); }
        if (normals) { normals[v * 3] = r.f32(); normals[v * 3 + 1] = r.f32(); normals[v * 3 + 2] = r.f32(); }
        if (tangents) { tangents[v * 3] = r.f32(); tangents[v * 3 + 1] = r.f32(); tangents[v * 3 + 2] = r.f32(); }
      }
      buffers.push({ vertexBuffer, elementMask, vertexCount, indices, positions, normals, tangents });
    }
    morphs.push({ name, buffers });
  }

  const bones: MdlBone[] = [];
  let rootBone = -1;
  const numBones = r.u32();
  for (let i = 0; i < numBones; i++) {
    const name = r.cstring();
    const parentIndex = r.u32();
    const position = r.vec3();
    const w = r.f32(), x = r.f32(), y = r.f32(), z = r.f32();
    const scale = r.vec3();
    const offsetMatrix = new Float32Array(12);
    for (let k = 0; k < 12; k++) offsetMatrix[k] = r.f32();
    const collisionMask = r.u8();
    const radius = collisionMask & 1 ? r.f32() : 0;
    const boundingBox: Aabb = collisionMask & 2 ? { min: r.vec3(), max: r.vec3() } : { min: [0, 0, 0], max: [0, 0, 0] };
    if (parentIndex === i) rootBone = i;
    bones.push({ name, parentIndex, position, rotation: { w, x, y, z }, scale, offsetMatrix, collisionMask, radius, boundingBox });
  }

  const boundingBox: Aabb = { min: r.vec3(), max: r.vec3() };
  const geometryCenters: Vec3[] = [];
  for (let i = 0; i < numGeom; i++) geometryCenters.push(r.remaining >= 12 ? r.vec3() : [0, 0, 0]);

  return { format, vertexBuffers, indexBuffers, geometries, morphs, bones, rootBone, boundingBox, geometryCenters };
}

/** Parse a .mdl (UMDL/UMD2) or a pipeline-compacted model (UMDZ). Throws MdlError on malformed input. */
export function parseMdl(src: ArrayBuffer | ArrayBufferView): MdlModel {
  const r = new Reader(src);
  const id = r.id();
  if (id === 'UMDL' || id === 'UMD2') return readUrho(r, id);
  if (id === COMPACT_MAGIC) return decodeCompactModel(r);
  throw new MdlError(`not an Urho model (id "${id}")`);
}

// ---- helpers ---------------------------------------------------------------

export function findAttribute(vb: MdlVertexBuffer, semantic: number, index = 0): MdlAttribute | undefined {
  for (const a of vb.attributes) if (a.semantic === semantic && a.index === index) return a;
  return undefined;
}

/** True when the model has a skeleton and blend weights/indices (needs AnimatedModel / skinning). */
export function isSkinned(m: MdlModel): boolean {
  return m.bones.length > 0 && m.vertexBuffers.some(vb => !!findAttribute(vb, Semantic.BLENDINDICES));
}

/** Number of triangles drawn by LOD 0 of all geometries. */
export function triangleCount(m: MdlModel, lod = 0): number {
  let t = 0;
  for (const g of m.geometries) {
    const l = g.lods[Math.min(lod, g.lods.length - 1)];
    if (!l) continue;
    if (l.primitiveType === PrimitiveType.TRIANGLE_LIST) t += Math.floor(l.indexCount / 3);
    else if (l.primitiveType === PrimitiveType.TRIANGLE_STRIP || l.primitiveType === PrimitiveType.TRIANGLE_FAN) t += Math.max(0, l.indexCount - 2);
  }
  return t;
}

/** Bone path from the root bone ("Root/Spine/Chest"), as the bone node hierarchy Urho's AnimatedModel creates. */
export function bonePath(m: MdlModel, index: number): string {
  const parts: string[] = [];
  let i = index;
  for (let guard = 0; guard <= m.bones.length; guard++) {
    const b = m.bones[i];
    parts.push(b.name);
    if (b.parentIndex === i || b.parentIndex >= m.bones.length) break;
    i = b.parentIndex;
  }
  return parts.reverse().join('/');
}
