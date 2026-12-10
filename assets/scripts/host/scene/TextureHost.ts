// Texture2D / RenderTexture 句柄：texLoad（gamedata 异步载入，尺寸同步返回）、texNew、texImage、texParam、texFree。
import { RenderTexture, Texture2D } from 'cc'
import type { GameData } from '../res/Res'
import { newHandle, Watched, type LogFn, type Register } from '../HostTypes'

const TEXTURE_RENDERTARGET = 2
const FILTER_NEAREST = 0
const FILTER_TRILINEAR = 2
const FILTER_ANISOTROPIC = 3
const ADDRESS_MIRROR = 1
const ADDRESS_CLAMP = 2
const ADDRESS_BORDER = 3

export class TexRes extends Watched {
  texture: Texture2D | RenderTexture | null = null
  /** 渲染目标：Urho RenderSurface 的更新方式（SURFACE_*） */
  rtMode = 1
  rtQueued = false
  /** RT 最近一次渲染的帧号（供 NanoVG 判断是否需要回读） */
  rtFrame = -1
  filter = 5
  address: number[] = [0, 0, 0]
  levels = 0
  srgb = false
  constructor(readonly id: number, readonly path: string, public width: number, public height: number,
    readonly renderTarget: boolean) { super() }

  get isRenderTarget(): boolean { return this.renderTarget }
}

const isPot = (n: number): boolean => n > 0 && (n & (n - 1)) === 0

export class TextureHost {
  private readonly list = new Map<number, TexRes>()
  private readonly byPath = new Map<string, TexRes>()

  constructor(private readonly gd: GameData, private readonly log: LogFn) {}

  get(id: number): TexRes | null { return this.list.get(id) ?? null }

  /** 已有贴图（含渲染目标）——供材质/NanoVG 使用 */
  forEach(fn: (t: TexRes) => void): void { this.list.forEach(fn) }

  register(reg: Register): void {
    reg('texLoad', (path: string) => this.load(path))
    reg('texNew', (w: number, h: number, usage: number, levels: number) => this.create(w, h, usage, levels))
    reg('texImage', (id: number, w: number, h: number, comps: number, bytes: Uint8Array) => this.image(id, w, h, comps, bytes), { bytes: true })
    reg('texParam', (id: number, key: string, a: number, b: number) => this.param(id, key, a, b))
    reg('texFree', (id: number) => this.free(id))
    // CPU 侧 Image 只在少数场合用到（图标占位）；浏览器里无法同步解码，返回 nil
    reg('imageLoad', () => undefined)
    reg('imageSavePNG', () => false)
  }

  load(path: string): unknown {
    const key = this.gd.resolve(path)
    if (key === null) return undefined
    const cached = this.byPath.get(key)
    if (cached) return [cached.id, cached.width, cached.height]
    const entry = this.gd.entry(key)
    if (!entry || entry.kind !== 'image') return undefined
    const res = new TexRes(newHandle(), key, entry.srcWidth, entry.srcHeight, false)
    this.list.set(res.id, res)
    this.byPath.set(key, res)
    this.gd.texture(key).then(tex => {
      res.texture = tex
      this.applySampler(res)
      res.notify()
    }, err => this.log('error', `[tex] ${key}: ${err instanceof Error ? err.message : String(err)}`))
    return [res.id, res.width, res.height]
  }

  create(w: number, h: number, usage: number, levels: number): number {
    w = Math.max(1, Math.floor(w)); h = Math.max(1, Math.floor(h))
    const rt = usage === TEXTURE_RENDERTARGET
    const res = new TexRes(newHandle(), '', w, h, rt)
    res.levels = levels
    if (rt) {
      const t = new RenderTexture()
      t.reset({ width: Math.min(w, 2048), height: Math.min(h, 2048) })
      res.texture = t
    } else {
      const t = new Texture2D()
      t.reset({ width: w, height: h, format: Texture2D.PixelFormat.RGBA8888 })
      res.texture = t
    }
    this.applySampler(res)
    this.list.set(res.id, res)
    return res.id
  }

