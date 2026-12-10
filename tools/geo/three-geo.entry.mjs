// three.js 几何体 → 扁平数组（three 空间）。由 tools/geo/build.mjs 打包成 assets/scripts/host/scene/ThreeGeo.js。
// 参数与 UrhoX 程序化几何体 API 一致（=three.js 同名构造函数）；数组参数为 [x,y(,z)] 数字数组。
import { BoxGeometry } from 'three/src/geometries/BoxGeometry.js'
import { PlaneGeometry } from 'three/src/geometries/PlaneGeometry.js'
import { SphereGeometry } from 'three/src/geometries/SphereGeometry.js'
import { CylinderGeometry } from 'three/src/geometries/CylinderGeometry.js'
import { ConeGeometry } from 'three/src/geometries/ConeGeometry.js'
import { CircleGeometry } from 'three/src/geometries/CircleGeometry.js'
import { RingGeometry } from 'three/src/geometries/RingGeometry.js'
import { TorusGeometry } from 'three/src/geometries/TorusGeometry.js'
import { TorusKnotGeometry } from 'three/src/geometries/TorusKnotGeometry.js'
import { TubeGeometry } from 'three/src/geometries/TubeGeometry.js'
import { LatheGeometry } from 'three/src/geometries/LatheGeometry.js'
import { CapsuleGeometry } from 'three/src/geometries/CapsuleGeometry.js'
import { TetrahedronGeometry } from 'three/src/geometries/TetrahedronGeometry.js'
import { OctahedronGeometry } from 'three/src/geometries/OctahedronGeometry.js'
import { IcosahedronGeometry } from 'three/src/geometries/IcosahedronGeometry.js'
import { DodecahedronGeometry } from 'three/src/geometries/DodecahedronGeometry.js'
import { PolyhedronGeometry } from 'three/src/geometries/PolyhedronGeometry.js'
import { ShapeGeometry } from 'three/src/geometries/ShapeGeometry.js'
import { ExtrudeGeometry } from 'three/src/geometries/ExtrudeGeometry.js'
import { Shape } from 'three/src/extras/core/Shape.js'
import { Vector2 } from 'three/src/math/Vector2.js'
import { Vector3 } from 'three/src/math/Vector3.js'
import { CatmullRomCurve3 } from 'three/src/extras/curves/CatmullRomCurve3.js'
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js'
import { ConvexGeometry } from 'three/examples/jsm/geometries/ConvexGeometry.js'

const v2 = a => new Vector2(a[0], a[1])
const v3 = a => new Vector3(a[0], a[1], a[2])
const list = (a, f) => (Array.isArray(a) ? a.map(f) : [])
const num = (v, d) => (typeof v === 'number' ? v : d)

const BUILDERS = {
  BoxGeometry: a => new BoxGeometry(...a),
  PlaneGeometry: a => new PlaneGeometry(...a),
  SphereGeometry: a => new SphereGeometry(...a),
  CylinderGeometry: a => new CylinderGeometry(...a),
  ConeGeometry: a => new ConeGeometry(...a),
  CircleGeometry: a => new CircleGeometry(...a),
  RingGeometry: a => new RingGeometry(...a),
  TorusGeometry: a => new TorusGeometry(...a),
  TorusKnotGeometry: a => new TorusKnotGeometry(...a),
  CapsuleGeometry: a => new CapsuleGeometry(...a),
  TetrahedronGeometry: a => new TetrahedronGeometry(...a),
  OctahedronGeometry: a => new OctahedronGeometry(...a),
  IcosahedronGeometry: a => new IcosahedronGeometry(...a),
  DodecahedronGeometry: a => new DodecahedronGeometry(...a),
  RoundedBoxGeometry: a => new RoundedBoxGeometry(...a),
  LatheGeometry: a => new LatheGeometry(list(a[0], v2), ...a.slice(1)),
  TubeGeometry: a => new TubeGeometry(new CatmullRomCurve3(list(a[0], v3)), num(a[1], 64), num(a[2], 1), num(a[3], 8), a[4] === true),
  ConvexGeometry: a => new ConvexGeometry(list(a[0], v3)),
  PolyhedronGeometry: a => new PolyhedronGeometry(a[0] || [], a[1] || [], num(a[2], 1), num(a[3], 0)),
  ShapeGeometry: a => new ShapeGeometry(new Shape(list(a[0], v2)), num(a[1], 12)),
  ExtrudeGeometry: a => new ExtrudeGeometry(new Shape(list(a[0], v2)), { depth: num(a[1], 1), bevelEnabled: false, steps: num(a[2], 1) }),
}

/** Shapes whose inputs are explicit engine-space coordinates (used verbatim, never mirrored). */
export const EXPLICIT = ['TubeGeometry', 'ConvexGeometry', 'PolyhedronGeometry', 'ShapeGeometry', 'ExtrudeGeometry']

/**
 * @returns {{positions: Float32Array, normals: Float32Array, uvs: Float32Array|null, indices: Uint32Array}}
 */
export function generate(kind, args) {
  const build = BUILDERS[kind]
  if (!build) throw new Error('unsupported geometry ' + kind)
  // nil 参数（JSON null）按 three 默认值处理
  const a = (args || []).map(x => (x === null ? undefined : x))
  while (a.length && a[a.length - 1] === undefined) a.pop()
  let g = build(a)
  if (!g.index) {
    const n = g.attributes.position.count
    const idx = new Uint32Array(n)
    for (let i = 0; i < n; i++) idx[i] = i
    g.setIndex(Array.from(idx))
  }
  if (!g.attributes.normal) g.computeVertexNormals()
  const positions = new Float32Array(g.attributes.position.array)
  const normals = new Float32Array(g.attributes.normal.array)
  let uvs = g.attributes.uv ? new Float32Array(g.attributes.uv.array) : null
  // UrhoX：ConvexGeometry 额外产 UV——逐面平面投影，1 UV 单位 = 1 世界单位
  if (!uvs && kind === 'ConvexGeometry') uvs = planarUvs(positions, normals)
  const indices = new Uint32Array(g.index.array)
  g.dispose()
  return { positions, normals, uvs, indices }
}

function planarUvs(p, n) {
  const count = p.length / 3
  const uv = new Float32Array(count * 2)
  for (let i = 0; i < count; i++) {
    const ax = Math.abs(n[i * 3]), ay = Math.abs(n[i * 3 + 1]), az = Math.abs(n[i * 3 + 2])
    const x = p[i * 3], y = p[i * 3 + 1], z = p[i * 3 + 2]
    if (ax >= ay && ax >= az) { uv[i * 2] = z; uv[i * 2 + 1] = y }
    else if (ay >= az) { uv[i * 2] = x; uv[i * 2 + 1] = z }
    else { uv[i * 2] = x; uv[i * 2 + 1] = y }
  }
  return uv
}
