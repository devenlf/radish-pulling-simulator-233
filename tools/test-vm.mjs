// Lua VM tests (runtime/vm/dist/luavm.js + assets/scripts/vm/LuaVM.ts):
//   (a) bridge unit tests, (b) benchmarks vs targets and native lua5.4,
//   (c) parity: every ../TapTap/原版/tests/*.lua inside the wasm VM vs docs/port/lua-test-baseline.json.
//
//   node tools/test-vm.mjs [--skip-parity] [--skip-bench] [--only=<substring>] [--jobs=N]
import assert from 'node:assert/strict'
import { execFileSync, spawn } from 'node:child_process'
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { Worker, isMainThread, parentPort, workerData } from 'node:worker_threads'

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const SRC = path.resolve(ROOT, '../TapTap/原版')
const DIST = path.join(ROOT, 'runtime/vm/dist/luavm.js')
const NATIVE_LUA = path.join(ROOT, '.cache/bin/lua5.4')
const BASELINE = path.join(ROOT, 'docs/port/lua-test-baseline.json')
const require = createRequire(path.join(ROOT, 'package.json'))
const TIMEOUT_S = 180
const NATIVE_RERUNS = 8

const native = code => execFileSync(NATIVE_LUA, ['-'], { input: code, maxBuffer: 1 << 28 }).toString()
const importBundle = code => import('data:text/javascript;base64,' + Buffer.from(code).toString('base64'))

// =====================================================================================
// (c) original rule tests — worker side
// =====================================================================================

// Same classification as tools/port/lua_baseline.py.
const ENGINE_HINTS = /module '(urhox-libs|LuaScripts|cjson)[^']*' not found|global '(cache|scene_|ui|input|graphics|renderer|audio|fileSystem|clientCloud|Vector[23]|Color|Node|Scene|Material|Model|UI)'/
const classify = err => !err ? 'pass' : ENGINE_HINTS.test(err) ? 'needs-engine-stub' : err.includes('timed out') ? 'timeout' : 'failing'
const PY_SPACE = '\t\n\v\f\r\x1c\x1d\x1e\x1f \x85\xa0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000'
const pyStrip = s => {
  let a = 0, b = s.length
  while (a < b && PY_SPACE.includes(s[a])) a++
  while (b > a && PY_SPACE.includes(s[b - 1])) b--
  return s.slice(a, b)
}
const pyFirstLine = s => s.split(/[\n\r\v\f\x1c\x1d\x1e\x85\u2028\u2029]/)[0]
/** err text as lua_baseline.py captures it (subprocess text mode → universal newlines). */
function firstError(err) {
  if (!err) return ''
  let first = pyFirstLine(err)
  const i = first.indexOf('lua5.4: ')
  if (i >= 0) first = first.slice(i + 'lua5.4: '.length)
  return Array.from(first).slice(0, 300).join('')
}

/** Read-through overlay: files under `mount` are copied from the real tree on first open. */
function installOverlay(FS, mount, realRoot) {
  const open = FS.open
  let busy = false
  const materialize = p => {
    const abs = path.posix.normalize(p)
    if (!abs.startsWith(mount + '/')) return
    try { FS.lookupPath(abs); return } catch { /* not in MEMFS yet */ }
    const real = path.join(realRoot, abs.slice(mount.length + 1))
    if (!real.startsWith(realRoot + path.sep)) return
    let st = null
    try { st = statSync(real) } catch { /* missing */ }
    if (st && st.isFile()) {
      FS.mkdirTree(path.posix.dirname(abs))
      FS.writeFile(abs, readFileSync(real))
    } else if (st && st.isDirectory()) {
      FS.mkdirTree(abs)
    } else {
      try { if (statSync(path.dirname(real)).isDirectory()) FS.mkdirTree(path.posix.dirname(abs)) } catch { /* missing */ }
    }
  }
  FS.open = function (p, flags, mode) {
    if (typeof p === 'string' && !busy) {
      busy = true
      try { materialize(p) } finally { busy = false }
    }
    return open.call(this, p, flags, mode)
  }
}

/** Test-only io.popen: run the command on the host (cwd = source root); MEMFS /tmp files it names are copied out. */
function hostPopen(FS, cmd) {
  const tmp = mkdtempSync(path.join(os.tmpdir(), 'luavm-popen-'))
  try {
    const real = cmd.replace(/\/tmp\/[A-Za-z0-9_.-]+/g, p => {
      try { FS.lookupPath(p) } catch { return p }
      const out = path.join(tmp, path.basename(p))
      writeFileSync(out, FS.readFile(p))
      return out
    })
    let out, status = 0
    try {
      out = execFileSync('/bin/sh', ['-c', real], { cwd: SRC, stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 1 << 30 })
    } catch (e) {
      out = e.stdout || Buffer.alloc(0)
      status = typeof e.status === 'number' ? e.status : 1
    }
    const memPath = `/tmp/__popen_${process.pid}_${Math.random().toString(36).slice(2)}`
    FS.writeFile(memPath, out)
    return [memPath, status]
  } finally {
    rmSync(tmp, { recursive: true, force: true })
  }
}

const PRELUDE = `
local name = ...
arg = { [0] = 'tests/' .. name, [-1] = 'lua5.4' }
local popen = __host.__test_popen
__host.__test_popen = nil
io.popen = function(prog, mode)
  if mode ~= nil and mode ~= 'r' then return nil, "test harness io.popen supports mode 'r' only" end
  local file, status = popen(prog)
  local fh = assert(io.open(file, 'rb'))
  local pipe = setmetatable({}, { __index = function(_, k)
    local v = fh[k]
    if type(v) == 'function' then return function(_, ...) return v(fh, ...) end end
    return v
  end })
  function pipe.close()
    fh:close(); os.remove(file)
    if status == 0 then return true, 'exit', 0 end
    return nil, 'exit', status
  end
  return pipe
end`

