/**
 * Lua 5.4.5 (WebAssembly) VM + Lua↔JS host bridge. Environment-agnostic: no `cc`, no Node
 * imports. The wasm build is `runtime/vm/dist/luavm.js` (emscripten factory `createLuaVM`:
 * a global in the browser, `require()` in Node). Design notes: docs/port/workstreams/vm.md.
 *
 *   const vm = await LuaVM.create(window.createLuaVM!, { modules })
 *   vm.registerHost('nvgRect', (vg, x, y, w, h) => { ... })     // Lua: __host.nvgRect(vg, x, y, w, h)
 *   vm.doString('require("main")', '=boot')
 *   vm.call('HandleUpdate', dt)                                   // → results array
 */

/** Values that may cross the boundary. JS → Lua: undefined/null → nil. */
export type LuaScalar = undefined | null | boolean | number | string
/** Lua → JS: nil → undefined; tables/functions/userdata/threads → null. */
export type LuaValue = undefined | null | boolean | number | string
/** Host function: Lua arguments in, `undefined` / one scalar / array (≤ 32) of scalars out. */
// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type HostFunction = (...args: any[]) => LuaScalar | Uint8Array | (LuaScalar | Uint8Array)[] | void

export interface HostOptions {
  /** Push every numeric result as a Lua float (default: integral values become Lua integers). */
  floatResults?: boolean
  /** Pass string arguments as Uint8Array copies of the raw Lua bytes (binary payloads). */
  bytes?: boolean
}

export type ModuleSource = string | Uint8Array
export type ModuleMap = Record<string, ModuleSource | null> | Map<string, ModuleSource | null>

/** The parts of the emscripten Module this wrapper uses. */
export interface LuaVMModule {
  HEAPU8: Uint8Array
  /** emscripten FS (MEMFS) – io.open/loadfile/dofile operate on it. */
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  FS: any
  _malloc(size: number): number
  _free(ptr: number): void
  _luavm_scratch(): number
  _luavm_strbuf_reserve(size: number): number
  _luavm_init(gcmode: number): number
  _luavm_close(): void
  _luavm_set_path(ptr: number, len: number): void
  _luavm_register(ptr: number, len: number, id: number): number
  _luavm_call(ptr: number, len: number, nargs: number): number
  _luavm_callref(ref: number, nargs: number): number
  _luavm_dostring(code: number, len: number, chunkname: number): number
  _luavm_pop(): void
  _luavm_fetch(offset: number): number
  _luavm_unref(ref: number): void
  _luavm_gc(what: number, a: number, b: number, c: number): number
  luavmDispatch?: (id: number, argc: number) => number
  luavmModule?: (ptr: number, len: number) => number
}

/** `createLuaVM` from luavm.js. */
export type LuaVMFactory = (moduleArg?: Record<string, unknown>) => Promise<LuaVMModule>

declare global {
  // eslint-disable-next-line no-var
  var createLuaVM: LuaVMFactory | undefined
}

export interface LuaVMOptions {
  /** stdout lines (print, io.write). Default console.log. */
  print?: (line: string) => void
  /** stderr lines (io.stderr, warn). Default console.warn. */
  printErr?: (line: string) => void
  /** require() roots; each root R adds `R?.lua;R?/init.lua`. Default ['scripts/', '']. */
  roots?: string[]
  /** Initial module map (path → source), e.g. { 'scripts/main.lua': '...' }. */
  modules?: ModuleMap
  /** Lua GC mode. Default 'incremental' (lua_newstate default); lua.c uses 'generational'. */
  gc?: 'incremental' | 'generational'
  /** Extra emscripten Module properties (advanced). */
  moduleArg?: Record<string, unknown>
}

export class LuaError extends Error {
  /** "stack traceback:\n\t..." at the error point (empty for syntax errors). */
  readonly luaTraceback: string
  /** Set when the error was os.exit(code). */
  readonly exitCode: number | undefined

  constructor(message: string, traceback: string, exitCode?: number) {
    super(message)
    Object.setPrototypeOf(this, LuaError.prototype)
    this.name = 'LuaError'
    this.luaTraceback = traceback
    this.exitCode = exitCode
  }
}

type GcOption = 'collect' | 'step' | 'count' | 'stop' | 'restart' | 'isrunning' | 'incremental' | 'generational'
const GC: Record<GcOption, number> = {
  stop: 0, restart: 1, collect: 2, count: 3, step: 5, isrunning: 9, generational: 10, incremental: 11,
}

