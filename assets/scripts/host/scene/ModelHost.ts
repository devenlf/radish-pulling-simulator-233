// 模型句柄：.mdl（gamedata，异步建网格，元数据同步返回）、手工 Model（VertexBuffer/IndexBuffer/Geometry）、
// 程序化几何体（three.js）。网格统一是 MeshBuilder 的 BuiltMesh（Cocos 空间）。
import type { BuiltMesh } from '../res/MeshBuilder'
import { buildMesh, meshFromData } from '../res/MeshBuilder'
import type { MdlModel } from '../res/MdlFormat'
import type { MeshPart } from '../res/MeshData'
import type { GameData } from '../res/Res'
import { newHandle, Watched, type LogFn, type Register } from '../HostTypes'
import { fromBuffers, fromThree, parseLayout, toMeshPart, urhoBox, type VertexLayout } from './GeometryData'
import { EXPLICIT, generate } from './ThreeGeo'

export class ModelRes extends Watched {
  built: BuiltMesh | null = null
  /** 手工模型：每个 geometry 槽对应的 Geometry 句柄 */
  geoms: number[] = []
  manual = false
  dirty = false
  /** Clone 出来的模型跟随源模型的网格 */
  source: ModelRes | null = null
  clones: ModelRes[] = []
  constructor(readonly id: number, readonly path: string) { super() }

  setBuilt(b: BuiltMesh | null): void {
    this.built = b
    this.notify()
    for (const c of this.clones) c.setBuilt(b)
  }
}

interface VbRes { id: number; count: number; layout: VertexLayout; data: Uint8Array; users: Set<GeoRes> }
interface IbRes { id: number; count: number; size: number; data: Uint8Array; users: Set<GeoRes> }
interface GeoRes { id: number; vb: number; ib: number; prim: number; istart: number; icount: number; vstart: number; vcount: number; users: Set<ModelRes> }

export class ModelHost {
  private readonly models = new Map<number, ModelRes>()
  private readonly byPath = new Map<string, ModelRes>()
  private readonly parsed = new Map<string, MdlModel>()
  private readonly vbs = new Map<number, VbRes>()
  private readonly ibs = new Map<number, IbRes>()
  private readonly geos = new Map<number, GeoRes>()
  private readonly dirty = new Set<ModelRes>()

  constructor(private readonly gd: GameData, private readonly log: LogFn) {}

  get(id: number): ModelRes | null { return this.models.get(id) ?? null }

  /** 启动时预载带骨骼的模型（mdlInfo 要同步返回骨骼信息） */
  async preloadSkinned(): Promise<void> {
    const files = this.gd.index.manifest.files
    const jobs: Promise<void>[] = []
    for (const key in files) {
      const e = files[key]
      if (e.kind === 'model' && e.bones > 0) {
        jobs.push(this.gd.model(key).then(m => { this.parsed.set(key, m) }))
      }
    }
    await Promise.all(jobs)
  }

  register(reg: Register): void {
    reg('mdlInfo', (path: string) => this.info(path))
    reg('mdlLoad', (path: string) => this.load(path))
    reg('mdlNew', () => this.create())
    reg('mdlClone', (id: number) => this.clone(id))
    reg('mdlNumGeoms', (id: number, n: number) => {
      const m = this.models.get(id)
      if (!m) return
      m.geoms.length = Math.max(0, n | 0)
      this.markModel(m)
    })
    reg('mdlGeom', (id: number, index: number, geo: number) => {
      const m = this.models.get(id)
      if (!m) return
      const old = this.geos.get(m.geoms[index])
      old?.users.delete(m)
      m.geoms[index] = geo
      this.geos.get(geo)?.users.add(m)
      this.markModel(m)
    })
    reg('vbNew', () => { const id = newHandle(); this.vbs.set(id, { id, count: 0, layout: parseLayout(''), data: new Uint8Array(0), users: new Set() }); return id })
    reg('vbData', (id: number, count: number, layoutRaw: string | Uint8Array, data: Uint8Array) => {
      const layout = typeof layoutRaw === 'string' ? layoutRaw : new TextDecoder().decode(layoutRaw)
      const vb = this.vbs.get(id)
      if (!vb) return
      vb.count = count; vb.layout = parseLayout(layout); vb.data = data.slice()
      vb.users.forEach(g => g.users.forEach(m => this.markModel(m)))
    }, { bytes: true })
    reg('ibNew', () => { const id = newHandle(); this.ibs.set(id, { id, count: 0, size: 2, data: new Uint8Array(0), users: new Set() }); return id })
    reg('ibData', (id: number, count: number, size: number, data: Uint8Array) => {
      const ib = this.ibs.get(id)
      if (!ib) return
      ib.count = count; ib.size = size; ib.data = data.slice()
      ib.users.forEach(g => g.users.forEach(m => this.markModel(m)))
    }, { bytes: true })
    reg('geoNew', () => { const id = newHandle(); this.geos.set(id, { id, vb: 0, ib: 0, prim: 0, istart: 0, icount: 0, vstart: 0, vcount: 0, users: new Set() }); return id })
    reg('geoBuffers', (id: number, vb: number, ib: number) => {
      const g = this.geos.get(id)
      if (!g) return
      this.vbs.get(g.vb)?.users.delete(g); this.ibs.get(g.ib)?.users.delete(g)
      g.vb = vb; g.ib = ib
      this.vbs.get(vb)?.users.add(g); this.ibs.get(ib)?.users.add(g)
      g.users.forEach(m => this.markModel(m))
    })
    reg('geoRange', (id: number, prim: number, istart: number, icount: number, vstart: number, vcount: number) => {
      const g = this.geos.get(id)
      if (!g) return
      g.prim = prim; g.istart = istart; g.icount = icount; g.vstart = vstart ?? 0; g.vcount = vcount ?? 0
      g.users.forEach(m => this.markModel(m))
    })
    reg('geoProc', (kind: string, argsJson: string) => this.procedural(kind, argsJson))
  }

