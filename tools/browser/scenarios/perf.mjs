// 帧率与绘制量：教程田、天光田（密集）静止 / 移动。
// 用法：node tools/browser/run.mjs tools/browser/scenarios/perf.mjs --gpu   （本机 GPU；不加 --gpu 是软件渲染）
const sample = (t, ms = 3000) => t.page.evaluate(ms => new Promise(r => {
  const cc = window.cc, dev = cc.director.root.device
  let n = 0, worst = 0, last = performance.now(), dc = 0, tris = 0
  const t0 = last
  const f = () => {
    const now = performance.now(); worst = Math.max(worst, now - last); last = now; n++
    dc = Math.max(dc, dev.numDrawCalls || 0); tris = Math.max(tris, dev.numTris || 0)
    if (now - t0 < ms) requestAnimationFrame(f); else r({ fps: +(n * 1000 / (now - t0)).toFixed(1), worstMs: +worst.toFixed(1), drawCalls: dc, tris })
  }
  requestAnimationFrame(f)
}), ms)

export default async function (t) {
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await t.wait(2000)
  console.log('main menu', JSON.stringify(await sample(t)))
  await t.lua(`local g=CarrotGame;local D=require('Game/Domain')
    g.profile.data.tutorialDone=true;g:installDomain(D.afterTutorial('boom'),'new');g.started=true
    g.player:warp(0,6);g.player.yaw=0;g.player.pitch=20;g.views:open('hud')`)
  await t.wait(2500)
  console.log('dense field idle', JSON.stringify(await sample(t)))
  await t.shot('perf-dense')
  await t.lua('CarrotGame.player.moveY=1;CarrotGame.player.sprint=true')
  console.log('dense field running', JSON.stringify(await sample(t)))
  await t.lua('CarrotGame.player.moveY=0;CarrotGame.player.sprint=false')
  console.log('visible roots', await t.luaValue('return CarrotGame.world.visibleCount'))
}
