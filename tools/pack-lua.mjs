// 把运行需要的 Lua 源码打成一个 JSON（路径 → 源码），构建时放进 gamedata/。
// 模块根（与 tools/port/headless.lua 的查找顺序一致）：
//   scripts/   原版 radish-pulling-simulator/scripts（不含 Tests/、Build/、sdk/：验收脚本、导出工具、GameAlgo 上报 SDK）
//   overrides/ runtime/overrides（覆盖 vendor 里不能用的模块）
//   patches    runtime/lua-patches/*.mjs（对 scripts/ 的少量文本补丁，见文件内说明）
//   shared     runtime/shared/（233 版与 TapTap 版共用：scripts/ 下的新脚本 + patches.mjs，在 233 补丁之后应用；
//              TapTap 改版由 tools/taptap-export.mjs 生成）
//   vendor/    runtime/vendor 里可达的 urhox-libs、LuaScripts（UI 库整包，主题等动态 require）
//   runtime/   runtime/shim
//
//   node tools/pack-lua.mjs [out=.cache/gamedata/lua-pack.json]
//
// 仅测试用：PACK_ENTRY=Tests/acceptance 时额外打进原版 scripts/Tests/，并把入口模块换成它
// （原版的引擎内验收脚本，由 tools/browser/acceptance.mjs 在浏览器里跑）。正式包不设这个变量。
import { createHash } from 'node:crypto'
import { mkdir, readdir, readFile, stat, writeFile } from 'node:fs/promises'
import { dirname, join, relative, sep } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const root = fileURLToPath(new URL('../', import.meta.url))
const origin = join(root, '../TapTap/原版')
const out = process.argv[2] ?? join(root, '.cache/gamedata/lua-pack.json')

async function walk(dir) {
  const res = []
  for (const name of await readdir(dir)) {
    const full = join(dir, name)
    const s = await stat(full)
    if (s.isDirectory()) res.push(...await walk(full))
    else if (name.endsWith('.lua')) res.push(full)
  }
  return res
}
const rel = (base, f) => relative(base, f).split(sep).join('/')

const files = new Map()
async function add(key, full) {
  files.set(key, await readFile(full, 'utf8'))
}

// scripts
const testEntry = process.env.PACK_ENTRY || ''
const skipScripts = testEntry ? /^(Build|sdk)\// : /^(Tests|Build|sdk)\//
for (const f of await walk(join(origin, 'scripts'))) {
  const r = rel(join(origin, 'scripts'), f)
  if (!skipScripts.test(r)) await add('scripts/' + r, f)
}
// patches：233 平台规则需要的少量原版脚本改动（原版目录只读）。每条“原文 → 替换”必须
// 在目标文件里恰好出现一次，原版改动后对不上就中止打包，避免补丁悄悄失效。
// 写法：[原文, 替换]；{ from, through, replace }（from 起到 through 止整段替换，两端各恰好一次）；
// { file, remove: true }（该脚本不打包）。
let patchEdits = 0
const countOf = (src, s) => src.split(s).length - 1
// 共用新脚本（原版里不能已有同名文件）
for (const f of await walk(join(root, 'runtime/shared/scripts'))) {
  const key = 'scripts/' + rel(join(root, 'runtime/shared/scripts'), f)
  if (files.has(key)) throw new Error(`runtime/shared: 原版已有 ${key}`)
  await add(key, f)
}
const patchFiles = (await readdir(join(root, 'runtime/lua-patches'))).filter(n => n.endsWith('.mjs')).sort()
  .map(n => ['lua-patches/' + n, join(root, 'runtime/lua-patches', n)])
patchFiles.push(['shared/patches.mjs', join(root, 'runtime/shared/patches.mjs')])
for (const [name, path] of patchFiles) {
  const { default: patches } = await import(pathToFileURL(path).href)
  for (const { file, edits, remove } of patches) {
    const key = 'scripts/' + file
    let src = files.get(key)
    if (src === undefined) throw new Error(`${name}: 找不到 ${key}`)
    if (remove) { files.delete(key); patchEdits++; continue }
    for (const edit of edits) {
      if (Array.isArray(edit)) {
        const [find, replace] = edit
        const n = countOf(src, find)
        if (n !== 1) throw new Error(`${name}: ${key} 里原文出现 ${n} 次（应为 1 次）：${JSON.stringify(find.slice(0, 80))}`)
        src = src.replace(find, () => replace)
      } else {
        const { from, through, replace } = edit
        for (const s of [from, through]) {
          const n = countOf(src, s)
          if (n !== 1) throw new Error(`${name}: ${key} 里区段端点出现 ${n} 次（应为 1 次）：${JSON.stringify(s.slice(0, 80))}`)
        }
        const i = src.indexOf(from), j = src.indexOf(through)
        if (j < i) throw new Error(`${name}: ${key} 区段终点在起点之前：${JSON.stringify(from.slice(0, 60))}`)
        src = src.slice(0, i) + replace + src.slice(j + through.length)
      }
      patchEdits++
    }
    files.set(key, src)
  }
}
// overrides
for (const f of await walk(join(root, 'runtime/overrides'))) await add('overrides/' + rel(join(root, 'runtime/overrides'), f), f)
// vendor：可达清单 + UI 库整包（不含检查器与示例）
const reach = JSON.parse(await readFile(join(root, 'docs/port/lua-reach.json'), 'utf8')).files
const vendor = join(root, 'runtime/vendor')
for (const r of reach) if (!r.startsWith('scripts/')) await add('vendor/' + r, join(vendor, r))
for (const f of await walk(join(vendor, 'urhox-libs/UI'))) {
  const r = rel(vendor, f)
  if (!r.includes('/UIInspector/') && !r.includes('/Examples/')) await add('vendor/' + r, f)
}
// shim
for (const f of await walk(join(root, 'runtime/shim'))) await add('runtime/' + rel(join(root, 'runtime'), f), f)
if (testEntry) {
  // 测试包自带的诊断/包装脚本（tools/browser/lua/*.lua → scripts/Tests/）
  for (const f of await walk(join(root, 'tools/browser/lua'))) await add('scripts/Tests/' + rel(join(root, 'tools/browser/lua'), f), f)
  const key = 'runtime/shim/init.lua', find = '    mainModule = mainModule or "main"\n'
  const src = files.get(key)
  if (!src || src.split(find).length !== 2) throw new Error('PACK_ENTRY: 找不到 init.lua 的入口行')
  // Maker 跑验收时带 -validate 启动参数（main.lua 据此进入 testMode：内存存档、测试开关）
  const argsFind = 'GetArguments = function() return {} end'
  if (src.split(argsFind).length !== 2) throw new Error('PACK_ENTRY: 找不到 init.lua 的 GetArguments')
  files.set(key, src.replace(find, `    mainModule = ${JSON.stringify(testEntry)} -- PACK_ENTRY（仅测试包）\n`)
    .replace(argsFind, 'GetArguments = function() return { "-validate" } end -- PACK_ENTRY（仅测试包）'))
}

const sorted = Object.fromEntries([...files.entries()].sort(([a], [b]) => a.localeCompare(b)))
const json = JSON.stringify(sorted)
await mkdir(dirname(out), { recursive: true })
await writeFile(out, json)
const hash = createHash('sha256').update(json).digest('hex').slice(0, 12)
console.log(`lua-pack: ${files.size} files, ${patchEdits} patch edits, ${(json.length / 1024).toFixed(0)} KB, sha ${hash} → ${relative(root, out)}`)
