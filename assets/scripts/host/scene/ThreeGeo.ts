// three.js 几何体生成器的类型包装（实现见 ThreeGeoLib.ts，由 tools/geo/build.mjs 生成）。
import * as lib from './ThreeGeoLib'

export interface ThreeGeometry {
  positions: Float32Array; normals: Float32Array; uvs: Float32Array | null; indices: Uint32Array
}

const impl = lib as unknown as { EXPLICIT: string[]; generate(kind: string, args: unknown[]): ThreeGeometry }

/** 按 Urho 空间给出坐标、需要镜像的形状（Tube / Convex / Polyhedron / Shape / Extrude…） */
export const EXPLICIT: string[] = impl.EXPLICIT

export function generate(kind: string, args: unknown[]): ThreeGeometry {
  return impl.generate(kind, args)
}
