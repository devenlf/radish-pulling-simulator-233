/**
 * 233 乐园 H5 内购（window.H5MetaApi，做法同农场超市 / 包塘 233 版）：¥4.9 永久免广告卡，无服务端、本地发货。
 *
 * - SDK 由 index.html 运行时加载（tools/build.mjs 注入），不打进包里；普通浏览器里 init/login 会失败，
 *   这时只显示“当前环境暂不支持购买”，不影响游戏。
 * - 先 init(appKey, cpId) → login() 拿到 uid，权益按 uid 存在本机 localStorage（换设备或清数据无法恢复）。
 * - pay 前先把订单写成 pending（顺便检查能否写入），结果码只认数字 0/8/10：
 *   0 发货并保存；8 失败、10 取消，解除订单锁；其余（含字符串、缺失、超时、reject）都算“结果未知”，
 *   保留订单锁、不发货，避免重复付款。支付成功但保存失败时保留回执，可“重试保存权益”，不会再次扣款。
 */

export const IAP_SDK_SCRIPT_ID = '233-iap-sdk'
export const IAP_SDK_URL = 'https://wstatic-01-ali.233leyuan.com/common/h5API/mta-h5-api.js'
/** 本游戏（拔萝卜模拟器，gameCode UDgQgTylrpgP4xyoFHTX）的客户端标识，2026-12-06 由 `233 game/iap-config` 查得 */
export const IAP_APP_KEY = '10000080783'
export const IAP_CP_ID = '112068707'

export interface IapProduct {
  readonly productCode: string
  readonly productName: string
  /** 人民币分 */
  readonly price: number
  readonly priceText: string
}

export const AD_FREE_PRODUCT: IapProduct = {
  productCode: 'ad_free_permanent',
  productName: '永久免广告卡',
  price: 490,
  priceText: '¥4.9',
}

export interface IapUserInfo { uid: string }

export interface IapPayInfo {
  cpOrderId: string
  productCode: string
  productName: string
  price: number
  cpExtra: string
}

export interface H5MetaApi {
  init(appKey: string, cpId: string): Promise<unknown>
  login(): Promise<IapUserInfo>
  pay(payInfo: IapPayInfo): Promise<unknown>
}

export type IapStatus = 'idle' | 'initializing' | 'ready' | 'unavailable' | 'login_failed'
export type IapOutcomeKind = 'success' | 'owned' | 'failed' | 'cancelled' | 'unknown' | 'error' | 'storage_error' | 'busy' | 'unavailable'
export interface IapOutcome { kind: IapOutcomeKind; message: string; cpOrderId?: string }
/** none：可以购买；saving：已付款待保存；unresolved：有结果未知的订单 */
export type IapRecovery = 'none' | 'saving' | 'unresolved'

export interface LocalIapOrder extends IapPayInfo {
  uid: string
  createdAt: number
  status: 'pending' | 'unknown' | 'paid'
}

export interface DurableIapState {
  adFreePermanent?: boolean
  adFreeOrderId?: string
  adFreeUid?: string
  adFreeGrantedAt?: number
  grantedOrderIds?: string[]
  pendingOrder?: LocalIapOrder
}

export interface IapStorage {
  getItem(key: string): string | null
  setItem(key: string, value: string): void
}

export const IAP_STATE_KEY = 'carrot.iap.v1'
export const iapAccountKey = (uid: string) => `${IAP_STATE_KEY}.${encodeURIComponent(uid)}`
const AUTH_TIMEOUT_MS = 15000
const PAY_TIMEOUT_MS = 60000
const SDK_WAIT_MS = 8000

function deadline<T>(promise: Promise<T>, ms: number): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('233 connection timed out')), ms)
    promise.then(v => { clearTimeout(timer); resolve(v) }, e => { clearTimeout(timer); reject(e) })
  })
}

const findMetaApi = (): H5MetaApi | undefined =>
  typeof window !== 'undefined' ? (window as Window & { H5MetaApi?: H5MetaApi }).H5MetaApi : undefined

/** 等 index.html 里的 SDK（type=module，加载完才挂 window.H5MetaApi） */
function waitForMetaApi(timeoutMs = SDK_WAIT_MS): Promise<H5MetaApi | undefined> {
  if (typeof window === 'undefined' || typeof document === 'undefined') return Promise.resolve(undefined)
  const existing = findMetaApi()
  if (existing) return Promise.resolve(existing)
  const script = typeof document.getElementById === 'function' ? document.getElementById(IAP_SDK_SCRIPT_ID) : null
  if (!script) return Promise.resolve(undefined)
  return new Promise(resolve => {
    let settled = false
    const finish = (api: H5MetaApi | undefined) => {
      if (settled) return
      settled = true
      clearInterval(poll)
      clearTimeout(timer)
      resolve(api)
    }
    const poll = setInterval(() => { const api = findMetaApi(); if (api) finish(api) }, 100)
    const timer = setTimeout(() => finish(findMetaApi()), timeoutMs)
    script.addEventListener('error', () => finish(undefined), { once: true })
  })
}

