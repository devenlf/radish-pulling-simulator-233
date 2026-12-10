/**
 * NanoVG host: owns contexts, images, fonts, render targets and the screen overlay, and exposes
 * the `nvg_*` host functions that runtime/shim/nanovg.lua calls through `__host`.
 *
 *   const nvg = new NvgHost(hooks)
 *   await nvg.preloadFonts(['Fonts/MiSans-Regular.ttf'])
 *   nvg.register(vm)                     // before loading runtime/shim/nanovg.lua
 *   nvg.attachOverlay(glCanvas)          // 2D canvas stacked over the WebGL canvas
 *   // every frame, after Lua handled "NanoVGRender" (__nvg.dispatchRender()):
 *   nvg.present()
 */
import type { HostFunction } from '../../vm/LuaVM'
import { NvgContext, ContextHost } from './NvgContext'
import { OP_TEXVER } from './Recording'
import { CanvasLike, Ctx2D, Renderer, ReplayImage, ReplayResources } from './Renderer'
import { FontFile } from './TextLayout'
import { TtfFont } from './TtfFont'
import type { NvgHooks, PresentStats, Size } from './types'

interface PathImage {
  path: string
  info: Size
  source: CanvasImageSource | null
  state: 0 | 1 | 2 // loading, ready, failed
  width: number
  height: number
}

interface ImageEntry {
  id: number
  flags: number
  /** Path image (shared source) or texture handle (nvgCreateVideo). */
  img: PathImage | null
  handle: number
}

interface RtState {
  handle: number
  canvas: CanvasLike | null
  ctx: Ctx2D | null
  version: number
  serial: number
  epoch: string
}

/** Lua-callable host functions plus registration options (floatResults for float-valued returns). */
export interface HostFunctionTable {
  fns: Record<string, HostFunction>
  floatResults: string[]
}

interface VMLike {
  registerHost(name: string, fn: HostFunction, opts?: { floatResults?: boolean }): void
}

function dims(src: CanvasImageSource): Size {
  const s = src as unknown as { naturalWidth?: number; naturalHeight?: number; videoWidth?: number; videoHeight?: number; width?: number | { baseVal?: { value: number } }; height?: number | { baseVal?: { value: number } } }
  const w = s.naturalWidth || s.videoWidth || (typeof s.width === 'number' ? s.width : 0)
  const h = s.naturalHeight || s.videoHeight || (typeof s.height === 'number' ? s.height : 0)
  return { width: w, height: h }
}

function str(v: unknown): string {
  return typeof v === 'string' ? v : v === undefined || v === null ? '' : String(v)
}

export class NvgHost implements ContextHost {
  /** Present counter: a screen context is composited when it ended a frame since the last present. */
  tick = 0
  fontEpoch = 0
  imageEpoch = 0
  readonly renderer = new Renderer()
  readonly stats: PresentStats = { presents: 0, skipped: 0, lastRasterMs: 0, lastValues: 0 }
  private readonly contexts: (NvgContext | undefined)[] = []
  private nextContext = 1
  private readonly images = new Map<number, ImageEntry>()
  private nextImage = 1
  private readonly pathImages = new Map<string, PathImage>()
  private readonly fontFiles = new Map<string, FontFile>()
  private readonly fontLoads = new Map<string, Promise<void>>()
  private readonly fontData = new Map<string, Promise<ArrayBuffer>>() // by url: aliases share one download
  private readonly rts = new Map<number, RtState>() // by context id
  private readonly rtByHandle = new Map<number, number>() // texture handle → context id
  private overlay: { canvas: HTMLCanvasElement; target: HTMLElement | null; pixelRatio: number | 'device' } | null = null
  private surface: { canvas: CanvasLike; ctx: Ctx2D } | null = null
  private lastSig: number[] = []
  private readonly resources: ReplayResources

  constructor(readonly hooks: NvgHooks) {
    this.resources = {
      image: (id) => this.replayImage(id),
      createCanvas: (w, h) => this.createCanvas(w, h),
    }
  }

  log(msg: string): void {
    if (this.hooks.log) this.hooks.log(msg)
    else console.warn(`[nvg] ${msg}`)
  }

