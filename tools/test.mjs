// Headless tests for engine-independent modules (no `cc` imports).
import assert from 'node:assert/strict'
import { build } from 'esbuild'

async function load(entry) {
  const out = await build({ entryPoints: [entry], bundle: true, format: 'esm', platform: 'node', write: false })
  return import('data:text/javascript;base64,' + Buffer.from(out.outputFiles[0].contents).toString('base64'))
}

// ---- platform/Ads.ts --------------------------------------------------------
{
  const { loadRewardedAds } = await load('assets/scripts/platform/Ads.ts')

  // No browser globals → disabled.
  assert.equal((await loadRewardedAds()).supported, false)

  // Script tag present but fails to load → disabled.
  const script = new EventTarget()
  globalThis.document = { getElementById: id => (id === '233-reward-sdk' ? script : null), readyState: 'loading' }
  globalThis.window = {}
  const failing = loadRewardedAds()
  script.dispatchEvent(new Event('error'))
  assert.equal((await failing).supported, false)

  // SDK loads and supports video.
  let callback
  const sdk = {
    isAdSupport(type, done) { assert.equal(type, 1); done({ code: 0, data: 1 }) },
    showAd(type, done) { assert.equal(type, 1); callback = done },
  }
  const loading = loadRewardedAds()
  window.MetaH5Ad = sdk
  script.dispatchEvent(new Event('load'))
  const ads = await loading
  assert.equal(ads.supported, true)

  // Completed only on status 4; progress statuses keep waiting; repeated
  // status 4 callbacks after settling are ignored (reward granted once).
  const first = ads.show('pump')
  assert.equal(ads.busy(), true)
  assert.equal(await ads.show('wallet'), 'busy')
  callback({ code: 0, adType: 1, data: { status: 0 } })
  callback({ code: 0, adType: 1, data: { status: 3 } })
  const firstCallback = callback
  callback({ code: 0, adType: 1, data: { status: 4 } })
  assert.equal(await first, 'completed')
  assert.equal(ads.busy(), false)
  firstCallback({ code: 0, adType: 1, data: { status: 4 } })
  firstCallback({ code: 0, adType: 1, data: { status: 1 } })
  assert.equal(ads.busy(), false)

  // SDK error code → failed; cancel → failed.
  const third = ads.show('wallet')
  callback({ code: -1, adType: 1 })
  assert.equal(await third, 'failed')
  const fourth = ads.show('wallet')
  ads.cancel()
  assert.equal(await fourth, 'failed')
  console.log('PASS platform/Ads')
}