/** 结果码：客户端实测可能直接是数字，也可能是 { code } */
export function extractPayResultCode(result: unknown): number | undefined {
  if (typeof result === 'number' && Number.isFinite(result)) return result
  if (result && typeof result === 'object' && 'code' in result) {
    const code = (result as { code?: unknown }).code
    if (typeof code === 'number' && Number.isFinite(code)) return code
  }
  return undefined
}

export function classifyPayResult(result: unknown, cpOrderId: string): IapOutcome {
  switch (extractPayResultCode(result)) {
    case 0: return { kind: 'success', cpOrderId, message: '支付成功，永久免广告卡已开通！激励视频奖励点一下即可直接领取。' }
    case 8: return { kind: 'failed', cpOrderId, message: '支付失败，请稍后重试。' }
    case 10: return { kind: 'cancelled', cpOrderId, message: '已取消本次购买。' }
    default: return { kind: 'unknown', cpOrderId, message: '支付结果未知，本次未开通，请勿重复支付。' }
  }
}

export function normalizePaymentError(error: unknown): string {
  if (error && typeof error === 'object' && 'message' in error) {
    const raw = String((error as { message?: unknown }).message || '').trim()
    if (raw && !/sid|secret|token/i.test(raw) && raw.length <= 80) return `支付调用异常：${raw}`
  }
  return '支付服务暂时不可用，请在 233 乐园 App 内重试。'
}

export function generateClientOrderId(prefix = 'carrotadfree'): string {
  const crypto = typeof globalThis !== 'undefined' ? (globalThis as { crypto?: Crypto }).crypto : undefined
  if (!crypto?.getRandomValues) throw Error('Secure order ID generation unavailable')
  const bytes = crypto.getRandomValues(new Uint8Array(16))
  return `${prefix}_${Date.now().toString(36)}_${Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('')}`
}

export function validatePayInfo(payInfo: IapPayInfo): void {
  if (!payInfo || typeof payInfo !== 'object') throw Error('Invalid payInfo')
  if (typeof payInfo.cpOrderId !== 'string' || !payInfo.cpOrderId.trim()) throw Error('Invalid cpOrderId')
  if (typeof payInfo.productCode !== 'string' || !payInfo.productCode.trim()) throw Error('Invalid productCode')
  if (typeof payInfo.productName !== 'string' || !payInfo.productName.trim()) throw Error('Invalid productName')
  if (typeof payInfo.price !== 'number' || !Number.isSafeInteger(payInfo.price) || payInfo.price <= 0) throw Error('Invalid price')
  if (typeof payInfo.cpExtra !== 'string' || payInfo.cpExtra.length > 128) throw Error('Invalid cpExtra')
}

export function buildClientPayInfo(product: IapProduct, uid: string): IapPayInfo {
  const safeUid = String(uid || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 48)
  const payInfo: IapPayInfo = {
    cpOrderId: generateClientOrderId(),
    productCode: product.productCode,
    productName: product.productName,
    price: product.price,
    cpExtra: `uid=${safeUid};sku=${product.productCode}`.slice(0, 128),
  }
  validatePayInfo(payInfo)
  return payInfo
}

export function hasAdFreeEntitlement(state: DurableIapState, uid: string): boolean {
  return Boolean(uid && state && state.adFreePermanent === true && state.adFreeUid === uid)
}

/** 发货：一次写入权益并清掉订单锁；同一订单重复调用不再写 */
export function persistAdFreeEntitlement(snapshot: DurableIapState, cpOrderId: string, uid: string,
  write: (next: DurableIapState) => void): DurableIapState {
  if (!cpOrderId || typeof cpOrderId !== 'string') throw Error('Invalid cpOrderId')
  if (!uid || (snapshot.adFreeUid && snapshot.adFreeUid !== uid)) throw Error('Entitlement account mismatch')
  const history = Array.isArray(snapshot.grantedOrderIds) ? snapshot.grantedOrderIds : []
  if (hasAdFreeEntitlement(snapshot, uid) && !snapshot.pendingOrder
    && (snapshot.adFreeOrderId === cpOrderId || history.indexOf(cpOrderId) >= 0)) return snapshot
  const draft: DurableIapState = JSON.parse(JSON.stringify(snapshot || {}))
  const ids = Array.isArray(draft.grantedOrderIds) ? draft.grantedOrderIds.slice(-15) : []
  if (ids.indexOf(cpOrderId) < 0) ids.push(cpOrderId)
  draft.adFreePermanent = true
  draft.adFreeOrderId = cpOrderId
  draft.adFreeUid = uid
  draft.adFreeGrantedAt = Date.now()
  draft.grantedOrderIds = ids
  delete draft.pendingOrder
  write(draft)
  return draft
}

