/**
 * 233 乐园 H5 激励视频（window.MetaH5Ad）。
 *
 * 与原版 Ads.lua 的约定一致：同一时间只允许一个广告请求；只有 SDK 明确回报
 * 「完整观看」(code 0、adType 1、status 4) 才算成功，取消、失败、超时都不发奖。
 * slot 是游戏内的奖励种类（原版的 "pump"、"wallet"、"fishing_<kind>" 等），
 * 不是平台广告位 ID。
 */

export type RewardedAdResult = 'completed' | 'dismissed' | 'unavailable' | 'failed' | 'busy'

export interface RewardedAds {
  readonly supported: boolean
  busy(): boolean
  show(slot: string): Promise<RewardedAdResult>
  cancel(): void
}

export const disabledAds: RewardedAds = {
  supported: false,
  busy: () => false,
  show: async () => 'unavailable',
  cancel: () => {},
}

interface MetaH5Ad {
  isAdSupport(type: number, callback: (result: { code: number; data: number }) => void): void
  showAd(type: number, callback: (result: { code: number; adType: number; data?: { status: number } }) => void): void
}

export const REWARD_SDK_SCRIPT_ID = '233-reward-sdk'
const REWARD_VIDEO = 1
const SDK_LOAD_TIMEOUT_MS = 8000
const SUPPORT_TIMEOUT_MS = 5000
const SHOW_TIMEOUT_MS = 120000

const findSdk = (): MetaH5Ad | undefined =>
  typeof window !== 'undefined' ? (window as Window & { MetaH5Ad?: MetaH5Ad }).MetaH5Ad : undefined

function withTimeout<T>(ms: number, fallback: T, start: (finish: (value: T) => void) => void) {
  let cancel = () => {}
  const promise = new Promise<T>(resolve => {
    let settled = false
    const finish = (value: T) => {
      if (settled) return
      settled = true
      clearTimeout(timer)
      resolve(value)
    }
    cancel = () => finish(fallback)
    const timer = setTimeout(() => finish(fallback), ms)
    try {
      start(finish)
    } catch {
      finish(fallback)
    }
  })
  return { promise, cancel }
}

/** 等待 index.html 注入的 SDK 脚本加载，并确认当前宿主支持激励视频。 */
export async function loadRewardedAds(log: (message: string) => void = () => {}): Promise<RewardedAds> {
  if (typeof window === 'undefined' || typeof document === 'undefined') return disabledAds
  const script = document.getElementById(REWARD_SDK_SCRIPT_ID)
  if (!script) {
    log('[Ads] 页面没有 233 广告 SDK 脚本')
    return disabledAds
  }
  const sdk = findSdk() ?? await withTimeout<MetaH5Ad | undefined>(SDK_LOAD_TIMEOUT_MS, undefined, finish => {
    const now = findSdk()
    if (now) return finish(now)
    if (document.readyState === 'complete') return finish(undefined)
    script.addEventListener('load', () => finish(findSdk()), { once: true })
    script.addEventListener('error', () => finish(undefined), { once: true })
  }).promise
  if (!sdk || typeof sdk.isAdSupport !== 'function' || typeof sdk.showAd !== 'function') {
    log('[Ads] 233 广告 SDK 不可用（非 233 乐园环境或加载失败）')
    return disabledAds
  }
  const supported = await withTimeout(SUPPORT_TIMEOUT_MS, false, finish => {
    sdk.isAdSupport(REWARD_VIDEO, result => finish(result?.code === 0 && result.data === 1))
  }).promise
  if (!supported) {
    log('[Ads] 宿主不支持激励视频')
    return disabledAds
  }
  return createRewardedAds(sdk, log)
}

export interface AdTiming {
  /** 调 showAd 后迟迟没有任何播放回调，按失败处理。 */
  startMs: number
  /** 已开始播放（status 0/3）后，等关闭或奖励回调的上限。 */
  playingMs: number
  /** 关闭/跳过后再等一会儿：有的 SDK 关闭回调先于奖励回调。 */
  lateRewardMs: number
}

const DEFAULT_TIMING: AdTiming = { startMs: SHOW_TIMEOUT_MS, playingMs: 10 * 60 * 1000, lateRewardMs: 1500 }

export function createRewardedAds(sdk: MetaH5Ad, log: (message: string) => void, timing: AdTiming = DEFAULT_TIMING): RewardedAds {
  let active: { slot: string; cancel: () => void } | undefined
  return {
    supported: true,
    busy: () => active !== undefined,
    show(slot) {
      if (active) return Promise.resolve<RewardedAdResult>('busy')
      let settled = false
      let closing = false
      let timer: ReturnType<typeof setTimeout> | undefined
      let resolve!: (outcome: RewardedAdResult) => void
      const promise = new Promise<RewardedAdResult>(r => { resolve = r })
      const finish = (outcome: RewardedAdResult) => {
        if (settled) return
        settled = true
        clearTimeout(timer)
        resolve(outcome)
      }
      const arm = (ms: number, outcome: RewardedAdResult) => {
        clearTimeout(timer)
        timer = setTimeout(() => finish(outcome), ms)
      }
      arm(timing.startMs, 'failed')
      const request = { slot, cancel: () => finish('failed') }
      active = request
      try {
        sdk.showAd(REWARD_VIDEO, result => {
          if (settled) return // 结算后的重复回调（含重复 status 4）一律忽略，奖励只发一次
          const status = result?.code === 0 && result.adType === REWARD_VIDEO ? result.data?.status : -1
          if (status === 4) return finish('completed') // 只有「获得激励奖励」才发奖
          if (closing) return // 已关闭/跳过，只等迟到的 status 4
          switch (status) {
            case 0: // 播放成功（只说明链路通了，不发奖）
            case 3: // 点击广告
              return arm(timing.playingMs, 'failed')
            case 1: // 关闭
            case 2: // 跳过
              closing = true
              return arm(timing.lateRewardMs, 'dismissed')
            default: // code -1、status -1 或未知状态
              return finish('failed')
          }
        })
      } catch {
        finish('failed')
      }
      active = request
      return promise.then(outcome => {
        if (active === request) active = undefined
        log(`[Ads] ${slot}: ${outcome}`)
        return outcome
      })
    },
    cancel() {
      active?.cancel()
    },
  }
}
