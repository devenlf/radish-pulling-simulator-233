// 在浏览器里跑原版的引擎内验收脚本（radish-pulling-simulator/scripts/Tests/*_acceptance.lua 等）。
// 做法：复制 build/web-mobile 到 .cache/web-test，每个脚本用 PACK_ENTRY 打一个测试专用 lua-pack（含 Tests/、
// 入口换成该脚本），再用 run.mjs 打开，收集 Lua 输出里的 *_PASS 标记与报错。正式包不受影响。
//
//   node tools/browser/acceptance.mjs [名字…]  [--gpu] [--size 844x390@3]   （默认跑下方 DEFAULT 列表；先 npm run build）
import { spawnSync } from 'node:child_process'
import { cp, rm, readFile } from 'node:fs/promises'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = fileURLToPath(new URL('../../', import.meta.url))
const args = process.argv.slice(2)
const gpu = args.includes('--gpu')
const sizeAt = args.indexOf('--size'), size = sizeAt >= 0 ? args[sizeAt + 1] : ''
const names = args.filter((a, i) => !a.startsWith('--') && (sizeAt < 0 || i !== sizeAt + 1)) // 不带 --size 时第一个名字不能被当成尺寸值吞掉
// dbg_acceptance = acceptance.lua 的确定化包装；v_* = 依赖 Maker 验证器全局 V 的脚本（见 tools/browser/lua/）。
// supplies_rules 由 supplies_acceptance 调用。不跑：monitoring_acceptance（GameAlgo 上报，233 版关闭）、*_visual / reward_preview_* / PublishingCapture（截图夹具）、performance。
const DEFAULT = [
  'dbg_acceptance', 'mobile_acceptance', 'tutorial_acceptance', 'interaction_acceptance', 'harvest_feel_acceptance',
  'v_living_acceptance', 'supplies_acceptance', 'progression_acceptance', 'classic_rewards_acceptance',
  'coin_rewards_acceptance', 'tutorial_rewards_acceptance', 'v_gate_guide_acceptance', 'v_player_feedback_acceptance', 'v_feedback_fixes',
]
const list = names.length ? names : DEFAULT
const web = join(root, '.cache/web-test')
await rm(web, { recursive: true, force: true })
await cp(join(root, 'build/web-mobile'), web, { recursive: true })

const results = []
for (const name of list) {
  const pack = spawnSync(process.execPath, [join(root, 'tools/pack-lua.mjs'), join(web, 'gamedata/lua-pack.json')],
    { cwd: root, env: { ...process.env, PACK_ENTRY: 'Tests/' + name }, encoding: 'utf8' })
  if (pack.status !== 0) { results.push([name, 'PACK FAILED', pack.stderr.trim()]); continue }
  const run = spawnSync(process.execPath, [join(root, 'tools/browser/run.mjs'), join(root, 'tools/browser/scenarios/acceptance-wait.mjs'),
    '--dir', '.cache/web-test', '--port', '18230', '--out', '.cache/browser/acceptance', ...(gpu ? ['--gpu'] : []), ...(size ? ['--size', size] : [])],
  { cwd: root, env: { ...process.env, ACC_NAME: name }, encoding: 'utf8', timeout: 240000 })
  const out = (run.stdout || '') + (run.stderr || '')
  const verdict = /^VERDICT (\S+)/m.exec(out)?.[1] ?? (run.error ? 'TIMEOUT' : 'NO-VERDICT')
  const detail = out.split('\n').filter(l => /PASS|FAIL|DBG|FINISH|COMPLETE|ERROR|error|assert|VERDICT/.test(l) && !/^\s+at /.test(l)).slice(0, 40).join('\n')
  results.push([name, verdict, detail])
  console.log(`\n===== ${name}: ${verdict}\n${detail}`)
}
console.log('\n===== SUMMARY')
for (const [name, verdict] of results) console.log(`${verdict.padEnd(10)} ${name}`)
let baseline = ''
try { baseline = await readFile(join(root, 'docs/port/acceptance-baseline.md'), 'utf8') } catch {}
if (baseline) console.log('\n(对照 docs/port/acceptance-baseline.md)')
