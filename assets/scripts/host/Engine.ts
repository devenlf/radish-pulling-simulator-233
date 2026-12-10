// 把原版 Lua（UrhoX 接口）跑在 Cocos 上：Lua 5.4 wasm 虚拟机 + shim + 各宿主。
// 每帧：Lua __engine.frame(dt) → SceneHost.endFrame()（材质/网格/骨骼/相机）→ NanoVG 叠加层合成。
import { Director, director, game, Node, RenderTexture, Texture2D } from 'cc'
import { LuaError, LuaVM } from '../vm/LuaVM'
import { GameData } from './res/Res'
import { TextureHost } from './scene/TextureHost'
import { MaterialHost } from './scene/MaterialHost'
import { ModelHost } from './scene/ModelHost'
import { SceneHost } from './scene/SceneHost'
import { AudioHost } from './AudioHost'
import { InputHost } from './InputHost'
import { DeviceCloud, PlatformHost, type CloudBackend, type ScreenInfo } from './PlatformHost'
import { NvgHost } from './nvg'
import { YogaHost } from './yoga'
import { PhysicsHost } from './PhysicsHost'
import type { LogFn, Register } from './HostTypes'
import { disabledAds, loadRewardedAds, type RewardedAds } from '../platform/Ads'
import { H5IapClient, localStore } from '../platform/Iap'
import { classifyFailure, funnel, type FailureKind } from '../platform/Analytics'
import { measureSafeInsets } from '../ui/SafeArea'

const LUA_ROOTS = ['scripts/', 'overrides/', 'vendor/', 'runtime/']
/** 从打开页面（导航开始）到现在的毫秒数（统计用） */
const sincePageOpen = () => (typeof performance !== 'undefined' && performance.now ? performance.now() : 0)
const BASE = 'gamedata/'

export interface EngineOptions {
  root: Node
  progress: (fraction: number, text: string) => void
  /** 渲染 DPR 上限（与 Boot.fitScreen 一致） */
  maxDpr: number
  cloud?: CloudBackend
}

function loadScript(src: string): Promise<void> {
  return new Promise((resolve, reject) => {
    const s = document.createElement('script')
    s.src = src
    s.async = false
    s.onload = () => resolve()
    s.onerror = () => reject(new Error(`脚本载入失败：${src}`))
    document.head.appendChild(s)
  })
}

function fetchText(url: string): Promise<string> {
  return new Promise((resolve, reject) => {
    const x = new XMLHttpRequest()
    x.open('GET', url, true)
    x.responseType = 'text'
    x.onload = () => (x.status === 200 || (x.status === 0 && x.responseText) ? resolve(x.responseText) : reject(new Error(`${url}: HTTP ${x.status}`)))
    x.onerror = () => reject(new Error(`${url}: 网络错误`))
    x.send()
  })
}

export class Engine {
  vm: LuaVM | null = null
  gd: GameData | null = null
  scene: SceneHost | null = null
  nvg: NvgHost | null = null
  audio: AudioHost | null = null
  input: InputHost | null = null
  platform: PlatformHost | null = null
  textures: TextureHost | null = null
  private ads: RewardedAds = disabledAds
  /** 233 内购：¥4.9 永久免广告卡（启动时先 init + login，失败不影响游戏） */
  private readonly iap = new H5IapClient(localStore())
  private running = false
  private failed = false
  private bootError: unknown = null
  private frameErrors = 0
  private readonly rtCanvases = new Map<number, { canvas: HTMLCanvasElement; version: number; frame: number }>()
  private readonly rtWanted = new Set<number>()
  private lastSize = ''
  private insetKey = ''
  private insets: [number, number, number, number] = [0, 0, 0, 0]
  readonly log: LogFn = (level, msg) => {
    if (level === 'error') console.error(msg)
    else if (level === 'warn') console.warn(msg)
    else console.log(msg)
  }

  constructor(private readonly o: EngineOptions) {}

  screen(): ScreenInfo {
    const canvas = game.canvas
    const cssW = Math.max(1, canvas?.clientWidth || window.innerWidth)
    const cssH = Math.max(1, canvas?.clientHeight || window.innerHeight)
    const w = canvas?.width || Math.round(cssW * this.o.maxDpr)
    const h = canvas?.height || Math.round(cssH * this.o.maxDpr)
    const key = `${cssW}x${cssH}`
    if (key !== this.insetKey) {
      const ins = measureSafeInsets()
      this.insets = [ins.left, ins.top, ins.right, ins.bottom]
      this.insetKey = key
    }
    return { width: w, height: h, dpr: w / cssW, insets: this.insets }
  }

