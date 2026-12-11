// 本地浏览器验收：静态服务 build/web-mobile（或 233 预览解包目录），用 puppeteer-core 驱动本机 Chrome，
// 模拟横屏手机（触摸）。233 广告 SDK 的 CDN 请求在网络层被拦截，换成本地 Mock（只存在于本工具，不进包）。
//
//   node tools/browser/run.mjs <scenario.mjs> [--port 18200] [--dir build/web-mobile] [--ad complete|cancel|fail|none]
//        [--size 844x390@3] [--profile <dir>] [--headful] [--out .cache/browser]
//
// 场景模块：export default async function (t) { ... }，t 提供 lua(code)、tap(x,y)、swipe、shot(name)、wait(ms)、
// waitLua(cond)、setAd(mode)、reload()、logs、page。
import { createServer } from 'node:http'
import { readFile, stat, mkdir, writeFile, rm } from 'node:fs/promises'
import { extname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import puppeteer from 'puppeteer-core'

const root = fileURLToPath(new URL('../../', import.meta.url))
const args = process.argv.slice(2)
const opt = (name, def) => { const i = args.indexOf('--' + name); return i >= 0 ? args[i + 1] : def }
const flag = name => args.includes('--' + name)
const scenarioPath = args.find(a => a.endsWith('.mjs'))
if (!scenarioPath) { console.error('usage: node tools/browser/run.mjs <scenario.mjs> [options]'); process.exit(2) }

const port = Number(opt('port', '18200'))
const dir = resolve(root, opt('dir', 'build/web-mobile'))
const outDir = resolve(root, opt('out', '.cache/browser'))
const [, cw, ch, cdpr] = /^(\d+)x(\d+)(?:@([\d.]+))?$/.exec(opt('size', '844x390@3')) || []
const viewport = { width: +cw, height: +ch, deviceScaleFactor: +(cdpr || 3), isMobile: true, hasTouch: true, isLandscape: true }
const CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'

const MIME = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css', '.json': 'application/json', '.png': 'image/png', '.jpg': 'image/jpeg', '.webp': 'image/webp',
  '.mp3': 'audio/mpeg', '.ttf': 'font/ttf', '.wasm': 'application/wasm', '.bin': 'application/octet-stream', '.txt': 'text/plain',
}

// ---- dev-only 233 MetaH5Ad mock (served in place of the CDN script) ---------------------------------
// 模式 window.__mockAdMode：complete（status 0 → 4 → 1）、cancel（0 → 1）、skip（0 → 2）、fail（code -1）、none（不支持）。
// window.__mockAdDelay：status 0 之后多久回结果（毫秒，默认 500；测“播放 40 秒后才回 completed”用 40000）。
const MOCK_SDK = `(function(){
  var log = function(m){ (window.__mockAdLog = window.__mockAdLog || []).push(m) }
  window.MetaH5Ad = {
    isAdSupport: function(type, cb){
      var mode = window.__mockAdMode || 'complete'
      setTimeout(function(){ cb({ code: 0, data: mode === 'none' ? 0 : 1 }) }, 30)
    },
    showAd: function(type, cb){
      var mode = window.__mockAdMode || 'complete', delay = window.__mockAdDelay || 500
      window.__mockAdShows = (window.__mockAdShows || 0) + 1
      log('show ' + mode + ' ' + delay)
      setTimeout(function(){ cb({ code: 0, adType: 1, data: { status: 0 } }) }, 80)
      setTimeout(function(){
        if (mode === 'complete') { cb({ code: 0, adType: 1, data: { status: 4 } }); setTimeout(function(){ cb({ code: 0, adType: 1, data: { status: 1 } }) }, 50) }
        else if (mode === 'cancel') cb({ code: 0, adType: 1, data: { status: 1 } })
        else if (mode === 'skip') cb({ code: 0, adType: 1, data: { status: 2 } })
        else cb({ code: -1, adType: 1, data: { status: -1 } })
      }, delay)
    }
  }
})();`