  // ------------------------------------------------------------------ canvases
  createCanvas(w: number, h: number): CanvasLike | null {
    w = Math.max(1, Math.round(w))
    h = Math.max(1, Math.round(h))
    if (this.hooks.createCanvas) return this.hooks.createCanvas(w, h)
    const G = globalThis as unknown as { document?: Document; OffscreenCanvas?: new (w: number, h: number) => OffscreenCanvas }
    if (G.document && G.document.createElement) {
      const c = G.document.createElement('canvas')
      c.width = w
      c.height = h
      return c
    }
    if (G.OffscreenCanvas) return new G.OffscreenCanvas(w, h)
    return null
  }

  // ------------------------------------------------------------------ fonts
  defaultFallbacks(): FontFile[] {
    const out: FontFile[] = []
    for (const p of this.hooks.fallbackFonts ? this.hooks.fallbackFonts() : []) { const f = this.fontFile(p); if (f) out.push(f) }
    return out
  }

  fontFile(path: string): FontFile | null {
    let f = this.fontFiles.get(path)
    if (f) return f
    const url = this.hooks.fontSource(path)
    if (!url) return null
    f = new FontFile(path, `nvgf_${this.fontFiles.size + 1}`)
    if (this.hooks.fontSynthBold && this.hooks.fontSynthBold(path)) f.weight = 'bold'
    this.fontFiles.set(path, f)
    this.fontLoads.set(path, this.loadFont(f, url))
    return f
  }

  private async loadFont(f: FontFile, url: string): Promise<void> {
    try {
      let p = this.fontData.get(url)
      if (!p) {
        p = this.hooks.loadFontData ? this.hooks.loadFontData(url) : fetch(url).then(r => r.arrayBuffer())
        this.fontData.set(url, p)
      }
      const data = await p
      f.setData(new TtfFont(data))
      await this.registerFace(f.family, data)
    } catch (e) {
      f.failed = true
      this.log(`font load failed: ${f.path}: ${e instanceof Error ? e.message : String(e)}`)
    }
    this.fontEpoch++
  }

  private async registerFace(family: string, data: ArrayBuffer): Promise<void> {
    if (this.hooks.registerFontFace) return this.hooks.registerFontFace(family, data)
    const G = globalThis as unknown as { FontFace?: new (f: string, d: ArrayBuffer) => FontFace; document?: Document }
    if (!G.FontFace || !G.document || !G.document.fonts) return
    const face = new G.FontFace(family, data)
    await face.load()
    ;(G.document.fonts as unknown as { add(f: FontFace): void }).add(face)
  }

  /** Start (or join) loading of font files; resolves when metrics and CSS faces are ready. */
  preloadFonts(paths: string[]): Promise<void> {
    const waits: Promise<void>[] = []
    for (const p of paths) {
      if (!this.fontFile(p)) { this.log(`preloadFonts: unknown font ${p}`); continue }
      const w = this.fontLoads.get(p)
      if (w) waits.push(w)
    }
    return Promise.all(waits).then(() => undefined)
  }

  /** Promise for every font load started so far. */
  fontsReady(): Promise<void> {
    return Promise.all(Array.from(this.fontLoads.values())).then(() => undefined)
  }

  // ------------------------------------------------------------------ images
  private pathImage(path: string): PathImage | null {
    let pi = this.pathImages.get(path)
    if (pi) return pi
    const info = this.hooks.imageInfo(path)
    if (!info) return null
    const entry: PathImage = { path, info, source: null, state: 0, width: 0, height: 0 }
    pi = entry
    this.pathImages.set(path, entry)
    this.hooks.loadImage(path).then((src) => {
      entry.source = src
      const d = dims(src)
      entry.width = d.width || info.width
      entry.height = d.height || info.height
      entry.state = 1
      this.imageEpoch++
    }, (e) => {
      entry.state = 2
      this.log(`image load failed: ${path}: ${e instanceof Error ? e.message : String(e)}`)
    })
    return pi
  }

