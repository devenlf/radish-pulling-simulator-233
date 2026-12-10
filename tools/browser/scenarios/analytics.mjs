// 百度统计验收（构建时须带 BAIDU_TONGJI_ID，例如测试 ID 0123456789abcdef0123456789abcdef）：
//   node tools/browser/run.mjs tools/browser/scenarios/analytics.mjs --size 844x390@2
// 测试工具会拦掉所有外部请求（hm.js 不会真正加载，也不会往百度发数据），所以 window._hmt 一直是数组，可以逐条核对：
//   引导脚本 lifecycle/document_start → flow/app_start → flow/game_ready、ad/support；hm.js 按统计代码 ID 请求；
//   教程开始（mode/enter/tutorial、field/start/tutorial_f1、里程碑）；爆爽开局补给看激励视频（ad_flow request → completed / dismissed）；
//   免广告卡购买（iap_flow request/结果 + 入口）；开卡后看视频报 free；全程没有页面错误、Lua 报错或 frame_error。
const SETUP = `
function __mode(mode)
  local g=CarrotGame;local D=require('Game/Domain')
  g.profile.data.tutorialDone=true;g.profile.data.classicTrialUsed=true;g.profile.data.lastMode=mode
  g:installDomain(D.afterTutorial(mode),'new');g.started=false
  g.views:open('main')
  return true
end`
const check = (ok, msg, detail = '') => { console.log(ok ? 'PASS' : 'FAIL', msg, detail ? '— ' + detail : ''); if (!ok) process.exitCode = 1 }