const server = createServer(async (req, res) => {
  try {
    const url = new URL(req.url, 'http://x')
    let p = decodeURIComponent(url.pathname)
    if (p.endsWith('/')) p += 'index.html'
    const file = join(dir, p)
    if (!file.startsWith(dir)) { res.writeHead(403); res.end(); return }
    const st = await stat(file)
    if (!st.isFile()) throw new Error('not a file')
    const body = await readFile(file)
    res.writeHead(200, { 'content-type': MIME[extname(file).toLowerCase()] || 'application/octet-stream', 'cache-control': 'no-store' })
    res.end(body)
  } catch {
    // 读完文件再写响应头；请求中途被取消时不要再写第二次头
    if (!res.headersSent) { res.writeHead(404); res.end('not found') } else res.destroy()
  }
})
await new Promise(r => server.listen(port, '127.0.0.1', r))

await mkdir(outDir, { recursive: true })
const tempProfile = !opt('profile', '')
const profile = opt('profile', join(outDir, 'profile-' + process.pid))
// --gpu：用本机 GPU（ANGLE Metal）量帧率；默认 SwiftShader 软件渲染，只看对错不看帧率
const gl = flag('gpu') ? ['--use-angle=metal', '--enable-gpu', '--ignore-gpu-blocklist'] : ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist']
const browser = await puppeteer.launch({
  executablePath: CHROME,
  headless: !flag('headful'),
  userDataDir: profile,
  args: ['--autoplay-policy=no-user-gesture-required', ...gl, `--window-size=${viewport.width},${viewport.height + 120}`],
  defaultViewport: viewport,
})
const page = await browser.newPage()
await page.setUserAgent('Mozilla/5.0 (Linux; Android 12; Pixel 6) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/80.0.3987.162 Mobile Safari/537.36')
await page.emulateMediaFeatures([{ name: 'prefers-reduced-motion', value: 'no-preference' }])
let adMode = opt('ad', 'complete')
await page.evaluateOnNewDocument(mode => { window.__mockAdMode = mode }, adMode)
// ---- 仅测试用：233 内购 SDK（window.H5MetaApi）Mock，不进发布包。window.__mockPay = 0 成功 / 8 失败 / 10 取消（默认 0）；
//      window.__mockUid 换账号；--no-iap 不拦截（SDK 加载失败 → “当前环境暂不支持购买”）
const MOCK_IAP = `window.H5MetaApi = {
  init: function(appKey, cpId){ window.__mockIapInit = [appKey, cpId]; return Promise.resolve({ code: 0 }) },
  login: function(){ return Promise.resolve({ uid: window.__mockUid || 'mock-uid-1' }) },
  pay: function(info){
    window.__mockPays = (window.__mockPays || []).concat([info])
    var code = typeof window.__mockPay === 'number' ? window.__mockPay : 0
    return new Promise(function(r){ setTimeout(function(){ r({ code: code }) }, 300) })
  }
};`
const IAP_URL = '233leyuan.com/common/h5API/mta-h5-api.js'
const noIap = process.argv.includes('--no-iap')
const external = []
await page.setRequestInterception(true)
page.on('request', r => {
  const u = r.url()
  if (u.includes('cdn.233xyx.com/h5ad/metah5ad')) return r.respond({ status: 200, contentType: 'text/javascript', body: MOCK_SDK })
  if (u.includes(IAP_URL) && !noIap) return r.respond({ status: 200, contentType: 'text/javascript', headers: { 'Access-Control-Allow-Origin': '*' }, body: MOCK_IAP })
  if (!u.startsWith(`http://127.0.0.1:${port}/`) && !u.startsWith('data:') && !u.startsWith('blob:')) {
    external.push(u)
    return r.abort()
  }
  r.continue()
})
const logs = []
page.on('console', m => { const s = `[${m.type()}] ${m.text()}`; logs.push(s); if (flag('verbose')) console.log(s) })
page.on('response', r => { if (r.status() >= 400) logs.push(`[http ${r.status()}] ${r.url()}`) })
page.on('pageerror', e => { const s = `[pageerror] ${e.message}`; logs.push(s); console.log(s) })

