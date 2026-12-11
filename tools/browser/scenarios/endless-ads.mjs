// 无尽模式的 4 个视频位走 233 真实广告桥（MetaH5Ad Mock）：看完发奖、当场失败 → 60 秒视频不可用（露出金币买榴弹器）、
// 中途关掉不发奖；开了免广告卡（内购 Mock）后点一下直接领。
// 用法：node tools/browser/run.mjs tools/browser/scenarios/endless-ads.mjs --dir <构建目录>
const check = (ok, msg) => { if (!ok) throw new Error('FAIL ' + msg); console.log('PASS', msg) }
export default async function (t) {
  const lua = async code => { const r = await t.lua(code); if (r.error) throw new Error(`lua: ${r.error}\n${code}`); return r.values }
  const val = code => t.luaValue(code)
  const F = `local F=require('Game/EndlessFlow');local g=CarrotGame;`
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await t.waitLua('CarrotGame.ads:supported()', 10000)
  await lua(`local g=CarrotGame;g.profile.data.tutorialDone=true;g:installDomain(require('Game/Domain').afterTutorial('classic'),'new');require('Game/EndlessFlow').enter(g,true)`)
  // 看完：免费券 +1
  await t.setAd('complete')
  check(await val(`${F} return F.watch(g,'ticket')`) === true, '免费券视频拉起')
  await t.waitLua('not CarrotGame.ads.busy', 8000)
  check(await val(`${F} return F.state.run.tickets`) === 1, '看完视频领到 1 张免费券')
  // 刚看完马上又点（SDK 防抖 / 失败都算「稍等」）：不发奖，也不进入「视频不可用」
  await t.setAd('fail')
  await lua(`${F} F.watch(g,'supply')`);await t.waitLua('not CarrotGame.ads.busy', 8000)
  check(await val(`${F} return F.state.run.weapons.tiller==nil and not F.adDown(g)`) === true, '刚看完马上再点：只提示稍等，不当成视频不可用')
  await t.wait(4500)
  // 中途关掉：不发奖、不算视频不可用
  await t.setAd('cancel')
  await lua(`${F} F.watch(g,'supply')`);await t.waitLua('not CarrotGame.ads.busy', 8000)
  check(await val(`${F} return F.state.run.weapons.tiller==nil and not F.adDown(g)`) === true, '中途关掉不发奖，也不当成视频不可用')
  await t.wait(4500)
  // 当场失败：60 秒按视频不可用，补给卡露出金币买榴弹器
  await t.setAd('fail')
  await lua(`${F} F.watch(g,'supply')`);await t.waitLua('not CarrotGame.ads.busy', 8000)
  check(await val(`${F} return F.adDown(g)`) === true, '视频拉不起来 → 60 秒内按不可用处理')
  await lua(`${F} g.views:render()`);await t.wait(300)
  check(await val(`return require('urhox-libs/UI').FindById('endless_supply_buy')~=nil`) === true, '补给卡露出 240 金币买榴弹器')
  await t.shot('ads-video-down')
  // 恢复后看完：旋耕 + 榴弹器
  await lua(`${F} F.state.adDownUntil=nil`);await t.setAd('complete');await t.wait(4500)
  await lua(`${F} F.watch(g,'supply')`);await t.waitLua('not CarrotGame.ads.busy', 8000)
  check(await val(`${F} return F.state.run.weapons.tiller==1 and F.state.run.owned.launcher==true`) === true, '看完补给视频：旋耕收割机 + 榴弹器')
  // 免广告卡：内购 Mock 成功后，视频位不拉起广告直接发奖
  const before = await t.adShows()
  await t.page.evaluate(() => { window.__mockPay = 0 })
  await lua(`${F} local r=F.state.run;r.level=3;r.cleared=true;F.nextLevel(g)`)
  const bought = await val(`local ok,iap=pcall(function() return CarrotGame.iap end);return tostring(ok and iap~=nil)`)
  console.log('iap handle on game:', bought)
  // 直接走宿主购买入口（与设置页 / 福利页的免广告卡按钮同一接口）
  await t.page.evaluate(async () => {
    const boot = window.cc.director.getScene().getComponentInChildren('RadishGame')
    const host = boot && (boot.platformHost || boot.host || (boot.engine && boot.engine.platformHost))
    window.__iapTried = !!host
  })
  await lua(`local UI=require('urhox-libs/UI');CarrotGame.views:open('settings')`);await t.wait(500)
  const hasBuy = await val(`return require('urhox-libs/UI').FindById('adfree-buy-settings')~=nil`)
  if (hasBuy) {
    await t.tapId('adfree-buy-settings');await t.wait(1500)
    await lua(`CarrotGame.views:open('endless_panel')`);await t.wait(300)
    await t.setAd('fail');await t.wait(4500) // 免广告卡生效时宿主不拉广告；就算广告会失败也照样发奖
    await lua(`${F} F.watch(g,'ticket')`);await t.waitLua('not CarrotGame.ads.busy', 8000)
    check(await val(`${F} return F.state.run.tickets`) === 2, '免广告卡：点一下直接领免费券')
    check(await t.adShows() === before, '免广告卡时没有拉起广告')
  } else console.log('SKIP 免广告卡（设置页没有购买入口）')
  await t.shot('ads-done')
}
