// 把 233 版与 TapTap 版共用的改动（runtime/shared/）应用到 TapTap Maker 工程（Maker 云端工程的本地克隆）。
//
//   node tools/taptap-export.mjs <Maker 工程目录> [--dry-run]
//
// 做的事：
//   - runtime/shared/patches.mjs + runtime/shared/taptap-only.mjs 里的“原文 → 替换”应用到 <工程>/scripts/；
//     每条原文必须恰好出现一次；替换后的文本已在文件里则视为已应用、跳过（可重复执行）。
//   - runtime/shared/scripts/ 下的新脚本复制到 <工程>/scripts/（新脚本的 .meta 由 Maker 的 generate_resource_meta 生成）。
//   - runtime/shared/assets/ 下的新资源（榴弹器音效等）原样复制到 <工程>/assets/（同样要生成 .meta）。
// 任何一条对不上就整体中止，不写任何文件。
import { mkdir, readdir, readFile, stat, writeFile } from 'node:fs/promises'
import { dirname, join, relative, resolve, sep } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const root = fileURLToPath(new URL('../', import.meta.url))
const args = process.argv.slice(2)
const dry = args.includes('--dry-run')
const targetArg = args.find(a => !a.startsWith('--'))
if (!targetArg) { console.error('用法：node tools/taptap-export.mjs <Maker 工程目录> [--dry-run]'); process.exit(2) }
const target = resolve(targetArg)
const scripts = join(target, 'scripts')
if (!(await stat(scripts).catch(() => null))?.isDirectory()) throw new Error(`不是 Maker 工程：${scripts} 不存在`)

const count = (src, s) => src.split(s).length - 1
const files = new Map()
const report = []
async function load(file) {
  if (!files.has(file)) files.set(file, await readFile(join(scripts, file), 'utf8'))
  return files.get(file)
}
for (const name of ['patches.mjs', 'taptap-only.mjs']) {
  const { default: patches } = await import(pathToFileURL(join(root, 'runtime/shared', name)).href)
  for (const { file, edits } of patches) {
    let src = await load(file)
    for (const edit of edits) {
      if (!Array.isArray(edit)) throw new Error(`${name}: ${file} 只支持 [原文, 替换] 写法`)
      const [find, replace] = edit
      if (count(src, replace) === 1) { report.push(`skip  ${file}（已应用）：${JSON.stringify(find.slice(0, 50))}`); continue }
      const n = count(src, find)
      if (n !== 1) throw new Error(`${name}: ${file} 里原文出现 ${n} 次（应为 1 次）：${JSON.stringify(find.slice(0, 80))}`)
      src = src.replace(find, () => replace)
      report.push(`edit  ${file}：${JSON.stringify(find.slice(0, 50))}`)
    }
    files.set(file, src)
  }
}
async function walk(dir) {
  const out = []
  for (const n of await readdir(dir)) {
    const full = join(dir, n)
    if ((await stat(full)).isDirectory()) out.push(...await walk(full))
    else if (n.endsWith('.lua')) out.push(full)
  }
  return out
}
const shared = join(root, 'runtime/shared/scripts')
const copies = []
for (const f of await walk(shared)) {
  const rel = relative(shared, f).split(sep).join('/')
  const src = await readFile(f, 'utf8')
  const old = await readFile(join(scripts, rel), 'utf8').catch(() => null)
  copies.push([rel, src])
  report.push(`${old === null ? 'new ' : old === src ? 'same' : 'copy'}  ${rel}${old === null ? '（需要 generate_resource_meta 生成 .meta）' : ''}`)
}
// 共用资源（二进制原样复制）
async function walkAll(dir) {
  const out = []
  for (const n of await readdir(dir).catch(() => [])) {
    const full = join(dir, n)
    if ((await stat(full)).isDirectory()) out.push(...await walkAll(full))
    else if (!n.startsWith('.')) out.push(full)
  }
  return out
}
const sharedAssets = join(root, 'runtime/shared/assets')
const assetCopies = []
for (const f of await walkAll(sharedAssets)) {
  const rel = relative(sharedAssets, f).split(sep).join('/')
  const data = await readFile(f)
  const old = await readFile(join(target, 'assets', rel)).catch(() => null)
  assetCopies.push([rel, data])
  report.push(`${old === null ? 'new ' : old.equals(data) ? 'same' : 'copy'}  assets/${rel}${old === null ? '（需要 generate_resource_meta 生成 .meta）' : ''}`)
}
if (!dry) {
  for (const [rel, data] of assetCopies) {
    await mkdir(dirname(join(target, 'assets', rel)), { recursive: true })
    await writeFile(join(target, 'assets', rel), data)
  }
  for (const [file, src] of files) await writeFile(join(scripts, file), src)
  for (const [rel, src] of copies) {
    await mkdir(dirname(join(scripts, rel)), { recursive: true })
    await writeFile(join(scripts, rel), src)
  }
}
console.log(report.join('\n'))
console.log(dry ? '（--dry-run：未写入）' : `已写入 ${files.size} 个改动文件、${copies.length} 个共用脚本、${assetCopies.length} 个共用资源 → ${relative(process.cwd(), target) || target}`)
