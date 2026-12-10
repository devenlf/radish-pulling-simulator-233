// 战绩 + 称号墙界面验收（真实触摸点按）：node tools/browser/run.mjs tools/browser/scenarios/records.mjs --size 844x390@2 [--ad none]
//   新存档 → 主页（标题下佩戴「初来乍到」、标题栏“战绩”）→ 战绩页 我的成绩 → 在爆爽模式拔萝卜并出售（走原版 Domain）
//   → HUD 顶栏“战绩”+ 获得称号提示 → 暂停菜单“战绩”（9 个按钮；不支持广告时 8 个）→ 称号墙：分类、点卡片、佩戴
//   → 刷新后战绩与佩戴仍在 → 模拟老玩家存档（真实判定逻辑重新评估）看满墙效果。每屏扫描可见文字，不得出现 排行/榜。
const SETUP = `
function __fresh(mode)
  local g=CarrotGame;local D=require('Game/Domain')
  g.profile.data.tutorialDone=true;g.profile.data.classicTrialUsed=true
  local d=D.afterTutorial(mode);d.s.startSupplyStep=3 -- 开局补给另有场景（startsupply.mjs），这里视为已领完
  g:installDomain(d,'new');g.started=true
  g.player:warp(0,6)
  return true
end
function __texts()
  local UI=require('urhox-libs/UI');local out={}
  local function walk(w) if w.IsVisible and not w:IsVisible() then return end
    local t=w.props and w.props.text;if type(t)=='string' and t~='' then out[#out+1]=t end
    for _,c in ipairs(w.children or {}) do walk(c) end end
  walk(UI.GetRoot());return table.concat(out,'\\n')
end
function __text(id)
  local w=require('urhox-libs/UI').FindById(id)
  return w and w.props and tostring(w.props.text or '') or ''
end
function __visible(id)
  local w=require('urhox-libs/UI').FindById(id)
  while w do if w.IsVisible and not w:IsVisible() then return false end;w=w.parent end
  return require('urhox-libs/UI').FindById(id)~=nil
end
function __harvest(n)
  local g=CarrotGame;local d=g.d;local z=d.s.zone;local got=0;local id=1
  while got<n and id<=d.zoneDefs[z].carrot_count do
    if d:state(z,id)==0 and d:pull(z,id,1e9) then got=got+1;d:pickup(z,id) end
    id=id+1
  end
  local sold=d:sell(false);return sold
end`
const R = `require('shim.records.records')`
const BANNED = /排行|榜|rank|leaderboard|名次/i
const results = []
const check = (ok, msg, detail = '') => { results.push([ok, msg]); console.log(ok ? 'PASS' : 'FAIL', msg, detail ? '— ' + detail : ''); if (!ok) process.exitCode = 1 }

