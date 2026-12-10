// Verifies dist/bullet.js against the browser floor (Android Chrome/WebView 80, iOS Safari 15):
//  1. the embedded wasm validates with only {sign-ext, mutable-globals, nontrapping-fptoint,
//     bulk-memory} enabled (no SIMD / exceptions / threads / reference types / multivalue /
//     BigInt-i64 imports), and reports which of those it actually uses;
//  2. the JS glue needs no syntax lowering for chrome80/safari15 (esbuild re-transpile is a no-op),
//     uses no known post-Chrome-80 runtime APIs and no ES-module syntax, and publishes
//     window.createBulletPhysics for classic <script> loading.
// Usage: node runtime/physics/verify.mjs [dist/bullet.js]
import { execFileSync } from 'node:child_process'
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = dirname(fileURLToPath(import.meta.url))
const ROOT = resolve(HERE, '../..')
const file = resolve(process.argv[2] || join(HERE, 'dist/bullet.js'))
const WASM_OPT = join(ROOT, '.cache/emsdk/upstream/bin/wasm-opt')
const WASM_DIS = join(ROOT, '.cache/emsdk/upstream/bin/wasm-dis')
const { transformSync } = createRequire(join(ROOT, 'package.json'))('esbuild')

let failed = false
const fail = msg => { console.log('FAIL ' + msg); failed = true }
const ok = msg => console.log('ok   ' + msg)

const src = readFileSync(file, 'utf8')
const m = src.match(/"([A-Za-z0-9+/]{10000,}={0,2})"/)
if (!m) throw new Error('embedded base64 wasm not found in ' + file)
const wasm = Buffer.from(m[1], 'base64')
const glue = src.slice(0, m.index) + '""' + src.slice(m.index + m[0].length)
mkdirSync(join(ROOT, '.cache/bullet'), { recursive: true })
const wasmPath = join(ROOT, '.cache/bullet/bullet.extracted.wasm')
writeFileSync(wasmPath, wasm)
console.log(`bullet.js ${src.length} B = glue ${glue.length} B + wasm ${wasm.length} B (base64 ${m[1].length} B)`)

// ---- wasm features ---------------------------------------------------------------------
const ALLOWED = ['sign-ext', 'mutable-globals', 'nontrapping-float-to-int', 'bulk-memory', 'bulk-memory-opt']
const validates = feats => {
  try {
    execFileSync(WASM_OPT, ['--mvp-features', ...feats.map(f => '--enable-' + f), wasmPath, '-o', '/dev/null'],
      { stdio: 'pipe' })
    return true
  } catch { return false }
}
if (validates(ALLOWED)) {
  const used = ALLOWED.filter(f => !validates(ALLOWED.filter(g => g !== f)))
  ok(`wasm validates with MVP + {${ALLOWED.join(', ')}}; features in use: ${used.join(', ') || 'none (MVP)'}`)
} else {
  fail('wasm needs features beyond MVP + ' + ALLOWED.join(', '))
}
const wat = execFileSync(WASM_DIS, [wasmPath], { maxBuffer: 1 << 30 }).toString()
const funcTypes = new Map()
for (const line of wat.split('\n')) {
  const t = line.match(/^\s*\(type \$(\S+) \(func(.*)\)\)\s*$/)
  if (t) funcTypes.set(t[1], t[2])
}
const boundary = wat.split('\n').filter(l => /^\s*\((import|export) /.test(l))
const i64 = boundary.filter(l => {
  const t = l.match(/\(type \$(\S+)\)/)
  return /\bi64\b/.test(l) || (t && /\bi64\b/.test(funcTypes.get(t[1]) || ''))
})
if (i64.length) fail('i64 in wasm imports/exports (needs WASM_BIGINT):\n' + i64.join('\n'))
else ok(`no i64 in ${boundary.length} imports/exports (WASM_BIGINT=0 legalized)`)
const code = wat.replace(/;;.*$/gm, '').replace(/"(?:[^"\\]|\\.)*"/g, '""')
if (/\((try|try_table|throw|rethrow|throw_ref)\b/.test(code)) fail('wasm exception-handling instructions present')
else ok('no wasm EH instructions')
if (/\bv128\b|\b[if]\d+x\d+\./.test(code)) fail('wasm SIMD (v128) instructions present')
else ok('no wasm SIMD instructions')
// import names are minified at -O2+: map them through the glue's `var wasmImports={a:__abort_js,...}`
const importMap = (src.match(/var wasmImports\s*=\s*\{([^}]*)\}/) || [])[1] || ''
const imports = importMap.split(',').map(kv => kv.split(':')[1]).filter(Boolean)
if (/\binvoke_\w+|_emscripten_throw_longjmp|__cxa_throw|setThrew/.test(glue) ||
    imports.some(n => /invoke_|throw|longjmp|cxa_/.test(n)))
  fail('exception / longjmp helpers in the glue: ' + imports.join(' '))
else ok(`wasm imports: ${imports.join(', ') || '(none found)'}; no exception / longjmp helpers`)

// ---- JS glue syntax / APIs -----------------------------------------------------------
const targets = ['chrome80', 'safari15']
// not minified: the minifier itself would use newer syntax when the target allows it
const opts = target => ({ minify: false, target, loader: 'js', legalComments: 'none' })
const modern = transformSync(glue, opts('esnext')).code
try {
  const lowered = transformSync(glue, opts(targets)).code
  if (lowered === modern) ok(`JS glue needs no lowering for ${targets.join('/')} (esbuild re-transpile is a no-op)`)
  else fail(`JS glue uses syntax newer than ${targets.join('/')} (esbuild output differs)`)
} catch (e) {
  fail(`esbuild cannot lower the glue to ${targets.join('/')}: ${e.message.split('\n')[0]}`)
}
const NEWER_APIS = [/\.at\(/, /\.replaceAll\(/, /Object\.hasOwn\(/, /structuredClone/, /\.findLast(Index)?\(/,
  /\bWeakRef\b/, /FinalizationRegistry/, /Promise\.any/, /AggregateError/, /\.toSorted\(/, /Array\.fromAsync/,
  /\.hasIndices/, /\bArray\.prototype\.group/]
const hits = NEWER_APIS.filter(r => r.test(glue)).map(String)
if (hits.length) fail('glue references runtime APIs newer than Chrome 80: ' + hits.join(' '))
else ok('glue references no known post-Chrome-80 runtime APIs')
if (/\bimport\s*\(|\bimport\.meta\b|^\s*(export|import)\s/m.test(glue)) fail('glue contains ES-module syntax')
else ok('no ES-module syntax (classic script + CommonJS)')
if (/window\['createBulletPhysics'\]\s*=\s*createBulletPhysics/.test(glue)) ok('publishes window.createBulletPhysics (post.js)')
else fail('post.js footer (window.createBulletPhysics) missing')

console.log(failed ? 'VERIFY FAILED' : 'VERIFY PASSED')
process.exit(failed ? 1 : 0)