// ---- platform/Ads.ts: every 233 status, ordering and timeouts ---------------
{
  const { createRewardedAds, loadRewardedAds } = await load('assets/scripts/platform/Ads.ts')
  const sleep = ms => new Promise(r => setTimeout(r, ms))
  const timing = { startMs: 60, playingMs: 200, lateRewardMs: 40 }
  let callback
  const sdk = { isAdSupport() {}, showAd(_type, done) { callback = done } }
  const ads = createRewardedAds(sdk, () => {}, timing)
  const ev = status => ({ code: 0, adType: 1, data: { status } })
  async function run(events) {
    const pending = ads.show('slot')
    for (const e of events) {
      if (typeof e === 'number') await sleep(e)
      else callback(e)
    }
    return pending
  }

  assert.equal(await run([ev(0), ev(4), ev(1)]), 'completed') // 正常：播放 → 奖励 → 关闭
  assert.equal(await run([ev(0), ev(3), ev(4), ev(1)]), 'completed') // 中途点击广告
  assert.equal(await run([ev(0), ev(1), 10, ev(4)]), 'completed') // 关闭回调先到，奖励随后
  assert.equal(await run([ev(0), ev(2), 10, ev(4)]), 'completed') // 跳过后仍收到奖励
  assert.equal(await run([ev(0), ev(1)]), 'dismissed') // 没看完就关
  assert.equal(await run([ev(0), ev(2)]), 'dismissed') // 跳过
  assert.equal(await run([ev(0), ev(1), 80, ev(4)]), 'dismissed') // 超过宽限期的奖励不再发
  assert.equal(await run([ev(-1)]), 'failed') // 播放失败
  assert.equal(await run([ev(0), ev(-1)]), 'failed')
  assert.equal(await run([{ code: -1, adType: 1, message: 'err' }]), 'failed') // SDK 错误码
  assert.equal(await run([{ code: 0, adType: 2, data: { status: 4 } }]), 'failed') // 广告类型不对
  assert.equal(await run([{ code: 0, adType: 1 }]), 'failed') // 缺 data
  assert.equal(await run([ev(0), ev(1), { code: -1, adType: 1 }]), 'dismissed') // 关闭后的错误不改结果
  assert.equal(await run([]), 'failed') // 一直没有回调 → startMs 超时
  assert.equal(await run([ev(0), 100, ev(4)]), 'completed') // 开始播放后不再按 startMs 判失败
  assert.equal(await run([ev(0)]), 'failed') // 播放后一直无回调 → playingMs 超时
  const throwing = createRewardedAds({ isAdSupport() {}, showAd() { throw new Error('boom') } }, () => {}, timing)
  assert.equal(await throwing.show('slot'), 'failed') // showAd 抛异常
  assert.equal(throwing.busy(), false)

  // isAdSupport：只有 code 0 且 data 1 才算支持
  const script = new EventTarget()
  globalThis.document = { getElementById: id => (id === '233-reward-sdk' ? script : null), readyState: 'complete' }
  for (const [result, expected] of [
    [{ code: 0, data: 1 }, true],
    [{ code: 0, data: 0 }, false],
    [{ code: -1, data: 1, message: 'please run in mobile environment' }, false],
    [{ code: 0, data: '1' }, false],
    [undefined, false],
  ]) {
    globalThis.window = { MetaH5Ad: { isAdSupport: (_t, done) => done(result), showAd() {} } }
    assert.equal((await loadRewardedAds()).supported, expected, JSON.stringify(result))
  }
  globalThis.window = {} // SDK 脚本已加载完但没有 MetaH5Ad
  assert.equal((await loadRewardedAds()).supported, false)
  console.log('PASS platform/Ads status matrix')
}