export default async function (t) {
  const size = await t.page.evaluate(() => `${innerWidth}x${innerHeight}`)
  const scan = async label => {
    const list = String(await t.luaValue('return __texts()')).split('\n')
    const bad = list.filter(s => BANNED.test(s))
    check(bad.length === 0, `${label}：没有排行榜字样`, bad.length ? bad.join(' | ') : `${list.length} 条文字`)
  }
  // 等页面切换（机器忙时帧率低，固定等待不可靠）
  const pageIs = async (name, ms = 6000) => { try { await t.waitLua(`CarrotGame.views.page == '${name}'`, ms, 100); return true } catch { return false } }
  const until = async (cond, ms = 6000) => { try { await t.waitLua(cond, ms, 100); return true } catch { return false } }
  const inside = r => r && r.x >= -0.5 && r.y >= -0.5 && r.x + r.w <= t.page.viewport().width + 0.5 && r.y + r.h <= t.page.viewport().height + 0.5

  await t.open()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil', 60000)
  await t.wait(1500)
  await t.lua(SETUP)
  const supported = await t.luaValue('return CarrotGame.ads:supported()') === true
  check(await t.luaValue(`return ${R}.data.titles.first_visit ~= nil and ${R}.data.equipped == 'first_visit'`) === true, '首次进入获得并佩戴「初来乍到」')

  // ---------------- 主页
  await t.luaValue(`__fresh('boom');CarrotGame.views:open('main');return true`)
  await t.wait(700)
  await t.shot(`${size}-01-home`)
  check(await t.luaValue(`return __text('open_records')`) === '战绩', '主页标题栏“战绩”按钮（原排行榜位置）')
  check(await t.luaValue(`return __visible('home-title-chip') and __text('home-title-name')`) === '「初来乍到」', '主页标题下方显示佩戴的称号')
  const panel = await t.rectOf('=CarrotGame.views.root')
  const chip = await t.rectOf('home-title-chip'), start = await t.rectOf('start_game')
  check(inside(chip) && inside(start), '称号标签与“开始游戏”都在屏幕内', JSON.stringify({ chip, start }))
  check(!/获得称号/.test(String(await t.luaValue('return CarrotGame.views.toastTime>0 and CarrotGame.views.toastText or ""'))), '主页不弹称号提示（不挡按钮，进田间再弹）')
  await scan('主页')

  // ---------------- 战绩页（真实点按）
  await t.tapId('open_records')
  check(await pageIs('records'), '点“战绩”打开战绩页'); await t.wait(400)
  await t.shot(`${size}-02-records-new`)
  check(await t.luaValue(`return __visible('records-mode-classic') and __visible('records-mode-boom') and __visible('records-totals')`) === true, '我的成绩：经典 / 爆爽 / 累计三块')
  await scan('战绩页')
  await t.tapId('close_panel')
  check(await pageIs('main'), '× 回到主页')

  // ---------------- 玩一会儿：爆爽模式拔 120 根并出售（原版 Domain 规则）
  await t.luaValue(`CarrotGame:startPlay();return true`); await t.wait(500)
  const sold = await t.luaValue('return __harvest(120)')
  await t.wait(1500)
  await t.shot(`${size}-03-hud-toast`)
  const toast = await t.luaValue('return CarrotGame.views.toastText or ""')
  check(/获得称号/.test(toast), 'HUD（田间）弹出获得称号提示', toast)
  check(sold > 0 && await t.luaValue(`return ${R}.data.totals.sold`) >= sold, `出售 ${sold} 根计入累计`)
  check(await t.luaValue(`return __visible('hud_records') and __text('hud_records')`) === '战绩', 'HUD 顶栏“战绩”按钮')
  check(await t.luaValue(`return __visible('hud_rewards')`) === supported, supported ? 'HUD 顶栏“福利”按钮（支持激励视频）' : '不支持激励视频时 HUD 不显示“福利”')
  const hud = []
  for (const id of ['hud_records', 'hud_rewards', 'open_upgrade']) { const r = await t.rectOf(id); if (r && await t.luaValue(`return __visible('${id}')`)) hud.push({ id, ...r }) }
  const overlap = hud.some((a, i) => hud.some((b, j) => j > i && a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h))
  check(!overlap && hud.every(inside), 'HUD 顶栏按钮不重叠、在屏幕内', JSON.stringify(hud.map(h => [h.id, Math.round(h.x), Math.round(h.w)])))
  await scan('HUD')

  // ---------------- 暂停菜单
  await t.luaValue(`CarrotGame.views:open('pause');return true`); await pageIs('pause'); await t.wait(500)
  await t.shot(`${size}-04-pause`)
  check(!/获得称号/.test(String(await t.luaValue('return CarrotGame.views.toastTime>0 and CarrotGame.views.toastText or ""'))), '离开田间后称号提示收起，不挡暂停菜单')
  const pauseIds = String(await t.luaValue(`local out={};local function walk(w) if w.id and tostring(w.id):match('^pause_') then out[#out+1]=w.id end
    for _,c in ipairs(w.children or {}) do walk(c) end end;walk(CarrotGame.views.root);return table.concat(out,',')`))
  check(pauseIds.includes('pause_records'), '暂停菜单有“战绩”', pauseIds)
  await scan('暂停菜单')
  await t.tapId('pause_records')
  check(await pageIs('records'), '暂停菜单 → 战绩页'); await t.wait(400)
  await t.shot(`${size}-05-records-after`)

  // ---------------- 称号墙
  await t.tapId('records-tab-wall'); await until(`CarrotGame.views.recordsTab == 'wall' and require('urhox-libs/UI').FindById('title-cat-all') ~= nil`); await t.wait(400)
  await t.shot(`${size}-06-wall`)
  check(await t.luaValue(`local n=0;for _,x in ipairs(${R}.Titles.list) do if require('urhox-libs/UI').FindById('title-card-'..x.id) then n=n+1 end end;return n`) === 61, '称号墙 61 张卡片')
  await scan('称号墙')
  await t.tapId('title-cat-fields'); await until(`CarrotGame.views.recordsCat == 'fields'`); await t.wait(400)
  await t.tapId('title-card-field_1')
  check(await until(`CarrotGame.views.recordsSelected == 'field_1'`), '真实点按卡片选中「天光田主」'); await t.wait(200)
  await t.shot(`${size}-07-wall-select`)
  await t.tapId('title-equip')
  check(await until(`${R}.data.equipped == 'field_1'`), '点“佩戴”换成「天光田主」'); await t.wait(300)
  await t.shot(`${size}-08-wall-equipped`)
  await t.tapId('title-cat-hidden'); await until(`CarrotGame.views.recordsCat == 'hidden'`); await t.wait(400)
  await t.shot(`${size}-09-wall-hidden`)
  await t.tapId('close_panel')
  check(await pageIs('pause'), '× 回到暂停菜单')

  // ---------------- 刷新后仍在
  await t.luaValue('CarrotGame:save();return true')
  await t.wait(200)
  await t.reload()
  await t.waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil', 60000)
  await t.wait(1500)
  await t.lua(SETUP)
  const after = JSON.parse(await t.luaValue(`local R=${R};return cjson.encode({sold=R.data.totals.sold,equipped=R.data.equipped,n=R.ownedCount()})`))
  check(after.sold >= sold && after.equipped === 'field_1' && after.n > 3, '刷新后战绩、称号、佩戴都在', JSON.stringify(after))
  await t.luaValue(`CarrotGame.views:open('main');return true`); await pageIs('main'); await t.wait(400)
  check(await t.luaValue(`return __text('home-title-name')`) === '「天光田主」', '主页显示新佩戴的称号')
  await t.shot(`${size}-10-home-equipped`)

  // ---------------- 模拟老玩家存档：改战绩数据后用真实判定重新评估
  await t.luaValue(`local R=${R};local d=R.data;local T=d.totals
    T.sold=86420;T.coins=31250;T.pulls=91200;T.handPulls=1460;T.longPulls=21900;T.shortPulls=27400;T.living=14;T.explosions=23
    T.keys=6;T.jumps=820;T.travels=26;T.autoBox=35;T.playSec=4*3600+1560
    d.modes.boom.best=52310;d.modes.boom.sold=52310;d.modes.classic.best=34110;d.modes.classic.sold=34110
    d.modes.classic.snap={sold=34110,fields=4,tools=4,capacity=1800,coins=2140,zone='矿口田'}
    d.modes.boom.snap={sold=52310,fields=5,tools=5,capacity=6000,coins=8800,zone='石环田'}
    for i=1,5 do d.fields.boom['f'..i]=true end;for i=1,4 do d.fields.classic['f'..i]=true end
    d.flags.played_classic=true;d.flags.tool_fork=true;d.flags.tool_vacuum=true;d.flags.tool_robot=true;d.flags.tool_launcher=true
    d.flags.vision=true;d.flags.doubleJump=true;d.flags.fieldClear=true;d.flags.bigSpend=true;d.flags.refund=true;d.flags.earlyBird=true
    d.dayCount=9;R.changed();R.evaluate();R.toasts={};return true`)
  await t.luaValue(`CarrotGame.views.recordsTab='mine';CarrotGame.views:open('main');return true`); await pageIs('main'); await t.wait(300)
  await t.tapId('open_records'); await pageIs('records'); await t.wait(500)
  await t.shot(`${size}-11-records-veteran`)
  await t.tapId('records-tab-wall'); await until(`require('urhox-libs/UI').FindById('title-cat-all') ~= nil`); await t.wait(300)
  await t.tapId('title-cat-all'); await until(`CarrotGame.views.recordsCat == 'all'`); await t.wait(400)
  await t.shot(`${size}-12-wall-veteran`)
  const owned = await t.luaValue(`return ${R}.ownedCount()`)
  check(owned >= 30, '老玩家存档能解锁大部分称号', String(owned))
  const layout = await t.lua(`local w=require('urhox-libs/UI').FindById('records-wall');local l=w and w:GetAbsoluteLayout();return l and l.h or -1`)
  console.log('wall scroll height:', JSON.stringify(layout.values))

  const ok = results.every(r => r[0])
  console.log(`RECORDS SUMMARY [${size}${supported ? '' : ' 无广告'}] ${ok ? 'ALL PASS' : 'HAS FAILURES'} (${results.filter(r => r[0]).length}/${results.length})`)
}
