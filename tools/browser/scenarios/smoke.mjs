// 冒烟：启动 → 首屏截图 → 读 Lua 状态
export default async function (t) {
  const t0 = Date.now()
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil', 60000)
  console.log('boot ms', Date.now() - t0)
  await t.wait(2500)
  await t.shot('smoke-01-start')
  console.log('page', await t.luaValue('return tostring(CarrotGame.views.page)'))
  console.log('ads supported', await t.luaValue('return tostring(CarrotGame.ads:supported())'))
  console.log('physics', await t.luaValue('local pw=CarrotGame.player.node.scene:GetComponent("PhysicsWorld"); return tostring(pw and pw._wid)'))
  console.log('player', await t.luaValue('return tostring(CarrotGame.player.node.worldPosition)'))
  // 开始游戏并向前走 2 秒：物理（KCC）应当推动玩家
  await t.lua('CarrotGame:startPlay()')
  await t.wait(1500)
  await t.shot('smoke-02-play')
  console.log('page', await t.luaValue('return tostring(CarrotGame.views.page)'))
  const p0 = await t.luaValue('return tostring(CarrotGame.player.node.worldPosition)')
  await t.lua('CarrotGame.player.moveY = 1')
  await t.wait(2000)
  await t.lua('CarrotGame.player.moveY = 0')
  const p1 = await t.luaValue('return tostring(CarrotGame.player.node.worldPosition)')
  console.log('move', p0, '->', p1, 'onGround', await t.luaValue('return tostring(CarrotGame.player.controller:OnGround())'))
  await t.shot('smoke-03-moved')
  console.log('fps', await t.page.evaluate(() => new Promise(r => { let n = 0; const t0 = performance.now(); const f = () => { n++; if (performance.now() - t0 < 2000) requestAnimationFrame(f); else r(n / 2) }; requestAnimationFrame(f) })))
}

