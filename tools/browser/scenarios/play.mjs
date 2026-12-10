// 核心循环（真实触摸）：开始 → 教程 → 摇杆走动 → 拔萝卜（按钮）→ 出售 → 升级页 → 设置 → 刷新后存档还在。
// 用法：node tools/browser/run.mjs tools/browser/scenarios/play.mjs
// 瞄准用 Lua 设 yaw/pitch（等同玩家拖动视角），其余操作都是 puppeteer 的触摸事件。
const AIM = `
function __aimRoot()
  local g=CarrotGame;local p=g.player.cameraNode.worldPosition
  local best,bd
  for _,r in ipairs(g.world:nearby(p.x,p.z,3.2)) do
    if not r.kind then local dx,dz=r.x-p.x,r.z-p.z;local d=dx*dx+dz*dz;if not bd or d<bd then best,bd=r,d end end
  end
  if not best then return false end
  local dx,dz=best.x-p.x,best.z-p.z
  local crown=require('Game/CarrotTraits').crownHeight*g.d:carrotTrait(best.zone,best.id).length_scale
  local h=math.max(.12,g.world:rootY(best)+crown*.55)
  g.player.yaw=math.deg(math.atan(dx,dz));g.player.pitch=math.deg(math.atan(p.y-h,math.sqrt(dx*dx+dz*dz)))
  g.player.cameraNode.worldRotation=Quaternion(g.player.pitch,g.player.yaw,0)
  return true
end`
const pos = t => t.luaValue('local p=CarrotGame.player.node.worldPosition; return string.format("%.2f %.2f %.2f", p.x, p.y, p.z)')
const num = async (t, expr) => Number(await t.luaValue(`return ${expr}`))
const check = (ok, msg) => { if (!ok) throw new Error('FAIL ' + msg); console.log('PASS', msg) }
// 音频：宿主 AudioHost 的 WebAudio 状态、已解码的声音、正在播放（含已开始的 BufferSource）的声音路径
const audio = t => t.page.evaluate(() => {
  const a = window.cc.director.getScene().getComponentInChildren('RadishGame').engine.audio
  const playing = []
  a.sources.forEach(s => { if (s.node && s.sound) playing.push(s.sound.path) })
  let decoded = 0
  a.sounds.forEach(s => { if (s.buffer) decoded++ })
  return { state: a.ctx && a.ctx.state, decoded, sounds: a.sounds.size, playing, started: window.__sndStarted || 0 }
})

