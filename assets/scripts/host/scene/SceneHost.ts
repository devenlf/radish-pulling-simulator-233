// Urho 场景 → Cocos 节点。Lua 侧在帧末推送“脏”对象的世界 TRS（objXform），这里每个 Urho drawable
// 一个扁平的 Cocos 节点（挂在所属场景根下）。多个 Urho 场景用不同的可见性层隔离，相机/灯光按层过滤。
import {
  Camera, Color, director, DirectionalLight, EffectAsset, Material, Mesh, MeshRenderer, Node, Quat, RenderTexture,
  renderer as ccRenderer, resources, SkinnedMeshRenderer, SphereLight, SpotLight, Vec3, Vec4,
} from 'cc'
import { createBoneNodes, meshFromData } from '../res/MeshBuilder'
import type { MeshPart } from '../res/MeshData'
import { newHandle, type LogFn, type Register } from '../HostTypes'
import { fromCustomFloats, toMeshPart } from './GeometryData'
import type { MaterialHost, MatRes } from './MaterialHost'
import type { ModelHost, ModelRes } from './ModelHost'
import type { TextureHost } from './TextureHost'

const LIGHT_DIRECTIONAL = 0, LIGHT_SPOT = 1
const SURFACE_MANUALUPDATE = 0
const MAX_LAYERS = 20
/**
 * Cocos 开 HDR（与 UrhoX 一样走 ACES）时光照按物理单位：相机默认 f/16、1/125 s、ISO 100，
 * 曝光 = 1 / (1.2 × 2^EV100) = 1/38400。Urho 的亮度（无单位，约 1）乘以 38400 才是同样的屏幕亮度。
 */
const HDR_SCALE = 38400
/** ProceduralSky 的 effect（assets/resources/effects/radish-sky.effect） */
const SKY_EFFECT = 'effects/radish-sky'

interface SceneRec {
  id: number
  root: Node
  layer: number
  objs: Set<Obj>
}

interface ZoneData {
  ambient: number[]; ambientIntensity: number; fog: number[]; fogStart: number; fogEnd: number; priority: number
  box: number[]
}

interface CamData {
  fov: number; near: number; far: number; ortho: boolean; orthoSize: number; zoom: number; aspect: number
  autoAspect: boolean; viewMask: number
}

class Obj {
  readonly node: Node
  visible = false
  shadow = false
  mask = 0xffffffff
  // 模型
  model: ModelRes | null = null
  mats = new Map<number, number>()
  allMat = 0
  renderer: MeshRenderer | null = null
  bones: Node[] | null = null
  boneOrder: number[] = []
  boneTRS: Float32Array | null = null
  boneDirty = false
  renderDirty = false
  /** CustomGeometry / BillboardSet 自己的网格 */
  ownParts: (MeshPart | null)[] | null = null
  ownMesh: Mesh | null = null
  ownDirty = false
  billboard: { count: number; data: Float32Array; relative: boolean; scaled: boolean; mode: number } | null = null
  // 灯光 / 区域 / 相机
  light: DirectionalLight | SphereLight | SpotLight | null = null
  lightType = -1
  lightData: number[] = []
  zone: ZoneData | null = null
  cam: CamData | null = null
  /** ProceduralSky：独立节点（跟随主相机位置），参数见 skySet */
  sky: { node: Node; renderer: MeshRenderer | null; material: Material | null; params: number[] | null; applied: boolean } | null = null
  // 世界 TRS（Urho 空间），区域判定与相机用
  px = 0; py = 0; pz = 0; qw = 1; qx = 0; qy = 0; qz = 0; sx = 1; sy = 1; sz = 1
  readonly onModel = (): void => { this.renderDirty = true; this.host.markObj(this) }
  readonly onMat = (): void => { this.renderDirty = true; this.host.markObj(this) }
  watchedMats = new Set<MatRes>()
  /** 蒙皮：每个子网格当前实例对应的材质与版本 */
  instMats: (MatRes | null)[] = []
  instVers: number[] = []

  constructor(readonly id: number, readonly scene: SceneRec, readonly kind: string, private readonly host: SceneHost) {
    this.node = new Node(`${kind}#${id}`)
    this.node.layer = scene.layer
    this.node.parent = scene.root
    this.node.active = false
  }
}

interface ViewportRec {
  key: string
  target: number
  index: number
  scene: number
  cam: number
  useFog: boolean
  clear: number[]
  node: Node | null
  camera: Camera | null
}

const tmpQ = new Quat()
const tmpV = new Vec3()

