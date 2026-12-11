// 无尽模式性能：和已上线的经典密集田（天光田）比帧时间。
// 用法：node tools/browser/run.mjs tools/browser/scenarios/endless-perf.mjs --dir .cache/web-preview --gpu
// 看的是相对值：本机比手机快，能说明无尽场景比经典场景多花多少。
const sample = (t, ms = 3000) => t.page.evaluate(ms => new Promise(r => {
  const cc = window.cc, dev = cc.director.root.device
  let n = 0, worst = 0, last = performance.now(), dc = 0, total = 0
  const t0 = last, frames = []
  const f = () => {
    const now = performance.now(); const dt = now - last; frames.push(dt); worst = Math.max(worst, dt); last = now; n++
    dc = Math.max(dc, dev.numDrawCalls || 0)
    if (now - t0 < ms) requestAnimationFrame(f)
    else { frames.sort((a, b) => a - b); r({ fps: +(n * 1000 / (now - t0)).toFixed(1), p95: +frames[Math.floor(frames.length * .95)].toFixed(1), worstMs: +worst.toFixed(1), drawCalls: dc }) }
  }
  requestAnimationFrame(f)
}), ms)
export default async function (t) {
  const lua = async code => { const r = await t.lua(code); if (r.error) throw new Error(`lua: ${r.error}\n${code}`); return r.values }
  const firing = async (tool, ms) => {
    await lua(`local g=CarrotGame;g.d.s.tool='${tool}';g.world:setTool()`)
    const stop = Date.now() + ms; const s = sample(t, ms)
    while (Date.now() < stop) { await lua('CarrotGame.world.cooldown=math.min(CarrotGame.world.cooldown,0);CarrotGame.world:harvest(false)'); await t.wait(90) }
    return s
  }
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await lua(`local g=CarrotGame;local D=require('Game/Domain')
    g.profile.data.tutorialDone=true;g:installDomain(D.afterTutorial('boom'),'new');g.started=true
    g.player:warp(0,6);g.player.yaw=0;g.player.pitch=20;g.views:open('hud')`)
  await t.wait(2500)
  console.log('classic dense idle   ', JSON.stringify(await sample(t)))
  await lua('CarrotGame.player.moveY=1;CarrotGame.player.sprint=true')
  console.log('classic dense running', JSON.stringify(await sample(t)))
  await lua('CarrotGame.player.moveY=0;CarrotGame.player.sprint=false')
  // 无尽第 20 关（12000 根）
  const F = `local F=require('Game/EndlessFlow');local g=CarrotGame;`
  await lua(`${F} g:installDomain(require('Game/Domain').afterTutorial('classic'),'new');F.enter(g,true)
    local r=F.state.run;for _,id in ipairs(require('Game/EndlessConfig').weaponOrder) do r.weapons[id]=6 end
    r.owned.launcher=true;r.supplyTier=3;r.level=18;r.cleared=true;F.nextLevel(g)
    local p=g.player;p.pitch=18;p.cameraNode.worldRotation=Quaternion(p.pitch,p.yaw,0)`)
  await t.wait(2500)
  console.log('endless L19 field    ', await t.luaValue('return CarrotGame.d.spec.carrots'), JSON.stringify(await sample(t)))
  await lua('CarrotGame.player.moveY=1;CarrotGame.player.sprint=true')
  console.log('endless L19 running  ', JSON.stringify(await sample(t)))
  await lua('CarrotGame.player.moveY=0;CarrotGame.player.sprint=false')
  for (const id of ['tiller', 'railgun', 'bunny', 'thunder', 'laser', 'cyclone']) console.log(`fire ${id.padEnd(8)}         `, JSON.stringify(await firing(id, 3000)))
  // 狂暴王 + 爆炸萝卜
  await lua(`${F} local r=F.state.run;r.level=24;r.cleared=true;F.nextLevel(g);g.d.s.endless.elapsed=15`)
  await t.waitLua('require("Game/EndlessFlow").state.king ~= nil and require("Game/EndlessFlow").state.king.state ~= "emerge"', 20000)
  await lua(`${F} local k=F.state.king;local p=g.player.node.position;k.x,k.z=p.x,p.z+6;k.summonT=.05`)
  console.log('berserk king + bombs ', JSON.stringify(await firing('railgun', 3000)))
  // 石头 + 金萝卜田
  const lvl = await t.luaValue(`local C=require('Game/EndlessConfig');local r=require('Game/EndlessFlow').state.run
    for l=16,200 do local s=C.level(l,r.seed);if s.stones and s.gold then return l end end
    for l=16,200 do local s=C.level(l,r.seed);if s.stones then return l end end;return 26`)
  await lua(`${F} local r=F.state.run;r.level=${lvl}-1;r.cleared=true;F.nextLevel(g)`)
  await t.wait(2000)
  console.log(`affix field L${lvl}      `, await t.luaValue('return #CarrotGame.d.stoneList..\' stones \'..#CarrotGame.d.goldList..\' gold\''), JSON.stringify(await sample(t)))
  await lua('CarrotGame.player.moveY=1;CarrotGame.player.sprint=true')
  console.log('affix field running  ', JSON.stringify(await sample(t)))
  await lua('CarrotGame.player.moveY=0;CarrotGame.player.sprint=false')
  const errs = t.logs.filter(l => /attempt to|stack traceback|pageerror/.test(l))
  console.log('lua errors:', errs.length); for (const e of errs.slice(0, 5)) console.log('  ', e.slice(0, 240))
}