  createImage(path: string, flags: number): number {
    const pi = this.pathImage(path)
    if (!pi) return -1
    const id = this.nextImage++
    this.images.set(id, { id, flags: flags | 0, img: pi, handle: 0 })
    return id
  }

  createVideo(handle: number): number {
    handle = handle | 0
    if (handle <= 0) return 0
    const known = this.rtByHandle.has(handle) || !!(this.hooks.textureInfo && this.hooks.textureInfo(handle)) ||
      !!(this.hooks.textureSource && this.hooks.textureSource(handle))
    if (!known) return 0
    const id = this.nextImage++
    this.images.set(id, { id, flags: 0, img: null, handle })
    return id
  }

  imageSize(id: number): number[] {
    const e = this.images.get(id | 0)
    if (!e) return [0, 0]
    if (e.img) return [e.img.info.width | 0, e.img.info.height | 0]
    const s = this.textureSize(e.handle)
    return [s.width | 0, s.height | 0]
  }

  deleteImage(id: number): void {
    this.images.delete(id | 0)
  }

  private textureSize(handle: number): Size {
    const cid = this.rtByHandle.get(handle)
    const rt = cid !== undefined ? this.rts.get(cid) : undefined
    if (rt && rt.canvas) return { width: rt.canvas.width, height: rt.canvas.height }
    const info = this.hooks.textureInfo && this.hooks.textureInfo(handle)
    if (info) return info
    const src = this.hooks.textureSource && this.hooks.textureSource(handle)
    return src ? dims(src.source) : { width: 0, height: 0 }
  }

  /** Content version of a texture image (render-target serial or hook version). */
  private textureVersion(handle: number): number {
    const cid = this.rtByHandle.get(handle)
    const rt = cid !== undefined ? this.rts.get(cid) : undefined
    if (rt) return rt.version
    const src = this.hooks.textureSource && this.hooks.textureSource(handle)
    return src ? src.version : -1
  }

  private replayImage(id: number): ReplayImage | null {
    const e = this.images.get(id)
    if (!e) return null
    if (e.img) {
      const pi = e.img
      if (pi.state !== 1 || !pi.source) return null
      return { source: pi.source, width: pi.width, height: pi.height, flags: e.flags, key: pi.path }
    }
    const cid = this.rtByHandle.get(e.handle)
    const rt = cid !== undefined ? this.rts.get(cid) : undefined
    if (rt) {
      if (!rt.canvas || rt.version === 0) return null
      return { source: rt.canvas as CanvasImageSource, width: rt.canvas.width, height: rt.canvas.height, flags: e.flags, key: `rt${e.handle}:${rt.version}` }
    }
    const src = this.hooks.textureSource && this.hooks.textureSource(e.handle)
    if (!src) return null
    const d = dims(src.source)
    return { source: src.source, width: d.width, height: d.height, flags: e.flags, key: `tex${e.handle}:${src.version}` }
  }

  /**
   * Drop decoded path images that no live image id references any more (nvgDeleteImage keeps the
   * decoded source so a re-create of the same path draws immediately). Returns how many were dropped.
   */
  releaseUnusedImages(): number {
    const used = new Set<PathImage>()
    for (const e of this.images.values()) if (e.img) used.add(e.img)
    let n = 0
    for (const [path, pi] of this.pathImages) {
      if (!used.has(pi) && pi.state !== 0) { this.pathImages.delete(path); n++ }
    }
    return n
  }

  /** Pending (not yet decoded) image count — e.g. to delay a render-target snapshot. */
  pendingImages(): number {
    let n = 0
    for (const pi of this.pathImages.values()) if (pi.state === 0) n++
    return n
  }

  // ------------------------------------------------------------------ contexts
  context(id: number): NvgContext {
    const c = this.contexts[id]
    if (!c) throw new Error(`nvg: invalid or deleted context ${id}`)
    return c
  }

  createContext(edgeAntiAlias: number): number {
    const id = this.nextContext++
    this.contexts[id] = new NvgContext(id, this, edgeAntiAlias | 0)
    return id
  }

  deleteContext(id: number): void {
    const c = this.contexts[id]
    if (!c) return
    this.setRenderTarget(id, 0)
    this.contexts[id] = undefined
  }