export class SceneHost {
  private readonly scenes = new Map<number, SceneRec>()
  private readonly objs = new Map<number, Obj>()
  private readonly dirtyObjs = new Set<Obj>()
  private readonly skinned = new Set<Obj>()
  private readonly billboards = new Set<Obj>()
  private readonly viewports = new Map<string, ViewportRec>()
  private readonly freeLayers: number[] = []
  private readonly rtUpdates = new Set<number>()
  private readonly rtModes = new Map<number, number>()
  private readonly skies = new Set<Obj>()
  private skyEffect: EffectAsset | null = null
  private skyEffectLoading = false
  private skyMesh: Mesh | null = null
  private frame = 0
  readonly world: Node

  constructor(parent: Node, private readonly models: ModelHost, private readonly materials: MaterialHost,
    private readonly textures: TextureHost, private readonly log: LogFn) {
    this.world = new Node('UrhoWorld')
    this.world.parent = parent
    for (let i = 0; i < MAX_LAYERS; i++) this.freeLayers.push(1 << i)
  }

  register(reg: Register): void {
    reg('scnNew', () => this.sceneNew())
    reg('scnFree', (id: number) => this.sceneFree(id))
    reg('objNew', (sid: number, kind: string) => this.objNew(sid, kind))
    reg('objFree', (id: number) => this.objFree(id))
    reg('objXform', (id: number, px: number, py: number, pz: number, qw: number, qx: number, qy: number, qz: number,
      sx: number, sy: number, sz: number) => {
      const o = this.objs.get(id)
      if (!o) return
      o.px = px; o.py = py; o.pz = pz; o.qw = qw; o.qx = qx; o.qy = qy; o.qz = qz; o.sx = sx; o.sy = sy; o.sz = sz
      const n = o.node
      n.setPosition(px, py, -pz)
      n.setRotation(-qx, -qy, qz, qw)
      n.setScale(sx, sy, sz)
    })
    reg('objVisible', (id: number, v: boolean) => {
      const o = this.objs.get(id)
      if (!o) return
      o.visible = !!v
      if (o.kind !== 'camera' && o.kind !== 'zone') o.node.active = o.visible
    })
    reg('objShadow', (id: number, on: boolean) => {
      const o = this.objs.get(id)
      if (!o) return
      o.shadow = !!on
      if (o.renderer) o.renderer.shadowCastingMode = on ? MeshRenderer.ShadowCastingMode.ON : MeshRenderer.ShadowCastingMode.OFF
      if (o.light) this.applyLight(o)
    })
    reg('objMask', (id: number, mask: number) => { const o = this.objs.get(id); if (o) o.mask = mask >>> 0 })
    reg('objModel', (id: number, mdl: number) => {
      const o = this.objs.get(id)
      if (!o) return
      const m = mdl ? this.models.get(mdl) : null
      if (o.model === m) return
      o.model?.unwatch(o.onModel)
      o.model = m
      m?.watch(o.onModel)
      o.renderDirty = true
      this.markObj(o)
    })
    reg('objMat', (id: number, index: number, mat: number) => {
      const o = this.objs.get(id)
      if (!o) return
      if (index < 0) { o.mats.clear(); o.allMat = mat } else if (mat) o.mats.set(index, mat); else o.mats.delete(index)
      o.renderDirty = true
      this.markObj(o)
    })
    reg('objBone', (id: number, i: number, px: number, py: number, pz: number, qw: number, qx: number, qy: number, qz: number,
      sx: number, sy: number, sz: number) => {
      const o = this.objs.get(id)
      if (!o || !o.boneTRS || i * 10 + 9 >= o.boneTRS.length) return
      const t = o.boneTRS, k = i * 10
      t[k] = px; t[k + 1] = py; t[k + 2] = pz; t[k + 3] = qw; t[k + 4] = qx; t[k + 5] = qy; t[k + 6] = qz
      t[k + 7] = sx; t[k + 8] = sy; t[k + 9] = sz
      o.boneDirty = true
    })
    reg('cgClear', (id: number) => {
      const o = this.objs.get(id)
      if (!o) return
      o.ownParts = []
      o.ownDirty = true
      this.markObj(o)
    })
    reg('cgCount', (id: number, n: number) => {
      const o = this.objs.get(id)
      if (!o) return
      o.ownParts = new Array<MeshPart | null>(n).fill(null)
      o.ownDirty = true
      this.markObj(o)
    })
    reg('cgGeom', (id: number, gi: number, prim: number, n: number, mask: number, bytes: Uint8Array) => {
      const o = this.objs.get(id)
      if (!o || !o.ownParts) return
      const raw = fromCustomFloats(prim, n, mask, bytes)
      o.ownParts[gi] = raw.count > 0 && raw.idx.length > 0 ? toMeshPart(raw, gi) : null
      o.ownDirty = true
      this.markObj(o)
    }, { bytes: true })
    reg('bbSet', (id: number, count: number, relative: boolean, scaled: boolean, mode: number, bytes: Uint8Array) => {
      const o = this.objs.get(id)
      if (!o) return
      const data = new Float32Array(bytes.slice().buffer)
      o.billboard = { count, data, relative: !!relative, scaled: !!scaled, mode }
      this.billboards.add(o)
    }, { bytes: true })
    reg('lightSet', (id: number, ...v: number[]) => {
      const o = this.objs.get(id)
      if (!o) return
      o.lightData = v
      this.applyLight(o)
    })
    reg('zoneSet', (id: number, ar: number, ag: number, ab: number, ai: number, fr: number, fg: number, fb: number,
      fogStart: number, fogEnd: number, priority: number, _hf: boolean, _fh: number, _fhs: number,
      x0: number, y0: number, z0: number, x1: number, y1: number, z1: number) => {
      const o = this.objs.get(id)
      if (!o) return
      o.zone = { ambient: [ar, ag, ab], ambientIntensity: ai, fog: [fr, fg, fb], fogStart, fogEnd, priority, box: [x0, y0, z0, x1, y1, z1] }
    })
    reg('camSet', (id: number, fov: number, near: number, far: number, ortho: boolean, orthoSize: number, zoom: number,
      aspect: number, autoAspect: boolean, viewMask: number) => {
      const o = this.objs.get(id)
      if (!o) return
      o.cam = { fov, near, far, ortho: !!ortho, orthoSize, zoom, aspect, autoAspect: !!autoAspect, viewMask }
    })
    reg('vpSet', (target: number, index: number, scene: number, cam: number, useFog: boolean, r: number, g: number, b: number, a: number) =>
      this.viewportSet(target, index, scene, cam, !!useFog, [r, g, b, a]))
    reg('skySet', (id: number, ...v: number[]) => {
      const o = this.objs.get(id)
      if (!o || o.kind !== 'sky') return
      this.ensureSky(o)
      o.sky!.params = v
      o.sky!.applied = false
    })
    reg('rtMode', (tex: number, mode: number) => { this.rtModes.set(tex, mode) })
    reg('rtUpdate', (tex: number) => { this.rtUpdates.add(tex) })
  }

