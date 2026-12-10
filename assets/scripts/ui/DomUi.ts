import { disposeSafeAreaProbe, measureSafeInsets, viewportSize, type SafeInsets } from './SafeArea'

/**
 * 游戏界面层：DOM 叠在 Cocos 画布之上。原版 urhox-libs/UI 是 Yoga 弹性布局，
 * 移植时逐个界面对应到 CSS flexbox。
 *
 * 兼容基线 Chrome/WebView 80、iOS Safari 15：
 * - 不用 flex `gap`（Chrome 84 起才支持），间距用 margin；
 * - 不用 `inset`、`aspect-ratio`（Chrome 87/88 起才支持）。
 */
export type UiPage = 'loading' | 'home'

export interface UiCallbacks {
  onStart: () => void
}

const STYLE_ID = 'fp-ui-style'
const STYLE_CSS = `
#fp-ui-root{position:fixed;left:0;top:0;right:0;bottom:0;pointer-events:none;z-index:10;
  font-family:-apple-system,BlinkMacSystemFont,"PingFang SC","Hiragino Sans GB","Microsoft YaHei",sans-serif;
  color:#fff7e6;-webkit-user-select:none;user-select:none;-webkit-tap-highlight-color:transparent;}
#fp-ui-root *{box-sizing:border-box;}
.fp-safe{position:absolute;top:var(--safe-t,10px);right:var(--safe-r,50px);bottom:var(--safe-b,22px);left:var(--safe-l,50px);
  display:flex;flex-direction:column;}
.fp-page{display:none;flex:1;flex-direction:column;align-items:center;justify-content:center;}
.fp-page.fp-on{display:flex;}
.fp-shade{position:absolute;left:0;top:0;right:0;bottom:0;
  background:linear-gradient(180deg,rgba(18,30,24,.55) 0%,rgba(18,30,24,.15) 45%,rgba(18,30,24,.65) 100%);}
.fp-title{font-size:34px;font-weight:800;letter-spacing:2px;text-shadow:0 3px 0 #3b2a12,0 6px 14px rgba(0,0,0,.45);}
.fp-sub{margin-top:8px;font-size:14px;opacity:.85;}
.fp-btn{pointer-events:auto;margin-top:22px;min-width:180px;padding:12px 28px;border:0;border-radius:14px;
  background:#f2b134;color:#3b2405;font-size:18px;font-weight:700;box-shadow:0 4px 0 #a8701a;}
.fp-btn:active{transform:translateY(2px);box-shadow:0 2px 0 #a8701a;}
.fp-btn[disabled]{background:#9a9384;color:#e9e4da;box-shadow:0 4px 0 #6b665c;}
.fp-bar{width:260px;height:8px;margin-top:14px;border-radius:4px;background:rgba(255,255,255,.2);overflow:hidden;}
.fp-bar>div{height:100%;width:0;background:#f2b134;transition:width .2s;}
.fp-status{position:absolute;left:0;bottom:0;font-size:11px;opacity:.6;}
`

export class DomUi {
  private readonly root: HTMLDivElement
  private readonly safe: HTMLDivElement
  private readonly pages: Record<UiPage, HTMLDivElement>
  private readonly loadingText: HTMLDivElement
  private readonly loadingBar: HTMLDivElement
  private readonly startButton: HTMLButtonElement
  private readonly status: HTMLDivElement
  private insets: SafeInsets = { top: 10, right: 50, bottom: 22, left: 50 }
  private lastViewport = ''

  constructor(private readonly cb: UiCallbacks) {
    if (!document.getElementById(STYLE_ID)) {
      const style = document.createElement('style')
      style.id = STYLE_ID
      style.textContent = STYLE_CSS
      document.head.appendChild(style)
    }
    this.root = el('div')
    this.root.id = 'fp-ui-root'
    this.root.appendChild(el('div', 'fp-shade'))
    this.safe = el('div', 'fp-safe')
    this.root.appendChild(this.safe)

    const loading = el('div', 'fp-page')
    this.loadingText = el('div', 'fp-sub', '正在准备萝卜田…')
    this.loadingBar = el('div')
    const bar = el('div', 'fp-bar')
    bar.appendChild(this.loadingBar)
    loading.appendChild(el('div', 'fp-title', '拔萝卜模拟器'))
    loading.appendChild(this.loadingText)
    loading.appendChild(bar)

    const home = el('div', 'fp-page')
    home.appendChild(el('div', 'fp-title', '拔萝卜模拟器'))
    home.appendChild(el('div', 'fp-sub', '走进萝卜田，一根根拔出来'))
    this.startButton = el('button', 'fp-btn', '玩法移植中')
    this.startButton.disabled = true
    this.startButton.addEventListener('click', () => this.cb.onStart())
    home.appendChild(this.startButton)

    this.pages = { loading, home }
    this.safe.appendChild(loading)
    this.safe.appendChild(home)
    this.status = el('div', 'fp-status')
    this.safe.appendChild(this.status)
    document.body.appendChild(this.root)
    this.syncViewport()
    this.setPage('loading')
  }

  setPage(page: UiPage) {
    for (const key of Object.keys(this.pages) as UiPage[]) {
      this.pages[key].className = key === page ? 'fp-page fp-on' : 'fp-page'
    }
  }

  setLoading(progress: number, text?: string) {
    this.loadingBar.style.width = `${Math.round(Math.max(0, Math.min(1, progress)) * 100)}%`
    if (text) this.loadingText.textContent = text
  }

  setStartEnabled(enabled: boolean, label: string) {
    this.startButton.disabled = !enabled
    this.startButton.textContent = label
  }

  setStatus(text: string) {
    this.status.textContent = text
  }

  /** 视口或安全区变化时重新测量；在每帧或 resize 事件里调用都可以。 */
  syncViewport() {
    const { width, height } = viewportSize()
    const key = `${width}x${height}`
    if (key === this.lastViewport) return
    this.lastViewport = key
    this.insets = measureSafeInsets()
    this.root.style.setProperty('--safe-t', `${this.insets.top}px`)
    this.root.style.setProperty('--safe-r', `${this.insets.right}px`)
    this.root.style.setProperty('--safe-b', `${this.insets.bottom}px`)
    this.root.style.setProperty('--safe-l', `${this.insets.left}px`)
  }

  get safeInsets(): SafeInsets {
    return this.insets
  }

  dispose() {
    this.root.remove()
    disposeSafeAreaProbe()
  }
}

function el<K extends keyof HTMLElementTagNameMap>(tag: K, className?: string, text?: string): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag)
  if (className) node.className = className
  if (text) node.textContent = text
  return node
}
