// Urho Material → cc.Material。一个 Lua Material 对应一个 Cocos 材质（共享，便于合批）。
// 查表：ShaderMap.gen.ts（来自 runtime/shaders/mapping.json，见 docs/port/workstreams/shaders.md）。
// Lua 先设 technique/shader 再设参数；这里只记录状态，帧末 flush() 统一建材质、写属性。
import { builtinResMgr, EffectAsset, gfx, Material, resources, Texture2D, Vec2, Vec3, Vec4 } from 'cc'
import { newHandle, Watched, type LogFn, type Register } from '../HostTypes'
import { SHADER_MAP, type ShaderEntry } from './ShaderMap.gen'
import type { TextureHost, TexRes } from './TextureHost'

const CULL_NONE = 0
const CULL_CW = 2
const TU: Record<string, number> = { TU_DIFFUSE: 0, TU_NORMAL: 1, TU_SPECULAR: 2, TU_EMISSIVE: 3, TU_ENVIRONMENT: 4 }
const DEFAULT_TECH = 'Techniques/PBR/PBRNoTexture.xml'

/** 未收录的 Urho technique：按名字推断到已有 effect（游戏本身只用已收录的；这里兜住 urhox-libs 的少量用法） */
function fallbackTechnique(path: string): { entry: ShaderEntry; defines: Record<string, boolean> } {
  const T = SHADER_MAP.techniques
  const name = path.toLowerCase()
  const defines: Record<string, boolean> = {}
  if (name.includes('vcol')) defines.URHO_VERTEXCOLOR = true
  if (name.includes('alphamask')) defines.URHO_ALPHAMASK = true
  let base: ShaderEntry
  if (name.includes('add')) base = T['Techniques/DiffUnlitParticleAdd.xml']
  else if (name.includes('unlit') || name.includes('skybox')) base = T['Techniques/NoTextureUnlit.xml']
  else if (name.includes('alpha')) base = T['Techniques/PBR/PBRNoTextureAlpha.xml']
  else if (name.includes('normal')) base = T['Techniques/PBR/PBRDiffNormal.xml']
  else if (name.includes('diff')) base = T['Techniques/PBR/PBRDiff.xml']
  else base = T[DEFAULT_TECH]
  if (name.includes('diff') && !base.d.URHO_DIFFMAP) defines.URHO_DIFFMAP = true
  return { entry: base, defines }
}

export class MatRes extends Watched {
  material: Material | null = null
  /** 同一材质开 GPU instancing 的变体：只给静态模型（StaticModel / StaticModelGroup 实例）用，按需建 */
  instMaterial: Material | null = null
  /** 当前 cc 材质对应的 effect/technique/defines */
  key = ''
  defs: Record<string, boolean | number> = {}
  entry: ShaderEntry | null = null
  tech = ''
  shader = ''
  params = new Map<string, number[]>()
  units = new Map<number, number>()
  surf = new Map<string, number>()
  cull = 1
  shadowCull = 1
  cullSet = false
  shadowCullSet = false
  renderOrder = 128
  defines = ''
  rebuild = true
  dirty = true
  /** 每次写属性 +1：蒙皮渲染器用的是材质实例（创建时拷贝属性），据此判断要不要重建实例 */
  version = 0
  constructor(readonly id: number) { super() }
}

export class MaterialHost {
  private readonly list = new Map<number, MatRes>()
  private readonly effects = new Map<string, EffectAsset>()
  private readonly dirty = new Set<MatRes>()
  /** 贴图 → 引用它的材质（贴图载入完成后重写属性） */
  private readonly texUsers = new Map<number, Set<MatRes>>()
  private readonly texWatchers = new Map<number, () => void>()
  private readonly warned = new Set<string>()
  readonly defaultMaterial: MatRes

  constructor(private readonly textures: TextureHost, private readonly log: LogFn) {
    this.defaultMaterial = new MatRes(newHandle())
    this.defaultMaterial.tech = DEFAULT_TECH
    this.list.set(this.defaultMaterial.id, this.defaultMaterial)
    this.dirty.add(this.defaultMaterial)
  }

  /** 启动时预载全部 effect（之后建材质是同步的） */
  preload(): Promise<void> {
    const paths = SHADER_MAP.effects
    return new Promise((resolve, reject) => {
      resources.load(paths, EffectAsset, (err, assets) => {
        if (err) { reject(err); return }
        assets.forEach((a, i) => this.effects.set(paths[i], a))
        resolve()
      })
    })
  }

  get(id: number): MatRes | null { return this.list.get(id) ?? null }