  /** {g, b, bones}（与 runtime/shim/resource/resources.lua loaders.Model 约定一致） */
  info(path: string): string | undefined {
    const key = this.gd.resolve(path)
    if (key === null) return undefined
    const e = this.gd.entry(key)
    if (!e || e.kind !== 'model') return undefined
    const meta: { g: number; b: number[]; bones?: unknown[] } = { g: e.geometries, b: e.bbox }
    if (e.bones > 0) {
      const m = this.parsed.get(key)
      if (!m) { this.log('error', `[mdl] skinned model not preloaded: ${key}`); return undefined }
      meta.bones = m.bones.map(b => ({
        n: b.name, p: b.parentIndex, t: b.position, r: [b.rotation.w, b.rotation.x, b.rotation.y, b.rotation.z],
        s: b.scale, m: b.collisionMask, rad: b.radius,
        bb: b.boundingBox ? [...b.boundingBox.min, ...b.boundingBox.max] : undefined,
        o: Array.from(b.offsetMatrix),
      }))
    }
    return JSON.stringify(meta)
  }

  load(path: string): number {
    const key = this.gd.resolve(path) ?? path
    const cached = this.byPath.get(key)
    if (cached) return cached.id
    const m = new ModelRes(newHandle(), key)
    this.models.set(m.id, m)
    this.byPath.set(key, m)
    const pre = this.parsed.get(key)
    const job = pre ? Promise.resolve(pre) : this.gd.model(key)
    job.then(model => {
      this.parsed.delete(key)
      m.setBuilt(buildMesh(model, {}, key))
    }, err => this.log('error', `[mdl] ${key}: ${err instanceof Error ? err.message : String(err)}`))
    return m.id
  }

  create(): number {
    const m = new ModelRes(newHandle(), '')
    m.manual = true
    this.models.set(m.id, m)
    return m.id
  }

  clone(id: number): number {
    const src = this.models.get(id)
    const m = new ModelRes(newHandle(), src?.path ?? '')
    this.models.set(m.id, m)
    if (src) {
      if (src.manual) {
        m.manual = true
        m.geoms = src.geoms.slice()
        m.geoms.forEach(g => this.geos.get(g)?.users.add(m))
        this.markModel(m)
      } else {
        m.source = src
        src.clones.push(m)
        m.built = src.built
      }
    }
    return m.id
  }

  procedural(kind: string, argsJson: string): unknown {
    let args: unknown[]
    try { args = JSON.parse(argsJson) as unknown[] } catch { return undefined }
    const g = generate(kind, args)
    const raw = fromThree(g, EXPLICIT.includes(kind))
    const part = toMeshPart(raw, 0)
    const built = meshFromData({ parts: [part], skin: null, min: part.min, max: part.max, notes: [] }, kind)
    const m = new ModelRes(newHandle(), '')
    m.built = built
    this.models.set(m.id, m)
    // three 的包围盒（Cocos 空间）→ Urho 空间
    const b = urhoBox(part.min, part.max)
    return [m.id, raw.count, raw.idx.length, ...b]
  }

  private markModel(m: ModelRes): void {
    if (!m.manual) return
    m.dirty = true
    this.dirty.add(m)
  }

  /** 帧末重建手工模型网格 */
  flush(): void {
    if (this.dirty.size === 0) return
    const list = Array.from(this.dirty)
    this.dirty.clear()
    for (const m of list) {
      m.dirty = false
      const parts: MeshPart[] = []
      m.geoms.forEach((gid, index) => {
        const g = this.geos.get(gid)
        if (!g) return
        const vb = this.vbs.get(g.vb)
        if (!vb || vb.count === 0) return
        const ib = this.ibs.get(g.ib)
        const raw = fromBuffers(vb.layout, vb.data, vb.count, ib ? ib.data : null, ib ? ib.size : 0,
          g.prim, g.istart, g.icount, g.vstart, g.vcount)
        if (raw.idx.length > 0) parts.push(toMeshPart(raw, index))
      })
      if (parts.length === 0) { m.setBuilt(null); continue }
      const min: [number, number, number] = [Infinity, Infinity, Infinity], max: [number, number, number] = [-Infinity, -Infinity, -Infinity]
      for (const p of parts) for (let k = 0; k < 3; k++) { min[k] = Math.min(min[k], p.min[k]); max[k] = Math.max(max[k], p.max[k]) }
      const old = m.built
      m.setBuilt(meshFromData({ parts, skin: null, min, max, notes: [] }, 'manual'))
      old?.mesh.destroy()
    }
  }
}
