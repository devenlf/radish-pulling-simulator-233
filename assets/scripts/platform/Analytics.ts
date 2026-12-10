/**
 * 百度统计埋点（做法同农场超市 / 包塘 233 版）：index.html 里的引导脚本建好 window._hmt 队列并异步加载
 * hm.js（tools/analytics-bootstrap.mjs），这里只往队列里推 `_trackEvent`。统计失败绝不影响游戏。
 *
 * 只上报固定的事件名、玩法枚举和整数值：不传账号 ID、存档内容、原始报错或设备信息。
 * “首次/回访”看的是本机 localStorage 标记，不是 233 账号，也不跨设备。
 *
 * 事件一览（分类 / 动作 / 标签 / 值）：
 *   lifecycle  document_start 等            index.html 引导脚本（每次打开一次）
 *   flow       app_start                    first|returning|unknown
 *   flow       game_ready / boot_failed     first|returning      打开到可玩（或失败）的秒数（原版 Start 建完场景才算 ready）
 *   flow       fatal                        <错误类型>_boot      打开到失败的秒数（启动失败；错误类型 oom|lua|js|gl_lost）
 *   flow       frame_error                  <错误类型>           打开后的秒数（进游戏后第一次帧循环报错，每次打开一次）
 *   flow       context_lost                 webgl                打开后的秒数（图形上下文丢失）
 *   flow       active_30s … active_1800s    first|returning      前台累计秒数（每次打开各一次）
 *   flow       background / foreground      first|returning      本段前台秒数 / 在后台秒数
 *   flow       page_leave                   first|returning      本次前台累计秒数
 *   ad         support                      supported|unsupported
 *   iap_flow   request / success / cancelled / failed / unknown / owned / error / …  入口（rewards|settings|other）
 *   milestone  <原版里程碑名>               <种类 new_user|classic|boom|global|…>  达成时本次前台秒数（每台设备一次）
 *   mode       enter                        classic|boom|tutorial（每次打开每种模式一次，Lua）
 *   field      start / win / quit           <模式>_f<田地序号>   win/quit 时为在这块田玩的秒数（Lua）
 *   ad_flow    request / not_started / completed / free / dismissed / failed / unavailable / busy   <奖励位>（Lua）
 *   diagnostic save_failed / save_recovered / save_rebuilt / monitor_error（Lua）
 *   Lua 侧见 runtime/shim/baidu_monitor.lua
 */

interface HmtQueue { push(cmd: unknown[]): unknown }
type VisitKind = 'first' | 'returning' | 'unknown'
type Storage = { getItem(key: string): string | null; setItem(key: string, value: string): void }

const VISIT_KEY = 'radish.analytics.visited.v1'
const MILESTONE_PREFIX = 'radish.analytics.milestone.v1:'
const ACTIVE_MARKS = [30, 60, 180, 300, 600, 1800]
/** Lua 侧可用的分类（其余丢弃），防止误把任意字符串当分类上报 */
const LUA_CATEGORIES = ['ad_flow', 'mode', 'field', 'diagnostic']
const IAP_SOURCES = ['rewards', 'settings']
const TEXT_LIMIT = 40

const seconds = (ms: number) => Math.max(0, Math.round(ms / 1000))

/** 出错类型（只看报错文字里的固定关键字，不上报原文） */
export type FailureKind = 'oom' | 'lua' | 'js' | 'gl_lost'

export function classifyFailure(err: unknown): FailureKind {
  const text = err instanceof Error ? `${err.name} ${err.message}` : String(err ?? '')
  if (/not enough memory|out of memory|allocation failed|could not allocate|cannot enlarge memory|Maximum memory size|LuaVM: out of memory/i.test(text)) return 'oom'
  if (/context lost|CONTEXT_LOST/i.test(text)) return 'gl_lost'
  if (err instanceof Error && err.name !== 'LuaError') return 'js'
  return 'lua'
}

function hmt(): HmtQueue | null {
  if (typeof window === 'undefined') return null
  const win = window as Window & { _hmt?: HmtQueue }
  if (!win._hmt || typeof win._hmt.push !== 'function') win._hmt = []
  return win._hmt
}

export function trackEvent(category: string, action: string, label?: string, value?: number): void {
  if (!category || !action) return
  const cmd: unknown[] = ['_trackEvent', category, action]
  const hasValue = typeof value === 'number' && Number.isFinite(value)
  if (label) cmd.push(label)
  else if (hasValue) cmd.push('')
  if (hasValue) cmd.push(Math.max(0, Math.round(value!)))
  try { hmt()?.push(cmd) } catch { /* 统计失败不影响游戏 */ }
}

/** Lua 传来的文本：只收短的单行字符串 */
function cleanText(v: unknown): string | undefined {
  if (typeof v !== 'string') return undefined
  const s = v.trim()
  return s && s.length <= TEXT_LIMIT && !/[\r\n]/.test(s) ? s : undefined
}

export class GameFunnel {
  private started = false
  private hidden = false
  private lastAt = 0
  private hiddenAt = 0
  private activeMs = 0
  private segmentMs = 0
  private visit: VisitKind = 'unknown'
  private storage: Storage | null = null
  private ready = false
  private pendingIapSource = ''
  private readonly marks = new Set<string>()

  constructor(private readonly clock: () => number = () => (typeof performance !== 'undefined' ? performance.now() : Date.now())) {}

  get visitKind(): VisitKind { return this.visit }

