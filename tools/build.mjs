// Build the 233 H5 package with Cocos Creator 3.8.8 (web-mobile), then patch index.html
// for 233 (reward-ad SDK, IAP SDK, Baidu Tongji, viewport-fit=cover) and transpile all JS to the 233 baseline
// (Android Chrome/WebView 80, iOS Safari 15).
//
//   npm run build                # web-mobile → build/web-mobile
//   COCOS_CREATOR=/path/to/CocosCreator npm run build
//   BAIDU_TONGJI_ID=<32 位统计代码 ID> npm run build   # 换百度统计站点；为空则不接百度统计
import { spawnSync } from 'node:child_process'
import { cp, mkdir, readdir, readFile, rm, stat, writeFile } from 'node:fs/promises'
import { existsSync } from 'node:fs'
import { join, relative, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { transform } from 'esbuild'
import { baiduBootstrap } from './analytics-bootstrap.mjs'

const TITLE = '拔萝卜模拟器'
const root = fileURLToPath(new URL('../', import.meta.url))
const executable = process.env.COCOS_CREATOR ?? '/Applications/Cocos/Creator/3.8.8/CocosCreator.app/Contents/MacOS/CocosCreator'
const sceneUuid = JSON.parse(await readFile(join(root, 'assets/scene/Main.scene.meta'), 'utf8')).uuid
const platform = 'web-mobile'
// 百度统计（assets/scripts/platform/Analytics.ts 的事件靠这里注入的引导脚本和 hm.js 发出去）
const BAIDU_TONGJI_ID = (process.env.BAIDU_TONGJI_ID ?? 'e3af27b5c841c05987daa30219d3dec0').trim() // 百度统计「baluobo.233leyuan.com」siteId 23756944
const BAIDU_TAG = BAIDU_TONGJI_ID ? `<script id="baidu-tongji-sdk">${baiduBootstrap(BAIDU_TONGJI_ID)}</script>` : ''
if (!BAIDU_TAG) console.warn('[build] 未设置 BAIDU_TONGJI_ID：这次构建不接百度统计')

async function listFiles(dir) {
  const out = []
  for (const name of await readdir(dir)) {
    const full = join(dir, name)
    if ((await stat(full)).isDirectory()) out.push(...await listFiles(full))
    else out.push(full)
  }
  return out
}

// 构建前：生成着色器映射、几何库、Lua 打包；资源管线产物（.cache/gamedata）缺失时先生成
function run(cmd, args) {
  const r = spawnSync(cmd, args, { cwd: root, stdio: 'inherit' })
  if (r.status !== 0) throw new Error(`${cmd} ${args.join(' ')} 失败（${r.status ?? r.signal}）`)
}
if (!existsSync(join(root, '.cache/gamedata/manifest.json'))) run('node', ['tools/assets/build-gamedata.mjs'])
run('node', ['tools/port/gen-shader-map.mjs'])
run('node', ['tools/geo/build.mjs'])
run('node', ['tools/pack-lua.mjs'])

const configDir = join(root, 'local/build-config')
await mkdir(configDir, { recursive: true })
const configPath = join(configDir, `${platform}.json`)
await writeFile(configPath, JSON.stringify({
  name: 'radish-pulling-simulator-233', platform, buildPath: 'project://build', outputName: platform, taskName: platform,
  startScene: sceneUuid, scenes: [{ url: 'db://assets/scene/Main.scene', uuid: sceneUuid }],
  debug: false, md5Cache: false, sourceMaps: false, mangleProperties: false,
  engineModulesConfigKey: 'defaultConfig',
  packages: { [platform]: { orientation: 'landscape' } },
}, null, 2))

// 3.8.8 命令行偶发：资源库在导入器注册完之前启动，所有 .meta 被改成 importer "*"，
// 产物里一个资源都没有（初始场景不存在）。构建前后都修一遍 meta，产物为空就重试一次。
function fixMetas() {
  const r = spawnSync('python3', [join(root, 'tools/fix-metas.py')], { encoding: 'utf8' })
  if (r.status !== 0) throw new Error(`fix-metas 失败：${r.stderr}`)
  return Number(r.stdout.trim().split('\n').pop())
}

async function bundleHasScene() {
  try {
    const cfg = JSON.parse(await readFile(join(root, 'build', platform, 'assets/main/config.json'), 'utf8'))
    return Object.keys(cfg.scenes ?? {}).length > 0
  } catch {
    return false
  }
}

for (let attempt = 1; ; attempt++) {
  fixMetas()
  const result = spawnSync(executable, ['--project', resolve(root), '--build', `configPath=${configPath}`], { stdio: 'inherit' })
  if (result.error) throw result.error
  const repaired = fixMetas()
  // Cocos Creator CLI documents 36 as its successful build exit code.
  if (result.status === 36 && repaired === 0 && await bundleHasScene()) break
  if (attempt >= 3) throw new Error(`Cocos 构建 ${platform} 失败：退出状态 ${result.status ?? result.signal}，修复 meta ${repaired} 个`)
  console.warn(`[build] 第 ${attempt} 次构建产物不完整（退出 ${result.status}，修复 meta ${repaired} 个），重试`)
}

const webDir = join(root, 'build', platform)
const entry = join(webDir, 'index.html')
let html = await readFile(entry, 'utf8')
if (!html.includes('</head>')) throw new Error('index.html 缺少 </head>，无法注入 233 广告 SDK')
html = html.replace(/<title>[\s\S]*?<\/title>/, `<title>${TITLE}</title>`)
html = html.replace('tabindex="99"', 'tabindex="-1"')
html = html.replace(/(<meta\s+name="viewport"\s+content="[^"]*)"/i,
  (_m, prefix) => (prefix.includes('viewport-fit=cover') ? `${prefix}"` : `${prefix},viewport-fit=cover"`))
