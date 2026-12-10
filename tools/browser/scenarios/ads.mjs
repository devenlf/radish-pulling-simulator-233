// 全部激励视频点位 × (完成 / 关闭 / 跳过 / 失败)，走真实触摸 → urhox UI → RewardAds → sdk:ShowRewardVideoAd
// → 宿主 Ads.ts → window.MetaH5Ad（run.mjs 拦截 233 SDK 换成 Mock，Mock 只存在于测试浏览器里）。
// 另测：入口文案写明“观看激励视频”与奖励；播放中暂停 + 静音、结束恢复；播放中连点只发一次请求；
// 发奖后刷新不丢不重、爆爽 45 秒冷却刷新后仍有效；播放 40 秒后才回 completed 仍发奖（Lua 侧无超时）；
// 最后验证宿主不支持激励视频（isAdSupport data 0）时入口全部隐藏。
// 用法：node tools/browser/run.mjs tools/browser/scenarios/ads.mjs
const SETUP = `
function __fresh(mode)
  local g=CarrotGame;local D=require('Game/Domain')
  g.profile.data.tutorialDone=true;g.profile.data.classicTrialUsed=true
  g:installDomain(D.afterTutorial(mode),'new');g.started=true
  g.player:warp(0,6)
  return true
end
function __rewards() local v=CarrotGame.views;v.rewardBack='hud';v:open('rewards');return true end
function __ids(root)
  local out={}
  local function walk(w) if w.id then out[#out+1]=w.id end
    for _,c in ipairs(w.children or {}) do walk(c) end end
  walk(root or CarrotGame.views.root);return table.concat(out,',')
end
function __text(id)
  local w=require('urhox-libs/UI').FindById(id)
  return w and w.props and tostring(w.props.text or '') or ''
end
function __playing()
  local g=CarrotGame;local a=g.audio
  local mute=a.music.gain==0 and a.fx.gain==0
  for _,s in ipairs(a.harvestSources) do mute=mute and s.gain==0 end
  return g.ads.busy and g.paused and mute
end
function __restored()
  local g=CarrotGame;local a=g.audio;local s=g.d.s.settings
  return not g.ads.busy and a.fx.gain==s.sound and math.abs(a.music.gain-s.music*(g.paused and .15 or .45))<1e-6
end`
const num = async (t, expr) => Number(await t.luaValue(`return ${expr}`))
const str = async (t, expr) => String(await t.luaValue(`return tostring(${expr})`))
const results = []
const check = (ok, msg) => { results.push([ok, msg]); console.log(ok ? 'PASS' : 'FAIL', msg); if (!ok) process.exitCode = 1 }
const NOT_FINISHED = /激励视频未看完/
const UNAVAILABLE = /激励视频暂不可用/
const failRe = mode => (mode === 'cancel' || mode === 'skip' ? NOT_FINISHED : UNAVAILABLE)

// 点一次入口，等广告回调结束；返回 {shows, status, playing, restored}
async function tapAd(t, id, mode, { timeout = 8000 } = {}) {
  await t.setAd(mode)
  await t.wait(3200) // sdk 两次请求最少间隔 3 秒
  const before = await t.adShows()
  await t.tapId(id)
  for (let i = 0; i < 20 && (await t.adShows()) === before; i++) await t.wait(50)
  await t.wait(120)
  const playing = await t.luaValue('return __playing()') // 播放中：暂停 + 静音
  await t.tapId(id).catch(() => {}) // 广告进行中再点：同一时间只允许一个请求
  await t.wait(100)
  await t.waitLua('not CarrotGame.ads.busy', timeout)
  await t.wait(300)
  const restored = await t.luaValue('return __restored()')
  return { shows: (await t.adShows()) - before, status: await str(t, 'CarrotGame.ads.status'), playing, restored }
}
function common(name, mode, r) {
  check(r.shows === 1, `${name} ${mode}：播放中连点只发一次请求`)
  check(r.playing === true, `${name} ${mode}：播放中游戏暂停、音乐音效静音`)
  check(r.restored === true, `${name} ${mode}：结束后恢复音量`)
  if (mode !== 'complete') check(failRe(mode).test(r.status), `${name} ${mode}：提示“${r.status}”`)
}

