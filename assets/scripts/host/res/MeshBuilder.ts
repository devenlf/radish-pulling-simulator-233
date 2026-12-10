// MdlModel (Urho space) → cc.Mesh / cc.Skeleton / bone nodes (Cocos space). The conversion itself
// (z → -z, winding flip, bind poses, bone TRS) lives in MeshData.ts; this file only wraps it in cc types.
//
// Static model (Urho StaticModel):
//   const built = buildMesh(model)
//   const r = node.addComponent(MeshRenderer); r.mesh = built.mesh
//   built.parts[i] is the Urho geometry index of sub-mesh i → r.setSharedMaterial(materialFor(built.parts[i]), i)
//
// Skinned model (Urho AnimatedModel) — Urho creates the bone nodes as children of the model's node,
// named after the bones, initialised to the bind pose; Lua then moves them (no .ani is in use):
//   const built = buildMesh(model)                     // built.skeleton !== null
//   const bones = createBoneNodes(built, node)         // root bone becomes a child of `node`
//   const r = node.addComponent(SkinnedMeshRenderer)
//   r.mesh = built.mesh; r.skeleton = built.skeleton; r.skinningRoot = node
//   Lua `node:GetChild("Bip01_Head", true)` → find in `bones` by name (bones[i] ↔ Urho bone i).
// Joint paths are relative to the skinning root, so the bone nodes must keep the names/hierarchy created here.
// Real-time skinning (no SkeletalAnimation component); skeletons > 30 joints switch Cocos to its
// joint-texture path automatically (the only in-use rig, keeper.mdl, has 21 bones).
//
// 32-bit indices: parts with > 65535 vertices need OES_element_index_uint on WebGL1 (WebGL2 always
// has it). buildMesh() checks the device and otherwise splits such parts (same `parts[i]` geometry
// repeated). The in-use models peak at 55661 vertices per buffer, so this does not trigger today.

import { director, gfx, Mat4, Mesh, Node, Quat, Skeleton, Vec3 } from 'cc';
import type { MdlModel } from './MdlFormat';
import { buildMeshData, packMeshData } from './MeshData';
import type { AttrFormat, MeshDataOptions, ModelMeshData, PartMode, SkinData } from './MeshData';

export interface BuiltMesh {
  mesh: Mesh;
  /** Urho geometry (material slot) of each sub-mesh, in sub-mesh order. */
  parts: number[];
  /** null for static models */
  skeleton: Skeleton | null;
  skin: SkinData | null;
  /** Cocos-space bounds */
  min: Vec3;
  max: Vec3;
  notes: string[];
}

const FORMATS: Record<AttrFormat, gfx.Format> = {
  RG32F: gfx.Format.RG32F,
  RGB32F: gfx.Format.RGB32F,
  RGBA32F: gfx.Format.RGBA32F,
  RGBA8: gfx.Format.RGBA8,
  RGBA16UI: gfx.Format.RGBA16UI,
};

const MODES: Record<PartMode, gfx.PrimitiveMode> = {
  triangles: gfx.PrimitiveMode.TRIANGLE_LIST,
  lines: gfx.PrimitiveMode.LINE_LIST,
  points: gfx.PrimitiveMode.POINT_LIST,
};

/** True when the GPU can draw with 32-bit indices (always on WebGL2; OES_element_index_uint on WebGL1). */
export function supportsUint32Indices(): boolean {
  const device = director.root?.device;
  return device ? device.hasFeature(gfx.Feature.ELEMENT_INDEX_UINT) : false;
}

/** Wrap already-built mesh data (see MeshData.buildMeshData) into cc objects. */
export function meshFromData(data: ModelMeshData, name = ''): BuiltMesh {
  const packed = packMeshData(data);
  const mesh = new Mesh(name);
  mesh.reset({
    struct: {
      vertexBundles: packed.bundles.map(b => ({
        view: { ...b.view },
        attributes: b.attributes.map(a => new gfx.Attribute(a.name, FORMATS[a.format], a.normalized)),
      })),
      primitives: packed.primitives.map(p => ({
        vertexBundelIndices: [p.bundle],
        primitiveMode: MODES[p.mode],
        indexView: { ...p.indexView },
      })),
      minPosition: new Vec3(packed.min[0], packed.min[1], packed.min[2]),
      maxPosition: new Vec3(packed.max[0], packed.max[1], packed.max[2]),
    },
    data: packed.data,
  });

  let skeleton: Skeleton | null = null;
  if (data.skin) {
    skeleton = new Skeleton(name);
    skeleton.joints = data.skin.joints.slice();
    skeleton.bindposes = data.skin.bindposes.map(m => Mat4.fromArray(new Mat4(), m));
  }
  return {
    mesh,
    parts: data.parts.map(p => p.geometry),
    skeleton,
    skin: data.skin,
    min: new Vec3(data.min[0], data.min[1], data.min[2]),
    max: new Vec3(data.max[0], data.max[1], data.max[2]),
    notes: data.notes,
  };
}

/**
 * Convert a parsed model (Mdl.parseMdl / Res.loadModel) into a cc.Mesh (+ Skeleton when skinned).
 * `options.uint32` defaults to what the device supports.
 */
export function buildMesh(model: MdlModel, options: MeshDataOptions = {}, name = ''): BuiltMesh {
  const data = buildMeshData(model, { uint32: supportsUint32Indices(), ...options });
  return meshFromData(data, name);
}

/**
 * Create the bone node hierarchy under `parent` (the skinning root / model node), in bind pose.
 * Returns the nodes indexed like the Urho bones (and like `skeleton.joints`).
 */
export function createBoneNodes(built: { skin: SkinData | null }, parent: Node): Node[] {
  const skin = built.skin;
  if (!skin) return [];
  const nodes = skin.bones.map(b => {
    const n = new Node(b.name);
    n.setPosition(b.position[0], b.position[1], b.position[2]);
    n.setRotation(new Quat(b.rotation.x, b.rotation.y, b.rotation.z, b.rotation.w));
    n.setScale(b.scale[0], b.scale[1], b.scale[2]);
    return n;
  });
  // parents before children is not guaranteed by the file; attach in a second pass
  skin.bones.forEach((b, i) => { nodes[i].parent = b.parent >= 0 ? nodes[b.parent] : parent; });
  return nodes;
}
