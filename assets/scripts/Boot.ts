import { _decorator, Component, Game, ResolutionPolicy, director, game, screen, view } from 'cc'
import { Engine } from './host/Engine'
import { DomUi } from './ui/DomUi'
import { funnel } from './platform/Analytics'
import { localStore } from './platform/Iap'

/** 从打开页面（导航开始）到现在的毫秒数，统计「打开到可玩」用 */
const sincePageOpen = () => (typeof performance !== 'undefined' && performance.now ? performance.now() : 0)

/** 设计分辨率：横屏 960×540（只影响 Cocos 2D；游戏界面由 NanoVG 叠加层绘制）。 */
const DESIGN_W = 960
const DESIGN_H = 540
/** 渲染分辨率上限：最多 2 倍设备像素，避免高分屏 GPU 过载。 */
const MAX_RENDER_DPR = 2

@_decorator.ccclass('RadishGame')
export class Boot extends Component {
  private engine: Engine | null = null
  private ui: DomUi | null = null
  private fitting = false
  private started = false

  start() {
    funnel.start(localStore())
    this.fitScreen()
    this.ui = new DomUi({ onStart: () => {} })
    view.on('canvas-resize', this.fitScreen, this)
    window.addEventListener('resize', this.onWindowResize)
    game.on(Game.EVENT_HIDE, this.onHide, this)
    game.on(Game.EVENT_SHOW, this.onShow, this)
    window.addEventListener('pagehide', this.onPageHide)
    window.addEventListener('pageshow', this.onPageShow)
    void this.boot()
  }

  onDestroy() {
    view.off('canvas-resize', this.fitScreen, this)
    window.removeEventListener('resize', this.onWindowResize)
    game.off(Game.EVENT_HIDE, this.onHide, this)
    game.off(Game.EVENT_SHOW, this.onShow, this)
    window.removeEventListener('pagehide', this.onPageHide)
    window.removeEventListener('pageshow', this.onPageShow)
    this.ui?.dispose()
  }

  update(dt: number) {
    funnel.tick()
    if (!this.started) { this.ui?.syncViewport(); return }
    this.engine?.frame(dt)
  }

  private async boot() {
    const ui = this.ui!
    const engine = this.engine = new Engine({
      root: this.node,
      maxDpr: MAX_RENDER_DPR,
      progress: (f, text) => ui.setLoading(f, text),
    })
    const ok = await engine.boot()
    if (!ok) {
      funnel.bootFailed(sincePageOpen())
      funnel.fatal(engine.bootFailureKind, sincePageOpen())
      ui.setLoading(1, '加载失败，请退出后重新进入')
      return
    }
    funnel.gameReady(sincePageOpen())
    this.started = true
    // 原版自带加载界面（LoadingScreen），启动后移除 DOM 加载层
    ui.dispose()
    this.ui = null
  }

  private readonly onWindowResize = () => this.fitScreen()

  private onHide() { this.engine?.setHidden(true); funnel.background() }

  private onShow() { this.engine?.setHidden(false); funnel.foreground() }

  private readonly onPageHide = () => funnel.pageHide()

  private readonly onPageShow = (e: PageTransitionEvent) => { if (e.persisted) funnel.pageShow() }

  private fitScreen() {
    if (this.fitting) return
    const ws = screen.windowSize
    if (!ws || !ws.width || !ws.height) return
    this.fitting = true
    try {
      const { width, height } = ws
      const policy = width * DESIGN_H >= height * DESIGN_W ? ResolutionPolicy.FIXED_HEIGHT : ResolutionPolicy.FIXED_WIDTH
      view.setDesignResolutionSize(DESIGN_W, DESIGN_H, policy)

      // Cocos 3.8.8 的自定义管线直接渲染到交换链尺寸：把 root/画布缩放到 min(DPR, 2) 倍，同时保持画布 CSS 铺满。
      const dpr = Math.max(1, screen.devicePixelRatio || window.devicePixelRatio || 1)
      const scale = Math.min(1, MAX_RENDER_DPR / dpr)
      const renderW = Math.max(2, Math.round(width * scale))
      const renderH = Math.max(2, Math.round(height * scale))
      const canvas = (game as { canvas?: HTMLCanvasElement | null }).canvas
      const root = director.root as unknown as { resize?: (w: number, h: number) => void; mainWindow?: { width: number; height: number } } | null
      if (root?.resize && (root.mainWindow?.width !== renderW || root.mainWindow?.height !== renderH)) {
        root.resize(renderW, renderH)
      }
      if (canvas) {
        if (canvas.width !== renderW) canvas.width = renderW
        if (canvas.height !== renderH) canvas.height = renderH
        canvas.style.width = '100%'
        canvas.style.height = '100%'
      }
    } finally {
      this.fitting = false
    }
  }
}