const additions = [
  '<style id="233-safe-style">html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:#1e2a22;}</style>',
  '<script id="233-reward-sdk" async src="https://cdn.233xyx.com/h5ad/metah5ad_v1.min.js"></script>',
  // 233 内购 SDK（¥4.9 永久免广告卡，assets/scripts/platform/Iap.ts）：只在运行时加载，不打进包里
  '<script id="233-iap-sdk" type="module" src="https://wstatic-01-ali.233leyuan.com/common/h5API/mta-h5-api.js"></script>',
  ...(BAIDU_TAG ? [BAIDU_TAG] : []),
].filter(tag => !html.includes(tag.match(/id="([^"]+)"/)[0]))
if (additions.length) html = html.replace('</head>', `  ${additions.join('\n  ')}\n</head>`)
await writeFile(entry, html)

// 运行时：Lua 虚拟机、Yoga、Bullet 物理（经典脚本，不能进 Cocos 打包）与游戏资源
await rm(join(webDir, 'lib'), { recursive: true, force: true })
await rm(join(webDir, 'gamedata'), { recursive: true, force: true })
await mkdir(join(webDir, 'lib'), { recursive: true })
await cp(join(root, 'runtime/vm/dist/luavm.js'), join(webDir, 'lib/luavm.js'))
await cp(join(root, 'runtime/yoga/dist/fish-yoga.js'), join(webDir, 'lib/fish-yoga.js'))
await cp(join(root, 'runtime/physics/dist/bullet.js'), join(webDir, 'lib/bullet.js'))
await cp(join(root, '.cache/gamedata'), join(webDir, 'gamedata'), { recursive: true })

const files = await listFiles(webDir)
const runtimeDirs = [join(webDir, 'lib'), join(webDir, 'gamedata')]
for (const file of files.filter(f => f.endsWith('.js') && !runtimeDirs.some(d => f.startsWith(d + '/')))) {
  const source = await readFile(file, 'utf8')
  const { code } = await transform(source, { loader: 'js', target: ['chrome80', 'safari15'], minify: false, legalComments: 'inline' })
  if (code !== source) await writeFile(file, code)
}

// 233 rejects non-ASCII paths and sourcemaps inside the package.
const bad = files.map(f => relative(webDir, f)).filter(p => /[^\x20-\x7e]/.test(p) || p.endsWith('.map'))
if (bad.length) throw new Error(`构建产物含中文路径或 sourcemap：\n${bad.join('\n')}`)
console.log(`PASS ${platform}: ${webDir} (${files.length} files)`)