  async boot(): Promise<boolean> {
    const p = this.o.progress
    try {
      p(0.05, '正在加载运行环境…')
      void this.iap.ensureReady()
      const [gd] = await Promise.all([
        GameData.load(BASE),
        loadScript('lib/luavm.js'),
        loadScript('lib/fish-yoga.js'),
        loadScript('lib/bullet.js'),
      ])
      this.gd = gd
      p(0.25, '正在加载脚本…')
      const pack = JSON.parse(await fetchText(BASE + 'lua-pack.json')) as Record<string, string>

      const log = this.log
      const textures = this.textures = new TextureHost(gd, log)
      const materials = new MaterialHost(textures, log)
      const models = new ModelHost(gd, log)
      p(0.35, '正在准备材质与角色…')
      await Promise.all([materials.preload(), models.preloadSkinned()])
      this.scene = new SceneHost(this.o.root, models, materials, textures, log)
      this.audio = new AudioHost(gd, log)
      const canvas = game.canvas!
      // 百度统计：图形上下文丢失（每次打开一次）
      canvas.addEventListener('webglcontextlost', () => funnel.contextLost('webgl', sincePageOpen()))
      this.input = new InputHost(canvas, () => this.screen().dpr)
      this.platform = new PlatformHost({
        gd, log, screen: () => this.screen(), cloud: this.o.cloud ?? new DeviceCloud(), ads: () => this.ads, iap: this.iap,
        analytics: funnel,
      })
      this.nvg = new NvgHost({
        imageInfo: path => {
          const e = gd.entry(path)
          return e && e.kind === 'image' ? { width: e.srcWidth, height: e.srcHeight } : null
        },
        loadImage: path => gd.imageAsset(path).then(a => a.data as CanvasImageSource),
        fontSource: path => gd.url(path),
        fallbackFonts: () => (gd.entry('Fonts/Twemoji.Mozilla.ttf') ? ['Fonts/Twemoji.Mozilla.ttf'] : []),
        fontSynthBold: path => { const e = gd.entry(path) as { synthBold?: boolean } | null; return !!(e && e.synthBold) },
        textureInfo: h => { const t = textures.get(h); return t ? { width: t.width, height: t.height } : null },
        textureSource: h => this.rtSource(h),
        onRenderTarget: (h, canvas) => this.uploadCanvas(h, canvas as HTMLCanvasElement),
        log: m => log('warn', `[nvg] ${m}`),
      })
      this.nvg.attachOverlay(canvas, { pixelRatio: this.screen().dpr })
      const bullet = (window as unknown as { createBulletPhysics?: (o?: object) => Promise<unknown> }).createBulletPhysics
      if (!bullet) throw new Error('物理模块未载入（lib/bullet.js）')
      const [yoga, physics] = await Promise.all([
        YogaHost.create(), PhysicsHost.create(bullet), this.nvg.preloadFonts(['Fonts/MiSans-Regular.ttf']),
      ])

      p(0.5, '正在启动游戏…')
      const vm = this.vm = await LuaVM.create(window.createLuaVM!, {
        roots: LUA_ROOTS, modules: pack,
        print: s => log('info', s), printErr: s => log('warn', s),
      })
      const reg: Register = (name, fn, opts) => vm.registerHost(name, fn, opts)
      textures.register(reg)
      materials.register(reg)
      models.register(reg)
      this.scene.register(reg)
      this.audio.register(reg)
      this.input.register(reg)
      this.platform.register(reg)
      physics.register(reg)
      this.nvg.register(vm)
      yoga.register(vm)

      const adsLoad = loadRewardedAds(m => log('info', m))
      // 百度统计：233 SDK 给出最终结论时报一次是否支持激励视频
      adsLoad.then(a => funnel.adSupport(a.supported), () => funnel.adSupport(false))
      this.ads = await Promise.race([
        adsLoad,
        new Promise<RewardedAds>(r => setTimeout(() => r(disabledAds), 9000)),
      ])
      // 网慢时 SDK 可能晚于启动才确认支持：之后再生效，Lua 侧的看广告入口随之出现。
      if (!this.ads.supported) adsLoad.then(a => { if (a.supported) this.ads = a }, () => {})
      vm.doString('require("shim.init")', '=boot')
      this.audio.preloadAll(Object.keys(gd.index.manifest.files).filter(k => gd.index.manifest.files[k].kind === 'audio'))
      director.on(Director.EVENT_AFTER_DRAW, this.afterDraw, this)
      p(0.6, '正在进入萝卜田…')
      const [ok] = vm.call('__engine.start', 'main')
      if (ok !== true) throw new Error('游戏脚本启动失败（详见控制台）')
      this.running = true
      if (/[?&]fpdebug\b/.test(location.search)) (window as unknown as { __fp: Engine }).__fp = this
      return true
    } catch (e) {
      this.failed = true
      this.bootError = e
      this.report(e)
      return false
    }
  }