interface Account { state: DurableIapState; dirty: boolean; readError: boolean }

export class H5IapClient {
  private api: H5MetaApi | null = null
  private userUid = ''
  private status: IapStatus = 'idle'
  private pending = false
  private initPromise: Promise<IapStatus> | null = null
  private refreshRequested = false
  private readonly accounts = new Map<string, Account>()
  private activePayment: LocalIapOrder | null = null

  constructor(private readonly storage: IapStorage | null, private readonly product: IapProduct = AD_FREE_PRODUCT) {}

  get readyStatus(): IapStatus { return this.status }
  get isPending(): boolean { return this.pending }
  get priceText(): string { return this.product.priceText }

  get hasAdFreePass(): boolean {
    const account = this.accounts.get(this.userUid)
    return Boolean(account && !account.readError && hasAdFreeEntitlement(account.state, this.userUid))
  }

  get recovery(): IapRecovery {
    const order = this.accounts.get(this.userUid)?.state.pendingOrder
    return order?.status === 'paid' ? 'saving' : order ? 'unresolved' : 'none'
  }

  private loadAccount(uid: string): Account {
    const previous = this.accounts.get(uid)
    // 未写成功的成功回执、正在支付的订单都以内存为准
    if (previous && (previous.dirty || this.activePayment?.uid === uid)) return previous
    const account: Account = { state: {}, dirty: false, readError: false }
    try {
      if (!this.storage) throw Error('No storage')
      const raw = this.storage.getItem(iapAccountKey(uid))
      if (raw !== null) {
        const state = JSON.parse(raw) as DurableIapState
        if (!state || typeof state !== 'object' || Array.isArray(state)) throw Error('Invalid purchase record')
        if (state.adFreeUid && state.adFreeUid !== uid) throw Error('Purchase account mismatch')
        if (state.adFreePermanent === true && !state.adFreeOrderId) throw Error('Invalid entitlement')
        const order = state.pendingOrder
        if (order) {
          validatePayInfo(order)
          if (order.uid !== uid || order.productCode !== this.product.productCode
            || ['pending', 'unknown', 'paid'].indexOf(order.status) < 0) throw Error('Invalid pending order')
        }
        account.state = state
      }
    } catch {
      account.readError = true
    }
    this.accounts.set(uid, account)
    return account
  }

  private writeAccount(uid: string, state: DurableIapState): void {
    if (!this.storage) throw Error('No storage')
    this.storage.setItem(iapAccountKey(uid), JSON.stringify(state))
  }

  private unresolved(order: LocalIapOrder): IapOutcome {
    return {
      kind: 'unknown', cpOrderId: order.cpOrderId,
      message: `支付结果待确认，已暂停重复购买，可以先继续游戏。请保留支付凭证联系 233 乐园客服核对，订单号：${order.cpOrderId}`,
    }
  }

  private finishPaidOrder(order: LocalIapOrder): IapOutcome {
    const account = this.accounts.get(order.uid)!
    // 先在内存里留住成功回执，写入失败也不丢
    account.state = { ...account.state, pendingOrder: { ...order, status: 'paid' } }
    account.dirty = true
    try {
      account.state = persistAdFreeEntitlement(account.state, order.cpOrderId, order.uid, next => this.writeAccount(order.uid, next))
      account.dirty = false
      return classifyPayResult(0, order.cpOrderId)
    } catch {
      return {
        kind: 'storage_error', cpOrderId: order.cpOrderId,
        message: `支付已成功，权益还没保存。请释放手机空间后点「重试保存权益」，不会再次扣款。订单：${order.cpOrderId}`,
      }
    }
  }

  private settleOrder(order: LocalIapOrder, outcome: IapOutcome): IapOutcome {
    if (outcome.kind === 'success') return this.finishPaidOrder(order)
    const account = this.accounts.get(order.uid)!
    if (outcome.kind === 'failed' || outcome.kind === 'cancelled') {
      const next = { ...account.state }
      delete next.pendingOrder
      account.state = next
      account.dirty = true
      try { this.writeAccount(order.uid, next); account.dirty = false } catch { /* 下次购买前再写 */ }
      return outcome
    }
    account.state = { ...account.state, pendingOrder: { ...order, status: 'unknown' } }
    account.dirty = true
    try { this.writeAccount(order.uid, account.state); account.dirty = false } catch { /* pay 前已写过 pending */ }
    return this.unresolved(order)
  }