// ---- platform/Iap.ts ---------------------------------------------------------
{
  const { H5IapClient, classifyPayResult, iapAccountKey, AD_FREE_PRODUCT } = await load('assets/scripts/platform/Iap.ts')
  assert.equal(AD_FREE_PRODUCT.price, 490)

  // Result codes: only numbers 0/8/10 (bare or {code}) are known.
  assert.equal(classifyPayResult(0, 'o').kind, 'success')
  assert.equal(classifyPayResult({ code: 0 }, 'o').kind, 'success')
  assert.equal(classifyPayResult(8, 'o').kind, 'failed')
  assert.equal(classifyPayResult({ code: 10 }, 'o').kind, 'cancelled')
  for (const r of ['0', undefined, null, true, { code: '0' }, { data: { code: 0 } }, 7]) assert.equal(classifyPayResult(r, 'o').kind, 'unknown')

  // No SDK script → unavailable, nothing paid.
  globalThis.document = { getElementById: () => null }
  globalThis.window = {}
  const store = new Map()
  const storage = { getItem: k => store.get(k) ?? null, setItem: (k, v) => store.set(k, v) }
  const plain = new H5IapClient(storage)
  assert.equal(await plain.ensureReady(), 'unavailable')
  assert.equal((await plain.purchase()).kind, 'unavailable')
  assert.equal(plain.hasAdFreePass, false)

  // 233 SDK present.
  let uid = 'u1', nextPay = null, payCalls = []
  window.H5MetaApi = {
    init: async (appKey, cpId) => { assert.equal(appKey, '10000080783'); assert.equal(cpId, '112068707') },
    login: async () => ({ uid, sid: 'secret-session' }),
    pay: async info => { payCalls.push(info); return nextPay(info) },
  }
  const iap = new H5IapClient(storage)
  assert.equal(await iap.ensureReady(), 'ready')
  assert.equal(iap.hasAdFreePass, false)

  // Cancel and fail release the order lock; nothing granted.
  nextPay = () => 10
  assert.equal((await iap.purchase()).kind, 'cancelled')
  nextPay = () => ({ code: 8 })
  assert.equal((await iap.purchase()).kind, 'failed')
  assert.equal(iap.hasAdFreePass, false)
  assert.equal(iap.recovery, 'none')
  assert.equal(payCalls.length, 2)
  const info = payCalls[0]
  assert.equal(info.productCode, 'ad_free_permanent')
  assert.equal(info.price, 490)
  assert.match(info.cpOrderId, /^carrotadfree_[0-9a-z]+_[0-9a-f]{32}$/)
  assert.notEqual(payCalls[0].cpOrderId, payCalls[1].cpOrderId)
  assert.ok(info.cpExtra.length <= 128 && !info.cpExtra.includes('secret'))

  // Success grants and persists per uid; buying again is refused.
  nextPay = () => 0
  assert.equal((await iap.purchase()).kind, 'success')
  assert.equal(iap.hasAdFreePass, true)
  assert.equal((await iap.purchase()).kind, 'owned')
  assert.equal(payCalls.length, 3)
  const saved = JSON.parse(store.get(iapAccountKey('u1')))
  assert.equal(saved.adFreePermanent, true)
  assert.equal(saved.adFreeUid, 'u1')
  assert.equal(saved.pendingOrder, undefined)
  const reloaded = new H5IapClient(storage)
  assert.equal(await reloaded.ensureReady(), 'ready')
  assert.equal(reloaded.hasAdFreePass, true)

  // Another 233 account on the same device does not inherit it.
  uid = 'u2'
  const other = new H5IapClient(storage)
  assert.equal(await other.ensureReady(), 'ready')
  assert.equal(other.hasAdFreePass, false)

  // Unknown result keeps the lock: no second payment, survives reload.
  nextPay = () => '0'
  assert.equal((await other.purchase()).kind, 'unknown')
  assert.equal(other.recovery, 'unresolved')
  assert.equal((await other.purchase()).kind, 'unknown')
  assert.equal(payCalls.length, 4)
  const again = new H5IapClient(storage)
  await again.ensureReady()
  assert.equal(again.recovery, 'unresolved')
  assert.equal(again.hasAdFreePass, false)

  // SDK reject is treated as unknown too.
  uid = 'u3'
  nextPay = () => { throw new Error('bridge') }
  const rejecting = new H5IapClient(storage)
  assert.equal((await rejecting.purchase()).kind, 'unknown')

  // Paid but the final write fails → storage_error, retry saves without paying again.
  uid = 'u4'
  let failWrites = 0
  const flaky = { getItem: storage.getItem, setItem: (k, v) => { if (failWrites > 0 && JSON.parse(v).adFreePermanent) { failWrites--; throw new Error('quota') } store.set(k, v) } }
  const saving = new H5IapClient(flaky)
  nextPay = () => 0
  failWrites = 1
  assert.equal((await saving.purchase()).kind, 'storage_error')
  assert.equal(saving.recovery, 'saving')
  assert.equal(saving.hasAdFreePass, false)
  const paidBefore = payCalls.length
  assert.equal((await saving.purchase()).kind, 'success')
  assert.equal(payCalls.length, paidBefore)
  assert.equal(saving.hasAdFreePass, true)

  // Concurrent clicks: one payment.
  uid = 'u5'
  let release
  nextPay = () => new Promise(r => { release = r })
  const busy = new H5IapClient(storage)
  await busy.ensureReady()
  const first = busy.purchase()
  assert.equal((await busy.purchase()).kind, 'busy')
  await new Promise(r => setTimeout(r, 0))
  release(0)
  assert.equal((await first).kind, 'success')

  // Unwritable storage → no payment at all.
  uid = 'u6'
  const noWrite = new H5IapClient({ getItem: () => null, setItem: () => { throw new Error('quota') } })
  const before = payCalls.length
  assert.equal((await noWrite.purchase()).kind, 'storage_error')
  assert.equal(payCalls.length, before)
  delete globalThis.window
  delete globalThis.document
  console.log('PASS platform/Iap')
}

