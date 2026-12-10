// 平台宿主：屏幕信息、时间、日志、异步结果队列、本地存储、资源文件、云变量（本机）、激励视频、震动、剪贴板。
import type { GameData } from './res/Res'
import type { RewardedAds } from '../platform/Ads'
import type { H5IapClient } from '../platform/Iap'
import type { GameFunnel } from '../platform/Analytics'
import { newHandle, type LogFn, type Register } from './HostTypes'

export interface ScreenInfo { width: number; height: number; dpr: number; insets: [number, number, number, number] }

// ------------------------------------------------------------------ 云后端
/**
 * 云变量后端（shim 的 clientCloud）。payload/结果格式见 runtime/shim/platform.lua：
 * get {keys} → {values, iscores}；set {ops, desc} → {}；rankList {key,start,count,asc,keys} → {items}；
 * userRank {userId,key} → {rank,score}；rankTotal {key} → {total}；nicknames {userIds} → {items}。
 * 失败时 reject(CloudError)。
 */
export interface CloudBackend {
  readonly name: string
  userId(): number
  request(op: string, payload: unknown): Promise<unknown>
}

export class CloudError extends Error {
  constructor(readonly code: number, message: string) { super(message) }
}

/**
 * 本机后端：233 乐园 H5 目前没有公开的云存档接口，进度保存在本机（localStorage）。
 * 233 版游戏已去掉排行榜、不调用 clientCloud；其余请求一律返回不可用，不发网络请求。
 * 拿到平台接口后实现同一接口替换即可。
 */
export class DeviceCloud implements CloudBackend {
  readonly name = 'device'
  private uid = 0
  private readonly prefix: string
  constructor(prefix?: string) { this.prefix = prefix ?? 'fp.cloud.' }

  userId(): number {
    if (this.uid) return this.uid
    const k = this.prefix + 'uid'
    let v = Number(safeGet(k))
    if (!Number.isInteger(v) || v <= 0) {
      v = 100000000 + Math.floor(Math.random() * 1900000000)
      safeSet(k, String(v))
    }
    this.uid = v
    return v
  }

  async request(op: string, payload: unknown): Promise<unknown> {
    const p = (payload ?? {}) as Record<string, unknown>
    const vk = (k: string): string => this.prefix + 'v:' + k
    const ik = (k: string): string => this.prefix + 'i:' + k
    switch (op) {
      case 'get': {
        const values: Record<string, string> = {}, iscores: Record<string, number> = {}
        const keys: string[] = Array.isArray(p.keys) ? p.keys as string[] : []
        for (const k of keys) {
          const v = safeGet(vk(k)); if (v !== null) values[k] = v
          const i = safeGet(ik(k)); if (i !== null) iscores[k] = Number(i) | 0
        }
        return { values, iscores }
      }
      case 'set': {
        // 先在内存里算完再一次写入，失败（配额）整体报错
        const writes: Array<[string, string | null]> = []
        const ops: unknown[][] = Array.isArray(p.ops) ? p.ops as unknown[][] : []
        for (const o of ops) {
          const [kind, key, val] = o as [string, string, unknown]
          if (kind === 'set') writes.push([vk(key), String(val)])
          else if (kind === 'setInt') writes.push([ik(key), String(Number(val) | 0)])
          else if (kind === 'add') writes.push([ik(key), String(((Number(safeGet(ik(key))) || 0) + (Number(val) | 0)) | 0)])
          else if (kind === 'del') { writes.push([vk(key), null]); writes.push([ik(key), null]) }
        }
        for (const [k, v] of writes) {
          if (v === null) safeRemove(k)
          else if (!safeSet(k, v)) throw new CloudError(-2, 'storage full')
        }
        return {}
      }
      case 'nicknames':
        return { items: [] }
      default:
        throw new CloudError(-1, 'cloud op unavailable')
    }
  }
}

function safeGet(k: string): string | null { try { return localStorage.getItem(k) } catch { return null } }
function safeSet(k: string, v: string): boolean { try { localStorage.setItem(k, v); return true } catch { return false } }
function safeRemove(k: string): void { try { localStorage.removeItem(k) } catch { /* 忽略 */ } }