  start(storage: Storage | null): void {
    if (this.started) return
    this.started = true
    this.lastAt = this.clock()
    this.storage = storage
    try {
      if (storage) {
        this.visit = storage.getItem(VISIT_KEY) ? 'returning' : 'first'
        storage.setItem(VISIT_KEY, '1')
      }
    } catch { this.visit = 'unknown' }
    trackEvent('flow', 'app_start', this.visit)
  }

  private checkpoint(): void {
    const now = this.clock()
    const elapsed = Math.max(0, now - this.lastAt)
    this.lastAt = now
    if (this.hidden) return
    this.activeMs += elapsed
    this.segmentMs += elapsed
  }

  private once(mark: string, category: string, action: string, label?: string, value?: number): void {
    if (!this.started || this.marks.has(mark)) return
    this.marks.add(mark)
    trackEvent(category, action, label, value)
  }

  /** 每帧调用：前台累计时长到点各报一次（收不到 pagehide 时也能看出玩了多久） */
  tick(): void {
    if (!this.started || this.hidden) return
    this.checkpoint()
    for (const sec of ACTIVE_MARKS) {
      if (this.activeMs >= sec * 1000) this.once(`active_${sec}s`, 'flow', `active_${sec}s`, this.visit, sec)
    }
  }

  gameReady(loadMs: number): void {
    this.ready = true
    this.once('game_ready', 'flow', 'game_ready', this.visit, seconds(loadMs))
  }

  bootFailed(loadMs: number): void { this.once('boot_failed', 'flow', 'boot_failed', this.visit, seconds(loadMs)) }

  /** 出错时在哪一段：启动中（boot，含原版 Start 建场景）或已进游戏（play） */
  get stage(): 'boot' | 'play' { return this.ready ? 'play' : 'boot' }

  /** 启动失败（加载层显示「加载失败」） */
  fatal(kind: FailureKind, sinceOpenMs: number): void {
    this.once('fatal', 'flow', 'fatal', `${kind}_${this.stage}`, seconds(sinceOpenMs))
  }

  /** 进游戏后帧循环报错（游戏不停，宿主只记日志）：每次打开只报第一次 */
  frameError(kind: FailureKind, sinceOpenMs: number): void {
    this.once('frame_error', 'flow', 'frame_error', kind, seconds(sinceOpenMs))
  }

  contextLost(which: 'webgl' | 'canvas2d', sinceOpenMs: number): void {
    this.once(`context_lost:${which}`, 'flow', 'context_lost', which, seconds(sinceOpenMs))
  }

  adSupport(supported: boolean): void { this.once('ad_support', 'ad', 'support', supported ? 'supported' : 'unsupported') }

  /** 原版里程碑（“首次出售萝卜”等）：每台设备只报一次；标签是里程碑种类（模式 / 新手 / 全局） */
  milestone(kind: unknown, point: unknown): void {
    const name = cleanText(point)
    const group = cleanText(kind) ?? 'other'
    if (!this.started || !name) return
    const key = `${MILESTONE_PREFIX}${group}:${name}`
    try {
      if (this.storage?.getItem(key)) return
      this.storage?.setItem(key, '1')
    } catch { /* 存不了就只按本次去重 */ }
    this.checkpoint()
    this.once(`milestone:${group}:${name}`, 'milestone', name, group, seconds(this.activeMs))
  }

  /** Lua 购买前告知入口（rewards / settings），下一次 iapBuy 用 */
  setIapSource(source: unknown): void {
    const s = cleanText(source)
    this.pendingIapSource = s && IAP_SOURCES.indexOf(s) >= 0 ? s : ''
  }

  takeIapSource(): string {
    const s = this.pendingIapSource || 'other'
    this.pendingIapSource = ''
    return s
  }

  /** 免广告卡购买：每次点击购买报 request，结束时报结果（success / cancelled / failed / unknown …） */
  iap(stage: string, source: string): void {
    if (!this.started || !cleanText(stage)) return
    trackEvent('iap_flow', stage, IAP_SOURCES.indexOf(source) >= 0 ? source : 'other')
  }

  /** Lua 侧的玩法事件（分类白名单见 LUA_CATEGORIES） */
  luaEvent(category: unknown, action: unknown, label: unknown, value: unknown): void {
    const c = cleanText(category), a = cleanText(action)
    if (!this.started || !c || !a || LUA_CATEGORIES.indexOf(c) < 0) return
    trackEvent(c, a, cleanText(label), typeof value === 'number' ? value : undefined)
  }

  background(): void {
    if (!this.started || this.hidden) return
    this.checkpoint()
    trackEvent('flow', 'background', this.visit, seconds(this.segmentMs))
    this.segmentMs = 0
    this.hidden = true
    this.hiddenAt = this.lastAt
  }

  foreground(): void {
    if (!this.started || !this.hidden) return
    const now = this.clock()
    trackEvent('flow', 'foreground', this.visit, seconds(now - this.hiddenAt))
    this.hidden = false
    this.lastAt = now
  }

  /** pagehide：离开页面（可能收不到，所以另有 active_* 检查点） */
  pageHide(): void {
    if (!this.started || this.marks.has('page_leave')) return
    this.checkpoint()
    this.marks.add('page_leave')
    trackEvent('flow', 'page_leave', this.visit, seconds(this.activeMs))
    this.segmentMs = 0
    this.hidden = true
    this.hiddenAt = this.lastAt
  }

  /** 从往返缓存恢复（bfcache）：可以再报一次离开 */
  pageShow(): void {
    this.marks.delete('page_leave')
    this.foreground()
  }
}

export const funnel = new GameFunnel()