  frame(dt: number): void {
    if (!this.running || !this.vm) return
    const s = this.screen()
    const key = `${s.width}x${s.height}@${s.dpr}`
    if (key !== this.lastSize) {
      if (this.lastSize) this.input?.resized(s.width, s.height, s.dpr)
      this.lastSize = key
    }
    try {
      this.vm.call('__engine.frame', dt)
    } catch (e) {
      funnel.frameError(classifyFailure(e), sincePageOpen())
      if (++this.frameErrors <= 20) this.report(e)
    }
    try {
      this.scene!.endFrame()
    } catch (e) {
      funnel.frameError(classifyFailure(e), sincePageOpen())
      if (++this.frameErrors <= 20) this.report(e)
    }
    this.nvg!.present()
  }

  setHidden(hidden: boolean): void { this.audio?.setHidden(hidden) }

  private report(e: unknown): void {
    if (e instanceof LuaError) this.log('error', `[lua] ${e.message}\n${e.luaTraceback}`)
    else this.log('error', `[engine] ${e instanceof Error ? e.stack || e.message : String(e)}`)
  }

  get bootFailed(): boolean { return this.failed }

  /** 启动失败的类型（百度统计 flow/fatal 用，只看固定关键字） */
  get bootFailureKind(): FailureKind { return classifyFailure(this.bootError) }

  /** NanoVG 画到纹理（nvgSetRenderTarget）后，把画布内容传给 3D 材质用的纹理 */
  private uploadCanvas(h: number, canvas: HTMLCanvasElement): void {
    const t = this.textures?.get(h)
    if (!t) return
    let tex = t.texture
    let swapped = false
    if (!(tex instanceof Texture2D)) {
      tex = new Texture2D()
      tex.reset({ width: canvas.width, height: canvas.height, format: Texture2D.PixelFormat.RGBA8888 })
      t.texture = tex
      swapped = true
    } else if (tex.width !== canvas.width || tex.height !== canvas.height) {
      tex.reset({ width: canvas.width, height: canvas.height, format: Texture2D.PixelFormat.RGBA8888 })
    }
    tex.uploadData(canvas)
    if (swapped) t.notify()
  }

  // ---------------------------------------------------------------- 3D 渲染纹理 → NanoVG（nvgCreateVideo）
  private rtSource(h: number): { source: CanvasImageSource; version: number } | null {
    this.rtWanted.add(h)
    const c = this.rtCanvases.get(h)
    return c ? { source: c.canvas, version: c.version } : null
  }

  /** 渲染完成后回读本帧画过的、被 NanoVG 引用的渲染纹理（下一帧合成时使用） */
  private afterDraw(): void {
    if (!this.rtWanted.size || !this.textures) return
    this.rtWanted.forEach(h => {
      const t = this.textures!.get(h)
      const rt = t?.texture instanceof RenderTexture ? t.texture : null
      if (!t || !rt) return
      let c = this.rtCanvases.get(h)
      if (c && c.frame === t.rtFrame) return
      if (t.rtFrame < 0) return
      const w = rt.width, hgt = rt.height
      const px = rt.readPixels(0, 0, w, hgt)
      if (!px) return
      if (!c) {
        const canvas = document.createElement('canvas')
        c = { canvas, version: 0, frame: -1 }
        this.rtCanvases.set(h, c)
      }
      if (c.canvas.width !== w) c.canvas.width = w
      if (c.canvas.height !== hgt) c.canvas.height = hgt
      const ctx = c.canvas.getContext('2d')
      if (!ctx) return
      const img = ctx.createImageData(w, hgt)
      // WebGL 回读是自下而上的行序
      const row = w * 4
      for (let y = 0; y < hgt; y++) img.data.set(px.subarray((hgt - 1 - y) * row, (hgt - y) * row), y * row)
      ctx.putImageData(img, 0, 0)
      c.frame = t.rtFrame
      c.version++
    })
  }
}
