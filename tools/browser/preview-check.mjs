// 驱动 `233 preview` 页面做安全区目测：按参考机型切视口，每个尺寸截主页 / HUD / 开局补给 / 暂停 / 升级 / 福利 / 设置 / 战绩 / 称号墙，
// 并读 window.__233PreviewReport（DOM 线索；游戏 UI 在 Canvas 里，要看截图里橙色检查带有没有压到按钮和文字）。
// 先运行：./.233-agent/233 preview build/233/<zip> --orientation landscape --port 18210
//   node tools/browser/preview-check.mjs [--url http://127.0.0.1:18210/?orientation=landscape] [--out .cache/browser/preview]
//        [--profiles compact,redmi-9a,redmi-note-13,iphone-14-pro]
// 广告 SDK 换成本地 Mock（同 run.mjs，只在本工具里），让广告入口按“支持”显示。
import { mkdir, rm } from 'node:fs/promises'
import { join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import puppeteer from 'puppeteer-core'

const root = fileURLToPath(new URL('../../', import.meta.url))
const args = process.argv.slice(2)
const opt = (name, def) => { const i = args.indexOf('--' + name); return i >= 0 ? args[i + 1] : def }
const url = opt('url', 'http://127.0.0.1:18210/?orientation=landscape')
const outDir = resolve(root, opt('out', '.cache/browser/preview'))
const profiles = opt('profiles', 'compact,redmi-9a,redmi-note-13,iphone-14-pro').split(',')
const MOCK_SDK = `window.MetaH5Ad={isAdSupport:function(t,cb){setTimeout(function(){cb({code:0,data:1})},30)},
  showAd:function(t,cb){setTimeout(function(){cb({code:0,adType:1,data:{status:1}})},300)}};`

await mkdir(outDir, { recursive: true })
const profileDir = join(outDir, 'profile-' + process.pid)
const browser = await puppeteer.launch({
  executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  headless: true, userDataDir: profileDir,
  args: ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist', '--autoplay-policy=no-user-gesture-required'],
  defaultViewport: { width: 1500, height: 1000, deviceScaleFactor: 1 },
})
const page = await browser.newPage()
await page.setRequestInterception(true)
page.on('request', r => {
  const u = r.url()
  if (u.includes('cdn.233xyx.com/h5ad/metah5ad')) return r.respond({ status: 200, contentType: 'text/javascript', body: MOCK_SDK })
  if (!u.startsWith('http://127.0.0.1:') && !u.startsWith('data:') && !u.startsWith('blob:')) return r.abort()
  r.continue()
})
const errors = []
page.on('pageerror', e => errors.push(e.message))
const wait = ms => new Promise(r => setTimeout(r, ms))

const gameFrame = async () => (await page.$('#game')).contentFrame()
const lua = async code => (await gameFrame()).evaluate(c => {
  const cc = window.cc, scene = cc && cc.director && cc.director.getScene()
  const boot = scene && scene.getComponentInChildren('RadishGame')
  const vm = boot && boot.engine && boot.engine.vm
  if (!vm) return { error: 'vm not ready' }
  try { return { values: vm.doString(c, '=preview') } } catch (e) { return { error: String(e && e.message || e) } }
}, code).catch(e => ({ error: String(e.message) }))
const waitLua = async (cond, timeout = 60000) => {
  const t0 = Date.now()
  for (;;) {
    const r = await lua(`return (${cond}) and true or false`)
    if (!r.error && r.values[0] === true) return
    if (Date.now() - t0 > timeout) throw new Error('timeout: ' + cond + (r.error ? ' ' + r.error : ''))
    await wait(300)
  }
}
const shot = async name => { const d = await page.$('#device'); await d.screenshot({ path: join(outDir, name + '.png') }) }
const report = async () => {
  await page.click('#check'); await wait(400)
  const r = await page.evaluate(() => window.__233PreviewReport)
  return r ? { viewport: r.viewport, safeArea: r.safeArea, unsafeControls: r.unsafeControls.length, unsafeTexts: r.unsafeTexts.length, overflow: r.horizontalOverflow ?? r.overflow } : null
}

await page.goto(url, { waitUntil: 'load' })
const SCENES = [
  ['main', `CarrotGame.views:open('main')`],
  ['hud', `local g=CarrotGame;local D=require('Game/Domain')
    if not g.started then g.profile.data.tutorialDone=true;g:installDomain(D.afterTutorial('boom'),'new');g.started=true end
    g.views:open('hud')`],
  ['supply', `CarrotGame.views:open('start_supply')`], // 开局三步补给（runtime/shared/scripts/Game/StartSupply.lua）
  ['pause', `CarrotGame.views:open('pause')`],
  ['upgrade', `CarrotGame.views:open('upgrade')`],
  ['rewards', `CarrotGame.views:open('rewards')`],
  ['settings', `CarrotGame.views:open('settings')`],
  ['records', `CarrotGame.views.recordsTab='mine';CarrotGame.views:open('records')`],
  ['wall', `CarrotGame.views.recordsTab='wall';CarrotGame.views:open('records')`],
]
for (const p of profiles) {
  await page.select('#profile', p)
  await wait(300)
  await page.click('#reload')
  await wait(1500)
  await waitLua('CarrotGame ~= nil and CarrotGame.views ~= nil and CarrotGame.views.page == "main"', 90000)
  await wait(1500)
  for (const [name, code] of SCENES) {
    const r = await lua(code)
    if (r.error) console.log('lua error', p, name, r.error)
    await wait(name === 'hud' ? 2500 : 900)
    await shot(`${p}-${name}`)
  }
  console.log(p, JSON.stringify(await report()))
}
if (errors.length) console.log('page errors:', errors.slice(0, 5))
await browser.close()
await rm(profileDir, { recursive: true, force: true })
console.log('shots in', outDir)