// ------------------------------------------------------------------ 本地存储（Urho File / FileSystem 写入）
// 值以 latin1 字符串保存原始字节，文本与二进制都能原样往返。
const STORE_PREFIX = 'fp.fs:'
function bytesToLatin1(b: Uint8Array): string {
  let s = ''
  for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode.apply(null, Array.from(b.subarray(i, i + 8192)))
  return s
}
function latin1ToBytes(s: string): Uint8Array {
  const b = new Uint8Array(s.length)
  for (let i = 0; i < s.length; i++) b[i] = s.charCodeAt(i) & 0xff
  return b
}

export interface PlatformHostOptions {
  gd: GameData
  log: LogFn
  screen: () => ScreenInfo
  cloud: CloudBackend
  ads: () => RewardedAds
  /** 233 内购（¥4.9 永久免广告卡，assets/scripts/platform/Iap.ts）；Lua 侧见 runtime/shim/adfree.lua */
  iap?: H5IapClient
  /** 百度统计（Lua 侧 runtime/shim/analytics.lua、baidu_monitor.lua） */
  analytics?: Pick<GameFunnel, 'milestone' | 'luaEvent' | 'iap' | 'setIapSource' | 'takeIapSource'>
  /** Lua 调 engineExit 时 */
  onExit?: () => void
}

export class PlatformHost {
  private readonly queue: Array<[number, string, unknown, unknown]> = []
  private readonly encoder = new TextEncoder()
  private readonly decoder = new TextDecoder()

  constructor(private readonly o: PlatformHostOptions) {}

  /** 异步结果：下一帧 Lua 轮询 asyncNext 取走 */
  push(id: number, status: 'ok' | 'error' | 'timeout', a?: unknown, b?: unknown): void {
    this.queue.push([id, status, a, b])
  }