export default async function (t) {
  const hmt = () => t.page.evaluate(() => (Array.isArray(window._hmt) ? window._hmt : []).map(c => c.slice(1).join('|')))
  const has = (list, prefix) => list.some(e => e === prefix || e.startsWith(prefix + '|'))
  const count = (list, prefix) => list.filter(e => e === prefix || e.startsWith(prefix + '|')).length
  const until = async (cond, ms = 8000) => { try { await t.waitLua(cond, ms, 100); return true } catch { return false } }
  const untilHmt = async (prefix, ms = 8000) => {
    const end = Date.now() + ms
    while (Date.now() < end) { if (has(await hmt(), prefix)) return true; await t.wait(150) }
    return false
  }

  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil', 60000)
  await t.wait(1500)
  await t.lua(SETUP)

  // ---------------- 启动
  const tag = await t.page.evaluate(() => !!document.getElementById('baidu-tongji-sdk'))
  check(tag, 'index.html 注入了百度统计引导脚本')
  let ev = await hmt()
  const iStart = ev.indexOf('flow|app_start|first'), iReady = ev.findIndex(e => e.startsWith('flow|game_ready|first|'))
  check(ev[0] === 'lifecycle|document_start|web-mobile', '第一条是 lifecycle/document_start', ev[0])
  check(iStart > 0 && iReady > iStart, '依次出现 flow/app_start（first）→ flow/game_ready（first）', `${iStart} ${iReady} ${ev[iReady]}`)
  check(await untilHmt('ad|support|supported'), 'ad/support supported（Mock 广告 SDK 支持激励视频）')
  const hm = t.external.filter(u => u.includes('hm.baidu.com/hm.js'))
  check(hm.length > 0 && hm[0].endsWith('hm.js?0123456789abcdef0123456789abcdef'), '按统计代码 ID 请求 hm.js（测试工具已拦截，不发数据）', hm[0] || 'none')

  // ---------------- 教程（新设备）：真实点按「开始游戏」→ 欢迎页「开始」
  await t.tapId('start_game')
  check(await until('CarrotGame.views.page == "tutorial_welcome"', 5000), '新设备开始游戏进入教程欢迎页')
  await t.wait(500)
  check(!has(await hmt(), 'field|start|tutorial_f1'), '欢迎页（暂停中）还不算开始田地')
  await t.tapId('tutorial_begin')
  check(await until('CarrotGame.views.page == "hud"', 5000), '欢迎页点开始进入田间')
  check(await untilHmt('mode|enter|tutorial'), '开始教程：mode/enter/tutorial')
  ev = await hmt()
  check(has(ev, 'field|start|tutorial_f1'), '教程田地开始：field/start/tutorial_f1')
  check(has(ev, 'milestone|进入主页|new_user') && has(ev, 'milestone|开始新手教程|new_user'), '里程碑：进入主页、开始新手教程（标签 new_user，值为前台秒数）',
    ev.filter(e => e.startsWith('milestone|')).join(' , '))

  // ---------------- 爆爽：开始游戏 → 开局补给（激励视频）
  await t.setAd('complete')
  await t.luaValue(`return __mode('boom')`)
  await t.wait(500)
  await t.tapId('start_game')
  check(await until(`CarrotGame.views.page == 'start_supply'`), '爆爽开始游戏后弹出开局补给')
  await t.wait(400)
  await t.tapId('start_supply_claim')
  check(await untilHmt('ad_flow|completed|boom_boost', 12000), '看完激励视频：ad_flow/request → ad_flow/completed（boom_boost）')
  ev = await hmt()
  check(ev.indexOf('ad_flow|request|boom_boost') >= 0 && ev.indexOf('ad_flow|request|boom_boost') < ev.indexOf('ad_flow|completed|boom_boost'), 'request 在 completed 之前')
  await until('not CarrotGame.ads.busy', 12000)
  await t.wait(3200) // 宿主两次请求至少间隔 3 秒
  await t.setAd('cancel')
  await t.tapId('start_supply_claim')
  check(await untilHmt('ad_flow|dismissed|boom_boost', 12000), '没看完：ad_flow/dismissed（boom_boost）')
  await until('not CarrotGame.ads.busy', 12000)
  await t.setAd('complete')
  await t.lua(`CarrotGame.views:open('hud')`)
  await t.wait(1500)
  ev = await hmt()
  check(has(ev, 'mode|enter|boom') && has(ev, 'field|start|boom_f2'), '进入爆爽：mode/enter/boom、field/start/boom_f2',
    ev.filter(e => /^(mode|field)\|/.test(e)).join(' , '))
  check(has(ev, 'milestone|进入爆爽模式|global'), '里程碑：进入爆爽模式（global）')

  // ---------------- 免广告卡（Mock 233 内购）→ 开卡后看视频报 free
  await t.lua(`require('shim.analytics').IapSource('settings');require('shim.adfree').Buy(function(r) __iapKind=r.kind end)`)
  check(await until('__iapKind ~= nil', 15000), '免广告卡购买有结果', String(await t.luaValue('return tostring(__iapKind)')))
  ev = await hmt()
  const kind = await t.luaValue('return tostring(__iapKind)')
  check(has(ev, 'iap_flow|request|settings') && has(ev, `iap_flow|${kind}|settings`), `iap_flow/request → iap_flow/${kind}（入口 settings）`,
    ev.filter(e => e.startsWith('iap_flow|')).join(' , '))
  if (kind === 'success' || kind === 'owned') {
    await t.wait(3200)
    const shows = await t.adShows()
    await t.lua(`CarrotGame.views:open('start_supply')`)
    await t.wait(500)
    await t.tapId('start_supply_claim')
    check(await untilHmt('ad_flow|free|boom_boost', 12000), '已开免广告卡：ad_flow/free（没有拉起视频）')
    check(await t.adShows() === shows, '开卡后没有再拉起 Mock 视频')
  }

  // ---------------- 全程无报错
  ev = await hmt()
  check(!has(ev, 'flow|frame_error') && !has(ev, 'flow|fatal') && !has(ev, 'lifecycle|runtime_error'), '没有 frame_error / fatal / runtime_error')
  const bad = t.logs.filter(l => /\[pageerror\]|\[lua\]|\[engine\]/.test(l))
  check(bad.length === 0, '控制台没有页面错误、Lua 报错', bad.slice(0, 3).join(' | '))
  check(count(ev, 'flow|app_start') === 1 && count(ev, 'flow|game_ready') === 1, 'app_start / game_ready 各一次')
  console.log(`_hmt（${ev.length} 条）：\n  ` + ev.join('\n  '))
  await t.shot('analytics-end')
}