  /** init + login；启动时调用一次，购买前强制刷新登录 */
  ensureReady(forceLogin = false): Promise<IapStatus> {
    if (this.initPromise) {
      if (forceLogin) this.refreshRequested = true
      return this.initPromise
    }
    if (!forceLogin && this.status === 'ready' && this.api && this.userUid) return Promise.resolve('ready')
    this.status = 'initializing'
    this.refreshRequested = false
    const run = async (): Promise<IapStatus> => {
      await Promise.resolve()
      try {
        for (;;) {
          let next: IapStatus = 'unavailable'
          let uid = ''
          try {
            const api = await waitForMetaApi()
            if (!api || typeof api.init !== 'function' || typeof api.login !== 'function' || typeof api.pay !== 'function') {
              this.api = null
            } else {
              if (this.api !== api) {
                await deadline(Promise.resolve(api.init(IAP_APP_KEY, IAP_CP_ID)), AUTH_TIMEOUT_MS)
                this.api = api
              }
              const info = await deadline(Promise.resolve(api.login()), AUTH_TIMEOUT_MS)
              uid = info && typeof info.uid === 'string' ? info.uid.trim() : ''
              next = uid ? 'ready' : 'login_failed'
            }
          } catch {
            next = this.api ? 'login_failed' : 'unavailable'
          }
          // 这一轮期间又要求刷新：再登一次，不暴露被替换掉的账号
          if (this.refreshRequested) { this.refreshRequested = false; continue }
          this.userUid = uid
          if (uid) this.loadAccount(uid)
          this.status = next
          return next
        }
      } finally {
        this.initPromise = null
      }
    }
    this.initPromise = run()
    return this.initPromise
  }

  async purchase(): Promise<IapOutcome> {
    if (this.pending) return { kind: 'busy', message: '正在处理支付，请稍候…' }
    this.pending = true
    try {
      const ready = await this.ensureReady(true)
      if (ready !== 'ready' || !this.api || !this.userUid) {
        return {
          kind: 'unavailable',
          message: ready === 'login_failed' ? '233 账号登录已失效，请重新打开游戏后再购买。' : '当前环境暂不支持购买，请在 233 乐园 App 内打开游戏购买。',
        }
      }
      const uid = this.userUid
      const account = this.accounts.get(uid)!
      if (account.readError) return { kind: 'storage_error', message: '购买记录暂时无法读取，未发起支付。请稍后重试。' }
      const previous = account.state.pendingOrder
      if (previous?.status === 'paid') return this.finishPaidOrder(previous)
      if (previous) return this.unresolved(previous)
      if (this.hasAdFreePass) return { kind: 'owned', message: '当前账号已开通永久免广告卡，无需重复购买。' }
      if (this.activePayment) return { kind: 'busy', message: '上一笔支付还在等待返回，请勿重复付款，可以先继续游戏。' }

      const payInfo = buildClientPayInfo(this.product, uid)
      const order: LocalIapOrder = { ...payInfo, uid, createdAt: Date.now(), status: 'pending' }
      const next = { ...account.state, pendingOrder: order }
      try {
        // 既是存储预检，也是跨刷新的订单锁
        this.writeAccount(uid, next)
      } catch {
        return { kind: 'storage_error', message: '当前无法保存购买记录，未发起支付。请释放手机空间后重试。' }
      }
      account.state = next
      account.dirty = false
      this.activePayment = order
      const api = this.api
      let timer: ReturnType<typeof setTimeout> | undefined
      const payment = Promise.resolve().then(() => api.pay(payInfo)).then(
        result => this.settleOrder(order, classifyPayResult(result, order.cpOrderId)),
        () => this.settleOrder(order, this.unresolved(order)),
      ).then(outcome => {
        if (this.activePayment === order) this.activePayment = null
        return outcome
      })
      // 超时只结束界面等待；迟到的回执仍按原账号发货
      const timeout = new Promise<IapOutcome>(resolve => {
        timer = setTimeout(() => resolve(this.settleOrder(order, this.unresolved(order))), PAY_TIMEOUT_MS)
      })
      try { return await Promise.race([payment, timeout]) } finally { clearTimeout(timer) }
    } catch (error) {
      return { kind: 'error', message: normalizePaymentError(error) }
    } finally {
      this.pending = false
    }
  }
}

/** 浏览器 localStorage；不可用（隐私模式等）时返回 null，购买会提示无法保存、不发起支付 */
export function localStore(): IapStorage | null {
  try {
    const ls = typeof window !== 'undefined' ? window.localStorage : undefined
    return ls ? { getItem: k => ls.getItem(k), setItem: (k, v) => ls.setItem(k, v) } : null
  } catch {
    return null
  }
}