  register(reg: Register): void {
    const o = this.o
    reg('gfxSize', () => { const s = o.screen(); return [s.width, s.height, s.dpr] }, { floatResults: false })
    reg('gfxDpr', () => o.screen().dpr, { floatResults: true })
    reg('gfxTitle', () => undefined)
    reg('timeNowMs', () => Date.now())
    reg('logWrite', (level: number, text: string) => {
      if (level >= 4) o.log('error', text)
      else if (level === 3) o.log('warn', text)
      else o.log('info', text)
    })
    reg('engineExit', () => { o.log('info', '[engine] exit requested'); o.onExit?.() })
    reg('platform', () => platformName())
    reg('safeInsets', () => { const s = o.screen(); return s.insets.map(v => Math.round(v * s.dpr)) })
    reg('menuRect', () => undefined)
    reg('vibrate', (ms: number) => {
      const nav = navigator as Navigator & { vibrate?: (p: number) => boolean }
      try { return typeof nav.vibrate === 'function' ? nav.vibrate(Math.max(1, ms | 0)) : false } catch { return false }
    })
    let clip = ''
    reg('clipboardGet', () => clip)
    reg('clipboardSet', (s: string) => {
      clip = String(s ?? '')
      const c = (navigator as Navigator & { clipboard?: { writeText(t: string): Promise<void> } }).clipboard
      if (c && typeof c.writeText === 'function') void c.writeText(clip).catch(() => undefined)
    })
    reg('uiCursorShape', () => undefined)
    reg('asyncNext', () => {
      const e = this.queue.shift()
      if (!e) return undefined
      const out: Array<string | number | undefined> = [e[0], e[1]]
      out.push(e[2] as never, e[3] as never)
      return out
    })
    // 云
    reg('cloudUserId', () => o.cloud.userId())
    reg('cloudReq', (op: string, payload: string) => {
      const id = newHandle()
      let data: unknown
      try { data = JSON.parse(payload || '{}') } catch { data = {} }
      o.cloud.request(op, data).then(
        r => this.push(id, 'ok', JSON.stringify(r ?? {})),
        e => this.push(id, 'error', e instanceof CloudError ? e.code : -1, e instanceof Error ? e.message : String(e)))
      return id
    })
    // 激励视频：宿主确认支持后 Lua 才展示看广告入口（233 规则：不支持时不展示可点击入口）
    // 已开通免广告卡：奖励入口不依赖广告，照常显示
    reg('adSupported', () => o.ads().supported === true || o.iap?.hasAdFreePass === true)
    // 激励视频：只有 233 回报完整观看才算成功
    reg('adShow', () => {
      // 已开通免广告卡：不拉起视频，直接按“完整观看”回给游戏，奖励照原版规则发放（次数 / 冷却不变）
      if (o.iap?.hasAdFreePass) {
        const id = newHandle()
        void Promise.resolve().then(() => this.push(id, 'ok', JSON.stringify({ success: true, msg: 'embed success', extra: 'ad_free' })))
        return id
      }
      const ads = o.ads()
      if (!ads.supported || ads.busy()) return 0
      const id = newHandle()
      ads.show('reward').then(r => {
        const success = r === 'completed'
        this.push(id, 'ok', JSON.stringify({ success, msg: success ? 'embed success' : r, extra: '' }))
      }, e => this.push(id, 'ok', JSON.stringify({ success: false, msg: String(e), extra: '' })))
      return id
    })
    // 永久免广告卡：owned / none / pending（233 登录还没回来，先不下结论）
    reg('adFreeState', () => {
      const iap = o.iap
      if (!iap) return 'none'
      if (iap.hasAdFreePass) return 'owned'
      const s = iap.readyStatus
      return s === 'idle' || s === 'initializing' ? 'pending' : 'none'
    })
    reg('iapInfo', () => {
      const iap = o.iap
      return JSON.stringify(iap
        ? { status: iap.readyStatus, owned: iap.hasAdFreePass, pending: iap.isPending, recovery: iap.recovery, price: iap.priceText }
        : { status: 'unavailable', owned: false, pending: false, recovery: 'none', price: '' })
    })
    // 购买：结果 {kind, message} 经异步队列交回 Lua
    reg('iapBuy', () => {
      const iap = o.iap
      const from = o.analytics?.takeIapSource() ?? 'other'
      if (!iap) return 0
      const id = newHandle()
      o.analytics?.iap('request', from)
      iap.purchase().then(outcome => {
        o.analytics?.iap(outcome.kind, from)
        this.push(id, 'ok', JSON.stringify({ kind: outcome.kind, message: outcome.message }))
      }, () => {
        o.analytics?.iap('error', from)
        this.push(id, 'ok', JSON.stringify({ kind: 'error', message: '支付服务暂时不可用，请在 233 乐园 App 内重试。' }))
      })
      return id
    })
    // 百度统计：原版里程碑（按设备去重）与玩法/广告事件（分类白名单在 Analytics.ts）；免广告卡购买入口
    reg('trackMilestone', (kind: unknown, point: unknown) => { o.analytics?.milestone(kind, point) })
    reg('trackEvent', (category: unknown, action: unknown, label: unknown, value: unknown) => {
      o.analytics?.luaEvent(category, action, label, value)
    })
    reg('iapSource', (source: unknown) => { o.analytics?.setIapSource(source) })
    // 本地存储
    reg('storeRead', (p: Uint8Array) => {
      const v = safeGet(STORE_PREFIX + this.decoder.decode(p))
      return v === null ? undefined : latin1ToBytes(v)
    }, { bytes: true })
    reg('storeWrite', (p: Uint8Array, data: Uint8Array | undefined) => {
      const key = STORE_PREFIX + this.decoder.decode(p)
      const ok = safeSet(key, bytesToLatin1(data ?? new Uint8Array(0)))
      if (!ok) o.log('error', `[store] 写入失败（存储已满？）${key}`)
      return ok
    }, { bytes: true })
    reg('storeExists', (p: string) => safeGet(STORE_PREFIX + p) !== null)
    reg('storeDelete', (p: string) => { safeRemove(STORE_PREFIX + p); return true })
    reg('storeList', (prefix: string) => {
      const out: string[] = []
      try {
        for (let i = 0; i < localStorage.length; i++) {
          const k = localStorage.key(i)
          if (k && k.startsWith(STORE_PREFIX + prefix)) out.push(k.slice(STORE_PREFIX.length))
        }
      } catch { /* 无存储 */ }
      return out.join('\n')
    })
    // 只读资源（文本包）
    reg('fileExists', (p: string) => o.gd.has(p) || o.gd.resolve(p) !== null)
    reg('fileRead', (p: string) => {
      const t = o.gd.text(p)
      return t === null ? undefined : this.encoder.encode(t)
    })
    reg('fontExists', (p: string) => {
      const e = o.gd.entry(p)
      return !!e && e.kind === 'font'
    })
  }
}

export function platformName(): string {
  const ua = navigator.userAgent || ''
  if (/android/i.test(ua)) return 'Android'
  if (/iphone|ipad|ipod/i.test(ua) || (/macintosh/i.test(ua) && navigator.maxTouchPoints > 1)) return 'iOS'
  return 'Web'
}