  /** Live contexts (for tests / debugging). */
  liveContexts(): NvgContext[] {
    return this.contexts.filter((c): c is NvgContext => !!c)
  }

  setRenderTarget(id: number, handle: number): void {
    const c = this.context(id)
    handle = handle | 0
    if (c.renderTarget === handle) return
    if (c.renderTarget) {
      if (this.rtByHandle.get(c.renderTarget) === id) this.rtByHandle.delete(c.renderTarget)
      this.rts.delete(id)
    }
    c.renderTarget = handle
    if (handle) {
      this.rtByHandle.set(handle, id)
      this.rts.set(id, { handle, canvas: null, ctx: null, version: 0, serial: -1, epoch: '' })
    }
  }

  /** Canvas holding the latest content of a NanoVG render target (for Texture2D:GetImage etc.). */
  renderTargetCanvas(handle: number): CanvasLike | null {
    const cid = this.rtByHandle.get(handle | 0)
    const rt = cid !== undefined ? this.rts.get(cid) : undefined
    return rt ? rt.canvas : null
  }

  endFrame(id: number): void {
    const c = this.context(id)
    if (!c.inFrame) return
    // texture images used by this frame contribute their content version to the frame identity
    const rec = c.rec
    for (let i = 0; i < rec.images.length; i++) {
      const e = this.images.get(rec.images[i])
      if (e && !e.img) {
        rec.ensure(3)
        rec.f[rec.n++] = OP_TEXVER
        rec.f[rec.n++] = e.id
        rec.f[rec.n++] = this.textureVersion(e.handle)
      }
    }
    c.endFrame(this.tick)
    if (c.renderTarget) this.drawRenderTarget(c)
  }

  private epochKey(): string {
    return `${this.imageEpoch}|${this.fontEpoch}`
  }

  private drawRenderTarget(c: NvgContext): void {
    const rt = this.rts.get(c.id)
    if (!rt) return
    const key = this.epochKey()
    if (rt.serial === c.lastSerial && rt.epoch === key && rt.canvas) return
    const info = this.hooks.textureInfo && this.hooks.textureInfo(rt.handle)
    const w = Math.max(1, Math.round(info ? info.width : c.lastW * c.dpr))
    const h = Math.max(1, Math.round(info ? info.height : c.lastH * c.dpr))
    if (!rt.canvas) {
      rt.canvas = this.createCanvas(w, h)
      rt.ctx = rt.canvas ? (rt.canvas as HTMLCanvasElement).getContext('2d') as Ctx2D | null : null
    } else if (rt.canvas.width !== w || rt.canvas.height !== h) {
      rt.canvas.width = w
      rt.canvas.height = h
    }
    rt.serial = c.lastSerial
    rt.epoch = key
    if (!rt.canvas || !rt.ctx) return
    rt.ctx.setTransform(1, 0, 0, 1, 0, 0)
    rt.ctx.clearRect(0, 0, w, h)
    if (c.lastW > 0 && c.lastH > 0) this.renderer.replay(rt.ctx, c.last, w / c.lastW, h / c.lastH, this.resources)
    rt.version++
    if (this.hooks.onRenderTarget) this.hooks.onRenderTarget(rt.handle, rt.canvas, rt.version)
  }

  // ------------------------------------------------------------------ overlay & present
  /**
   * Create a 2D canvas stacked over `target` (normally the WebGL game canvas): same parent,
   * absolutely positioned at the same box, pointer-events: none. Resized on every present().
   */
  attachOverlay(target: HTMLElement, opts: { pixelRatio?: number | 'device'; zIndex?: string } = {}): HTMLCanvasElement {
    const doc = target.ownerDocument || document
    const canvas = doc.createElement('canvas')
    canvas.style.position = 'absolute'
    canvas.style.pointerEvents = 'none'
    canvas.style.zIndex = opts.zIndex || '1'
    canvas.setAttribute('data-nvg-overlay', '1')
    const parent = target.parentElement || doc.body
    if (parent !== doc.body && getComputedStyle(parent).position === 'static') parent.style.position = 'relative'
    parent.insertBefore(canvas, target.nextSibling)
    this.overlay = { canvas, target, pixelRatio: opts.pixelRatio || 'device' }
    this.setSurface(canvas)
    this.syncOverlay()
    return canvas
  }