  markObj(o: Obj): void { this.dirtyObjs.add(o) }

  // ---------------------------------------------------------------- 场景
  private sceneNew(): number {
    const layer = this.freeLayers.shift() ?? 1 << (MAX_LAYERS - 1)
    const id = newHandle()
    const root = new Node(`UrhoScene#${id}`)
    root.layer = layer
    root.parent = this.world
    this.scenes.set(id, { id, root, layer, objs: new Set() })
    return id
  }

  private sceneFree(id: number): void {
    const s = this.scenes.get(id)
    if (!s) return
    for (const o of Array.from(s.objs)) this.objFree(o.id)
    this.viewports.forEach(v => { if (v.scene === id) this.viewportSet(v.target, v.index, 0, 0, false, v.clear) })
    s.root.destroy()
    this.scenes.delete(id)
    if (!this.freeLayers.includes(s.layer)) this.freeLayers.push(s.layer)
  }

  // ---------------------------------------------------------------- 对象
  private objNew(sid: number, kind: string): number {
    const s = this.scenes.get(sid)
    if (!s) return 0
    const o = new Obj(newHandle(), s, kind, this)
    s.objs.add(o)
    this.objs.set(o.id, o)
    if (kind === 'skinned') this.skinned.add(o)
    if (kind === 'sky') { this.skies.add(o); this.ensureSky(o) }
    return o.id
  }

  private objFree(id: number): void {
    const o = this.objs.get(id)
    if (!o) return
    this.objs.delete(id)
    o.scene.objs.delete(o)
    this.dirtyObjs.delete(o)
    this.skinned.delete(o)
    this.billboards.delete(o)
    if (o.sky) { o.sky.node.destroy(); o.sky.material?.destroy(); o.sky = null }
    this.skies.delete(o)
    o.model?.unwatch(o.onModel)
    o.watchedMats.forEach(m => m.unwatch(o.onMat))
    o.ownMesh?.destroy()
    o.node.destroy()
  }

  private materialFor(o: Obj, geometry: number): MatRes {
    const id = o.mats.get(geometry) ?? o.allMat
    return (id ? this.materials.get(id) : null) ?? this.materials.defaultMaterial
  }