  register(reg: Register): void {
    reg('matNew', () => this.create().id)
    reg('matClone', (id: number) => this.clone(id))
    reg('matFree', (id: number) => this.free(id))
    reg('matTech', (id: number, path: string) => this.touch(id, m => { if (m.tech !== path) { m.tech = path; m.rebuild = true } }))
    reg('matShader', (id: number, path: string) => {
      if (path && !SHADER_MAP.shaders[path]) { this.warnOnce(`surface shader not mapped: ${path}`); return false }
      this.touch(id, m => { if (m.shader !== path) { m.shader = path; m.rebuild = true } })
      return true
    })
    reg('matParam', (id: number, name: string, n: number, a: number, b: number, c: number, d: number) =>
      this.touch(id, m => { if (n === 0) m.params.delete(name); else m.params.set(name, [n, a, b, c, d]) }))
    reg('matTex', (id: number, unit: number, tex: number) => this.touch(id, m => { this.bindTex(m, m.units.get(unit), tex); if (tex) m.units.set(unit, tex); else m.units.delete(unit) }))
    reg('matSurfTex', (id: number, name: string, tex: number) => this.touch(id, m => { this.bindTex(m, m.surf.get(name), tex); if (tex) m.surf.set(name, tex); else m.surf.delete(name) }))
    reg('matState', (id: number, key: string, v: number | string) => this.touch(id, m => {
      if (key === 'cull') { m.cull = Number(v); m.cullSet = true }
      else if (key === 'shadowCull') { m.shadowCull = Number(v); m.shadowCullSet = true }
      else if (key === 'renderOrder') m.renderOrder = Number(v)
      else if (key === 'vsdefines' || key === 'psdefines') {
        const d = String(v)
        if (d !== m.defines) { m.defines = d; m.rebuild = true }
      }
    }))
  }

  create(): MatRes {
    const m = new MatRes(newHandle())
    this.list.set(m.id, m)
    this.dirty.add(m)
    return m
  }

  clone(id: number): number {
    const src = this.list.get(id)
    const m = this.create()
    if (!src) return m.id
    m.tech = src.tech; m.shader = src.shader
    src.params.forEach((v, k) => m.params.set(k, v.slice()))
    src.units.forEach((t, u) => { m.units.set(u, t); this.bindTex(m, undefined, t) })
    src.surf.forEach((t, n) => { m.surf.set(n, t); this.bindTex(m, undefined, t) })
    m.cull = src.cull; m.shadowCull = src.shadowCull; m.cullSet = src.cullSet; m.shadowCullSet = src.shadowCullSet
    m.renderOrder = src.renderOrder; m.defines = src.defines
    return m.id
  }

  free(id: number): void {
    const m = this.list.get(id)
    if (!m || m === this.defaultMaterial) return
    this.list.delete(id)
    this.dirty.delete(m)
    m.units.forEach(t => this.bindTex(m, t, 0))
    m.surf.forEach(t => this.bindTex(m, t, 0))
    // 仍被渲染器共享时不销毁 cc 材质（渲染器换材质后由 GC 回收）
    m.material = null
    m.instMaterial = null
    m.notify()
  }

  /** 帧末：建/改材质 */
  flush(): void {
    if (this.dirty.size === 0) return
    const list = Array.from(this.dirty)
    this.dirty.clear()
    for (const m of list) {
      try {
        if (m.rebuild || !m.material) this.build(m)
        this.apply(m)
      } catch (e) {
        this.log('error', `[mat] ${m.shader || m.tech}: ${e instanceof Error ? e.message : String(e)}`)
      }
    }
  }

  private touch(id: number, fn: (m: MatRes) => void): void {
    const m = this.list.get(id)
    if (!m) return
    fn(m)
    m.dirty = true
    this.dirty.add(m)
  }

  private bindTex(m: MatRes, oldTex: number | undefined, newTex: number): void {
    if (oldTex && oldTex !== newTex) {
      const users = this.texUsers.get(oldTex)
      if (users) {
        users.delete(m)
        if (users.size === 0) {
          this.texUsers.delete(oldTex)
          const w = this.texWatchers.get(oldTex)
          if (w) { this.textures.get(oldTex)?.unwatch(w); this.texWatchers.delete(oldTex) }
        }
      }
    }
    if (!newTex) return
    let users = this.texUsers.get(newTex)
    if (!users) {
      users = new Set()
      this.texUsers.set(newTex, users)
      const res = this.textures.get(newTex)
      if (res) {
        const set = users
        const w = (): void => { set.forEach(u => { u.dirty = true; this.dirty.add(u) }) }
        res.watch(w)
        this.texWatchers.set(newTex, w)
      }
    }
    users.add(m)
  }

  private resolve(m: MatRes): { entry: ShaderEntry; defines: Record<string, boolean | number> } {
    if (m.shader) {
      const e = SHADER_MAP.shaders[m.shader]
      if (e) return { entry: e, defines: { ...e.d } }
    }
    const path = m.tech || DEFAULT_TECH
    const e = SHADER_MAP.techniques[path]
    let entry: ShaderEntry, defines: Record<string, boolean | number>
    if (e) { entry = e; defines = { ...e.d } } else {
      this.warnOnce(`technique not mapped, using nearest: ${path}`)
      const f = fallbackTechnique(path)
      entry = f.entry; defines = { ...f.entry.d, ...f.defines }
    }
    // Urho shader defines（材质上的 VS/PS defines）
    for (const d of m.defines.split(/\s+/)) {
      if (d === 'ALPHAMASK') defines.URHO_ALPHAMASK = true
      else if (d === 'VERTEXCOLOR') defines.URHO_VERTEXCOLOR = true
    }
    return { entry, defines }
  }