// Scratch layout (host.c `Scratch`): Float64 num[64] | Int32 tag[64] sptr[64] slen[64] strbuf strcap base exitcode
const SLOTS = 64
const MAX_RESULTS = 32
const I_SPTR = 64
const I_SLEN = 128
const I_STRBUF = 192
const I_STRCAP = 193
const I_EXIT = 195
const T_NIL = 0
const T_FLOAT = 1
const T_INT = 2
const T_BOOL = 3
const T_STR = 4

function numberTag(v: number): number {
  if ((v | 0) === v) return v === 0 && 1 / v < 0 ? T_FLOAT : T_INT
  return Number.isSafeInteger(v) ? T_INT : T_FLOAT
}

function errorMessage(e: unknown): string {
  if (e instanceof Error) return e.message
  return String(e)
}

export class LuaVM {
  /** Instantiate the wasm module and a fresh Lua state with all standard libraries. */
  static async create(factory: LuaVMFactory, options: LuaVMOptions = {}): Promise<LuaVM> {
    if (typeof factory !== 'function') throw new Error('LuaVM.create: createLuaVM factory missing (load luavm.js first)')
    const out = { print: options.print || ((s: string) => console.log(s)), printErr: options.printErr || ((s: string) => console.warn(s)) }
    const mod = await factory(Object.assign({
      print: (s: string) => out.print(s),
      printErr: (s: string) => out.printErr(s),
      stdin: () => null,
    }, options.moduleArg))
    return new LuaVM(mod, options)
  }

  readonly module: LuaVMModule
  private readonly fns: HostFunction[] = []
  private readonly floatResults: boolean[] = []
  private readonly bytesArgs: boolean[] = []
  private readonly ids = new Map<string, number>()
  private readonly modules = new Map<string, ModuleSource>()
  private readonly encoder = new TextEncoder()
  private readonly decoder = new TextDecoder()
  private readonly strCache = new Map<number, string>()
  private readonly scratch: number
  private u8!: Uint8Array
  private f64!: Float64Array
  private i32!: Int32Array
  private disposed = false

  private constructor(mod: LuaVMModule, options: LuaVMOptions) {
    this.module = mod
    mod.luavmDispatch = this.dispatch
    mod.luavmModule = this.findModule
    if (!mod._luavm_init(options.gc === 'generational' ? 1 : 0)) throw new Error('LuaVM: lua state creation failed')
    this.scratch = mod._luavm_scratch()
    this.views()
    if (options.roots) this.setRoots(options.roots)
    if (options.modules) this.setModules(options.modules)
  }

  // ---- setup ---------------------------------------------------------------------------

  /** Make `fn` callable from Lua as `__host.<name>(...)`. Re-registering replaces the function. */
  registerHost(name: string, fn: HostFunction, opts?: HostOptions): void {
    this.alive()
    let id = this.ids.get(name)
    if (id === undefined) {
      id = this.fns.length
      this.ids.set(name, id)
    }
    this.fns[id] = fn
    this.floatResults[id] = !!(opts && opts.floatResults)
    this.bytesArgs[id] = !!(opts && opts.bytes)
    const len = this.stage([name])
    if (!this.module._luavm_register(this.i32[I_STRBUF], len, id)) throw new Error('LuaVM: register failed')
  }

  /** Add/replace module sources (key = path such as 'scripts/game/Config.lua'); null removes. */
  setModules(map: ModuleMap): void {
    const entries = map instanceof Map ? Array.from(map.entries()) : Object.keys(map).map(k => [k, map[k]] as const)
    for (const [path, src] of entries) {
      if (src === null || src === undefined) this.modules.delete(path)
      else this.modules.set(path, src)
    }
  }

  /** require() roots, tried in order: `R?.lua`, `R?/init.lua` per root. */
  setRoots(roots: string[]): void {
    this.alive()
    const path = roots.map(r => `${r}?.lua;${r}?/init.lua`).join(';')
    const len = this.stage([path])
    this.module._luavm_set_path(this.i32[I_STRBUF], len)
  }

  // ---- JS → Lua ------------------------------------------------------------------------