  private applyRender(o: Obj): void {
    const own = o.kind === 'custom' || o.kind === 'billboard'
    const built = own ? null : o.model?.built ?? null
    const mesh = own ? o.ownMesh : built?.mesh ?? null
    const parts = own ? o.ownParts?.filter((p): p is MeshPart => !!p).map(p => p.geometry) ?? [] : built?.parts ?? []
    const wantSkin = o.kind === 'skinned' && !!built?.skeleton
    if (!mesh) {
      if (o.renderer) o.renderer.enabled = false
      return
    }
    if (o.renderer && (o.renderer instanceof SkinnedMeshRenderer) !== wantSkin) {
      o.renderer.destroy()
      o.renderer = null
    }
    if (!o.renderer) {
      o.renderer = wantSkin ? o.node.addComponent(SkinnedMeshRenderer) : o.node.addComponent(MeshRenderer)
      o.renderer.shadowCastingMode = o.shadow ? MeshRenderer.ShadowCastingMode.ON : MeshRenderer.ShadowCastingMode.OFF
    }
    const r = o.renderer
    if (wantSkin && built) {
      const sk = r as SkinnedMeshRenderer
      if (sk.skeleton !== built.skeleton || !o.bones) {
        o.bones?.forEach(b => b.destroy())
        o.bones = createBoneNodes(built, o.node)
        o.bones.forEach(b => { b.layer = o.scene.layer })
        o.boneTRS = new Float32Array(o.bones.length * 10)
        o.boneOrder = topoOrder(built.skin!.bones.map(b => b.parent))
        sk.skeleton = built.skeleton
        sk.skinningRoot = o.node
      }
    }
    if (r.mesh !== mesh) r.mesh = mesh
    // 材质：每个子网格按 Urho geometry 下标取材质；材质 effect 还没建好时整体先不画
    const want = new Set<MatRes>()
    let ready = true
    // SkinnedMeshRenderer.setSharedMaterial 会拷一份 MaterialInstance，之后材质再写属性（如贴图载入完成）
    // 不会同步到实例；版本变了就把属性直接写进实例。
    const skin = r instanceof SkinnedMeshRenderer
    // 静态模型用 instancing 变体：成片的同模型同材质实例合成一次 draw（见 MaterialHost.instanced）
    const inst = o.kind === 'model'
    if (!skin) { o.instMats.length = 0; o.instVers.length = 0 }
    parts.forEach((g, i) => {
      const m = this.materialFor(o, g)
      want.add(m)
      const mat = inst ? this.materials.instanced(m) : m.material
      if (!mat) { ready = false; return }
      if (r.getSharedMaterial(i) !== mat) r.setSharedMaterial(mat, i)
      else if (skin && o.instVers[i] !== m.version) {
        const inst = r.getMaterialInstance(i)
        if (inst) this.materials.writeTo(m, inst)
      } else return
      if (skin) { o.instMats[i] = m; o.instVers[i] = m.version }
    })
    o.watchedMats.forEach(m => { if (!want.has(m)) { m.unwatch(o.onMat); o.watchedMats.delete(m) } })
    want.forEach(m => { if (!o.watchedMats.has(m)) { m.watch(o.onMat); o.watchedMats.add(m) } })
    r.enabled = ready
  }

  /** 蒙皮渲染器的材质实例是否落后于材质（贴图后到、参数变化） */
  private instStale(o: Obj): boolean {
    const mats = o.instMats
    for (let i = 0; i < mats.length; i++) {
      const m = mats[i]
      if (m && m.version !== o.instVers[i]) return true
    }
    return false
  }

  private rebuildOwn(o: Obj): void {
    o.ownDirty = false
    const parts = (o.ownParts ?? []).filter((p): p is MeshPart => !!p)
    const old = o.ownMesh
    if (parts.length === 0) { o.ownMesh = null } else {
      const min: [number, number, number] = [Infinity, Infinity, Infinity], max: [number, number, number] = [-Infinity, -Infinity, -Infinity]
      for (const p of parts) for (let k = 0; k < 3; k++) { min[k] = Math.min(min[k], p.min[k]); max[k] = Math.max(max[k], p.max[k]) }
      o.ownMesh = meshFromData({ parts, skin: null, min, max, notes: [] }, o.node.name).mesh
    }
    if (o.renderer && o.renderer.mesh === old) o.renderer.mesh = o.ownMesh
    old?.destroy()
    o.renderDirty = true
  }