async function runOriginalTest(LuaVM, LuaError, factory, test) {
  const stdout = [], stderr = []
  const vm = await LuaVM.create(factory, { gc: 'generational', print: s => stdout.push(s), printErr: s => stderr.push(s) })
  const FS = vm.module.FS
  FS.mkdirTree('/src')
  FS.chdir('/src')
  installOverlay(FS, '/src', SRC)
  vm.registerHost('__test_popen', cmd => hostPopen(FS, cmd))
  const t0 = performance.now()
  let err = ''
  try {
    const [prelude] = vm.doString(`return __host_ref(assert(load(${JSON.stringify(PRELUDE)}, '=harness')))`, '=harness')
    vm.callRef(prelude, test)
    // lua.c: luaL_loadfile + docall (called directly from C, so error levels/tracebacks match)
    const [ref] = vm.doString(`return __host_ref(assert(loadfile('tests/${test}')))`, '=harness')
    vm.callRef(ref)
  } catch (e) {
    if (!(e instanceof LuaError)) throw e
    const errText = stderr.length ? stderr.join('\n') + '\n' : ''
    if (e.exitCode !== undefined) {
      if (e.exitCode !== 0) err = pyStrip(errText) || pyStrip(stdout.join('\n')).slice(-400) || `exit ${e.exitCode}`
    } else {
      err = pyStrip((errText + 'lua5.4: ' + e.message + '\n' + e.luaTraceback + '\n').replace(/\r\n?/g, '\n'))
    }
  }
  const seconds = (performance.now() - t0) / 1000
  vm.dispose()
  return { test, status: classify(err), error: firstError(err), seconds }
}

if (!isMainThread) {
  const { LuaVM, LuaError } = await importBundle(workerData.bundle)
  const factory = require(DIST)
  parentPort.on('message', async ({ test }) => {
    try {
      parentPort.postMessage(await runOriginalTest(LuaVM, LuaError, factory, test))
    } catch (e) {
      parentPort.postMessage({ test, status: 'harness-error', error: String(e && e.stack || e), seconds: 0 })
    }
  })
} else {
  await main()
}

// =====================================================================================
// main thread
// =====================================================================================

async function main() {
  const args = process.argv.slice(2)
  const flag = name => args.includes('--' + name)
  const opt = (name, def) => { const a = args.find(x => x.startsWith(`--${name}=`)); return a ? a.split('=').slice(1).join('=') : def }
  const { build } = require('esbuild')
  const out = await build({ entryPoints: [path.join(ROOT, 'assets/scripts/vm/LuaVM.ts')], bundle: true, format: 'esm', platform: 'neutral', target: ['chrome80', 'safari15'], write: false })
  const bundle = out.outputFiles[0].text
  const { LuaVM, LuaError } = await importBundle(bundle)
  const factory = require(DIST)
  const failures = []
  const section = async (name, fn) => {
    try { await fn(); console.log('PASS ' + name) } catch (e) { failures.push(name); console.log('FAIL ' + name + '\n     ' + String(e && e.stack || e).split('\n').slice(0, 30).join('\n     ')) }
  }

  if (!opt('only')) await unitTests(LuaVM, LuaError, factory, section)
  if (!flag('skip-bench') && !opt('only')) await section('benchmarks', () => benchmarks(LuaVM, factory))
  if (!flag('skip-parity')) await section('original tests/*.lua parity', () => parity(bundle, opt('only'), Number(opt('jobs', 0))))

  console.log(failures.length ? `\nFAIL (${failures.length}): ${failures.join(', ')}` : '\nALL PASS')
  process.exit(failures.length ? 1 : 0)
}