  image(id: number, w: number, h: number, comps: number, bytes: Uint8Array): void {
    const res = this.list.get(id)
    if (!res || res.renderTarget) return
    w = Math.max(1, w | 0); h = Math.max(1, h | 0)
    let rgba: Uint8Array
    if (comps === 4) rgba = bytes.length === w * h * 4 ? bytes : padTo(bytes, w * h * 4)
    else {
      rgba = new Uint8Array(w * h * 4)
      for (let i = 0, n = w * h; i < n; i++) {
        if (comps === 3) {
          rgba[i * 4] = bytes[i * 3]; rgba[i * 4 + 1] = bytes[i * 3 + 1]; rgba[i * 4 + 2] = bytes[i * 3 + 2]; rgba[i * 4 + 3] = 255
        } else if (comps === 2) {
          rgba[i * 4] = rgba[i * 4 + 1] = rgba[i * 4 + 2] = bytes[i * 2]; rgba[i * 4 + 3] = bytes[i * 2 + 1]
        } else {
          rgba[i * 4] = rgba[i * 4 + 1] = rgba[i * 4 + 2] = bytes[i]; rgba[i * 4 + 3] = 255
        }
      }
    }
    let tex = res.texture as Texture2D | null
    if (!tex || res.width !== w || res.height !== h) {
      tex?.destroy()
      tex = new Texture2D()
      tex.reset({ width: w, height: h, format: Texture2D.PixelFormat.RGBA8888 })
      res.texture = tex
      res.width = w; res.height = h
      this.applySampler(res)
    }
    tex.uploadData(rgba)
    res.notify()
  }

  param(id: number, key: string, a: number, b: number): void {
    const res = this.list.get(id)
    if (!res) return
    if (key === 'filter') res.filter = a
    else if (key === 'address') res.address[a] = b
    else if (key === 'levels') res.levels = a
    else if (key === 'srgb') res.srgb = a === 1
    else return
    this.applySampler(res)
  }

  free(id: number): void {
    const res = this.list.get(id)
    if (!res) return
    this.list.delete(id)
    if (res.path) {
      // 路径贴图由 GameData 缓存共享；只断开句柄
      this.byPath.delete(res.path)
      return
    }
    res.texture?.destroy()
    res.texture = null
    res.notify()
  }

  private applySampler(res: TexRes): void {
    const t = res.texture
    if (!t) return
    const F = Texture2D.Filter, W = Texture2D.WrapMode
    const nearest = res.filter === FILTER_NEAREST
    const f = nearest ? F.NEAREST : F.LINEAR
    t.setFilters(f, f)
    // 2 的幂按实际上传的贴图判断：res.width/height 是给 Lua 的原图尺寸，
    // 资源管线可能已把 NPOT 原图（如 1254² 的湿泥）缩成 POT，这类贴图照常可平铺、可 mip。
    const pot = isPot(t.width || res.width) && isPot(t.height || res.height)
    if (t instanceof Texture2D && !res.path) {
      // 动态贴图不生成 mip
      t.setMipFilter(F.NONE)
    } else if (t instanceof Texture2D) {
      if (res.levels === 1) t.setMipFilter(F.NONE)
      else if (pot) t.setMipFilter(res.filter === FILTER_TRILINEAR || res.filter === FILTER_ANISOTROPIC || res.filter === 5 ? F.LINEAR : F.NEAREST)
    }
    const wrap = (m: number): number => {
      if (m === ADDRESS_CLAMP || m === ADDRESS_BORDER || !pot) return W.CLAMP_TO_EDGE
      if (m === ADDRESS_MIRROR) return W.MIRRORED_REPEAT
      return W.REPEAT
    }
    t.setWrapMode(wrap(res.address[0]), wrap(res.address[1]))
    if (res.filter === FILTER_ANISOTROPIC) t.setAnisotropy(4)
  }
}

function padTo(src: Uint8Array, n: number): Uint8Array {
  const out = new Uint8Array(n)
  out.set(src.subarray(0, Math.min(n, src.length)))
  return out
}