// ---- platform/Analytics.ts（百度统计）-----------------------------------------
{
  const { GameFunnel, classifyFailure } = await load('assets/scripts/platform/Analytics.ts')
  globalThis.window = {}
  const sent = () => (window._hmt ?? []).splice(0).map(c => c.slice(1).join('|'))
  const store = new Map()
  const storage = { getItem: k => store.get(k) ?? null, setItem: (k, v) => store.set(k, v) }
  let now = 0
  const f = new GameFunnel(() => now)

  // Nothing before start.
  f.milestone('classic', '首次出售萝卜'); f.luaEvent('field', 'start', 'classic_f2'); f.tick(); f.iap('request', 'rewards')
  assert.equal(window._hmt, undefined)

  f.start(storage)
  assert.deepEqual(sent(), ['flow|app_start|first'])
  assert.equal(store.get('radish.analytics.visited.v1'), '1')
  f.gameReady(4400); f.gameReady(9000)
  f.adSupport(true); f.adSupport(false)
  assert.deepEqual(sent(), ['flow|game_ready|first|4', 'ad|support|supported'])

  // Active checkpoints only count foreground time, once each.
  now = 31000; f.tick(); f.tick()
  f.background()
  now = 100000; f.tick()
  f.foreground()
  now = 130000; f.tick()
  assert.deepEqual(sent(), ['flow|active_30s|first|30', 'flow|background|first|31', 'flow|foreground|first|69', 'flow|active_60s|first|60'])

  // Milestones: once per device per kind (persisted); label = kind; value = active seconds so far.
  f.milestone('classic', '首次出售萝卜'); f.milestone('classic', '首次出售萝卜'); f.milestone('boom', '首次出售萝卜')
  f.milestone(undefined, '进入主页'); f.milestone('global', 'x'.repeat(41)); f.milestone('global', 'a\nb'); f.milestone('global', 7)
  assert.deepEqual(sent(), ['milestone|首次出售萝卜|classic|61', 'milestone|首次出售萝卜|boom|61', 'milestone|进入主页|other|61'])
  const again = new GameFunnel(() => 0)
  again.start(storage)
  again.milestone('classic', '首次出售萝卜')
  assert.deepEqual(sent(), ['flow|app_start|returning'])

  // Lua events: category whitelist, short single-line text, integer values ≥ 0.
  f.luaEvent('field', 'win', 'boom_f3', 95.6)
  f.luaEvent('field', 'start', 'classic_f2', undefined)
  f.luaEvent('mode', 'enter', 'boom')
  f.luaEvent('ad_flow', 'request', 'boom_supply')
  f.luaEvent('ad_flow', 'free', 'classic_coins')
  f.luaEvent('diagnostic', 'save_failed')
  f.luaEvent('account', 'uid', '123', 1)
  f.luaEvent('milestone', 'fake', 'global')
  f.luaEvent('ad_flow', 'x'.repeat(41))
  f.luaEvent('field', 'quit', 'line\nbreak', -5)
  assert.deepEqual(sent(), ['field|win|boom_f3|96', 'field|start|classic_f2', 'mode|enter|boom', 'ad_flow|request|boom_supply',
    'ad_flow|free|classic_coins', 'diagnostic|save_failed', 'field|quit||0'])

  // IAP: source set by Lua before iapBuy, consumed once; unknown sources → other.
  f.setIapSource('settings')
  assert.equal(f.takeIapSource(), 'settings')
  assert.equal(f.takeIapSource(), 'other')
  f.setIapSource('hacker'); assert.equal(f.takeIapSource(), 'other')
  f.iap('request', 'rewards'); f.iap('success', 'rewards'); f.iap('cancelled', 'nowhere'); f.iap('', 'rewards')
  assert.deepEqual(sent(), ['iap_flow|request|rewards', 'iap_flow|success|rewards', 'iap_flow|cancelled|other'])

  // pagehide once; bfcache restore allows another.
  f.pageHide(); f.pageHide()
  f.pageShow()
  assert.deepEqual(sent(), ['flow|page_leave|first|61', 'flow|foreground|first|0'])

  // Failures: kind from fixed keywords only; boot failure once; first frame error once; context lost once.
  const luaErr = (m) => Object.assign(new Error(m), { name: 'LuaError' })
  assert.equal(classifyFailure(luaErr('main.lua:900: not enough memory')), 'oom')
  assert.equal(classifyFailure(new Error('Cannot enlarge memory arrays')), 'oom')
  assert.equal(classifyFailure(new Error('WebGL context lost')), 'gl_lost')
  assert.equal(classifyFailure(new TypeError('x is undefined')), 'js')
  assert.equal(classifyFailure(luaErr('World.lua:12: attempt to index a nil value')), 'lua')
  const b = new GameFunnel(() => 0)
  b.start(storage); sent()
  assert.equal(b.stage, 'boot')
  b.bootFailed(7000); b.fatal('oom', 7000); b.fatal('lua', 8000)
  b.contextLost('webgl', 9000); b.contextLost('webgl', 9500)
  assert.deepEqual(sent(), ['flow|boot_failed|returning|7', 'flow|fatal|oom_boot|7', 'flow|context_lost|webgl|9'])
  const c = new GameFunnel(() => 0)
  c.start(storage); c.gameReady(3000); sent()
  assert.equal(c.stage, 'play')
  c.frameError('lua', 60000); c.frameError('js', 61000)
  assert.deepEqual(sent(), ['flow|frame_error|lua|60'])

  // Storage that throws: visit unknown, milestones still deduped within the session.
  const d = new GameFunnel(() => 0)
  d.start({ getItem: () => { throw new Error('denied') }, setItem: () => { throw new Error('denied') } })
  d.milestone('global', '首次购买草叉'); d.milestone('global', '首次购买草叉')
  assert.deepEqual(sent(), ['flow|app_start|unknown', 'milestone|首次购买草叉|global|0'])
  delete globalThis.window
  console.log('PASS platform/Analytics')
}