export default async function (t) {
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  check(await t.luaValue('return CarrotGame.ads:supported()') === true, 'Mock SDK isAdSupport → 支持')
  await t.lua(SETUP)

  // ---------- 经典模式 ----------
  await t.lua('__fresh("classic")'); await t.lua('__rewards()'); await t.wait(500)
  console.log('classic rewards ids:', (await t.luaValue('return __ids()')).split(',').filter(s => /ad|claim|reward/.test(s)).join(' '))
  await t.shot('ads-classic-rewards')

  // 原版设计：经典模式的丰收福利页只有“60 秒狂热”（classic_supply），classic_coins 走升级页的看广告行
  check(!await t.rectOf('watch_reward_ad'), 'classic 丰收福利页没有金币广告（与原版一致）')
  const frenzyText = await t.luaValue('return __text("watch_frenzy_ad")')
  console.log('classic_supply 按钮：', frenzyText)
  check(/观看激励视频/.test(frenzyText) && /60秒狂热/.test(frenzyText), `classic_supply 按钮写明观看激励视频与奖励：“${frenzyText}”`)

  // classic_supply：丰收福利“观看激励视频 · 开启60秒狂热”
  for (const mode of ['cancel', 'skip', 'fail', 'complete']) {
    await t.lua('__rewards()'); await t.wait(300)
    if (!await t.rectOf('watch_frenzy_ad')) { check(false, 'classic 丰收福利页有 watch_frenzy_ad'); break }
    const r = await tapAd(t, 'watch_frenzy_ad', mode)
    const remaining = await num(t, 'require("Game/Supplies").classicRemaining(CarrotGame.d)')
    console.log(`classic_supply/${mode}`, r, 'frenzy', remaining)
    common('classic_supply', mode, r)
    check(mode === 'complete' ? remaining > 59 : remaining === 0, `classic_supply ${mode}：${mode === 'complete' ? '获得 60 秒狂热' : '不发奖'}`)
  }

  // classic_coins：升级页“观看激励视频 · 领 N 金币”行（金币不够时出现）
  await t.lua('__fresh("classic")'); await t.lua('CarrotGame.views:open("upgrade")'); await t.wait(500)
  const upIds = (await t.luaValue('return __ids()')).split(',').filter(s => s.startsWith('upgrade_ad_'))
  console.log('classic upgrade ad rows:', upIds.join(' '))
  await t.shot('ads-classic-upgrade')
  if (upIds.length) {
    const id = upIds.find(s => s !== 'upgrade_ad_inventory') || upIds[0]
    const text = await t.luaValue(`return __text("${id}")`)
    check(/观看激励视频/.test(text) && /金币|扩容/.test(text), `classic 升级页按钮写明观看激励视频与奖励：“${text}”`)
    for (const mode of ['cancel', 'fail', 'complete']) {
      await t.lua('CarrotGame.views:open("upgrade")'); await t.wait(300)
      const s0 = await num(t, 'CarrotGame.d.s.coins + CarrotGame.d.s.levels.inventory * 100000')
      const r = await tapAd(t, id, mode)
      const s1 = await num(t, 'CarrotGame.d.s.coins + CarrotGame.d.s.levels.inventory * 100000')
      console.log(`upgrade ${id}/${mode}`, r, s0, '->', s1)
      common(`classic 升级页 ${id}`, mode, r)
      check(mode === 'complete' ? s1 > s0 : s1 === s0, `classic 升级页 ${id} ${mode}：${mode === 'complete' ? '发奖' : '不发奖'}`)
    }
  } else check(false, 'classic 升级页有看广告行')

  // ---------- 爆爽模式 ----------
  await t.lua('__fresh("boom")'); await t.lua('__rewards()'); await t.wait(500)
  console.log('boom rewards ids:', (await t.luaValue('return __ids()')).split(',').filter(s => /ad|claim|reward/.test(s)).join(' '))
  await t.shot('ads-boom-rewards')
  const boomText = await t.luaValue('return __text("watch_reward_ad")')
  console.log('boom_boost 按钮：', boomText)
  check(/观看激励视频/.test(boomText) && /金币/.test(boomText), `boom_boost 按钮写明观看激励视频与奖励：“${boomText}”`)
  for (const mode of ['cancel', 'skip', 'fail', 'complete']) {
    await t.lua('CarrotGame.profile.data.ads.boom.lastAt=0'); await t.lua('__rewards()'); await t.wait(300)
    const c0 = await num(t, 'CarrotGame.d.s.coins'), n0 = await num(t, 'CarrotGame.profile.data.ads.boom.count')
    const r = await tapAd(t, 'watch_reward_ad', mode)
    const c1 = await num(t, 'CarrotGame.d.s.coins'), n1 = await num(t, 'CarrotGame.profile.data.ads.boom.count')
    console.log(`boom_boost/${mode}`, r, 'coins', c0, '->', c1, 'tier count', n0, '->', n1)
    common('boom_boost', mode, r)
    check(mode === 'complete' ? c1 > c0 && n1 === n0 + 1 : c1 === c0 && n1 === n0, `boom_boost ${mode}：${mode === 'complete' ? '发金币并推进助力档' : '不发奖'}`)
    if (mode === 'complete') { await t.wait(400); await t.shot('ads-boom-boost-granted') }
  }
  // 冷却：刚领完 45 秒内不可再领
  const cd = await num(t, 'CarrotGame.ads:cooldownRemaining()'), en = await t.luaValue('return CarrotGame.ads:offer().enabled')
  console.log('boom cooldown', cd, 'enabled', en)
  check(en === false && cd > 25, 'boom_boost 领取后进入 45 秒冷却')

  // ---------- 发奖后刷新：不丢、不重，冷却仍有效 ----------
  {
    const coins = await num(t, 'CarrotGame.d.s.coins'), count = await num(t, 'CarrotGame.profile.data.ads.boom.count')
    const total = await num(t, 'CarrotGame.profile.data.ads.boom.totalCoins')
    await t.reload()
    await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
    await t.wait(1500)
    await t.lua(SETUP)
    const coins2 = await num(t, 'CarrotGame.d.s.coins'), count2 = await num(t, 'CarrotGame.profile.data.ads.boom.count')
    const total2 = await num(t, 'CarrotGame.profile.data.ads.boom.totalCoins')
    console.log('reload: coins', coins, '->', coins2, 'count', count, '->', count2, 'totalCoins', total, '->', total2)
    check(coins2 === coins && count2 === count && total2 === total, '发奖后刷新：金币、助力档、累计奖励不丢不重')
    const cd2 = await num(t, 'CarrotGame.ads:cooldownRemaining()')
    await t.lua('__rewards()'); await t.wait(400)
    await t.shot('ads-boom-after-reload-cooldown')
    const before = await t.adShows()
    await t.tapId('watch_reward_ad').catch(() => {}); await t.wait(600)
    const shows = (await t.adShows()) - before
    const coins3 = await num(t, 'CarrotGame.d.s.coins')
    console.log('reload cooldown', cd2, 'shows', shows, 'button', await t.luaValue('return __text("watch_reward_ad")'))
    check(cd2 > 20 && shows === 0 && coins3 === coins, '刷新后 45 秒冷却仍有效，点按钮不会播放也不会多领')
  }

  // ---------- 播放 40 秒后才回 completed：仍发奖（Lua 侧不再有超时） ----------
  {
    // 下一档要求再出售若干根（原版规则），回到第 0 档让按钮可点
    await t.lua('local a=CarrotGame.profile.data.ads.boom;a.lastAt=0;a.count=0'); await t.lua('__rewards()'); await t.wait(300)
    await t.setAdDelay(40000)
    const c0 = await num(t, 'CarrotGame.d.s.coins'), n0 = await num(t, 'CarrotGame.profile.data.ads.boom.count')
    const t0 = Date.now()
    const r = await tapAd(t, 'watch_reward_ad', 'complete', { timeout: 60000 })
    const secs = (Date.now() - t0) / 1000
    const c1 = await num(t, 'CarrotGame.d.s.coins'), n1 = await num(t, 'CarrotGame.profile.data.ads.boom.count')
    console.log('boom_boost/late40', r, 'coins', c0, '->', c1, 'count', n0, '->', n1, `${secs.toFixed(1)}s`)
    check(r.shows === 1 && c1 > c0 && n1 === n0 + 1 && secs > 40, '播放 40 秒后才回 completed：照常发奖一次')
    await t.setAdDelay(500)
    // 再把 RewardAds 的时钟拨快 300 秒（模拟超过原版 180 秒上限的长广告/落地页），完成回调仍要发奖
    await t.lua('local a=CarrotGame.profile.data.ads.boom;a.lastAt=0;a.count=0;__rewards()'); await t.wait(300)
    const c2 = await num(t, 'CarrotGame.d.s.coins')
    await t.setAd('complete'); await t.setAdDelay(3000); await t.wait(3200)
    await t.tapId('watch_reward_ad')
    await t.waitLua('CarrotGame.ads.busy', 3000)
    await t.lua('local a=CarrotGame.ads;local now=a.now;a.now=function() return now()+300 end;a:update()')
    const stillBusy = await t.luaValue('return CarrotGame.ads.busy')
    await t.waitLua('not CarrotGame.ads.busy', 15000)
    const c3 = await num(t, 'CarrotGame.d.s.coins')
    await t.lua('CarrotGame.ads.now=os.time;CarrotGame.profile.data.ads.boom.lastAt=0'); await t.setAdDelay(500)
    console.log('boom_boost/clock+300s busy', stillBusy, 'coins', c2, '->', c3)
    check(stillBusy === true && c3 > c2, '超过原版 180 秒上限后到的 completed 仍发奖（Lua 不提前判失败）')
  }

  // boom_boost：升级页看广告行（金币/免费扩容），回到第 0 档再测
  // 升级页看广告行只在“金币不够升级”时出现（原版规则）；爆爽开局金币较多，先清零
  await t.lua('local a=CarrotGame.profile.data.ads.boom;a.lastAt=0;a.count=0;__fresh("boom");CarrotGame.d.s.coins=0;CarrotGame.views:open("upgrade")'); await t.wait(400)
  const boomUp = (await t.luaValue('local o={};for id in pairs(CarrotGame.views.upgradeAdRows) do o[#o+1]="upgrade_ad_"..id end;return table.concat(o,",")')).split(',').filter(Boolean)
  console.log('boom upgrade ad rows:', boomUp.join(' ') || '-')
  await t.shot('ads-boom-upgrade')
  // 列表可滚动：挑屏幕内最靠上的一行
  const pickRow = async () => {
    let best = null, top = 1e9
    for (const id of boomUp) { const r = await t.rectOf(id); if (r && r.y > 0 && r.y + r.h < t.viewport.height - 10 && r.y < top) { top = r.y; best = id } }
    return best
  }
  let boomId = await pickRow()
  for (let i = 0; i < 4 && !boomId && boomUp.length; i++) { // 真实手指上滑列表
    const W = t.viewport.width, H = t.viewport.height
    await t.swipe(W * 0.62, H * 0.8, W * 0.62, H * 0.35, 400, 12); await t.wait(500)
    boomId = await pickRow()
  }
  if (boomId) {
    const text = await t.luaValue(`return __text("${boomId}")`)
    check(/观看激励视频/.test(text) && /金币|扩容/.test(text), `boom 升级页按钮写明观看激励视频与奖励：“${text}”`)
    for (const mode of ['cancel', 'complete']) {
      await t.lua('CarrotGame.profile.data.ads.boom.lastAt=0'); await t.wait(300)
      const v0 = await num(t, 'CarrotGame.d.s.coins + CarrotGame.d.s.levels.inventory * 100000')
      const r = await tapAd(t, boomId, mode)
      const v1 = await num(t, 'CarrotGame.d.s.coins + CarrotGame.d.s.levels.inventory * 100000')
      console.log(`boom upgrade ${boomId}/${mode}`, r, v0, '->', v1)
      common(`boom 升级页 ${boomId}`, mode, r)
      check(mode === 'complete' ? v1 > v0 : v1 === v0, `boom 升级页 ${boomId} ${mode}：${mode === 'complete' ? '发奖' : '不发奖'}`)
    }
  } else check(false, 'boom 升级页有看广告行')

  // boom_supply：田间补给到达后，丰收福利页“观看激励视频 · 领取××补给”
  for (const mode of ['cancel', 'fail', 'complete']) {
    await t.lua('CarrotGame.profile.data.ads.boom.lastAt=0;local o=CarrotGame.d.s.supplies.delivery;o.phase="button";o.serial=math.max(1,o.serial)')
    await t.lua('__rewards()'); await t.wait(300)
    if (!await t.rectOf('supply_reward_claim')) { check(false, 'boom 丰收福利页有 supply_reward_claim'); break }
    if (mode === 'cancel') {
      const text = await t.luaValue('return __text("supply_reward_claim")')
      check(/观看激励视频/.test(text) && /补给/.test(text), `boom_supply 按钮写明观看激励视频与奖励：“${text}”`)
      await t.shot('ads-boom-supply-card')
    }
    const p0 = await str(t, 'CarrotGame.d.s.supplies.delivery.phase')
    const r = await tapAd(t, 'supply_reward_claim', mode)
    const p1 = await str(t, 'CarrotGame.d.s.supplies.delivery.phase')
    console.log(`boom_supply/${mode}`, r, 'phase', p0, '->', p1)
    common('boom_supply', mode, r)
    check(mode === 'complete' ? p1 === 'waiting' : p1 === p0, `boom_supply ${mode}：${mode === 'complete' ? '补给到账' : '补给保留'}`)
  }

  // ---------- 不支持激励视频：入口隐藏 ----------
  await t.page.evaluateOnNewDocument(() => { window.__mockAdMode = 'none' })
  await t.reload()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await t.wait(1500)
  await t.lua(SETUP)
  check(await t.luaValue('return CarrotGame.ads:supported()') === false, '宿主不支持 → supported()=false')
  await t.lua('CarrotGame.views:open("main")'); await t.wait(400)
  const mainIds = await t.luaValue('return __ids()')
  await t.shot('ads-none-main')
  await t.lua('__fresh("boom")'); await t.lua('CarrotGame.views:open("hud")'); await t.wait(400)
  const hudIds = await t.luaValue('return __ids()')
  await t.shot('ads-none-hud')
  await t.lua('CarrotGame.views:open("pause")'); await t.wait(300)
  const pauseText = await t.luaValue(`local out={};local function walk(w) if w.props and type(w.props.text)=='string' then out[#out+1]=w.props.text end;for _,c in ipairs(w.children or {}) do walk(c) end end;walk(CarrotGame.views.root);return table.concat(out,'|')`)
  await t.shot('ads-none-pause')
  await t.lua('CarrotGame.views:open("upgrade")'); await t.wait(300)
  const upIds2 = await t.luaValue('return __ids()')
  console.log('none main:', mainIds.split(',').filter(s => /reward/.test(s)).join(' ') || '-', '| hud:', hudIds.split(',').filter(s => /reward/.test(s)).join(' ') || '-',
    '| pause:', pauseText, '| upgrade ad rows:', upIds2.split(',').filter(s => s.startsWith('upgrade_ad_')).join(' ') || '-')
  check(!/open_rewards/.test(mainIds) && !/hud_rewards/.test(hudIds) && !/丰收福利/.test(pauseText) && !/upgrade_ad_/.test(upIds2), '不支持时主页/HUD/暂停/升级页都没有看广告入口')
  // 免费流程照常：不支持时也能正常开局、出售入口与升级可用
  await t.lua('CarrotGame.views:open("hud")'); await t.wait(300)
  check(await t.luaValue('return CarrotGame.views.page=="hud" and not CarrotGame.paused and not CarrotGame.ads.busy') === true, '不支持时游戏照常进行')
  console.log(`\n${results.filter(r => r[0]).length}/${results.length} passed`)
}