  private build(m: MatRes): void {
    m.rebuild = false
    const { entry, defines } = this.resolve(m)
    const key = `${entry.e}#${entry.t}#${JSON.stringify(defines)}`
    m.entry = entry
    if (m.material && key === m.key) return
    const effectAsset = this.effects.get(entry.e)
    if (!effectAsset) throw new Error(`effect not loaded: ${entry.e}`)
    const mat = new Material()
    mat.initialize({ effectAsset, technique: entry.t, defines })
    m.material = mat
    m.instMaterial = null
    m.key = key
    m.defs = defines
    m.notify()
  }

  /**
   * 静态模型用的 instancing 变体（USE_INSTANCING）。Urho 的 StaticModelGroup 靠硬件 instancing 画成片实例，
   * 这里同模型同材质的静态模型由 Cocos 合成一次 instanced draw。蒙皮模型不能用（关节数据是每个模型自己的）。
   */
  instanced(m: MatRes): Material | null {
    if (!m.material || !m.entry) return null
    if (!m.instMaterial) {
      const effectAsset = this.effects.get(m.entry.e)
      if (!effectAsset) return m.material
      const mat = new Material()
      mat.initialize({ effectAsset, technique: m.entry.t, defines: { ...m.defs, USE_INSTANCING: true } })
      this.writeTo(m, mat)
      m.instMaterial = mat
    }
    return m.instMaterial
  }

  private apply(m: MatRes): void {
    const mat = m.material
    if (!mat || !m.entry) return
    m.dirty = false
    m.version++
    this.writeTo(m, mat)
    if (m.instMaterial) this.writeTo(m, m.instMaterial)
  }

  /** 把 MatRes 的参数、贴图、渲染状态写到指定 cc 材质（共享材质或蒙皮渲染器的材质实例） */
  writeTo(m: MatRes, mat: Material): void {
    const entry = m.entry
    if (!entry) return
    // 参数：BLGL 只认自己的 uniform；Urho technique 认 Urho 参数名
    m.params.forEach((v, name) => {
      const u = entry.u[name]
      if (!u) return
      mat.setProperty(u[0], convert(v, u[1]))
    })
    // 贴图
    for (const name in entry.s) {
      const [prop, srgbProp, unit] = entry.s[name]
      const texId = m.shader ? m.surf.get(name) : (unit in TU ? m.units.get(TU[unit]) : undefined)
      const res = texId ? this.textures.get(texId) : null
      const tex = res?.texture ?? null
      if (tex) {
        mat.setProperty(prop, tex)
        if (srgbProp) mat.setProperty(srgbProp, res!.srgb ? 1 : 0)
      } else {
        const fallback = builtinResMgr.get<Texture2D>(name.includes('normal') ? 'normal-texture' : 'white-texture')
        if (fallback) mat.setProperty(prop, fallback)
      }
    }
    // 剔除覆盖：base + forward-add 用 cullMode，shadow-caster（最后一个 pass）用 shadowCullMode
    const passes = mat.passes.length
    const shadowPass = entry.c ? passes - 1 : -1
    if (m.cullSet) {
      const cullMode = cullOf(m.cull)
      for (let i = 0; i < passes; i++) if (i !== shadowPass) mat.overridePipelineStates({ rasterizerState: { cullMode } }, i)
    }
    if (m.shadowCullSet && shadowPass >= 0) {
      mat.overridePipelineStates({ rasterizerState: { cullMode: cullOf(m.shadowCull) } }, shadowPass)
    }
    if (m.renderOrder !== 128) {
      for (let i = 0; i < passes; i++) mat.overridePipelineStates({ priority: Math.max(0, Math.min(255, m.renderOrder)) }, i)
    }
  }

  private warnOnce(msg: string): void {
    if (this.warned.has(msg)) return
    this.warned.add(msg)
    this.log('warn', `[mat] ${msg}`)
  }
}

function cullOf(urho: number): gfx.CullMode {
  if (urho === CULL_NONE) return gfx.CullMode.NONE
  if (urho === CULL_CW) return gfx.CullMode.FRONT
  return gfx.CullMode.BACK
}

function convert(v: number[], type: string): number | Vec2 | Vec3 | Vec4 {
  const [, a, b, c, d] = v
  switch (type) {
    case 'float': case 'int': return a
    case 'vec2': return new Vec2(a, b)
    case 'vec3': return new Vec3(a, b, c)
    default: return new Vec4(a, b, c, d)
  }
}

export type { TexRes }