// ---- tools/analytics-bootstrap.mjs（index.html 引导脚本）---------------------
{
  const { baiduBootstrap } = await import('./analytics-bootstrap.mjs')
  assert.throws(() => baiduBootstrap('not-an-id'))
  const js = baiduBootstrap('0123456789abcdef0123456789abcdef')
  const listeners = {}
  const inserted = []
  const win = { addEventListener: (t, fn) => { listeners[t] = fn } }
  const doc = {
    createElement: () => ({}),
    getElementsByTagName: () => [{ parentNode: { insertBefore: (n) => inserted.push(n) } }],
    head: { appendChild: (n) => inserted.push(n) },
  }
  const hmtq = new Function('window', 'document', `${js}; return _hmt`)(win, doc)
  assert.deepEqual(hmtq.map(c => c.slice(1).join('|')), ['lifecycle|document_start|web-mobile'])
  assert.equal(inserted[0].src, 'https://hm.baidu.com/hm.js?0123456789abcdef0123456789abcdef')
  assert.equal(inserted[0].async, true)
  listeners.error({ target: win }); listeners.error({ target: win }); listeners.unhandledrejection()
  listeners.error({ target: { tagName: 'SCRIPT' } })
  assert.deepEqual(hmtq.slice(1).map(c => c.slice(1).join('|')),
    ['lifecycle|runtime_error|javascript', 'lifecycle|unhandled_rejection|promise', 'lifecycle|script_load_error|script'])
  console.log('PASS tools/analytics-bootstrap')
}
