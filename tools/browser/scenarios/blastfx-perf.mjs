// 榴弹器爆炸特效的绘制量 / 帧时间：同一画面下 平时 vs 1 级单发 vs 满级 4 连发（连续开火），对比 draw call 峰值与最差帧。
//   node tools/browser/run.mjs tools/browser/scenarios/blastfx-perf.mjs --dir .cache/blastfx/web-mobile --gpu
// 注意：本机 GPU 的帧时间只能看相对变化；draw call 是 Cocos 设备计数，和手机一致。
const sample = (t, ms = 3000) => t.page.evaluate(ms => new Promise(r => {
  const dev = window.cc.director.root.device
  let n = 0, worst = 0, last = performance.now(), dc = 0, tris = 0, sum = 0
  const t0 = last
  const f = () => {
    const now = performance.now(); worst = Math.max(worst, now - last); last = now; n++
    dc = Math.max(dc, dev.numDrawCalls || 0); tris = Math.max(tris, dev.numTris || 0); sum += dev.numDrawCalls || 0
    if (now - t0 < ms) requestAnimationFrame(f); else r({ fps: +(n * 1000 / (now - t0)).toFixed(1), worstMs: +worst.toFixed(1), drawCallsPeak: dc, drawCallsAvg: Math.round(sum / n), tris })
  }
  requestAnimationFrame(f)
}), ms)

export default async function (t) {
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await t.wait(1500)
  const setup = (burst, radius, rate) => t.lua(`local g=CarrotGame;local D=require('Game/Domain')
    g.profile.data.tutorialDone=true;local d=D.afterTutorial('boom')
    d.s.owned.fork=true;d.s.owned.vacuum=true;d.s.owned.launcher=true;d.s.tool='launcher'
    d.s.levels.launcher_burst=${burst};d.s.levels.launcher_radius=${radius};d.s.levels.launcher_rate=${rate}
    g:installDomain(d,'new');g.started=true;g.paused=false
    g.player:warp(0,3);g.player.yaw=0;g.player.pitch=20;g.views:open('hud')`)
  // 按住开火：按冷却自动连发（与玩家按住按钮相同的路径）
  const hold = on => t.lua(on ? `CarrotGame:beginHarvest('perf','touch')` : `CarrotGame:endHarvest('perf')`)
  await setup(1, 1, 1); await t.wait(2500)
  console.log('idle (launcher equipped)', JSON.stringify(await sample(t)))
  await t.lua(`CarrotGame.d.s.levels.hand_hold=2`)
  await hold(true)
  console.log('lv1 single shot, holding', JSON.stringify(await sample(t, 4000)))
  await hold(false); await t.wait(3000)
  await setup(4, 4, 4); await t.wait(2500)
  await t.lua(`CarrotGame.d.s.levels.hand_hold=2`)
  await hold(true)
  console.log('max burst x4 r3.3, holding', JSON.stringify(await sample(t, 4000)))
  console.log('fx', await t.luaValue(`local fx=CarrotGame.world.blastFX;local n=0;for _,s in ipairs(fx.slots) do if s.active then n=n+1 end end;return n..' slots, '..fx.count..' bits'`))
  await hold(false)
  await t.shot('perf-burst')
}
