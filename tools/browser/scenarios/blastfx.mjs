// 榴弹器爆炸特效 + 充能进度验收（Game/BlastFX.lua）：
//   node tools/browser/run.mjs tools/browser/scenarios/blastfx.mjs --dir .cache/blastfx/web-mobile [--gpu] [--size 844x390@2]
//   环境变量 BLAST_VIDEO=1：最后用真实点按连发并录屏（--gpu 才是正常帧率），输出 <out>/blastfx-live.webm
//
// 定格截图：暂停游戏后手动逐帧推进世界（每帧 1/60 秒），在固定时刻拍照，所以每一阶段都能稳定拍到。
// 检查：发射后按钮小字“充能中”、充能进度随时间增长、冷却结束闪一下；爆炸槽位 / 碎块数量不超预算；
//      爆炸不改萝卜结算（与直接调用 World:blast 的结果一致）；全程无 Lua 报错。
const SETUP = `
function __blastSetup(burst,radiusLv,rateLv)
  local g=CarrotGame;local D=require('Game/Domain')
  g.profile.data.tutorialDone=true;g.profile.data.classicTrialUsed=true;g.profile.data.lastMode='boom'
  local d=D.afterTutorial('boom')
  d.s.owned.fork=true;d.s.owned.vacuum=true;d.s.owned.launcher=true;d.s.tool='launcher'
  d.s.levels.launcher_burst=burst or 1;d.s.levels.launcher_radius=radiusLv or 1;d.s.levels.launcher_rate=rateLv or 1
  d.s.settings.hints='off'
  g:installDomain(d,'new');g.started=true;g.paused=false;g.views:open('hud')
  g.player:warp(0,3);g.player.yaw=0;g.player.pitch=18
  return true
end
function __step(seconds)
  local g=CarrotGame;local n=math.max(1,math.floor(seconds*60+.5))
  for i=1,n do g.world:update(1/60,false);g.views:update(1/60) end
  return true
end
function __fx()
  local fx=CarrotGame.world.blastFX;local slots=0
  for _,s in ipairs(fx.slots) do if s.active then slots=slots+1 end end
  local v,f=fx:chargeState()
  return string.format('%d,%d,%.3f,%.3f,%s,%d', slots, fx.count, v, f, tostring(fx.charging), #CarrotGame.world.projectiles)
end
-- 截图前收起与本功能无关的提示条（战绩称号、世界提示），画面干净
function __clean()
  local ok,R=pcall(require,'shim.records.records');if ok and R then R.toasts={} end
  CarrotGame.views.toastTime=0;CarrotGame.world.message=nil
  return true
end
function __label()
  local w=CarrotGame.views.actionLabel
  return w and w.props and tostring(w.props.text or '') or ''
end`
const check = (ok, msg, detail = '') => { console.log(ok ? 'PASS' : 'FAIL', msg, detail ? '— ' + detail : ''); if (!ok) process.exitCode = 1 }