  /** Compile and run a chunk; returns its results. chunkname follows Lua rules ('@file', '=name'). */
  doString(code: string, chunkname?: string): LuaValue[] {
    this.alive()
    const name = chunkname === undefined ? code : chunkname
    const nameLen = this.stage([name], 1)
    this.u8[this.i32[I_STRBUF] + nameLen] = 0
    const cap = code.length * 3 + 1
    const ptr = this.module._malloc(cap)
    if (!ptr) throw new Error('LuaVM: out of memory')
    try {
      this.views()
      const len = this.encodeInto(code, ptr)
      return this.collect(this.module._luavm_dostring(ptr, len, this.i32[I_STRBUF]))
    } finally {
      this.module._free(ptr)
    }
  }

  /** Call the Lua global at a dotted path ('Game.Update'); returns all results. */
  call(path: string, ...args: LuaScalar[]): LuaValue[] {
    this.alive()
    const pathLen = this.stageArgs(args, path)
    return this.collect(this.module._luavm_call(this.i32[I_STRBUF], pathLen, args.length))
  }

  /** Call a value stored with `__host_ref(fn)`. */
  callRef(ref: number, ...args: LuaScalar[]): LuaValue[] {
    this.alive()
    this.stageArgs(args, undefined)
    return this.collect(this.module._luavm_callref(ref, args.length))
  }

  /** Release a ref from JS (same as Lua `__host_unref(ref)`). */
  unref(ref: number): void {
    if (!this.disposed) this.module._luavm_unref(ref)
  }

  // ---- memory --------------------------------------------------------------------------

  /** Like Lua collectgarbage(opt, arg). 'count' returns KB (float). */
  collectGarbage(opt: GcOption = 'collect', arg = 0): number {
    this.alive()
    const m = this.module
    if (opt === 'count') return m._luavm_gc(3, 0, 0, 0) + m._luavm_gc(4, 0, 0, 0) / 1024
    if (opt === 'step') return m._luavm_gc(5, arg, 0, 0)
    return m._luavm_gc(GC[opt], 0, 0, 0)
  }

  /** Lua heap in use and total wasm linear memory, in bytes. */
  memoryStats(): { luaBytes: number; heapBytes: number } {
    this.alive()
    const m = this.module
    return { luaBytes: m._luavm_gc(3, 0, 0, 0) * 1024 + m._luavm_gc(4, 0, 0, 0), heapBytes: m.HEAPU8.length }
  }

  /** Close the Lua state (runs __gc/__close); the instance is unusable afterwards. */
  dispose(): void {
    if (this.disposed) return
    this.module._luavm_close()
    this.disposed = true
    this.module.luavmDispatch = undefined
    this.module.luavmModule = undefined
    this.fns.length = 0
    this.modules.clear()
  }

  // ---- internals -----------------------------------------------------------------------

  private alive(): void {
    if (this.disposed) throw new Error('LuaVM: disposed')
    if (this.f64.length === 0) this.views()
  }

  /** (Re)create the typed views; required after wasm memory growth (old buffer detached). */
  private views(): void {
    const u8 = this.module.HEAPU8
    this.u8 = u8
    this.f64 = new Float64Array(u8.buffer, this.scratch, SLOTS)
    this.i32 = new Int32Array(u8.buffer, this.scratch + SLOTS * 8, SLOTS * 3 + 4)
  }

  private reserve(bytes: number): void {
    if (bytes > this.i32[I_STRCAP]) {
      if (!this.module._luavm_strbuf_reserve(bytes)) throw new Error('LuaVM: out of memory')
      this.views()
    }
  }

  /** Copy strings back to back into the staging buffer; returns the byte length of the first. */
  private stage(strings: string[], extra = 0): number {
    let need = extra
    for (const s of strings) need += s.length * 3
    this.reserve(need)
    let off = this.i32[I_STRBUF]
    let first = -1
    for (const s of strings) {
      const n = this.encodeInto(s, off)
      if (first < 0) first = n
      off += n
    }
    return first
  }