  /** Use an existing canvas as the screen surface (integrator manages size/placement). */
  setSurface(canvas: CanvasLike | null): void {
    if (!canvas) { this.surface = null; return }
    const ctx = (canvas as HTMLCanvasElement).getContext('2d') as Ctx2D | null
    this.surface = ctx ? { canvas, ctx } : null
    this.lastSig = []
  }

  detachOverlay(): void {
    if (this.overlay && this.overlay.canvas.parentElement) this.overlay.canvas.parentElement.removeChild(this.overlay.canvas)
    this.overlay = null
    this.surface = null
  }

  private syncOverlay(): void {
    const o = this.overlay
    if (!o || !o.target) return
    const t = o.target
    const cssW = t.clientWidth, cssH = t.clientHeight
    const G = globalThis as unknown as { devicePixelRatio?: number }
    const pr = o.pixelRatio === 'device' ? Math.min(G.devicePixelRatio || 1, 3) : o.pixelRatio
    const w = Math.max(1, Math.round(cssW * pr)), h = Math.max(1, Math.round(cssH * pr))
    const c = o.canvas
    if (c.width !== w || c.height !== h) { c.width = w; c.height = h }
    const left = `${t.offsetLeft}px`, top = `${t.offsetTop}px`, sw = `${cssW}px`, sh = `${cssH}px`
    if (c.style.left !== left) c.style.left = left
    if (c.style.top !== top) c.style.top = top
    if (c.style.width !== sw) c.style.width = sw
    if (c.style.height !== sh) c.style.height = sh
  }

  /**
   * Composite every screen context that ended a frame since the previous present, in
   * (renderOrder, creation) order. Returns false when skipped (identical to the last present).
   */
  present(): boolean {
    this.stats.presents++
    this.syncOverlay()
    const list: NvgContext[] = []
    for (const c of this.contexts) if (c && !c.renderTarget && c.endedTick === this.tick) list.push(c)
    list.sort((a, b) => (a.renderOrder - b.renderOrder) || (a.id - b.id))
    // render targets whose images/fonts finished loading after their last frame
    const key = this.epochKey()
    for (const [cid, rt] of this.rts) {
      const c = this.contexts[cid]
      if (c && rt.epoch !== key && c.lastSerial > 0) this.drawRenderTarget(c)
    }
    this.tick++
    const surf = this.surface
    if (!surf) return false
    const W = surf.canvas.width, H = surf.canvas.height
    const sig: number[] = [W, H, this.imageEpoch, this.fontEpoch]
    let values = 0
    for (const c of list) {
      sig.push(c.id, c.lastSerial, c.renderOrder)
      values += c.last.n
    }
    const prev = this.lastSig
    let same = prev.length === sig.length
    if (same) for (let i = 0; i < sig.length; i++) if (prev[i] !== sig[i]) { same = false; break }
    if (same) { this.stats.skipped++; return false }
    this.lastSig = sig
    const t0 = now()
    const ctx = surf.ctx
    ctx.setTransform(1, 0, 0, 1, 0, 0)
    ctx.clearRect(0, 0, W, H)
    for (const c of list) {
      if (c.lastW > 0 && c.lastH > 0) this.renderer.replay(ctx, c.last, W / c.lastW, H / c.lastH, this.resources)
    }
    this.stats.lastRasterMs = now() - t0
    this.stats.lastValues = values
    return true
  }

  /** Force the next present() to re-rasterise (e.g. after the surface was cleared externally). */
  invalidate(): void {
    this.lastSig = []
  }