export default async function (t) {
  const size = await t.page.evaluate(() => `${innerWidth}x${innerHeight}`)
  const s = expr => t.luaValue(`return ${expr}`)
  const fx = async () => { const [slots, bits, charge, flash, charging, shells] = String(await s('__fx()')).split(','); return { slots: +slots, bits: +bits, charge: +charge, flash: +flash, charging: charging === 'true', shells: +shells } }
  const step = sec => s(`__step(${sec})`)
  const shot = async name => { await s('__clean()'); await t.wait(150); await s('__clean()'); return t.shot(`${size}-${name}`) }

  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil', 60000)
  await t.wait(1200)
  await t.lua(SETUP)

  // ---------------- 1 级榴弹器：单发、半径 1.5 米、充能 2 秒
  await s('__blastSetup(1,1,1)')
  await t.wait(1500)                               // 让镜头按 pitch/yaw 转好、HUD 渲染完
  await shot('00-ready')
  check(await s('CarrotGame.world.blastFX ~= nil'), '世界里有爆炸特效模块')
  check(await s('CarrotGame.views.blastRing ~= nil and CarrotGame.views.blastBar ~= nil'), '操作按钮充能圈、准星进度条已创建')
  await s('(function() CarrotGame.paused=true end)() or true')
  check(await s('CarrotGame.world:harvest(true)~=false'), '发射一轮')
  let f = await fx()
  check(f.charging && f.shells === 1, '发射后进入充能、1 发弹', JSON.stringify(f))
  await step(0.05)
  await shot('01-launch-muzzle')
  check(await s('__label()') === '充能中', '按钮小字显示“充能中”', await s('__label()'))
  await step(0.07)
  await shot('01b-shell-flight')
  // 推进到落地
  for (let i = 0; i < 120 && (await fx()).shells > 0; i++) await step(1 / 60)
  f = await fx()
  check(f.shells === 0 && f.slots === 1, '榴弹落地触发 1 个爆炸', JSON.stringify(f))
  const stills = [[0.03, '02-flash'], [0.06, '03-ring-dirt'], [0.12, '04-ring-wide'], [0.25, '05-smoke-debris'], [0.4, '06-smoke-fade']]
  let maxBits1 = 0
  for (const [sec, name] of stills) { await step(sec); maxBits1 = Math.max(maxBits1, (await fx()).bits); await shot(name) }
  f = await fx()
  check(maxBits1 <= 40, '碎块 / 火星 / 烟点不超过 40 个', `最多 ${maxBits1}`)
  check(f.charge > 0.35 && f.charge < 0.75, '充能进度随时间增长（约走到一半）', f.charge.toFixed(2))
  for (let i = 0; i < 90 && (await fx()).charging; i++) await step(1 / 30)
  f = await fx()
  check(!f.charging && f.flash > 0.5, '充能结束闪一下', JSON.stringify(f))
  await shot('07-ready-flash-scorch')
  check(await s('__label()') !== '充能中', '充满后按钮小字恢复', await s('__label()'))
  await step(3)
  f = await fx()
  check(f.slots === 0 && f.bits === 0, '爆炸结束后槽位和碎块全部回收', JSON.stringify(f))

  // ---------------- 满级：4 连发、半径 3.3 米 → 同时多个爆炸时减量、槽位不超 4 个
  await s('(function() CarrotGame.paused=false end)() or true')
  await s('__blastSetup(4,4,4)')
  await t.wait(1200)
  await s('(function() CarrotGame.paused=true end)() or true')
  check(await s('CarrotGame.world:harvest(true)~=false'), '满级发射一轮（4 连发）')
  let maxSlots = 0, maxBits = 0, shotDone = false
  for (let i = 0; i < 150; i++) {
    await step(1 / 60)
    f = await fx(); maxSlots = Math.max(maxSlots, f.slots); maxBits = Math.max(maxBits, f.bits)
    if (!shotDone && f.slots >= 3) { shotDone = true; await shot('09-burst4') }
  }
  check(maxSlots <= 4 && maxSlots >= 3, '4 连发：同时最多 4 个爆炸', `最多 ${maxSlots}`)
  check(maxBits <= 40, '4 连发：碎块总数不超预算（40）', `最多 ${maxBits}`)
  await step(3)

  // ---------------- 爆炸萝卜（大一号、偏红）与丰收冲击（紫色、在脚下，不留焦土印）
  await s(`CarrotGame.world.blastFX:explode(0,8.5,3.5,'carrot') or true`)
  for (const [sec, name] of [[0.04, '10-carrot-flash'], [0.1, '11-carrot-ring'], [0.35, '12-carrot-smoke']]) { await step(sec); await shot(name) }
  await step(3)
  await s('(function() CarrotGame.paused=false;CarrotGame.player.pitch=38 end)() or true')
  await t.wait(600)
  await s('(function() CarrotGame.paused=true end)() or true')
  await s(`(function() local p=CarrotGame.player.node.position;CarrotGame.world.blastFX:explode(p.x,p.z,5.2,'pulse') end)() or true`)
  for (const [sec, name] of [[0.05, '13-pulse-flash'], [0.2, '14-pulse-debris']]) { await step(sec); await shot(name) }
  await step(3)

  // ---------------- 结算不变：同一块地，带特效与直接 World:blast 拔出的萝卜数一样
  const same = await s(`(function()
    local g=CarrotGame;local D=require('Game/Domain')
    local function run(withFx)
      local d=D.afterTutorial('boom');g:installDomain(d,'new');g.paused=true
      local w=g.world;if not withFx then w.blastFX=nil end
      if withFx then w.blastFX:explode(0,9,2.6,'shell') end
      w:blast(0,9,2.6,24)
      local n=0;for _,z in pairs(d.s.zones) do for _ in pairs(z.loose or {}) do n=n+1 end end
      return n
    end
    local a,b=run(true),run(false)
    return a==b and a>0 and ('same '..a) or ('diff '..a..' vs '..b)
  end)()`)
  check(/^same/.test(same), '特效不改萝卜结算（拔出数量一致）', same)

  const errors = t.logs.filter(l => /pageerror|lua.*error|attempt to|stack traceback/i.test(l))
  check(errors.length === 0, '全程无 Lua / 页面报错', errors.slice(0, 3).join(' | '))

  // ---------------- 真实点按连发录屏（可选）
  if (process.env.BLAST_VIDEO) {
    await s('(function() CarrotGame.paused=false end)() or true')
    await s('__blastSetup(1,2,2)')
    await t.wait(1500)
    const rec = await t.page.screencast({ path: `${t.outDir}/blastfx-live.webm` })
    await t.wait(400)
    for (let i = 0; i < 3; i++) {
      await t.tapId('harvest_face', 80)
      await t.wait(2000)
      await s(`(function() CarrotGame.player.yaw=CarrotGame.player.yaw+${i % 2 ? -14 : 14} end)() or true`)
    }
    await s('(function() local d=CarrotGame.d;d.s.levels.launcher_burst=4;d.s.levels.launcher_radius=4 end)() or true')
    await t.tapId('harvest_face', 80)
    await t.wait(2600)
    await rec.stop()
  }
}
