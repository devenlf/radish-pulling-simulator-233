// 出售站：走进出售区自动出售（2026-12-11，用户：走进出售直接卖，出售处大一点）。
// 用法：node tools/browser/run.mjs tools/browser/scenarios/sell-area.mjs --dir .cache/web-preview-mobilefix --out .cache/browser/sell
// 截出售站外观；背包放 5 根萝卜后传送进出售区，不点任何按钮，检查自动到账；出售区外不卖；教程第 5 步也能自动卖过关。
export default async function (t) {
  const fails = []
  const check = (ok, name) => { console.log(ok ? 'PASS' : 'FAIL', name); if (!ok) fails.push(name) }
  const lua = async code => { const r = await t.lua(code); if (r.error) throw new Error(`lua: ${r.error}\n${code}`); return r.values }
  const val = async expr => (await lua(`return ${expr}`))[0]
  // 背包里放 n 根（从田里取还没拔的萝卜，直接走领取流程）
  const fill = n => lua(`local d=CarrotGame.d;local z=d.s.zone;local got=0
    for id=1,d.zoneDefs[z].carrot_count do
      if got>=${n} then break end
      if d:state(z,id)==0 then d:setState(z,id,1);d.s.zones[z].loose[tostring(id)]={x=0,z=5};if d:pickup(z,id) then got=got+1 end end
    end`)
  const face = (x, z, px, pz) => lua(`local p=CarrotGame.player;p:warp(${x},${z});p.yaw=math.deg(math.atan(${px}-(${x}),${pz}-(${z})));p.pitch=12`)

  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await lua(`local g=CarrotGame;local D=require('Game/Domain')
    g.profile.data.tutorialDone=true
    local d=D.afterTutorial('classic');d.s.coins=0
    g:installDomain(d,'new');g.started=true;g.views:open('hud')`)
  await face(3, 7, -5, 0); await t.wait(1200); await t.shot('sell-01-station-far')
  await face(0, 3, -5, 0); await t.wait(900); await t.shot('sell-02-station-near')

  // 出生点 (0,3) 在出售区外：背包里的萝卜不会一出生就被卖掉（教程「把萝卜收进背包」要看得到）
  await fill(5)
  await lua('CarrotGame.player:warp(0,3)'); await t.wait(900)
  check(await val('#CarrotGame.d.s.inventory') === 5 && await val('CarrotGame.d.s.coins') === 0, '出生点不在自动出售范围里')
  // 出售区边缘外侧一点、走进去
  const r = await val('CarrotGame.autoSellRadius.sell')
  console.log('sell radius', r)
  await face(-5 + r + 0.6, 1.5, -5, 0); await t.wait(700)
  check(await val('#CarrotGame.d.s.inventory') === 5, `半径外 0.6 米不卖（半径 ${r}）`)
  await face(-5 + r - 0.3, 1.5, -5, 0); await t.wait(900)
  await t.shot('sell-03-auto-sold')
  const inv = await val('#CarrotGame.d.s.inventory'); const coins = await val('CarrotGame.d.s.coins')
  console.log('after walk-in inventory', inv, 'coins', coins)
  check(inv === 0 && coins > 0, '走进出售区自动出售（不点按钮）')
  // 站在出售区里继续拾取：节流后再次自动卖
  await fill(3)
  let left = 3
  for (let i = 0; i < 25 && left > 0; i++) { await t.wait(200); left = await val('#CarrotGame.d.s.inventory') }
  check(left === 0, '站在出售区里新拾取的萝卜也会自动卖掉（两次之间隔 1 秒）')

  // 教程第 5 步：带萝卜走进出售站就过关
  await lua(`local g=CarrotGame;local D=require('Game/Domain');local d=D.newTutorial()
    g:installDomain(d,'new');g.started=true;g.views:open('hud');g.tutorial.data.status='active';g.tutorial.data.step=5;g.autoSellWait=0`)
  await fill(2)
  await face(-2, 2, -5, 0); await t.wait(600)
  await t.shot('sell-04-tutorial-before')
  await face(-4, 1.5, -5, 0); await t.wait(1200)
  await t.shot('sell-05-tutorial-after')
  console.log('tutorial step', await val('CarrotGame.tutorial.data.step'), 'inventory', await val('#CarrotGame.d.s.inventory'))
  check(await val('#CarrotGame.d.s.inventory') === 0, '教程里走进出售站也自动出售')
  check(await val('CarrotGame.tutorial.data.step') >= 6, '教程第 5 步「出售你的收获」自动完成')
  if (fails.length) { console.log('FAILED:', fails.join(' / ')); process.exitCode = 1 }
}