  // ---------------------------------------------------------------- 灯光
  private applyLight(o: Obj): void {
    const v = o.lightData
    if (v.length === 0) return
    const [type, r, g, b, brightness, range, fov, , castShadows] = v as unknown as [number, number, number, number, number, number, number, number, boolean]
    if (o.lightType !== type || !o.light) {
      o.light?.destroy()
      o.lightType = type
      o.light = type === LIGHT_DIRECTIONAL ? o.node.addComponent(DirectionalLight)
        : type === LIGHT_SPOT ? o.node.addComponent(SpotLight) : o.node.addComponent(SphereLight)
    }
    const l = o.light
    l.visibility = o.scene.layer
    l.color = new Color(clamp255(r), clamp255(g), clamp255(b), 255)
    if (l instanceof DirectionalLight) {
      l.illuminance = brightness * HDR_SCALE
      l.shadowEnabled = !!castShadows
    } else if (l instanceof SpotLight) {
      l.luminance = brightness * HDR_SCALE
      l.range = range
      l.spotAngle = fov
      l.size = 0.05
      l.shadowEnabled = !!castShadows
    } else {
      l.luminance = brightness * HDR_SCALE
      l.range = range
      l.size = 0.05
    }
  }

  // ---------------------------------------------------------------- 视口与相机
  private viewportSet(target: number, index: number, scene: number, cam: number, useFog: boolean, clear: number[]): void {
    const key = `${target}:${index}`
    let v = this.viewports.get(key)
    if (!scene || !cam) {
      if (v) { v.node?.destroy(); this.viewports.delete(key) }
      return
    }
    if (!v) {
      v = { key, target, index, scene, cam, useFog, clear, node: null, camera: null }
      this.viewports.set(key, v)
    }
    v.scene = scene; v.cam = cam; v.useFog = useFog; v.clear = clear
  }

  private syncViewport(v: ViewportRec, mainScene: number): void {
    const s = this.scenes.get(v.scene)
    const co = this.objs.get(v.cam)
    if (!s || !co || !co.cam) { if (v.camera) v.camera.enabled = false; return }
    if (!v.node || v.node.parent !== s.root) {
      v.node?.destroy()
      v.node = new Node(`Viewport${v.key}`)
      v.node.layer = s.layer
      v.node.parent = s.root
      v.camera = v.node.addComponent(Camera)
    }
    const c = v.camera!
    const d = co.cam
    v.node.setPosition(co.px, co.py, -co.pz)
    v.node.setRotation(-co.qx, -co.qy, co.qz, co.qw)
    c.visibility = s.layer
    c.near = Math.max(0.001, d.near)
    c.far = Math.max(c.near + 0.01, d.far)
    const zoom = d.zoom > 0 ? d.zoom : 1
    if (d.ortho) {
      c.projection = Camera.ProjectionType.ORTHO
      c.orthoHeight = d.orthoSize / 2 / zoom
    } else {
      c.projection = Camera.ProjectionType.PERSPECTIVE
      c.fov = (2 * Math.atan(Math.tan((d.fov * Math.PI) / 360) / zoom) * 180) / Math.PI
    }
    // 清屏：屏幕主视口 / 渲染目标用雾色或清屏色；后续屏幕视口只清深度
    const zone = this.zoneFor(s, co)
    const col = v.useFog ? (zone ? [...zone.fog, 1] : [0, 0, 0, 1]) : v.clear
    if (v.target === 0 && v.index > 0) c.clearFlags = Camera.ClearFlag.DEPTH_ONLY
    else {
      c.clearFlags = Camera.ClearFlag.SOLID_COLOR
      c.clearColor = new Color(clamp255(col[0]), clamp255(col[1]), clamp255(col[2]), clamp255(col[3] ?? 1))
    }
    if (v.target) {
      const tex = this.textures.get(v.target)
      const rt = tex?.texture instanceof RenderTexture ? tex.texture : null
      if (c.targetTexture !== rt) c.targetTexture = rt
      c.priority = -100 + v.index
      const mode = this.rtModes.get(v.target) ?? 1
      const run = mode !== SURFACE_MANUALUPDATE || this.rtUpdates.has(v.target)
      c.enabled = !!rt && run
      if (c.enabled && tex) tex.rtFrame = this.frame
    } else {
      if (c.targetTexture) c.targetTexture = null
      c.priority = v.index
      c.enabled = true
    }
    void mainScene
  }

  /** Urho：每个物体取所在位置优先级最高的 Zone；这里按相机位置取（雾、环境光是全局的） */
  private zoneFor(s: SceneRec, cam: Obj): ZoneData | null {
    let best: ZoneData | null = null
    for (const o of s.objs) {
      if (o.kind !== 'zone' || !o.zone || !o.visible) continue
      if (!insideZone(o, cam.px, cam.py, cam.pz)) continue
      if (!best || o.zone.priority >= best.priority) best = o.zone
    }
    return best
  }

