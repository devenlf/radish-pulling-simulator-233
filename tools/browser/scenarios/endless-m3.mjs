// 无尽模式 M3 巡游：6 把神器各开火几秒、分身王分身、狂暴王召唤爆炸萝卜、词缀田（石头 / 金萝卜），每步截图并检查 Lua 报错。
// 用法：node tools/browser/run.mjs tools/browser/scenarios/endless-m3.mjs --dir .cache/web-preview --out .cache/browser/m3
export default async function (t) {
  const lua = async code => { const r = await t.lua(code); if (r.error) throw new Error(`lua: ${r.error}\n${code}`); return r.values }
  const F = `local F=require('Game/EndlessFlow');local g=CarrotGame;`
  const fire = async (seconds) => {
    const t0 = Date.now()
    while (Date.now() - t0 < seconds * 1000) { await lua('CarrotGame.world.cooldown=math.min(CarrotGame.world.cooldown,0);CarrotGame.world:harvest(false)'); await t.wait(90) }
  }
  const errors = () => t.logs.filter(l => /lua|Lua|attempt to|stack traceback/.test(l) && /error|Error|attempt/.test(l))
  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 60000)
  await lua(`local g=CarrotGame;g.profile.data.tutorialDone=true;g:installDomain(require('Game/Domain').afterTutorial('classic'),'new')`)
  await lua(`${F} F.enter(g,true);local r=F.state.run;r.level=3;r.cleared=true
    for _,id in ipairs(require('Game/EndlessConfig').weaponOrder) do r.weapons[id]=3 end
    r.owned.launcher=true;r.supplyTier=3;F.nextLevel(g)`)
  await t.wait(1200)
  // 视线朝前下方，对着田
  await lua(`local p=CarrotGame.player;p.pitch=18;p.cameraNode.worldRotation=Quaternion(p.pitch,p.yaw,0)`)
  for (const id of ['tiller', 'cyclone', 'railgun', 'bunny', 'thunder', 'laser']) {
    await lua(`local g=CarrotGame;g.d.s.tool='${id}';g.world:setTool();g.views:render()`)
    await fire(2.2)
    await t.shot(`w-${id}`)
    console.log('fired', id, 'sold', await t.luaValue('return CarrotGame.d.s.zones[2].sold'))
  }
  await t.wait(2500)
  console.log('lua errors after weapons:', errors().length)
  // 分身王
  await lua(`${F} local r=F.state.run;r.level=19;r.cleared=true;F.nextLevel(g);g.d.s.endless.elapsed=15`)
  await t.waitLua('require("Game/EndlessFlow").state.king ~= nil and require("Game/EndlessFlow").state.king.state ~= "emerge"', 20000)
  await lua(`${F} local k=F.state.king;local p=g.player.node.position;k.x,k.z=p.x,p.z+5
    require('Game/EndlessWorld').hit(g.world,k,k.maxHp*.55,999,'test')`)
  await t.wait(1500)
  await t.shot('k-clone')
  console.log('decoys', await t.luaValue('return require("Game/EndlessFlow").decoysAlive()'))
  // 狂暴王
  await lua(`${F} F.state.king.state='dead';local r=F.state.run;r.level=24;r.cleared=true;F.nextLevel(g);g.d.s.endless.elapsed=15`)
  await t.waitLua('require("Game/EndlessFlow").state.king ~= nil and require("Game/EndlessFlow").state.king.state ~= "emerge"', 20000)
  await lua(`${F} local k=F.state.king;local p=g.player.node.position;k.x,k.z=p.x,p.z+6;k.summonT=.1`)
  await t.wait(1500)
  await t.shot('k-berserk-bombs')
  console.log('bombs', await t.luaValue('return #require("Game/EndlessFlow").state.bombs'))
  await t.wait(6000)
  await t.shot('k-berserk-after')
  console.log('king hp', await t.luaValue('local k=require("Game/EndlessFlow").state.king;return k.hp.."/"..k.maxHp'), 'stun', await t.luaValue('return require("Game/EndlessFlow").state.stunT'))
  // 词缀田：找一关同时有石头和金萝卜
  const lvl = await t.luaValue(`local C=require('Game/EndlessConfig');local r=require('Game/EndlessFlow').state.run
    for l=6,200 do local s=C.level(l,r.seed);if s.stones and s.gold then return l end end
    for l=6,200 do local s=C.level(l,r.seed);if s.stones then return l end end;return 0`)
  await lua(`${F} local r=F.state.run;r.level=${lvl}-1;r.cleared=true;F.nextLevel(g);local p=g.player;p.pitch=25;p.cameraNode.worldRotation=Quaternion(p.pitch,p.yaw,0)`)
  await t.wait(2000)
  await t.shot('a-affix-field')
  console.log('affix level', lvl, await t.luaValue('return require("Game/EndlessConfig").affixNames(CarrotGame.d.spec)'),
    'stones', await t.luaValue('return #CarrotGame.d.stoneList'), 'gold', await t.luaValue('return #CarrotGame.d.goldList'))
  await lua(`local g=CarrotGame;g.d.s.tool='railgun';g.world:setTool()`)
  await fire(3)
  await t.shot('a-affix-railgun')
  console.log('broken stones', await t.luaValue('local n=0;for _ in pairs(CarrotGame.d.broken) do n=n+1 end;return n'))
  const errs = errors()
  console.log('lua errors total:', errs.length)
  for (const e of errs.slice(0, 8)) console.log('  ', e.slice(0, 300))
}
