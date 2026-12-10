// ¥4.9 永久免广告卡验收（真实触摸点按）：node tools/browser/run.mjs tools/browser/scenarios/adfree.mjs --size 844x390@2 [--no-iap]
//   run.mjs 拦截 233 内购 SDK 换成测试 Mock（window.__mockPay 控制结果，不进发布包）。
//   丰收福利页最上面的卡片：取消 → 不开通；成功 → 开通、只扣一次、写入本机；福利领取不再拉起激励视频、照常发金币；
//   设置页卡片同步“已开通”；文案替换；刷新后仍已开通。--no-iap：显示“当前环境暂不支持购买”、按钮不可点。
const SETUP = `
function __fresh(mode)
  local g=CarrotGame;local D=require('Game/Domain')
  g.profile.data.tutorialDone=true;g.profile.data.classicTrialUsed=true
  g:installDomain(D.afterTutorial(mode),'new');g.started=true
  g.player:warp(0,6)
  return true
end
function __text(id)
  local w=require('urhox-libs/UI').FindById(id)
  return w and w.props and tostring(w.props.text or '') or ''
end
function __visible(id)
  local w=require('urhox-libs/UI').FindById(id)
  if not w then return false end
  while w do if w.IsVisible and not w:IsVisible() then return false end;w=w.parent end
  return true
end`
const AF = `require('shim.adfree')`
const results = []
const check = (ok, msg, detail = '') => { results.push([ok, msg]); console.log(ok ? 'PASS' : 'FAIL', msg, detail ? '— ' + detail : ''); if (!ok) process.exitCode = 1 }

export default async function (t) {
  const noIap = process.argv.includes('--no-iap')
  const size = await t.page.evaluate(() => `${innerWidth}x${innerHeight}`) + (noIap ? '-noiap' : '')
  const until = async (cond, ms = 8000) => { try { await t.waitLua(cond, ms, 100); return true } catch { return false } }
  const info = async () => JSON.parse(await t.luaValue(`return cjson.encode(${AF}.Info())`))

  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil', 60000)
  await t.wait(1200)
  await t.lua(SETUP)
  await t.luaValue(`__fresh('boom');CarrotGame.views:open('main');return true`)
  await until(`${AF}.Info().status ~= 'initializing' and ${AF}.Info().status ~= 'idle'`)
  const i0 = await info()
  if (noIap) check(i0.status === 'unavailable', 'SDK 加载失败：不支持购买', JSON.stringify(i0))
  else {
    check(i0.status === 'ready' && !i0.owned, '233 登录成功（Mock）', JSON.stringify(i0))
    check(JSON.stringify(await t.page.evaluate(() => window.__mockIapInit)) === '["10000080783","112068707"]', '初始化用本游戏 appKey 与 cpId')
  }

  // ---------------- 丰收福利页
  await t.luaValue(`CarrotGame.views.rewardBack='main';CarrotGame.views:open('rewards');return true`)
  await until(`CarrotGame.views.page == 'rewards'`); await t.wait(600)
  await t.shot(`${size}-01-rewards`)
  check(await t.luaValue(`return __visible('adfree-card-rewards')`) === true, '丰收福利页最上面有免广告卡', await t.luaValue(`return __text('adfree-status-rewards')`))
  if (noIap) {
    check(/暂不支持/.test(await t.luaValue(`return __text('adfree-status-rewards')`)), '不支持时说明“当前环境暂不支持购买”')
    check(await t.luaValue(`local w=require('urhox-libs/UI').FindById('adfree-buy-rewards');return w.props.disabled==true or (w.IsDisabled and w:IsDisabled()) or false`) === true, '不支持时购买按钮不可点')
  } else {
    await t.page.evaluate(() => { window.__mockPay = 10 })
    await t.tapId('adfree-buy-rewards')
    check(await until(`__text('adfree-buy-rewards') == '支付中…'`, 4000), '支付中按钮禁用')
    for (let i = 0; i < 60 && !(await t.page.evaluate(() => (window.__mockPays || []).length)); i++) await t.wait(100)
    const cancelled = await until(`not ${AF}.Info().pending and __text('adfree-status-rewards'):find('取消') ~= nil`, 6000)
    check(cancelled && !(await info()).owned, '取消：不开通，提示已取消', await t.luaValue(`return __text('adfree-status-rewards')`))
    await t.shot(`${size}-01b-cancelled`)
    await t.page.evaluate(() => { window.__mockPay = 0 })
    await t.tapId('adfree-buy-rewards'); await t.wait(50); await t.tapId('adfree-buy-rewards').catch(() => {})
    check(await until(`${AF}.Info().owned`, 6000), '成功：已开通')
    await t.wait(800)
    await t.shot(`${size}-02-rewards-owned`)
    const pays = await t.page.evaluate(() => window.__mockPays)
    check(pays.length === 2 && pays[1].productCode === 'ad_free_permanent' && pays[1].price === 490 && /^carrotadfree_/.test(pays[1].cpOrderId),
      '连点只发起一次支付；订单 ad_free_permanent / 490 分', JSON.stringify(pays[1]))
    check(/已开通/.test(String(await t.luaValue('return CarrotGame.views.toastText or ""'))), '提示“已开通永久免广告卡”')
    const saved = await t.page.evaluate(() => localStorage.getItem('carrot.iap.v1.mock-uid-1'))
    check(saved && JSON.parse(saved).adFreePermanent === true, '权益按 233 账号写入本机')

    // 福利领取：不拉起激励视频，金币照常到账
    const shows0 = await t.adShows()
    const coins0 = Number(await t.luaValue('return CarrotGame.d.s.coins'))
    const started = await t.luaValue('return CarrotGame.ads:watch() and true or false')
    await until('not CarrotGame.ads.busy', 5000); await t.wait(400)
    const coins1 = Number(await t.luaValue('return CarrotGame.d.s.coins'))
    check(started && coins1 > coins0 && (await t.adShows()) === shows0, '开卡后领取福利：不播激励视频、金币到账', `coins ${coins0} → ${coins1}, shows ${shows0} → ${await t.adShows()}`)
    await t.shot(`${size}-03-rewards-claimed`)
    const txt = await t.luaValue(`return ${AF}.Text('观看激励视频 · 领 20 金币')`)
    check(txt === '免广告 · 领 20 金币', '按钮文案绘制时换成“免广告”', txt)
  }

  // ---------------- 设置页
  await t.luaValue(`CarrotGame:startPlay();CarrotGame.views:open('settings');return true`)
  await until(`CarrotGame.views.page == 'settings'`); await t.wait(600)
  await t.shot(`${size}-04-settings`)
  const btn = await t.luaValue(`return __text('adfree-buy-settings')`)
  check(await t.luaValue(`return __visible('adfree-card-settings')`) === true && (noIap ? btn === '¥4.9 开通' : btn === '已开通'),
    '设置页最上面有免广告卡' + (noIap ? '' : '（已开通）'), btn)

  if (!noIap) {
    await t.reload()
    await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil', 60000)
    check(await until(`${AF}.Info().owned`, 8000), '刷新后仍已开通')
  }
  const ok = results.every(r => r[0])
  console.log(`ADFREE SUMMARY [${size}] ${ok ? 'ALL PASS' : 'HAS FAILURES'} (${results.filter(r => r[0]).length}/${results.length})`)
}