  private applyGlobals(mainScene: SceneRec | null, mainCam: Obj | null): void {
    const scene = director.getScene()
    if (!scene) return
    const g = scene.globals
    const zone = mainScene && mainCam ? this.zoneFor(mainScene, mainCam) : null
    if (zone) {
      const a = zone.ambient, k = zone.ambientIntensity
      g.ambient.skyColor = new Vec4(a[0], a[1], a[2], 1)
      g.ambient.groundAlbedo = new Vec4(a[0], a[1], a[2], 1)
      g.ambient.skyIllum = k * HDR_SCALE
      g.fog.enabled = zone.fogEnd > zone.fogStart && zone.fogEnd < 1e5
      g.fog.type = ccRenderer.scene.FogType.LINEAR
      g.fog.fogColor = new Color(clamp255(zone.fog[0]), clamp255(zone.fog[1]), clamp255(zone.fog[2]), 255)
      g.fog.fogStart = zone.fogStart
      g.fog.fogEnd = zone.fogEnd
    }
    // 主光：只启用主场景里第一个可见的方向光，其它场景的方向光关掉（Cocos 只有一个主光）
    let main: Obj | null = null
    let wantShadows = false
    this.scenes.forEach(s => {
      for (const o of s.objs) {
        if (!(o.light instanceof DirectionalLight)) continue
        const pick = s === mainScene && o.visible && !main
        if (pick) { main = o; wantShadows = o.light.shadowEnabled }
        if (o.light.enabled !== pick) o.light.enabled = pick
      }
    })
    if (g.shadows.enabled !== wantShadows) {
      g.shadows.enabled = wantShadows
      if (wantShadows) {
        g.shadows.type = ccRenderer.scene.ShadowType.ShadowMap
        g.shadows.shadowMapSize = 2048
      }
    }
  }

  // ---------------------------------------------------------------- 帧末
  /** Lua 帧结束后调用：材质、网格、骨骼、相机 */
  endFrame(): void {
    this.frame++
    this.materials.flush()
    this.models.flush()
    this.skinned.forEach(o => { if (o.renderer && this.instStale(o)) { o.renderDirty = true; this.dirtyObjs.add(o) } })
    if (this.dirtyObjs.size) {
      const list = Array.from(this.dirtyObjs)
      this.dirtyObjs.clear()
      for (const o of list) {
        if (o.ownDirty) this.rebuildOwn(o)
        if (o.renderDirty) { o.renderDirty = false; this.applyRender(o) }
      }
    }
    this.skinned.forEach(o => { if (o.boneDirty) this.applyBones(o) })
    // 屏幕主视口决定主场景（雾/环境光/主光）
    let mainScene: SceneRec | null = null, mainCam: Obj | null = null
    const screen0 = this.viewports.get('0:0')
    if (screen0) { mainScene = this.scenes.get(screen0.scene) ?? null; mainCam = this.objs.get(screen0.cam) ?? null }
    this.viewports.forEach(v => this.syncViewport(v, mainScene?.id ?? 0))
    if (this.billboards.size && mainCam) this.updateBillboards(mainCam)
    if (this.skies.size) this.updateSkies(mainCam)
    this.applyGlobals(mainScene, mainCam)
    this.rtUpdates.clear()
  }

  private applyBones(o: Obj): void {
    o.boneDirty = false
    const bones = o.bones, t = o.boneTRS
    if (!bones || !t) return
    for (const i of o.boneOrder) {
      const b = bones[i], k = i * 10
      if (!b) continue
      b.setWorldPosition(t[k], t[k + 1], -t[k + 2])
      tmpQ.set(-t[k + 4], -t[k + 5], t[k + 6], t[k + 3])
      b.setWorldRotation(tmpQ)
      tmpV.set(t[k + 7], t[k + 8], t[k + 9])
      b.setWorldScale(tmpV)
    }
  }

  // ---------------------------------------------------------------- 天空（ProceduralSky）
  private ensureSky(o: Obj): void {
    if (o.sky) return
    const node = new Node(`sky#${o.id}`)
    node.layer = o.scene.layer
    node.parent = o.scene.root
    node.active = false
    o.sky = { node, renderer: null, material: null, params: null, applied: false }
    if (!this.skyEffect && !this.skyEffectLoading) {
      this.skyEffectLoading = true
      resources.load(SKY_EFFECT, EffectAsset, (err, asset) => {
        if (err || !asset) { this.log('warn', `sky effect: ${err?.message ?? 'missing'}`); return }
        this.skyEffect = asset
      })
    }
  }

