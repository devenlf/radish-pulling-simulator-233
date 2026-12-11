// 界面巡游：把全游戏的主要页面各截一张（经典 / 爆爽 / 无尽），用于界面改版前后对比。
// 用法：node tools/browser/run.mjs tools/browser/scenarios/ui-tour.mjs --dir .cache/web-preview --out .cache/browser/ui-<tag>
//   （.cache/web-preview = build/web-mobile 的副本 + 最新 tools/pack-lua.mjs 打出的 lua-pack.json）
// 环境变量 UI_TOUR_ONLY=逗号分隔的截图名前缀，只截这些（调样式时省时间）。
const only = (process.env.UI_TOUR_ONLY || '').split(',').filter(Boolean)
const want = name => only.length === 0 || only.some(p => name.startsWith(p))

export default async function (t) {
  const shot = async (name, settle = 700) => { if (!want(name)) return; await t.wait(settle); await t.shot(name); console.log('shot', name) }
  const lua = async code => { const r = await t.lua(code); if (r.error) throw new Error(`lua: ${r.error}\n${code}`); return r.values }
  const open = async (page, name, settle) => { if (!want(name)) return; await lua(`CarrotGame.views:open(${JSON.stringify(page)})`); await shot(name, settle) }

  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await shot('a01-main-new', 1200)

  // ---- 经典模式（教程已完成、有点金币和升级）
  await lua(`local g=CarrotGame;local D=require('Game/Domain')
    g.profile.data.tutorialDone=true
    local d=D.afterTutorial('classic');d.s.coins=1860
    g:installDomain(d,'new');g.views:open('main')`)
  await shot('a02-main-classic', 900)
  await lua(`CarrotGame.started=true;CarrotGame.views:open('hud')`)
  await shot('b01-hud-classic', 1200)
  await open('upgrade', 'b02-upgrade')
  await open('tools', 'b03-tools')
  await open('rewards', 'b04-rewards')
  await open('settings', 'b05-settings')
  await open('pause', 'b06-pause')
  await open('map', 'b07-map')
  await open('robot', 'b08-robot')
  await open('leaderboard', 'b09-records')
  await open('start_supply', 'b10-start-supply')
  // ---- 爆爽模式
  await lua(`local g=CarrotGame;local D=require('Game/Domain')
    local d=D.afterTutorial('boom');d.s.coins=5200;g:installDomain(d,'new');g.views:open('hud')`)
  await shot('c01-hud-boom', 1200)
  await open('rewards', 'c02-rewards-boom')
  await open('upgrade', 'c03-upgrade-boom')

  // ---- 无尽模式
  const F = `local F=require('Game/EndlessFlow');local g=CarrotGame;`
  await lua(`${F} g:installDomain(require('Game/Domain').afterTutorial('classic'),'new');F.enter(g,true)`)
  await shot('d01-endless-panel', 1000)
  await lua(`${F} local r=F.state.run;r.level=3;r.cleared=true;F.nextLevel(g)`)
  await shot('d02-endless-hud', 1200)
  await lua(`${F} F.state.run.godDry=10;g.d:notify('supply')`)
  await shot('d03-endless-drop', 900)
  await lua(`${F} F.closeDrop(g);g.views:open('endless_panel')`)
  await shot('d04-endless-panel-pending', 900)
  await lua(`${F} F.state.adDownUntil=F.now(g)+60;g.views:render()`)
  await shot('d05-endless-panel-videodown', 700)
  await lua(`${F} F.state.adDownUntil=nil;local r=F.state.run;r.level=4;r.cleared=true;F.nextLevel(g);g.d.s.endless.elapsed=15`)
  await t.waitLua('require("Game/EndlessFlow").state.king ~= nil and require("Game/EndlessFlow").state.king.state ~= "emerge"', 15000)
  await shot('d06-endless-hud-king', 300)
  await lua(`${F} require('Game/EndlessWorld').hit(g.world,F.state.king,1e6,1e6,'test')`)
  await t.waitLua('CarrotGame.views.page == "endless_chest"', 5000)
  await shot('d07-endless-chest', 900)
  await lua(`${F} local r=F.state.run;r.level=9;r.cleared=true;F.nextLevel(g);g.d.s.endless.elapsed=15`)
  await t.waitLua('require("Game/EndlessFlow").state.king ~= nil and require("Game/EndlessFlow").state.king.state ~= "emerge"', 15000)
  await lua(`${F} F.state.king.timeLeft=.05`)
  await t.waitLua('CarrotGame.views.page == "endless_fail"', 15000)
  await shot('d08-endless-fail', 900)
  await open('pause', 'd09-endless-pause')
  await lua(`${F} F.finish(g)`)
  await shot('d10-endless-result', 900)
  await lua(`${F} F.exit(g)`)
  await shot('d11-main-after-endless', 1000)
}
