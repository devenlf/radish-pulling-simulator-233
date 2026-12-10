// 开局三步补给 + 工具栏位置验收（真实触摸点按）：node tools/browser/run.mjs tools/browser/scenarios/startsupply.mjs --size 800x360@2
//   主页「开始游戏」→ 自动弹补给页；爆爽三步依次领草叉 / 吸收器 / 榴弹器，领完回到田间、不再弹；
//   没看完不发奖；关掉后 HUD「补给」按钮可再打开；经典三步第一步背包扩容；教程里不弹；
//   工具栏：放得下时在底排（冲刺与跳跃之间），不压在画面中间。
const SETUP = `
function __mode(mode)
  local g=CarrotGame;local D=require('Game/Domain')
  g.profile.data.tutorialDone=true;g.profile.data.classicTrialUsed=true;g.profile.data.lastMode=mode
  g:installDomain(D.afterTutorial(mode),'new');g.started=false
  g.views:open('main')
  return true
end
function __text(id)
  local w=require('urhox-libs/UI').FindById(id)
  return w and w.props and tostring(w.props.text or '') or ''
end
function __toolbar()
  local v=CarrotGame.views;local HUD=require('Game/MobileHUD');local a=HUD.viewport()
  local r=v.controlRects and v.controlRects.tools
  if not r then return 'none' end
  return string.format('%.0f,%.0f,%.0f,%.0f,%.0f,%.0f',r.x,r.y,r.w,r.h,a.w,a.h)
end`
const check = (ok, msg, detail = '') => { console.log(ok ? 'PASS' : 'FAIL', msg, detail ? '— ' + detail : ''); if (!ok) process.exitCode = 1 }

export default async function (t) {
  const size = await t.page.evaluate(() => `${innerWidth}x${innerHeight}`)
  const until = async (cond, ms = 8000) => { try { await t.waitLua(cond, ms, 100); return true } catch { return false } }
  const page = () => t.luaValue('return CarrotGame.views.page')
  const s = expr => t.luaValue(`return ${expr}`)
  // 点按在下一帧才处理：先等广告开始，再等结束；本地 Mock 广告只播 0.5 秒，宿主两次请求至少间隔 3 秒（真实视频远长于 3 秒）
  const claim = async () => {
    await t.tapId('start_supply_claim')
    const started = await until('CarrotGame.ads.busy', 3000)
    await until('not CarrotGame.ads.busy', 12000)
    await t.wait(400)
    return started
  }

  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil', 60000)
  await t.wait(1200)
  await t.lua(SETUP)
  await t.setAd('complete')

  // ---------------- 爆爽：开始游戏 → 弹补给
  await t.luaValue(`return __mode('boom')`)
  await t.wait(500)
  await t.tapId('start_game')
  check(await until(`CarrotGame.views.page == 'start_supply'`), '爆爽开始游戏后自动弹出补给页', await page())
  await t.wait(500)
  await t.shot(`${size}-01-boom-popup`)
  check(/观看激励视频 · 领取草叉/.test(await s(`__text('start_supply_claim')`)), '按钮写明“观看激励视频 · 领取草叉”', await s(`__text('start_supply_claim')`))

  // 没看完：不发奖
  await t.setAd('cancel')
  await claim()
  check(await s(`CarrotGame.d.s.owned.fork == true`) === false && await page() === 'start_supply' && /未看完/.test(await s('CarrotGame.ads.status')),
    '没看完：不发草叉、补给页还在、提示未看完', String(await s('CarrotGame.ads.status')))
  await t.shot(`${size}-01b-boom-dismissed`)
  await t.setAd('complete')

  const names = [['fork', '草叉'], ['vacuum', '吸收器'], ['launcher', '榴弹器']]
  for (let i = 0; i < 3; i++) {
    await t.wait(2800)
    const shows0 = await t.adShows()
    await claim()
    const ok = await until(`CarrotGame.d.s.owned.${names[i][0]} == true and not CarrotGame.ads.busy`, 4000)
    check(ok && (await t.adShows()) === shows0 + 1 && await s(`CarrotGame.d.s.tool`) === names[i][0],
      `第 ${i + 1} 步：看完一次激励视频，${names[i][1]}到手并装备`)
    await t.shot(`${size}-0${i + 2}-boom-step${i + 1}`)
  }
  check(await page() === 'hud', '三步领完自动回到田间', await page())
  await t.wait(2600)
  await t.shot(`${size}-05-boom-hud-done`)
  check(await s(`__text('hud_rewards')`) === '福利', '领完后 HUD 按钮恢复为“福利”', await s(`__text('hud_rewards')`))
  const tb = String(await s('__toolbar()')).split(',').map(Number)
  const bottom = tb[1] + tb[3] >= tb[5] - 14
  check(bottom || tb[4] < 628, `工具栏位置：${bottom ? '底排' : '底排上方（窄屏）'}`, `x=${tb[0]} y=${tb[1]} w=${tb[2]} h=${tb[3]} 可用 ${tb[4]}×${tb[5]}`)
  await t.luaValue(`CarrotGame.views:open('main');return true`); await t.wait(300)
  await t.tapId('start_game')
  check(await until(`CarrotGame.views.page == 'hud'`, 3000), '再次开始游戏：不再弹补给', await page())

  // ---------------- 经典：开始游戏 → 弹补给，关掉后 HUD「补给」可再打开
  await t.luaValue(`return __mode('classic')`)
  await t.wait(400)
  await t.tapId('start_game')
  check(await until(`CarrotGame.views.page == 'start_supply'`), '经典开始游戏后自动弹出补给页')
  await t.wait(500)
  await t.shot(`${size}-06-classic-popup`)
  const inv0 = Number(await s('CarrotGame.d.s.levels.inventory'))
  await t.wait(2800)
  await claim()
  check(await until(`CarrotGame.d.s.levels.inventory == ${inv0 + 1} and not CarrotGame.ads.busy`), '经典第 1 步：背包扩容一档', `level ${inv0} → ${await s('CarrotGame.d.s.levels.inventory')}`)
  await t.wait(700)
  await t.tapId('start_supply_close')
  check(await until(`CarrotGame.views.page == 'hud'`), '× 关闭回到田间')
  await t.wait(600)
  check(await s(`__text('hud_rewards')`) === '补给', 'HUD 显示金色“补给”按钮', await s(`__text('hud_rewards')`))
  await t.shot(`${size}-07-classic-hud-supply`)
  await t.tapId('hud_rewards')
  check(await until(`CarrotGame.views.page == 'start_supply'`), 'HUD「补给」再次打开补给页，停在第 2 步')
  check(/徒手强化/.test(await s(`__text('start_supply_claim')`)), '第 2 步是徒手强化', await s(`__text('start_supply_claim')`))
  await t.tapId('start_supply_play')
  check(await until(`CarrotGame.views.page == 'hud'`), '「开始」回到田间')

  // ---------------- 教程中不弹
  await t.luaValue(`local g=CarrotGame;local D=require('Game/Domain');g.profile.data.tutorialDone=false;g:installDomain(D.newTutorial(),'new');g.views:open('main');return true`)
  await t.wait(400)
  await t.tapId('start_game')
  await t.wait(800)
  check(await page() !== 'start_supply', '新手教程里不弹补给', await page())
  await t.shot(`${size}-08-tutorial`)
}