  /** 单位球（Cocos 空间；只用位置当视线方向） */
  private skySphere(): Mesh {
    if (this.skyMesh) return this.skyMesh
    const W = 48, H = 24
    const pos: number[] = [], idx: number[] = []
    for (let j = 0; j <= H; j++) {
      const th = (j / H) * Math.PI, st = Math.sin(th), ct = Math.cos(th)
      for (let i = 0; i <= W; i++) {
        const ph = (i / W) * Math.PI * 2
        pos.push(st * Math.cos(ph), ct, st * Math.sin(ph))
      }
    }
    for (let j = 0; j < H; j++) for (let i = 0; i < W; i++) {
      const a = j * (W + 1) + i, b = a + W + 1
      idx.push(a, b, a + 1, a + 1, b, b + 1)
    }
    const n = pos.length / 3
    const raw = { mode: 'triangles' as const, count: n, pos: new Float32Array(pos), nrm: null, uv: null, col: null, tan: null, idx: new Uint32Array(idx) }
    const part = toMeshPart(raw, 0)
    this.skyMesh = meshFromData({ parts: [part], skin: null, min: [-1, -1, -1], max: [1, 1, 1], notes: [] }, 'ProceduralSky').mesh
    return this.skyMesh
  }

  private updateSkies(mainCam: Obj | null): void {
    this.skies.forEach(o => {
      const sk = o.sky
      if (!sk) return
      if (!sk.material && this.skyEffect) {
        sk.material = new Material()
        sk.material.initialize({ effectAsset: this.skyEffect, technique: 0 })
        sk.renderer = sk.node.addComponent(MeshRenderer)
        sk.renderer.shadowCastingMode = MeshRenderer.ShadowCastingMode.OFF
        sk.renderer.receiveShadow = MeshRenderer.ShadowReceivingMode.OFF
        sk.renderer.mesh = this.skySphere()
        sk.renderer.setSharedMaterial(sk.material, 0)
        sk.applied = false
      }
      const v = sk.params
      if (sk.material && v && !sk.applied) {
        sk.applied = true
        applySkyParams(sk.material, v)
      }
      const show = o.visible && !!sk.material && !!v
      if (sk.node.active !== show) sk.node.active = show
      // 跟随相机：着色器只用旋转视图，节点位置只为让包围盒总在视锥内
      if (show && mainCam && mainCam.scene === o.scene) sk.node.setPosition(mainCam.px, mainCam.py, -mainCam.pz)
    })
  }

  /** BillboardSet：每帧按主相机朝向生成四边形（只有 KitchenFx 的光晕用到） */
  private updateBillboards(cam: Obj): void {
    // 相机右/上向量（Urho 空间）
    const q = { w: cam.qw, x: cam.qx, y: cam.qy, z: cam.qz }
    const right = rotate(q, 1, 0, 0), up = rotate(q, 0, 1, 0)
    this.billboards.forEach(o => {
      const bb = o.billboard
      if (!bb || !o.visible) return
      const verts: number[] = [], cols: number[] = [], uvs: number[] = [], idx: number[] = []
      let n = 0
      // 节点世界变换（Urho）：relative=true 时 billboard 位置在节点局部空间
      const nq = { w: o.qw, x: o.qx, y: o.qy, z: o.qz }
      // 先把相机轴转到节点局部空间，四边形顶点就能直接用局部坐标
      const inv = { w: nq.w, x: -nq.x, y: -nq.y, z: -nq.z }
      const lr = rotate(inv, right[0], right[1], right[2]), lu = rotate(inv, up[0], up[1], up[2])
      const ssx = bb.scaled ? 1 : 1 / (o.sx || 1), ssy = bb.scaled ? 1 : 1 / (o.sy || 1)
      for (let i = 0; i < bb.count; i++) {
        const k = i * 15, d = bb.data
        if (d[k + 14] < 0.5) continue
        const px = d[k], py = d[k + 1], pz = d[k + 2]
        const hw = d[k + 3] * ssx, hh = d[k + 4] * ssy
        const [u0, v0, u1, v1] = [d[k + 5], d[k + 6], d[k + 7], d[k + 8]]
        const rot = (d[k + 13] * Math.PI) / 180, cs = Math.cos(rot), sn = Math.sin(rot)
        const corners = [[-1, 1, u0, v0], [1, 1, u1, v0], [1, -1, u1, v1], [-1, -1, u0, v1]]
        for (const [cx, cy, cu, cv] of corners) {
          // 与 Urho BillboardSet 一致：offset = (cx·cos + cy·sin, −cx·sin + cy·cos)
          const x = cx * cs + cy * sn, y = -cx * sn + cy * cs
          verts.push(px + (lr[0] * x * hw + lu[0] * y * hh), py + (lr[1] * x * hw + lu[1] * y * hh), -(pz + (lr[2] * x * hw + lu[2] * y * hh)))
          uvs.push(cu, cv)
          cols.push(clamp255(d[k + 9]), clamp255(d[k + 10]), clamp255(d[k + 11]), clamp255(d[k + 12]))
        }
        idx.push(n, n + 1, n + 2, n, n + 2, n + 3)
        n += 4
      }
      const pos = new Float32Array(verts)
      const raw = { mode: 'triangles' as const, count: n, pos, nrm: null, uv: new Float32Array(uvs), col: new Uint8Array(cols), tan: null, idx: new Uint32Array(idx) }
      o.ownParts = n > 0 ? [toMeshPart(raw, 0)] : []
      this.rebuildOwn(o)
      this.applyRender(o)
    })
  }
}

