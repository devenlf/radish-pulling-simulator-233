// 把一个目录里的截图拼成几张总览图（每张 cols×rows 格，带文件名），方便一次看完界面巡游。
//   node tools/browser/contact-sheet.mjs <截图目录> [--cols 2] [--rows 3] [--width 1600] [--match 前缀,前缀]
// 输出：<截图目录>/sheet-01.png …
import { readdir, readFile, writeFile } from 'node:fs/promises'
import { join, resolve } from 'node:path'
import puppeteer from 'puppeteer-core'

const args = process.argv.slice(2)
const opt = (n, d) => { const i = args.indexOf('--' + n); return i >= 0 ? args[i + 1] : d }
const dir = resolve(args[0] || '.')
const cols = +opt('cols', 2), rows = +opt('rows', 3), width = +opt('width', 1600)
const match = (opt('match', '') || '').split(',').filter(Boolean)
const files = (await readdir(dir)).filter(f => f.endsWith('.png') && !f.startsWith('sheet-') && f !== 'failure.png')
  .filter(f => match.length === 0 || match.some(m => f.startsWith(m))).sort()
const browser = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true })
const page = await browser.newPage()
const per = cols * rows, cell = Math.floor(width / cols)
const out = []
for (let s = 0; s * per < files.length; s++) {
  const batch = files.slice(s * per, s * per + per)
  const imgs = await Promise.all(batch.map(async f => `data:image/png;base64,${(await readFile(join(dir, f))).toString('base64')}`))
  const html = `<html><body style="margin:0;background:#222;font:14px sans-serif;color:#fff">
    <div style="display:grid;grid-template-columns:repeat(${cols},${cell}px)">
    ${batch.map((f, i) => `<div style="padding:4px"><div>${f}</div><img src="${imgs[i]}" style="width:${cell - 8}px;display:block"></div>`).join('')}
    </div></body></html>`
  await page.setViewport({ width, height: 400, deviceScaleFactor: 1 })
  await page.setContent(html, { waitUntil: 'load' })
  const file = join(dir, `sheet-${String(s + 1).padStart(2, '0')}.png`)
  await page.screenshot({ path: file, fullPage: true })
  out.push(file)
}
await browser.close()
console.log(out.join('\n'))