  /** Write call arguments into the slots (strings into the staging buffer after `head`). */
  private stageArgs(args: LuaScalar[], head: string | undefined): number {
    const n = args.length
    if (n > SLOTS) throw new Error(`LuaVM: too many arguments (${n} > ${SLOTS})`)
    let need = head === undefined ? 0 : head.length * 3
    for (let i = 0; i < n; i++) {
      const a = args[i]
      if (typeof a === 'string') need += a.length * 3
    }
    this.reserve(need)
    const f64 = this.f64
    const i32 = this.i32
    let off = i32[I_STRBUF]
    let headLen = 0
    if (head !== undefined) off += headLen = this.encodeInto(head, off)
    for (let i = 0; i < n; i++) {
      const a = args[i]
      switch (typeof a) {
        case 'number':
          f64[i] = a
          i32[i] = numberTag(a)
          break
        case 'string': {
          const len = this.encodeInto(a, off)
          i32[i] = T_STR
          i32[I_SPTR + i] = off
          i32[I_SLEN + i] = len
          off += len
          break
        }
        case 'boolean':
          f64[i] = a ? 1 : 0
          i32[i] = T_BOOL
          break
        default:
          if (a !== undefined && a !== null) throw new TypeError(`LuaVM: argument ${i + 1} is a ${typeof a} (only nil/boolean/number/string cross the bridge)`)
          i32[i] = T_NIL
      }
    }
    return headLen
  }

  /** UTF-8 encode at `ptr` (capacity ≥ 3 × length must be ensured). Returns bytes written. */
  private encodeInto(s: string, ptr: number): number {
    const n = s.length
    const u8 = this.u8
    if (n < 64) {
      let i = 0
      for (; i < n; i++) {
        const c = s.charCodeAt(i)
        if (c >= 0x80) break
        u8[ptr + i] = c
      }
      if (i === n) return n
    }
    return this.encoder.encodeInto(s, u8.subarray(ptr, ptr + n * 3)).written as number
  }

  /**
   * Lua string → JS. Short ASCII strings are cached by address: Lua interns strings ≤ 40 bytes, so
   * repeated literals ('sans', 'left', ...) hit. A hit is validated byte by byte, so a stale entry
   * (string collected, address reused) can never be returned.
   */
  private decode(ptr: number, len: number): string {
    const u8 = this.u8
    if (len > 32) return this.decoder.decode(u8.subarray(ptr, ptr + len))
    const hit = this.strCache.get(ptr)
    if (hit !== undefined && hit.length === len) {
      let i = 0
      while (i < len && u8[ptr + i] === hit.charCodeAt(i)) i++
      if (i === len) return hit
    }
    let s: string
    if (len <= 12) {
      s = ''
      for (let i = 0; i < len; i++) {
        const c = u8[ptr + i]
        if (c >= 0x80) return this.decoder.decode(u8.subarray(ptr, ptr + len))
        s += String.fromCharCode(c)
      }
    } else {
      s = this.decoder.decode(u8.subarray(ptr, ptr + len))
      if (s.length !== len) return s  // not ASCII
    }
    if (this.strCache.size >= 4096) this.strCache.clear()
    this.strCache.set(ptr, s)
    return s
  }

  /** Read results (or throw the error) of the last luavm_call/callref/dostring, then pop them. */
  private collect(r: number): LuaValue[] {
    if (this.f64.length === 0) this.views()
    const i32 = this.i32
    if (r < 0) {
      const msg = this.decode(i32[I_SPTR], i32[I_SLEN])
      const tb = this.decode(i32[I_SPTR + 1], i32[I_SLEN + 1])
      const exit = i32[I_EXIT]
      this.module._luavm_pop()
      throw new LuaError(msg, tb, exit >= 0 ? exit : undefined)
    }
    const out: LuaValue[] = new Array(r)
    for (let i = 0; i < r; i++) {
      if (i >= SLOTS && i % SLOTS === 0) this.module._luavm_fetch(i)
      out[i] = this.result(i % SLOTS)
    }
    this.module._luavm_pop()
    return out
  }

  private result(i: number): LuaValue {
    switch (this.i32[i]) {
      case T_FLOAT:
      case T_INT: return this.f64[i]
      case T_STR: return this.decode(this.i32[I_SPTR + i], this.i32[I_SLEN + i])
      case T_BOOL: return this.f64[i] !== 0
      case T_NIL: return undefined
      default: return null
    }
  }

  private argBytes(i: number): LuaValue | Uint8Array {
    if (this.i32[i] !== T_STR) return this.arg(i)
    const p = this.i32[I_SPTR + i]
    return this.u8.slice(p, p + this.i32[I_SLEN + i])
  }

  private arg(i: number): LuaValue {
    switch (this.i32[i]) {
      case T_FLOAT: return this.f64[i]
      case T_STR: return this.decode(this.i32[I_SPTR + i], this.i32[I_SLEN + i])
      case T_BOOL: return this.f64[i] !== 0
      default: return undefined
    }
  }