  // ------------------------------------------------------------------ host functions
  hostFunctions(): HostFunctionTable {
    const C = (id: number) => this.context(id)
    const fns: Record<string, HostFunction> = {
      nvg_create: (aa) => this.createContext(aa),
      nvg_delete: (id) => { this.deleteContext(id) },
      nvg_setRenderOrder: (id, order) => { C(id).renderOrder = +order || 0 },
      nvg_getRenderOrder: (id) => C(id).renderOrder,
      nvg_setRenderTarget: (id, handle) => { this.setRenderTarget(id, handle) },
      nvg_setBloomEnabled: (id, on) => { C(id).bloom = !!on },
      nvg_setColorSpace: (id, cs) => { C(id).colorSpace = cs | 0 },
      nvg_beginFrame: (id, w, h, dpr) => { C(id).beginFrame(w, h, dpr) },
      nvg_cancelFrame: (id) => { C(id).cancelFrame() },
      nvg_endFrame: (id) => { this.endFrame(id) },
      nvg_globalCompositeOperation: (id, op) => { C(id).globalCompositeOperation(op) },
      nvg_globalCompositeBlendFunc: (id, s, d) => { C(id).globalCompositeBlendFunc(s, d) },
      nvg_globalCompositeBlendFuncSeparate: (id, a, b, c, d) => { C(id).globalCompositeBlendFuncSeparate(a, b, c, d) },
      nvg_save: (id) => { C(id).save() },
      nvg_restore: (id) => { C(id).restore() },
      nvg_reset: (id) => { C(id).reset() },
      nvg_shapeAntiAlias: (id, on) => { C(id).shapeAntiAlias(on) },
      nvg_fillThinDedup: () => undefined,
      nvg_strokeColor: (id, c) => { C(id).strokeColor(c) },
      nvg_fillColor: (id, c) => { C(id).fillColor(c) },
      nvg_strokePaint: (id, k, a, b, c, d, e, f, g, h) => { C(id).strokePaint(k, a, b, c, d, e, f, g, h) },
      nvg_fillPaint: (id, k, a, b, c, d, e, f, g, h) => { C(id).fillPaint(k, a, b, c, d, e, f, g, h) },
      nvg_miterLimit: (id, v) => { C(id).miterLimit(v) },
      nvg_strokeWidth: (id, v) => { C(id).strokeWidth(v) },
      nvg_lineCap: (id, v) => { C(id).lineCap(v) },
      nvg_lineJoin: (id, v) => { C(id).lineJoin(v) },
      nvg_globalAlpha: (id, v) => { C(id).globalAlpha(v) },
      nvg_resetTransform: (id) => { C(id).resetTransform() },
      nvg_transform: (id, a, b, c, d, e, f) => { C(id).transform(a, b, c, d, e, f) },
      nvg_translate: (id, x, y) => { C(id).translate(x, y) },
      nvg_rotate: (id, a) => { C(id).rotate(a) },
      nvg_skewX: (id, a) => { C(id).skewX(a) },
      nvg_skewY: (id, a) => { C(id).skewY(a) },
      nvg_scale: (id, x, y) => { C(id).scale(x, y) },
      nvg_currentTransform: (id) => C(id).currentTransform(),
      nvg_createImage: (id, path, flags) => { C(id); return this.createImage(str(path), flags) },
      nvg_imageSize: (_id, img) => this.imageSize(img),
      nvg_deleteImage: (_id, img) => { this.deleteImage(img) },
      nvg_createVideo: (id, handle) => { C(id); return this.createVideo(handle) },
      nvg_scissor: (id, x, y, w, h) => { C(id).scissor(x, y, w, h) },
      nvg_intersectScissor: (id, x, y, w, h) => { C(id).intersectScissor(x, y, w, h) },
      nvg_resetScissor: (id) => { C(id).resetScissor() },
      nvg_beginPath: (id) => { C(id).beginPath() },
      nvg_moveTo: (id, x, y) => { C(id).moveTo(x, y) },
      nvg_lineTo: (id, x, y) => { C(id).lineTo(x, y) },
      nvg_bezierTo: (id, a, b, c, d, e, f) => { C(id).bezierTo(a, b, c, d, e, f) },
      nvg_quadTo: (id, a, b, c, d) => { C(id).quadTo(a, b, c, d) },
      nvg_arcTo: (id, a, b, c, d, r) => { C(id).arcTo(a, b, c, d, r) },
      nvg_closePath: (id) => { C(id).closePath() },
      nvg_pathWinding: (id, d) => { C(id).pathWinding(d) },
      nvg_arc: (id, cx, cy, r, a0, a1, dir) => { C(id).arc(cx, cy, r, a0, a1, dir) },
      nvg_ellipseArc: (id, cx, cy, rx, ry, rot, a0, a1, dir) => { C(id).ellipseArc(cx, cy, rx, ry, rot, a0, a1, dir) },
      nvg_rect: (id, x, y, w, h) => { C(id).rect(x, y, w, h) },
      nvg_roundedRect: (id, x, y, w, h, r) => { C(id).roundedRect(x, y, w, h, r) },
      nvg_roundedRectVarying: (id, x, y, w, h, a, b, c, d) => { C(id).roundedRectVarying(x, y, w, h, a, b, c, d) },
      nvg_ellipse: (id, cx, cy, rx, ry) => { C(id).ellipse(cx, cy, rx, ry) },
      nvg_circle: (id, cx, cy, r) => { C(id).circle(cx, cy, r) },
      nvg_fill: (id) => { C(id).fill() },
      nvg_stroke: (id) => { C(id).stroke() },
      nvg_createFont: (id, name, path) => C(id).createFont(str(name), str(path)),
      nvg_deleteFont: (id, font) => C(id).deleteFont(font),
      nvg_findFont: (id, name) => C(id).findFont(str(name)),
      nvg_addFallbackFontId: (id, a, b) => C(id).addFallbackFontId(a, b),
      nvg_addFallbackFont: (id, a, b) => C(id).addFallbackFont(str(a), str(b)),
      nvg_fontSize: (id, v) => { C(id).fontSize(v) },
      nvg_getFontSize: (id) => C(id).getFontSize(),
      nvg_fontBlur: (id, v) => { C(id).fontBlur(v) },
      nvg_textLetterSpacing: (id, v) => { C(id).textLetterSpacing(v) },
      nvg_textLineHeight: (id, v) => { C(id).textLineHeight(v) },
      nvg_textAlign: (id, v) => { C(id).textAlign(v) },
      nvg_fontFaceId: (id, v) => { C(id).fontFaceId(v) },
      nvg_fontFace: (id, name) => { C(id).fontFace(str(name)) },
      nvg_forceAutoHint: (id, v) => { C(id).forceAutoHint = v ? 1 : 0 },
      nvg_getForceAutoHint: (id) => C(id).forceAutoHint,
      nvg_fontSizeMethod: (id, v) => { C(id).fontSizeMethod = v | 0 },
      nvg_getFontSizeMethod: (id) => C(id).fontSizeMethod,
      nvg_textScaleMode: (id, v) => { C(id).textScaleMode(v) },
      nvg_text: (id, x, y, s) => C(id).text(x, y, str(s)),
      nvg_textBox: (id, x, y, w, s) => { C(id).textBox(x, y, w, str(s)) },
      nvg_textBounds: (id, x, y, s) => C(id).textBounds(x, y, str(s)),
      nvg_textBoxBounds: (id, x, y, w, s) => C(id).textBoxBounds(x, y, w, str(s)),
      nvg_textMetrics: (id) => C(id).textMetrics(),
    }
    return {
      fns,
      floatResults: ['nvg_currentTransform', 'nvg_getFontSize', 'nvg_text', 'nvg_textBounds', 'nvg_textBoxBounds',
        'nvg_textMetrics', 'nvg_getRenderOrder'],
    }
  }

  /** Register all nvg_* host functions on a LuaVM (call before loading runtime/shim/nanovg.lua). */
  register(vm: VMLike): void {
    const t = this.hostFunctions()
    const fl = new Set(t.floatResults)
    for (const name of Object.keys(t.fns)) vm.registerHost(name, t.fns[name], fl.has(name) ? { floatResults: true } : undefined)
  }
}

function now(): number {
  const G = globalThis as unknown as { performance?: { now(): number } }
  return G.performance ? G.performance.now() : Date.now()
}