// -------------------------------------------------------------------------------------
// (a) bridge unit tests
// -------------------------------------------------------------------------------------
async function unitTests(LuaVM, LuaError, factory, section) {
  const printed = []
  const vm = await LuaVM.create(factory, { print: s => printed.push(s), printErr: s => printed.push('ERR:' + s) })
  const lua = (code, ...a) => vm.doString(code, '=test', ...a)
  const throwsLua = (fn, re) => {
    try { fn() } catch (e) {
      assert.ok(e instanceof LuaError, 'expected LuaError, got ' + e)
      if (re) assert.match(e.message, re)
      return e
    }
    assert.fail('expected a LuaError')
  }

  await section('types JS→Lua (call args / host results)', () => {
    lua(`function types(...) local t = {} for i = 1, select('#', ...) do local v = select(i, ...)
           t[i] = type(v) == 'number' and math.type(v) or type(v) end return table.concat(t, ',') end`)
    assert.deepEqual(vm.call('types', 1, 1.5, -0, 2 ** 53, 2 ** 60, NaN, Infinity, true, false, null, undefined, 's', ''),
      ['integer,float,float,float,float,float,float,boolean,boolean,nil,nil,string,string'])
    assert.deepEqual(vm.call('string.len', 'a\0bé中'), [8])
    vm.registerHost('ret', (...a) => a)
    vm.registerHost('retF', (...a) => a, { floatResults: true })
    assert.deepEqual(lua(`local a, b, c, d, e, f, g = __host.ret(3, 3.5, -0.0, 9007199254740991, true, nil, 'x\\0y')
      return math.type(a), math.type(b), 1/c, math.type(d), d, e, f, g, select('#', __host.ret(1, nil, nil))`),
    ['integer', 'float', -Infinity, 'integer', 9007199254740991, true, undefined, 'x\0y', 3])
    assert.deepEqual(lua(`return math.type(__host.retF(3)), tostring(__host.retF(3)), tostring(__host.ret(3))`), ['float', '3.0', '3'])
    vm.registerHost('none', () => undefined)
    vm.registerHost('one', () => 'one')
    vm.registerHost('nul', () => null)
    assert.deepEqual(lua(`return select('#', __host.none()), __host.one(), select('#', __host.nul()), __host.nul()`), [0, 'one', 1, undefined])
    const many = Array.from({ length: 32 }, (_, i) => i)
    vm.registerHost('many', () => many)
    assert.deepEqual(lua(`return select('#', __host.many()), select(32, __host.many())`), [32, 31])
    vm.registerHost('tooMany', () => Array.from({ length: 33 }, (_, i) => i))
    throwsLua(() => lua('__host.tooMany()'), /33 values/)
    vm.registerHost('badRet', () => ({}))
    throwsLua(() => lua('__host.badRet()'), /returned a object/)
    // Lua → JS argument decoding
    vm.registerHost('argTypes', (...a) => a.map(v => v === undefined ? 'undefined' : typeof v + ':' + String(v)).join('|'))
    assert.deepEqual(lua(`return __host.argTypes(1, 2.5, 'é中', true, false, nil, 7)`),
      ['number:1|number:2.5|string:é中|boolean:true|boolean:false|undefined|number:7'])
    assert.deepEqual(lua(`return __host.argTypes(math.maxinteger, ('x'):rep(100) .. '\\255')`)[0].length, 'number:9223372036854776000|string:'.length + 101)
    // Lua → JS results
    assert.deepEqual(lua(`return 1, 2.5, 'é', true, nil, {}, print, coroutine.create(print)`), [1, 2.5, 'é', true, undefined, null, null, null])
  })

  await section('argument errors and JS exceptions → Lua errors', () => {
    const e = throwsLua(() => lua(`__host.ret(1, {})`), /bad argument #2 to 'ret' \(nil\/boolean\/number\/string expected, got table\)/)
    assert.match(e.message, /^test:1: /)
    throwsLua(() => lua(`__host.ret(print)`), /got function/)
    throwsLua(() => lua(`__host.ret(io.stdout)`), /got FILE\*/)
    throwsLua(() => lua(`__host.ret(${Array(65).fill(1).join(',')})`), /too many arguments/)
    vm.registerHost('jsThrow', msg => { throw new Error(msg) })
    vm.registerHost('jsThrowRaw', () => { throw 'raw string' }) // eslint-disable-line no-throw-literal
    assert.deepEqual(lua(`return pcall(__host.jsThrow, 'boom é')`), [false, 'boom é'])
    assert.deepEqual(lua(`return pcall(__host.jsThrowRaw)`), [false, 'raw string'])
    const big = throwsLua(() => lua(`__host.jsThrow(('x'):rep(100000))`))
    assert.equal(big.message.length, 100000)
    throwsLua(() => lua(`__host.missing()`), /attempt to call a nil value \(field 'missing'\)/)
    assert.throws(() => vm.call('print', {}), /only nil\/boolean\/number\/string/)
  })

  await section('Lua errors → LuaError (message + traceback, call paths, doString)', () => {
    lua(`Game = { sub = { fail = function(x) error('bad ' .. x) end, ok = function(a, b) return a + b, a .. '' end } }
         setmetatable(Game, { __index = function(_, k) if k == 'dyn' then return { f = function() return 'dyn' end } end end })`)
    assert.deepEqual(vm.call('Game.sub.ok', 2, 3), [5, '2'])
    assert.deepEqual(vm.call('Game.dyn.f'), ['dyn'])
    const e = throwsLua(() => vm.call('Game.sub.fail', 'x'), /^test:1: bad x$/)
    assert.match(e.luaTraceback, /^stack traceback:\n\t\[C\]: in function 'error'\n\ttest:1: in function/)
    throwsLua(() => vm.call('Game.nope.f'), /cannot call 'Game.nope.f': 'Game.nope' is a nil value/)
    throwsLua(() => vm.call('NoSuchGlobal'), /attempt to call a nil value/)
    throwsLua(() => lua('error({})'), /^\(error object is a table value\)$/)
    throwsLua(() => lua('error(setmetatable({}, {__tostring = function() return "custom" end}))'), /^custom$/)
    throwsLua(() => lua('error(42)'), /^42$/)
    const syn = throwsLua(() => vm.doString('x = = 1', '@scripts/game/Bad.lua'), /^scripts\/game\/Bad.lua:1: unexpected symbol near '='$/)
    assert.equal(syn.luaTraceback, '')
    throwsLua(() => vm.doString('local t = nil; return t.x', '@scripts/game/Foo.lua'), /^scripts\/game\/Foo.lua:1: attempt to index a nil value \(local 't'\)$/)
    assert.deepEqual(vm.doString('return ...', '=x'), [])
    assert.deepEqual(vm.doString('return 1 + 1'), [2])
    throwsLua(() => vm.doString('error("e")'), /^\[string "error\("e"\)"\]:1: e$/)
    // the VM stays usable and the stack balanced after errors
    lua('function stackTop() return 0 end')
    for (let i = 0; i < 1000; i++) { try { vm.call('Game.sub.fail', i) } catch { /* expected */ } }
    assert.deepEqual(vm.call('Game.sub.ok', 1, 1), [2, '1'])
  })

  await section('refs: __host_ref / callRef / __host_unref', () => {
    vm.registerHost('keep', ref => { kept = ref })
    let kept = 0
    lua(`local n = 0 __host.keep(__host_ref(function(a, b) n = n + a return n, b end))`)
    assert.deepEqual(vm.callRef(kept, 2, 'x'), [2, 'x'])
    assert.deepEqual(vm.callRef(kept, 3), [5, undefined])
    const [tref] = lua(`return __host_ref(setmetatable({}, { __call = function(self, x) return 'called ' .. x end }))`)
    assert.deepEqual(vm.callRef(tref, 'tbl'), ['called tbl'])
    lua(`__host_unref(${kept})`)
    throwsLua(() => vm.callRef(kept), /invalid host ref/)
    vm.unref(tref)
    throwsLua(() => vm.callRef(tref), /invalid host ref/)
    throwsLua(() => vm.callRef(999999), /invalid host ref/)
    throwsLua(() => lua('__host_ref(1)'), /function expected, got number/)
    lua('__host_unref(2) __host_unref(-1) __host_unref(1e6)')   // ignored: not live refs
    const refs = lua(`local r = {} for i = 1, 100 do r[i] = __host_ref(function() return i end) end return table.unpack(r)`)
    assert.equal(new Set(refs).size, 100)
    refs.forEach((r, i) => assert.deepEqual(vm.callRef(r), [i + 1]))
    const e = throwsLua(() => vm.callRef(lua(`return __host_ref(function() error('in ref') end)`)[0]), /^test:1: in ref$/)
    assert.match(e.luaTraceback, /stack traceback/)
  })

  await section('reentrancy Lua→JS→Lua→JS, coroutines, errors across levels', () => {
    vm.registerHost('leaf', (a, s) => [a * 2, s + '!'])
    vm.registerHost('outer', (x, s) => {
      const [y, t] = vm.call('inner', x, s)
      return [y + 1, t, vm.call('string.upper', t)[0]]
    })
    lua(`function inner(x, s) local a, b = __host.leaf(x, s) return a, b .. '?' end`)
    assert.deepEqual(lua(`return __host.outer(5, 'hi')`), [11, 'hi!?', 'HI!?'])
    // deep alternation
    vm.registerHost('down', n => (n === 0 ? 0 : vm.call('up', n - 1)[0] + 1))
    lua(`function up(n) return __host.down(n) end`)
    assert.deepEqual(vm.call('up', 60), [60])
    // inside a coroutine: JS calls back into the running coroutine thread
    lua(`function co_test()
           local co = coroutine.wrap(function(a) local r = __host.outer(a, 'co') local b = coroutine.yield(r) return b + __host.outer(b, 'x') end)
           local first = co(1) return first, co(10) end`)
    assert.deepEqual(vm.call('co_test'), [3, 10 + 21])
    // a Lua error deep inside propagates to JS as LuaError, then back into Lua as an error message
    lua(`function failing() error('deep failure') end`)
    vm.registerHost('callFailing', () => vm.call('failing'))
    assert.deepEqual(lua(`return pcall(__host.callFailing)`), [false, 'test:1: deep failure'])
    // yield across the bridge is an error, not a crash
    vm.registerHost('callYield', () => vm.call('coroutine.yield', 1))
    assert.match(lua(`return select(2, coroutine.resume(coroutine.create(function() __host.callYield() end)))`)[0], /attempt to yield/)
    // registering and calling while inside a host call
    vm.registerHost('registerLate', () => { vm.registerHost('late', () => 'late ok'); return vm.call('lateCaller')[0] })
    lua(`function lateCaller() return __host.late() end`)
    assert.deepEqual(lua(`return __host.registerLate()`), ['late ok'])
  })

  await section('memory growth while strings cross the bridge', () => {
    const heap0 = vm.module.HEAPU8.length
    vm.registerHost('grow', s => {
      const before = vm.module.HEAPU8.length
      lua(`local t = {} for i = 1, 400000 do t[i] = ('y'):rep(64) .. i end bigTable = t`)
      return [s.length + ':' + s.slice(0, 3) + s.slice(-3), vm.module.HEAPU8.length > before, 'é中'.repeat(200000)]
    })
    const r = lua(`local a, grew, b = __host.grow(('abc'):rep(5000) .. 'xyz') return a, grew, #b, b:sub(1, 5), b:sub(-3)`)
    assert.deepEqual(r, ['15003:abcxyz', true, 1000000, 'é中', '中'])
    assert.ok(vm.module.HEAPU8.length > heap0, 'heap grew')
    lua('bigTable = nil collectgarbage()')
    // JS → Lua: multi-MB strings (staging buffer realloc + growth) and many strings in one call
    const big = 'é'.repeat(3_000_000)
    assert.deepEqual(vm.call('string.len', big), [6_000_000])
    const strs = Array.from({ length: 64 }, (_, i) => String(i).repeat(1000) + 'é')
    assert.deepEqual(vm.call('select', '#', ...strs.slice(0, 63)), [63])
    lua(`function cat(...) return table.concat({...}, '|') end`)
    assert.equal(vm.call('cat', ...strs.slice(0, 63))[0], strs.slice(0, 63).join('|'))
    // results from Lua while Lua strings are being created during growth
    lua(`function mk(n) local t = {} for i = 1, n do t[i] = ('z'):rep(1000) .. i end return t[1], t[n], #t end`)
    assert.deepEqual(vm.call('mk', 30000), ['z'.repeat(1000) + '1', 'z'.repeat(1000) + '30000', 30000])
    const huge = vm.doString(`return ('q'):rep(${8 << 20})`)[0]
    assert.equal(huge.length, 8 << 20)
  })

  await section('require / module map / chunknames', () => {
    vm.setModules({
      'scripts/game/Config.lua': 'return { name = "cfg", where = debug.getinfo(1, "S").source, args = {...} }',
      'scripts/game/Fail.lua': 'local M = {}\n\nfunction M.boom()\n  local x = nil\n  return x.field\nend\nreturn M',
      'scripts/game/Pkg/init.lua': 'return "pkg init"',
      'urhox-libs/UI/Widget.lua': 'return "widget"',
      'shim/nanovg.lua': '\uFEFF#!/shebang line\nreturn debug.getinfo(1, "l").currentline',
      'scripts/game/Syntax.lua': 'return = 1',
      'scripts/game/Bytes.lua': new TextEncoder().encode('return "bytes ok"'),
    })
    assert.deepEqual(lua(`local c = require('game.Config') return c.name, c.where, c.args[1], c.args[2], require('game.Config') == c`),
      ['cfg', '@scripts/game/Config.lua', 'game.Config', 'scripts/game/Config.lua', true])
    assert.deepEqual(lua(`return require('game.Pkg'), require('urhox-libs.UI.Widget'), require('urhox-libs/UI/Widget'), require('shim.nanovg'), (require('game.Bytes'))`),
      ['pkg init', 'widget', 'widget', 2, 'bytes ok'])
    throwsLua(() => lua(`require('game.Fail').boom()`), /^scripts\/game\/Fail.lua:5: attempt to index a nil value \(local 'x'\)$/)
    throwsLua(() => lua(`require('game.Syntax')`), /error loading module 'game.Syntax' from file 'scripts\/game\/Syntax.lua':\n\tscripts\/game\/Syntax.lua:1: unexpected symbol near '='/)
    const nf = throwsLua(() => lua(`require('game.Missing')`), /^test:1: module 'game.Missing' not found:\n\tno field package.preload\['game.Missing'\]\n\tno module source 'scripts\/game\/Missing.lua'/)
    assert.match(nf.message, /no file '.\/game\/Missing.lua'/)
    assert.deepEqual(lua(`package.preload['pre'] = function(n) return 'pre:' .. n end return require('pre')`), ['pre:pre', ':preload:'])
    assert.deepEqual(lua(`package.loaded['game.Config'] = 'replaced' return require('game.Config')`), ['replaced'])
    vm.setModules({ 'lib/x.lua': 'return "x"' })
    throwsLua(() => lua(`require('x')`), /not found/)
    vm.setRoots(['lib/'])
    assert.deepEqual(lua(`return require('x')`), ['x', 'lib/x.lua'])
    vm.setRoots(['scripts/', ''])
    vm.setModules({ 'lib/x.lua': null })
  })

  await section('stdlib: print/io/os, os.exit, GC, dispose', async () => {
    printed.length = 0
    lua(`print('a', 1, 2.0, nil, true) io.write('w1 ', 2, '\\n') io.stderr:write('to stderr\\n') print('中文')`)
    assert.deepEqual(printed, ['a\t1\t2.0\tnil\ttrue', 'w1 2', 'ERR:to stderr', '中文'])
    const [t, c1, date, c2] = lua(`local t, c = os.time(), os.clock() local x = 0 for i = 1, 1e6 do x = x + i end return t, c, os.date('!%Y-%m-%d %H:%M:%S', 86400 * 365), os.clock()`)
    assert.ok(Math.abs(t - Date.now() / 1000) < 5, 'os.time')
    assert.ok(c2 > c1 && c2 - c1 < 5, 'os.clock advances')
    assert.equal(date, '1971-01-01 00:00:00')
    assert.deepEqual(lua(`return os.date('*t', 0).year >= 1969, os.difftime(10, 4), type(os.getenv('HOME')), os.tmpname():match('^/tmp/lua_') ~= nil`), [true, 6, 'string', true])
    assert.deepEqual(lua(`local f = assert(io.open('/tmp/x.txt', 'w')) f:write('l1\\n', 42, '\\n') f:close()
      local g = assert(io.open('/tmp/x.txt')) local a, b = g:read('l', 'n') g:close() os.remove('/tmp/x.txt')
      return a, b, io.open('/nope/x') == nil, (select(2, io.open('/nope/x')))`), ['l1', 42, true, '/nope/x: No such file or directory'])
    assert.equal(lua(`return io.read('l')`)[0], undefined) // stdin is empty, never prompts
    const ex = throwsLua(() => lua(`pcall(os.exit, 3) for i = 1, 10 do end print('unreachable')`))
    assert.equal(ex.exitCode, 3)
    assert.ok(!printed.includes('unreachable'))
    assert.deepEqual(lua('return 1'), [1])
    assert.equal(throwsLua(() => lua('os.exit(true)')).exitCode, 0)
    assert.equal(throwsLua(() => lua(`coroutine.wrap(function() os.exit(false) end)()`)).exitCode, 1)
    assert.deepEqual(lua('return "after exit"'), ['after exit'])
    const kb = vm.collectGarbage('count')
    lua('junk = {} for i = 1, 1e5 do junk[i] = {i} end junk = nil')
    assert.ok(vm.collectGarbage('count') > kb)
    vm.collectGarbage('collect')
    assert.ok(vm.collectGarbage('count') < kb + 200)
    assert.equal(vm.collectGarbage('isrunning'), 1)
    const ms = vm.memoryStats()
    assert.ok(ms.luaBytes > 0 && ms.heapBytes >= 32 << 20)
    lua(`setmetatable({}, { __gc = function() __host.ret('gc ran') end })`)
    const gen = await LuaVM.create(factory, { gc: 'generational', print: () => {} })
    assert.equal(gen.doString('return collectgarbage("incremental")')[0], 'generational')
    let closed = false
    gen.registerHost('closed', () => { closed = true })
    gen.doString(`gcobj = setmetatable({}, { __gc = function() __host.closed() end })`)
    gen.dispose()
    assert.ok(closed, '__gc runs on dispose')
    assert.throws(() => gen.doString('return 1'), /disposed/)
  })

  await section('parity with native lua5.4: math.random, string.format, tostring, integer/float ops', () => {
    const code = `
      local out = {}
      local function p(...) local t = table.pack(...) for i = 1, t.n do t[i] = tostring(t[i]) end out[#out + 1] = table.concat(t, ' ') end
      math.randomseed(42)
      for i = 1, 200 do p(math.random(1, 100), math.random(), math.random(0), math.random(-1000000, 1000000000)) end
      math.randomseed(123, 456) p(math.random(1, 6), math.random(7), string.format('%.17g', math.random()))
      p(math.randomseed(7))
      local nums = { 0, -0.0, 0.1, 1/3, 2/3, 1e15, 1e16, 123456789012345678, 2^53, 2^63, -2^63, math.pi, -math.pi * 1e-10,
                     1e308, 5e-324, 2.5, 3.5, -2.5, 0.125, 100, 1e100, math.huge, -math.huge, 255, 65535.5, 7.0, -7 }
      for _, x in ipairs(nums) do
        p(x, string.format('%.14g|%.17g|%g|%.3f|%10.2e|%a|%5.1f|%-8g|%+d', x, x, x, x, x, x, x, x, math.type(x) == 'integer' and x or 0))
      end
      p(string.format('%q', 1/3), string.format('%q', 'a\\0b\\n"c"\\200'), string.format('%x %X %o %c', 255, 255, 8, 65))
      p(string.format('%s %s %s', 1, 1.0, -0.0), 10 // 3, 10.0 // 3, -7 // 2, -7 % 3, 7 % -3, -7.5 % 2, 2^-1074, 1e300 * 1e10)
      p(math.maxinteger + 1 == math.mininteger, math.tointeger(3.0), 3 | 5, ~0, 1 << 63, 1 >> 1, 5 // 0.0, -5 // 0.0, 0/0 ~= 0/0)
      p(tonumber('0x10'), tonumber('1e2'), tonumber('  0x1p4  '), tonumber('10', 36), tonumber('z', 36), tonumber('1e'), math.floor(-3.5), math.ceil(-3.5), math.fmod(-7, 3), math.abs(math.mininteger))
      p(math.sqrt(2), math.sin(1), math.cos(1), math.exp(1), math.log(10), math.log(8, 2), math.log(100, 10), 2^0.5, math.atan(1, 2), math.ult(1, -1))
      p(string.rep('ab', 3, ','), ('hello'):byte(1, -1), utf8.char(20013, 25991), utf8.len('中文'), #utf8.charpattern)
      local t = {} for i = 1, 100 do t[i] = (i * 7919) % 101 end table.sort(t, function(a, b) return a > b end) p(table.concat(t, ',', 1, 20))
      p(select('#', table.unpack({1, nil, 3}, 1, 3)), next({}), rawlen({1, 2}), string.pack and #string.pack('i4d', 1, 2))
      p(os.date('!%c', 0), os.date('!%x %X %p', 3600 * 13), os.time({ year = 2000, month = 1, day = 1, hour = 12 }) - os.time({ year = 2000, month = 1, day = 1, hour = 0 }))
      p(pcall(string.format, '%d', 3.5), pcall(string.rep), select(2, pcall(error)), select(2, load('x =')))
      return table.concat(out, '\\n')`
    const wasm = vm.doString(code, '=parity')[0]
    const nat = native(`io.write((function() ${code} end)())`)
    const wl = wasm.split('\n'), nl = nat.split('\n')
    const diff = wl.map((l, i) => (l === nl[i] ? null : `line ${i + 1}\n       wasm:   ${l}\n       native: ${nl[i]}`)).filter(Boolean)
    assert.equal(wl.length, nl.length)
    assert.equal(diff.length, 0, diff.slice(0, 5).join('\n'))
  })

  vm.dispose()
}

// -------------------------------------------------------------------------------------
// (b) benchmarks
// -------------------------------------------------------------------------------------
async function benchmarks(LuaVM, factory) {
  const vm = await LuaVM.create(factory, { gc: 'generational' })
  let sink = 0
  vm.registerHost('f0', () => {})
  vm.registerHost('f1', a => { sink += a })
  vm.registerHost('f4', (a, b, c, d) => { sink += a + d })
  vm.registerHost('fs', s => { sink += s.length })
  vm.registerHost('r3', () => [1.5, 2.5, 3.5])
  vm.registerHost('rs', () => 'result string')
  vm.doString(`
    local H = __host
    function hostBench(kind, n)
      local t0 = os.clock()
      if kind == 'loop' then for i = 1, n do end
      elseif kind == 'luafn' then local function f(a, b, c, d) end for i = 1, n do f(i, 2.5, 3, 4) end
      elseif kind == 'f0' then local f = H.f0 for i = 1, n do f() end
      elseif kind == 'f1' then local f = H.f1 for i = 1, n do f(i) end
      elseif kind == 'f4' then local f = H.f4 for i = 1, n do f(i, 2.5, 3, 4) end
      elseif kind == 'f4idx' then for i = 1, n do H.f4(i, 2.5, 3, 4) end
      elseif kind == 'fs' then local f = H.fs for i = 1, n do f('sans-bold') end
      elseif kind == 'fs40' then local f, s = H.fs, ('abcdefghij'):rep(4) for i = 1, n do f(s) end
      elseif kind == 'fsu' then local f = H.fs for i = 1, n do f('金币 1234') end
      elseif kind == 'r3' then local f = H.r3 for i = 1, n do local a, b, c = f() end
      elseif kind == 'rs' then local f = H.rs for i = 1, n do local a = f() end
      end
      return os.clock() - t0
    end
    function noop(a, b) return a end`, '=bench')
  const N = 3_000_000
  const per = kind => {
    vm.call('hostBench', kind, N / 10)
    let best = Infinity
    for (let r = 0; r < 3; r++) best = Math.min(best, vm.call('hostBench', kind, N)[0])
    return best * 1e9 / N
  }
  const loop = per('loop')
  const rows = [
    ['luafn', 'Lua→Lua call, 4 args (reference)'], ['f0', 'host call, 0 args'], ['f1', 'host call, 1 number'],
    ['f4', 'host call, 4 numbers (local fn)'], ['f4idx', 'host call, 4 numbers via __host.f4'],
    ['fs', 'host call, 1 string (9 B ASCII)'], ['fs40', 'host call, 1 string (40 B ASCII)'],
    ['fsu', 'host call, 1 string (UTF-8)'], ['r3', 'host call returning 3 numbers'], ['rs', 'host call returning a string'],
  ]
  console.log(`     host-call cost, ns per call (best of 3 × ${N / 1e6}M; loop overhead ${loop.toFixed(1)} ns subtracted)`)
  const res = {}
  for (const [k, label] of rows) {
    res[k] = per(k) - loop
    console.log(`       ${label.padEnd(40)} ${res[k].toFixed(1).padStart(6)}`)
  }
  // JS → Lua
  const M = 300_000
  let t0 = performance.now()
  for (let i = 0; i < M; i++) vm.call('noop', i, 2)
  const callNs = (performance.now() - t0) * 1e6 / M
  const [ref] = vm.doString('return __host_ref(noop)')
  t0 = performance.now()
  for (let i = 0; i < M; i++) vm.callRef(ref, i, 2)
  const refNs = (performance.now() - t0) * 1e6 / M
  console.log(`       ${'JS→Lua vm.call("noop", i, 2)'.padEnd(40)} ${callNs.toFixed(1).padStart(6)}`)
  console.log(`       ${'JS→Lua vm.callRef(ref, i, 2)'.padEnd(40)} ${refNs.toFixed(1).padStart(6)}`)
  assert.ok(res.f4 < 150, `4-number host call ${res.f4.toFixed(1)} ns ≥ 150 ns target`)

  // pure Lua compute: wasm vs native lua5.4 (both generational GC, os.clock)
  const code = `
    local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
    local V = {} V.__index = V
    local function vec(x, y, z) return setmetatable({ x = x, y = y, z = z }, V) end
    function V.__add(a, b) return vec(a.x + b.x, a.y + b.y, a.z + b.z) end
    function V:dot(o) return self.x * o.x + self.y * o.y + self.z * o.z end
    local cases = {
      { 'fib(30) recursion', function() return fib(30) end },
      { 'float loop + math.sin', function() local s = 0.0 for i = 1, 3000000 do s = s + math.sin(i) * 0.5 end return string.format('%.17g', s) end },
      { 'table fill + sort 300k', function() local t = {} for i = 1, 300000 do t[i] = (i * 7919) % 100003 end table.sort(t) return t[1] + t[#t] end },
      { 'string.format/concat 200k', function() local p = {} for i = 1, 200000 do p[i] = string.format('%d:%s', i, tostring(i * 0.5)) end return #table.concat(p, ',') end },
      { 'vector objects (metatables) 1M', function() local acc, s = vec(0, 0, 0), 0 for i = 1, 1000000 do local v = vec(i, i * 0.5, 1) acc = acc + v s = s + acc:dot(v) end return string.format('%.17g', s) end },
      { 'gsub with closure 50k', function() local n = 0 for i = 1, 50000 do local s = ('hello world %d'):format(i):gsub('o', function() n = n + 1 return '0' end) end return n end },
      { 'hash tables string keys 200k', function() local t = {} for i = 1, 200000 do t['k' .. i] = i end local s = 0 for i = 1, 200000 do s = s + t['k' .. i] end return s end },
    }
    local out = {}
    for _, c in ipairs(cases) do
      collectgarbage() collectgarbage()
      local best, r = math.huge
      for rep = 1, 3 do local t0 = os.clock() r = c[2]() best = math.min(best, os.clock() - t0) end
      out[#out + 1] = c[1] .. '\\t' .. string.format('%.4f', best) .. '\\t' .. tostring(r)
    end
    return table.concat(out, '\\n')`
  const parse = s => s.trim().split('\n').map(l => l.split('\t'))
  const w = parse(vm.doString(code, '=compute')[0])
  const n = parse(native(`collectgarbage('generational') io.write((function() ${code} end)())`))
  console.log('     pure Lua compute, best of 3 (s): wasm / native lua5.4 = ratio')
  let logSum = 0
  for (let i = 0; i < w.length; i++) {
    const ratio = Number(w[i][1]) / Number(n[i][1])
    logSum += Math.log(ratio)
    const same = w[i][2] === n[i][2] ? '' : `  (result differs: wasm ${w[i][2]} native ${n[i][2]})`
    console.log(`       ${w[i][0].padEnd(34)} ${w[i][1]} / ${n[i][1]} = ${ratio.toFixed(2)}x${same}`)
  }
  console.log(`       geometric mean wasm/native: ${Math.exp(logSum / w.length).toFixed(2)}x`)
  vm.dispose()
  if (sink === 0.5) console.log(sink)
}

// -------------------------------------------------------------------------------------
// (c) parity with docs/port/lua-test-baseline.json
// -------------------------------------------------------------------------------------
async function parity(bundle, only, jobs) {
  assert.ok(existsSync(SRC + '/tests'), 'source project not found at ' + SRC)
  const baseline = JSON.parse(readFileSync(BASELINE, 'utf8'))
  let tests = baseline.results
  const onDisk = new Set(execFileSync('ls', [path.join(SRC, 'tests')]).toString().split('\n').filter(f => f.endsWith('.lua')))
  assert.deepEqual([...onDisk].sort(), tests.map(t => t.test).sort(), 'tests/*.lua on disk differ from the baseline list')
  if (only) tests = tests.filter(t => t.test.includes(only))
  const queue = [...tests].sort((a, b) => b.seconds - a.seconds)   // longest first
  const n = Math.max(1, Math.min(jobs || Math.max(1, os.availableParallelism() - 2), 12, queue.length))
  console.log(`     running ${queue.length} tests on ${n} workers (timeout ${TIMEOUT_S}s each)…`)
  const results = new Map()
  const t0 = performance.now()
  await new Promise((resolve, reject) => {
    let active = 0
    const spawn = () => {
      const w = new Worker(fileURLToPath(import.meta.url), { workerData: { bundle } })
      let current = null, timer = null
      const next = () => {
        current = queue.shift()
        if (!current) { w.terminate(); if (--active === 0) resolve(); return }
        timer = setTimeout(() => {
          results.set(current.test, { test: current.test, status: 'timeout', error: `timed out after ${TIMEOUT_S}s`, seconds: TIMEOUT_S })
          w.terminate(); active--; current = null
          spawn()
        }, TIMEOUT_S * 1000)
        w.postMessage({ test: current.test })
      }
      w.on('message', r => {
        clearTimeout(timer)
        results.set(r.test, r)
        if (r.status === 'harness-error') console.log(`     harness error in ${r.test}: ${r.error}`)
        next()
      })
      w.on('error', e => { clearTimeout(timer); if (current) results.set(current.test, { test: current.test, status: 'harness-error', error: String(e), seconds: 0 }); active--; current = null; spawn() })
      active++
      next()
    }
    for (let i = 0; i < n; i++) spawn()
  }).catch(e => { throw e })
  const wall = (performance.now() - t0) / 1000

  const mismatches = []
  const counts = {}
  let wasmTime = 0, nativeTime = 0
  for (const b of baseline.results) {
    if (only && !b.test.includes(only)) continue
    const r = results.get(b.test)
    counts[r.status] = (counts[r.status] || 0) + 1
    wasmTime += r.seconds
    nativeTime += b.seconds
    if (r.status !== b.status || r.error !== b.error) mismatches.push({ b, r })
  }
  console.log(`     wasm: ${Object.entries(counts).map(([k, v]) => `${v} ${k}`).join(', ')}  (baseline: 78 pass, 61 failing, 10 needs-engine-stub)`)
  console.log(`     test CPU time wasm ${wasmTime.toFixed(1)}s vs native ${nativeTime.toFixed(1)}s (${(wasmTime / nativeTime).toFixed(2)}x); wall ${wall.toFixed(1)}s`)
  const slow = [...results.values()].sort((a, b) => b.seconds - a.seconds).slice(0, 3)
  console.log(`     slowest: ${slow.map(r => `${r.test} ${r.seconds.toFixed(1)}s (native ${baseline.results.find(b => b.test === r.test).seconds}s)`).join(', ')}`)
  const exact = results.size - mismatches.length
  // Lua seeds its string hash with time + ASLR addresses, so `pairs` order over string keys (and with
  // it the first failing key some tests report) differs between *native* runs too. For every mismatch,
  // re-run the native interpreter (in a sandbox copy) and accept the wasm outcome if native produces
  // it as well, or if native itself varies and wasm differs only in the tokens that vary natively.
  const unexplained = []
  if (mismatches.length) {
    console.log(`     ${mismatches.length} differ from the recorded baseline line; re-running native lua5.4 ×${NATIVE_RERUNS} for each…`)
    const sandbox = nativeSandbox()
    const reruns = await mapLimit(mismatches, 4, async ({ b }) => {
      const runs = []
      for (let i = 0; i < NATIVE_RERUNS; i++) runs.push(runNative(b.test, sandbox))
      return Promise.all(runs)
    })
    mismatches.forEach(({ b, r }, i) => {
      const outcomes = [{ status: b.status, error: b.error }, ...reruns[i]]
      const lines = [...new Set(outcomes.filter(o => o.status === r.status).map(o => o.error))]
      const statuses = new Set(outcomes.map(o => o.status))
      let verdict = null
      if (outcomes.some(o => o.status === r.status && o.error === r.error)) verdict = 'same line seen in a native re-run'
      else if (lines.length >= 2 && matchesVaryingTokens(lines, r.error)) verdict = `native varies (${lines.length} distinct lines); wasm differs only in those tokens`
      const native = [...new Set(outcomes.map(o => `${o.status} | ${o.error}`))]
      if (verdict && statuses.has(r.status)) {
        console.log(`     seed-dependent ${b.test}: ${verdict}\n       wasm:   ${r.error}\n       native: ${native.slice(0, 3).join('\n               ')}`)
      } else {
        unexplained.push(b.test)
        console.log(`     MISMATCH ${b.test}\n       wasm:   ${r.status} | ${r.error}\n       native: ${native.join('\n               ')}`)
      }
    })
  }
  assert.equal(unexplained.length, 0, `${unexplained.length} test(s) differ from native: ${unexplained.join(', ')}`)
  console.log(`     ${results.size}/${results.size} tests match native: ${exact} identical to the baseline line, ${mismatches.length} seed-dependent (pairs order) lines confirmed by native re-runs`)
}


/** Sandbox for native re-runs: copies of scripts/ and tests/, empty docs/ tree (tests write there), rest symlinked read-only use. */
function nativeSandbox() {
  const dir = path.join(ROOT, '.cache/vm/native-sandbox')
  rmSync(dir, { recursive: true, force: true })
  mkdirSync(dir, { recursive: true })
  const mirrorDirs = (from, to) => {
    mkdirSync(to, { recursive: true })
    for (const e of readdirSync(from, { withFileTypes: true })) if (e.isDirectory()) mirrorDirs(path.join(from, e.name), path.join(to, e.name))
  }
  for (const e of readdirSync(SRC, { withFileTypes: true })) {
    const from = path.join(SRC, e.name), to = path.join(dir, e.name)
    if (e.name === 'scripts' || e.name === 'tests') cpSync(from, to, { recursive: true })
    else if (e.name === 'docs') mirrorDirs(from, to)
    else if (!e.name.startsWith('.')) symlinkSync(from, to)
  }
  return dir
}

/** One native run, classified exactly like tools/port/lua_baseline.py. */
function runNative(test, cwd) {
  return new Promise(resolve => {
    const p = spawn(NATIVE_LUA, ['tests/' + test], { cwd, stdio: ['ignore', 'pipe', 'pipe'] })
    const out = [], err = []
    p.stdout.on('data', d => out.push(d))
    p.stderr.on('data', d => err.push(d))
    const timer = setTimeout(() => p.kill('SIGKILL'), TIMEOUT_S * 1000)
    p.on('close', code => {
      clearTimeout(timer)
      const text = b => Buffer.concat(b).toString('utf8').replace(/\r\n?/g, '\n')
      let e = ''
      if (code === null) e = `timed out after ${TIMEOUT_S}s`
      else if (code !== 0) e = pyStrip(text(err)) || Array.from(pyStrip(text(out))).slice(-400).join('') || `exit ${code}`
      resolve({ status: classify(e), error: firstError(e) })
    })
  })
}

/** Tokens (space separated) that are equal across all native lines must match; varying ones are wildcards. */
function matchesVaryingTokens(nativeLines, line) {
  const split = s => s.split(' ')
  const rows = nativeLines.map(split)
  const mine = split(line)
  if (rows.some(r => r.length !== mine.length)) return false
  return mine.every((tok, i) => rows.every(r => r[i] === rows[0][i]) ? tok === rows[0][i] : true)
}

async function mapLimit(items, limit, fn) {
  const out = new Array(items.length)
  let next = 0
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (next < items.length) { const i = next++; out[i] = await fn(items[i], i) }
  }))
  return out
}