  /** Hot path: Lua `__host.<name>(...)` → JS. Returns result count, or -1 with message in slot 0. */
  private readonly dispatch = (id: number, argc: number): number => {
    if (this.f64.length === 0) this.views()
    const fn = this.fns[id]
    let r: unknown
    try {
      if (this.bytesArgs[id]) {
        const args = new Array(argc)
        for (let i = 0; i < argc; i++) args[i] = this.argBytes(i)
        r = fn.apply(undefined, args)
      } else switch (argc) {
        case 0: r = fn(); break
        case 1: r = fn(this.arg(0)); break
        case 2: r = fn(this.arg(0), this.arg(1)); break
        case 3: r = fn(this.arg(0), this.arg(1), this.arg(2)); break
        case 4: r = fn(this.arg(0), this.arg(1), this.arg(2), this.arg(3)); break
        case 5: r = fn(this.arg(0), this.arg(1), this.arg(2), this.arg(3), this.arg(4)); break
        case 6: r = fn(this.arg(0), this.arg(1), this.arg(2), this.arg(3), this.arg(4), this.arg(5)); break
        default: {
          const args = new Array(argc)
          for (let i = 0; i < argc; i++) args[i] = this.arg(i)
          r = fn.apply(undefined, args)
        }
      }
      if (r === undefined) return 0
      if (this.f64.length === 0) this.views()  // fn may have re-entered Lua and grown memory
      return this.results(r, this.floatResults[id])
    } catch (e) {
      try {
        this.views()
        const len = this.stage([errorMessage(e)])
        this.i32[0] = T_STR
        this.i32[I_SPTR] = this.i32[I_STRBUF]
        this.i32[I_SLEN] = len
      } catch (e2) {
        this.i32[0] = T_STR
        this.i32[I_SPTR] = this.i32[I_STRBUF]
        this.i32[I_SLEN] = 0
      }
      return -1
    }
  }

  private results(r: unknown, float: boolean): number {
    if (Array.isArray(r)) {
      const n = r.length
      if (n > MAX_RESULTS) throw new Error(`host function returned ${n} values (max ${MAX_RESULTS})`)
      let need = 0
      for (let i = 0; i < n; i++) {
        const v = r[i]
        if (typeof v === 'string') need += v.length * 3
        else if (v instanceof Uint8Array) need += v.length
      }
      if (need) this.reserve(need)
      let off = this.i32[I_STRBUF]
      for (let i = 0; i < n; i++) off = this.put(i, r[i], float, off)
      return n
    }
    if (typeof r === 'string') this.reserve(r.length * 3)
    else if (r instanceof Uint8Array) this.reserve(r.length)
    this.put(0, r, float, this.i32[I_STRBUF])
    return 1
  }

  private put(i: number, v: unknown, float: boolean, off: number): number {
    switch (typeof v) {
      case 'number':
        this.f64[i] = v
        this.i32[i] = float ? T_FLOAT : numberTag(v)
        return off
      case 'string': {
        const len = this.encodeInto(v, off)
        this.i32[i] = T_STR
        this.i32[I_SPTR + i] = off
        this.i32[I_SLEN + i] = len
        return off + len
      }
      case 'boolean':
        this.f64[i] = v ? 1 : 0
        this.i32[i] = T_BOOL
        return off
      default:
        if (v instanceof Uint8Array) {
          this.u8.set(v, off)
          this.i32[i] = T_STR
          this.i32[I_SPTR + i] = off
          this.i32[I_SLEN + i] = v.length
          return off + v.length
        }
        if (v !== undefined && v !== null) throw new TypeError(`host function returned a ${typeof v} (only nil/boolean/number/string/Uint8Array)`)
        this.i32[i] = T_NIL
        return off
    }
  }

  /** Module-map lookup for require(); copies the source into a malloc'd buffer host.c frees. */
  private readonly findModule = (ptr: number, len: number): number => {
    try {
      if (this.f64.length === 0) this.views()
      const src = this.modules.get(this.decode(ptr, len))
      if (src === undefined) return -1
      const bytes = typeof src === 'string' ? this.encoder.encode(src) : src
      const p = this.module._malloc(bytes.length + 1)
      if (!p) return -1
      this.views()
      this.u8.set(bytes, p)
      this.i32[I_SPTR] = p
      this.i32[I_SLEN] = bytes.length
      return 0
    } catch (e) {
      return -1
    }
  }
}
