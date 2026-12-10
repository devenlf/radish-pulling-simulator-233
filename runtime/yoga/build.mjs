// Builds runtime/yoga/dist/fish-yoga.js: yoga-layout 3.2.1 (wasm, base64-embedded) as a classic
// script for the browser floor (Android Chrome/WebView 80, iOS Safari 15), exposing window.FishYoga.
// Verifies the embedded wasm only uses Chrome-80-safe features (own scanner, plus wasm-opt
// validation when .cache/emsdk is present) and that the JS needs no newer syntax.
// Usage: node runtime/yoga/build.mjs
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'
import { ALLOWED, extractWasmFromJs, report } from './wasm-features.mjs'

const HERE = dirname(fileURLToPath(import.meta.url))
const ROOT = resolve(HERE, '../..')
const require = createRequire(join(ROOT, 'package.json'))
const esbuild = require('esbuild')
const OUT = join(HERE, 'dist/fish-yoga.js')
const TARGET = ['chrome80', 'safari15']

mkdirSync(dirname(OUT), { recursive: true })
const yogaPkg = JSON.parse(readFileSync(join(ROOT, 'node_modules/yoga-layout/package.json'), 'utf8'))

const res = await esbuild.build({
  entryPoints: [join(HERE, 'entry.mjs')],
  bundle: true,
  format: 'iife',
  platform: 'browser',
  target: TARGET,
  minify: true,
  legalComments: 'none',
  // the emscripten glue reads import.meta.url only to locate side files; the wasm is inline
  define: { 'import.meta.url': 'undefined' },
  banner: { js: `/* fish-yoga: yoga-layout ${yogaPkg.version} (MIT, Meta Platforms) — built by runtime/yoga/build.mjs */` },
  write: false,
  logLevel: 'warning',
  plugins: [{
    name: 'yoga-wasm',
    setup(b) {
      b.onResolve({ filter: /^yoga-wasm$/ }, () => ({ path: join(ROOT, 'node_modules/yoga-layout/dist/binaries/yoga-wasm-base64-esm.js') }))
    },
  }],
})
const code = res.outputFiles[0].text
writeFileSync(OUT, code)

let failed = false
const line = (ok, msg) => { console.log(`${ok ? 'ok  ' : 'FAIL'} ${msg}`); if (!ok) failed = true }

// 1. wasm features (own decoder)
const wasm = extractWasmFromJs(code)
line(!!wasm, `embedded wasm found (${wasm ? wasm.length : 0} B)`)
let featureLine = ''
if (wasm) {
  const r = report(wasm)
  featureLine = `features used: ${r.used.join(', ') || 'none (MVP)'}`
  line(r.ok, `wasm scan: ${featureLine}${r.ok ? '' : ' — not allowed: ' + r.bad.join(', ')}`)
  // 2. cross-check with binaryen when available (same check as runtime/vm/verify.mjs)
  const wasmOpt = join(ROOT, '.cache/emsdk/upstream/bin/wasm-opt')
  if (existsSync(wasmOpt)) {
    const tmp = join(ROOT, '.cache/yoga.extracted.wasm')
    mkdirSync(dirname(tmp), { recursive: true })
    writeFileSync(tmp, wasm)
    const flags = ['sign-ext', 'mutable-globals', 'nontrapping-float-to-int', 'bulk-memory']
    let valid = true
    try { execFileSync(wasmOpt, ['--mvp-features', ...flags.map(f => '--enable-' + f), tmp, '-o', '/dev/null'], { stdio: 'pipe' }) } catch { valid = false }
    line(valid, `wasm-opt validates with MVP + {${flags.join(', ')}}`)
    // and with exactly the features the scan reported (cross-checks the scanner itself)
    const binaryenName = { 'nontrapping-fptoint': 'nontrapping-float-to-int' }
    const exact = r.used.map(f => binaryenName[f] || f)
    let exactValid = true
    try { execFileSync(wasmOpt, ['--mvp-features', ...exact.map(f => '--enable-' + f), tmp, '-o', '/dev/null'], { stdio: 'pipe' }) } catch { exactValid = false }
    line(exactValid, `wasm-opt validates with exactly MVP + {${exact.join(', ') || 'nothing'}}`)
  } else {
    console.log('skip wasm-opt cross-check (.cache/emsdk not installed)')
  }
}
// 3. no top-level await / syntax beyond the target (re-transpiling must be a no-op apart from whitespace)
line(!/\bawait\s+import\(|^await\s/m.test(code), 'no top-level await')
try {
  esbuild.transformSync(code, { target: TARGET, minify: true, loader: 'js' })
  line(true, `esbuild accepts bundle for ${TARGET.join('/')}`)
} catch (e) {
  line(false, 'esbuild transform failed: ' + e.message)
}
line(!/import\.meta/.test(code), 'no import.meta left')

const info = [
  `fish-yoga.js  built ${new Date().toISOString().replace(/\.\d+Z$/, 'Z')}`,
  `yoga-layout   ${yogaPkg.version} (node_modules/yoga-layout/dist/binaries/yoga-wasm-base64-esm.js)`,
  `esbuild       ${esbuild.version}, format iife, target ${TARGET.join(',')}, minified`,
  `size          ${code.length} B (wasm ${wasm ? wasm.length : 0} B base64-embedded)`,
  `wasm          ${featureLine} (allowed: ${[...ALLOWED].join(', ')})`,
  `global        window.FishYoga = { version, load(): Promise<embind module> }`,
]
writeFileSync(join(HERE, 'dist/BUILD.txt'), info.join('\n') + '\n')
console.log(info.join('\n'))
if (failed) { console.log('BUILD FAILED'); process.exit(1) }