const t = {
  page, logs, external, viewport, outDir,
  async open(query = '') { await page.goto(`http://127.0.0.1:${port}/index.html${query}`, { waitUntil: 'load' }) },
  async reload() { await page.reload({ waitUntil: 'load' }) },
  wait: ms => new Promise(r => setTimeout(r, ms)),
  async lua(code) {
    return page.evaluate(c => {
      const cc = window.cc
      const scene = cc && cc.director && cc.director.getScene()
      const boot = scene && scene.getComponentInChildren('RadishGame')
      const vm = boot && boot.engine && boot.engine.vm
      if (!vm) return { error: 'vm not ready' }
      try { return { values: vm.doString(c, '=browser') } } catch (e) { return { error: String(e && e.message || e) } }
    }, code)
  },
  async luaValue(code) {
    const r = await t.lua(code)
    if (r.error) throw new Error(`lua: ${r.error}\n${code}`)
    return r.values[0]
  },
  async waitLua(cond, timeout = 30000, step = 250) {
    const t0 = Date.now()
    for (;;) {
      const r = await t.lua(`return (${cond}) and true or false`)
      if (!r.error && r.values[0] === true) return true
      if (Date.now() - t0 > timeout) throw new Error(`timeout waiting for ${cond}${r.error ? ' (' + r.error + ')' : ''}`)
      await t.wait(step)
    }
  },
  async tap(x, y, hold = 60) {
    await page.touchscreen.touchStart(x, y)
    await t.wait(hold)
    await page.touchscreen.touchEnd()
  },
  async swipe(x0, y0, x1, y1, ms = 300, steps = 10) {
    await page.touchscreen.touchStart(x0, y0)
    for (let i = 1; i <= steps; i++) { await t.wait(ms / steps); await page.touchscreen.touchMove(x0 + (x1 - x0) * i / steps, y0 + (y1 - y0) * i / steps) }
    await page.touchscreen.touchEnd()
  },
  /** 原版 UI 控件（urhox UI id）在屏幕上的 CSS 矩形；找不到返回 null */
  // id：控件 id；或以 "=" 开头的 Lua 表达式（如 "=CarrotGame.views.joystick"）
  async rectOf(id) {
    const find = id.startsWith('=') ? id.slice(1) : `UI.FindById(${JSON.stringify(id)})`
    const r = await t.lua(`local UI=require('urhox-libs/UI'); local w=${find}
      if not w then return nil end
      local l=w:GetAbsoluteLayoutForHitTest(); return l.x,l.y,l.w,l.h,UI.GetScale(),graphics.width`)
    if (r.error || r.values[0] == null) return null
    const [x, y, w, h, scale, gw] = r.values
    const k = scale * (await page.evaluate(() => window.innerWidth)) / gw
    return { x: x * k, y: y * k, w: w * k, h: h * k }
  },
  async tapId(id, hold = 60) {
    const r = await t.rectOf(id)
    if (!r) throw new Error(`widget not found: ${id}`)
    await t.tap(r.x + r.w / 2, r.y + r.h / 2, hold)
    return r
  },
  async shot(name) {
    const file = join(outDir, name.endsWith('.png') ? name : name + '.png')
    await page.screenshot({ path: file })
    return file
  },
  async setAd(mode) { adMode = mode; await page.evaluate(m => { window.__mockAdMode = m }, mode) },
  async setAdDelay(ms) { await page.evaluate(v => { window.__mockAdDelay = v }, ms) },
  async adShows() { return page.evaluate(() => window.__mockAdShows || 0) },
}

let failed = false
try {
  const mod = await import(pathToFileURL(resolve(process.cwd(), scenarioPath)).href)
  await mod.default(t)
} catch (e) {
  failed = true
  console.error('SCENARIO FAILED:', e && e.stack || e)
  try { await t.shot('failure') } catch {}
}
await writeFile(join(outDir, 'console.log'), logs.join('\n'))
if (external.length) console.log(`blocked external requests (${external.length}):\n  ` + [...new Set(external)].join('\n  '))
await browser.close()
server.close()
if (tempProfile) await rm(profile, { recursive: true, force: true })
process.exit(failed ? 1 : (process.exitCode || 0))