export default async function (t) {
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await t.wait(1000)
  await t.shot('play-00-main')
  await t.tapId('start_game')
  await t.waitLua('CarrotGame.views.page == "tutorial_welcome"', 5000)
  await t.wait(500)
  await t.shot('play-00-welcome')
  await t.tapId('tutorial_begin')
  await t.waitLua('CarrotGame.views.page == "hud"', 5000)
  await t.wait(1500)
  await t.shot('play-01-hud')
  // 统计开播的 BufferSource 数（拔取音效）
  await t.page.evaluate(() => {
    const P = AudioBufferSourceNode.prototype, start = P.start
    P.start = function (...a) { window.__sndStarted = (window.__sndStarted || 0) + 1; return start.apply(this, a) }
  })
  const a0 = await audio(t)
  console.log('audio after start', JSON.stringify(a0))
  check(a0.state === 'running' && a0.playing.length > 0, '点开始后音频上下文运行、背景声在播')

  // 摇杆：按在摇杆中心，竖直上推
  const j = await t.rectOf('=CarrotGame.views.joystick')
  const jx = j.x + j.w / 2, jy = j.y + j.h / 2
  const z0 = await num(t, 'CarrotGame.player.node.worldPosition.z')
  await t.page.touchscreen.touchStart(jx, jy)
  for (let i = 1; i <= 6; i++) { await t.wait(30); await t.page.touchscreen.touchMove(jx, jy - i * 8) }
  await t.wait(700)
  const mv = (await t.luaValue('return string.format("%.2f %.2f", CarrotGame.player.moveX, CarrotGame.player.moveY)')).split(' ').map(Number)
  await t.shot('play-02-moving')
  await t.page.touchscreen.touchEnd()
  await t.wait(400)
  const z1 = await num(t, 'CarrotGame.player.node.worldPosition.z')
  console.log('joystick move', mv, 'z', z0, '->', z1, 'pos', await pos(t))
  check(mv[1] > 0.8 && Math.abs(mv[0]) < 0.3 && z1 > z0 + 1, '摇杆向前走')
  check(await num(t, 'CarrotGame.player.moveY') === 0, '松开摇杆停下')

  // 拔萝卜：按采集键（真实触摸），每次前用 Lua 瞄准最近的萝卜
  await t.lua('CarrotGame.player:warp(0,3)')
  await t.wait(300)
  await t.lua(AIM)
  const face = await t.rectOf('harvest_face')
  let taps = 0
  for (; taps < 40 && await num(t, '#CarrotGame.d.s.inventory') < 3; taps++) {
    await t.lua('__aimRoot()')
    await t.wait(80)
    await t.tap(face.x + face.w / 2, face.y + face.h / 2, 60)
    await t.wait(260)
    if (taps === 2) await t.shot('play-03-pulling')
  }
  const inv = await num(t, '#CarrotGame.d.s.inventory')
  const a1 = await audio(t)
  console.log('audio after harvest', JSON.stringify({ ...a1, playing: a1.playing.length }))
  check(a1.started >= 3, '拔取时播放音效')
  console.log('taps', taps, 'inventory', inv)
  check(inv >= 1, '按键拔出并收进背包')
  await t.shot('play-04-harvested')

  // 出售：走到出售点附近，点“互动 / 出售”
  const coins0 = await num(t, 'CarrotGame.d.s.coins')
  await t.lua('CarrotGame.player:warp(-5,2)')
  await t.wait(800)
  await t.shot('play-05-sellpoint')
  const visible = await t.luaValue('return tostring(CarrotGame.views.interactButton:IsVisible())')
  console.log('interact visible', visible, 'interaction', await t.luaValue('local i=CarrotGame.world:interaction(); return i and i.kind or "nil"'))
  if (visible === 'true') await t.tapId('=CarrotGame.views.interactButton')
  else await t.tapId('nearby_interaction')
  await t.wait(800)
  const coins1 = await num(t, 'CarrotGame.d.s.coins')
  console.log('coins', coins0, '->', coins1, 'inventory', await num(t, '#CarrotGame.d.s.inventory'))
  check(coins1 > coins0, '出售得金币')
  await t.shot('play-06-sold')

  // 升级页
  await t.tapId('open_upgrade')
  await t.waitLua('CarrotGame.views.page == "upgrade"', 3000)
  await t.wait(500)
  await t.shot('play-07-upgrade')
  await t.tapId('close_panel')
  await t.waitLua('CarrotGame.views.page == "hud"', 3000)

  // 暂停 → 设置
  await t.lua('CarrotGame.views:open("pause")')
  await t.wait(400)
  await t.shot('play-08-pause')
  await t.lua('CarrotGame.views:open("settings")')
  await t.wait(400)
  await t.shot('play-09-settings')
  await t.lua('CarrotGame.views:open("hud")')

  // 存档：保存 → 刷新 → 继续
  await t.lua('CarrotGame:save()')
  const saved = await num(t, 'CarrotGame.d.s.coins')
  await t.wait(500)
  await t.reload()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  const after = await num(t, 'CarrotGame.d.s.coins')
  console.log('coins saved', saved, 'after reload', after)
  check(after === saved, '刷新后金币还在')
  await t.shot('play-10-reloaded')
  console.log('fps', await t.page.evaluate(() => new Promise(r => { let n = 0; const t0 = performance.now(); const f = () => { n++; if (performance.now() - t0 < 2000) requestAnimationFrame(f); else r(n / 2) }; requestAnimationFrame(f) })))
}