/** sRGB → 线性（精确曲线） */
function srgbToLinear(c: number): number {
  c = Math.max(0, c || 0)
  return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4)
}

/**
 * skySet 参数（extras.lua）：top rgb, horizon rgb, skyCurve, skyEnergy, groundBottom rgb, groundHorizon rgb,
 * groundCurve, groundEnergy, sunDir xyz（Urho 空间，指向太阳）, sun rgb, sunEnergy（已乘灯光亮度）,
 * sunDiskSize（视直径，度）, sunAngleMax（角半径，度）, sunCurve, exposure
 */
function applySkyParams(m: Material, v: number[]): void {
  const L = srgbToLinear
  const deg = Math.PI / 180
  const sunOn = v[22] > 0 && (v[19] !== 0 || v[20] !== 0 || v[21] !== 0) && (v[16] !== 0 || v[17] !== 0 || v[18] !== 0)
  const len = Math.hypot(v[16], v[17], v[18]) || 1
  m.setProperty('skyTop', new Vec4(L(v[0]), L(v[1]), L(v[2]), v[6]))
  m.setProperty('skyHorizon', new Vec4(L(v[3]), L(v[4]), L(v[5]), v[7]))
  m.setProperty('groundBottom', new Vec4(L(v[8]), L(v[9]), L(v[10]), v[14]))
  m.setProperty('groundHorizon', new Vec4(L(v[11]), L(v[12]), L(v[13]), v[15]))
  m.setProperty('sunDir', new Vec4(v[16] / len, v[17] / len, -v[18] / len, sunOn ? 1 : 0))
  m.setProperty('sunColor', new Vec4(L(v[19]) * v[22], L(v[20]) * v[22], L(v[21]) * v[22], 0))
  const disk = Math.max(0, v[23]) * 0.5 * deg, halo = Math.max(disk + 1e-4, Math.max(0, v[24]) * deg)
  m.setProperty('sunParams', new Vec4(disk, halo, v[25], v[26]))
}

function clamp255(v: number): number { return Math.max(0, Math.min(255, Math.round((v ?? 0) * 255))) }

function rotate(q: { w: number; x: number; y: number; z: number }, x: number, y: number, z: number): [number, number, number] {
  // v' = q v q*
  const ix = q.w * x + q.y * z - q.z * y, iy = q.w * y + q.z * x - q.x * z, iz = q.w * z + q.x * y - q.y * x, iw = -q.x * x - q.y * y - q.z * z
  return [ix * q.w + iw * -q.x + iy * -q.z - iz * -q.y, iy * q.w + iw * -q.y + iz * -q.x - ix * -q.z, iz * q.w + iw * -q.z + ix * -q.y - iy * -q.x]
}

function insideZone(z: Obj, x: number, y: number, zz: number): boolean {
  const b = z.zone!.box
  // 点变到 Zone 节点局部空间（Urho）
  const dx = x - z.px, dy = y - z.py, dz = zz - z.pz
  const [lx, ly, lz] = rotate({ w: z.qw, x: -z.qx, y: -z.qy, z: -z.qz }, dx, dy, dz)
  const sx = z.sx || 1, sy = z.sy || 1, sz = z.sz || 1
  const px = lx / sx, py = ly / sy, pz = lz / sz
  return px >= b[0] && px <= b[3] && py >= b[1] && py <= b[4] && pz >= b[2] && pz <= b[5]
}

function topoOrder(parents: number[]): number[] {
  const order: number[] = [], seen = new Set<number>()
  const visit = (i: number, depth: number): void => {
    if (seen.has(i) || depth > parents.length) return
    const p = parents[i]
    if (p >= 0 && p !== i) visit(p, depth + 1)
    if (!seen.has(i)) { seen.add(i); order.push(i) }
  }
  for (let i = 0; i < parents.length; i++) visit(i, 0)
  return order
}
