// Self-contained WebAssembly feature scanner (no dependencies): decodes every section and every
// instruction of every function body and reports which post-MVP features the module uses.
// Browser floor for this project: Android Chrome/WebView 80, iOS Safari 15.
//   allowed  : sign-ext (Chrome 74), mutable-globals (74), nontrapping-fptoint (75), bulk-memory (75)
//   forbidden: SIMD, exceptions, tail calls, threads/atomics, reference types, multi-value (85),
//              BigInt↔i64 at the JS boundary (85), memory64, GC
// Usage: node runtime/yoga/wasm-features.mjs <file.wasm | bundle.js containing a base64 wasm>

export const ALLOWED = new Set(['sign-ext', 'mutable-globals', 'nontrapping-fptoint', 'bulk-memory'])

export function scanWasm(bytes) {
  const u8 = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes)
  let p = 0
  const features = new Map() // name -> first-seen note
  const use = (f, note) => { if (!features.has(f)) features.set(f, note) }
  const byte = () => { if (p >= u8.length) throw new Error('unexpected end'); return u8[p++] }
  const leb = () => { let r = 0, s = 0, b; do { b = byte(); r += (b & 0x7f) * 2 ** s; s += 7 } while (b & 0x80); return r }
  const sleb = () => { let r = 0n, s = 0n, b; do { b = byte(); r |= BigInt(b & 0x7f) << s; s += 7n } while (b & 0x80); if (b & 0x40) r -= 1n << s; return r }
  const name = () => { const n = leb(); const s = new TextDecoder().decode(u8.subarray(p, p + n)); p += n; return s }
  const valtype = (t, where) => {
    if (t === 0x7b) use('simd', where)
    else if (t === 0x70 || t === 0x6f) use('reference-types', where)
    else if (t < 0x7c || t > 0x7f) use('unknown-valtype', `${where}: 0x${t.toString(16)}`)
    return t
  }

  const tableType = (t, where) => { if (t !== 0x70) use('reference-types', `${where}: element type 0x${t.toString(16)}`) }

  if (u8[0] !== 0 || u8[1] !== 0x61 || u8[2] !== 0x73 || u8[3] !== 0x6d) throw new Error('not a wasm module')
  p = 8
  const types = [] // { params: [], results: [] }
  const funcTypeIdx = [] // imported funcs first, then defined
  const imports = []
  const exports = []
  let nTables = 0
  const globalsMut = [] // defined globals
  let nImportedGlobals = 0
  const exportedGlobals = []
  while (p < u8.length) {
    const id = byte()
    const size = leb()
    const end = p + size
    if (id === 1) { // type
      const n = leb()
      for (let i = 0; i < n; i++) {
        const form = byte()
        if (form !== 0x60) { use('gc', `type form 0x${form.toString(16)}`); p = end; break }
        const params = []; const results = []
        for (let k = leb(); k > 0; k--) params.push(valtype(byte(), `type ${i}`))
        for (let k = leb(); k > 0; k--) results.push(valtype(byte(), `type ${i}`))
        if (results.length > 1) use('multi-value', `type ${i} has ${results.length} results`)
        types.push({ params, results })
      }
    } else if (id === 2) { // import
      for (let n = leb(); n > 0; n--) {
        const mod = name(), field = name(), kind = byte()
        if (kind === 0) { const t = leb(); funcTypeIdx.push(t); imports.push({ mod, field, kind, type: t }) }
        else if (kind === 1) { tableType(byte(), 'table import'); const fl = leb(); leb(); if (fl & 1) leb(); nTables++ }
        else if (kind === 2) { const fl = leb(); leb(); if (fl & 1) leb(); if (fl & 2) use('threads', 'shared memory import'); if (fl & 4) use('memory64', 'memory import') }
        else if (kind === 3) { valtype(byte(), 'global import'); const mut = byte(); nImportedGlobals++; if (mut) use('mutable-globals', `import ${mod}.${field}`) }
        else if (kind === 4) { use('exceptions', `tag import ${mod}.${field}`); byte(); leb() }
        else throw new Error('bad import kind ' + kind)
      }
    } else if (id === 3) { // function
      for (let n = leb(); n > 0; n--) funcTypeIdx.push(leb())
    } else if (id === 4) { // table
      for (let n = leb(); n > 0; n--) { tableType(byte(), 'table'); const fl = leb(); leb(); if (fl & 1) leb(); nTables++ }
      if (nTables > 1) use('reference-types', 'multiple tables')
    } else if (id === 5) { // memory
      for (let n = leb(); n > 0; n--) { const fl = leb(); leb(); if (fl & 1) leb(); if (fl & 2) use('threads', 'shared memory'); if (fl & 4) use('memory64', 'memory64') }
    } else if (id === 6) { // global
      for (let n = leb(), i = 0; i < n; i++) {
        valtype(byte(), `global ${i}`)
        globalsMut.push(byte())
        for (;;) {
          const op = byte()
          if (op === 0x0b) break
          if (op === 0x41 || op === 0x42) sleb()
          else if (op === 0x43) p += 4
          else if (op === 0x44) p += 8
          else if (op === 0x23 || op === 0xd2) leb()
          else if (op === 0xd0) byte()
          else if (op === 0xfd) { use('simd', `global ${i} init`); p = end; break }
          else use('extended-const', `global ${i} init op 0x${op.toString(16)}`)
        }
      }
    } else if (id === 9) { // element: flags of the first segment
      if (leb() > 0 && leb() !== 0) use('bulk-memory', 'non-MVP element segment')
    } else if (id === 11) { // data
      for (let n = leb(); n > 0; n--) {
        const fl = leb()
        if (fl === 1) use('bulk-memory', 'passive data segment')
        if (fl === 2) leb()
        if (fl !== 1) { for (;;) { const op = byte(); if (op === 0x0b) break; if (op === 0x41 || op === 0x42) sleb(); else if (op === 0x23) leb(); else p += op === 0x43 ? 4 : op === 0x44 ? 8 : 0 } }
        const len = leb() // (not `p += leb()`: that reads p before leb() advances it)
        p += len
      }
    } else if (id === 12) {
      use('bulk-memory', 'data count section')
    } else if (id === 7) { // export
      for (let n = leb(); n > 0; n--) {
        const field = name(), kind = byte(), idx = leb()
        exports.push({ field, kind, idx })
        if (kind === 3) exportedGlobals.push({ field, idx })
      }
    } else if (id === 13) {
      use('exceptions', 'tag section')
    } else if (id === 10) { // code
      const n = leb()
      const nImportedFuncs = imports.filter(i => i.kind === 0).length
      for (let f = 0; f < n; f++) {
        const bodySize = leb()
        const bodyEnd = p + bodySize
        for (let k = leb(); k > 0; k--) { leb(); valtype(byte(), `func ${nImportedFuncs + f} locals`) }
        scanExpr(bodyEnd, `func ${nImportedFuncs + f}`)
        p = bodyEnd
      }
    }
    p = end
  }

  function blocktype(where) {
    const b = u8[p]
    if (b === 0x40) { p++; return }
    if (b >= 0x6f && b <= 0x7f) { valtype(byte(), where); return }
    const t = Number(sleb())
    const ty = types[t]
    if (!ty || ty.params.length > 0 || ty.results.length > 1) use('multi-value', `${where}: block type index ${t}`)
  }

  function memarg() { leb(); leb() }

  function scanExpr(end, where) {
    while (p < end) {
      const op = byte()
      if (op === 0x02 || op === 0x03 || op === 0x04) blocktype(where)
      else if (op === 0x0c || op === 0x0d) leb()
      else if (op === 0x0e) { for (let n = leb(); n > 0; n--) leb(); leb() }
      else if (op === 0x10) leb()
      else if (op === 0x11) { leb(); const tbl = leb(); if (tbl !== 0) use('reference-types', `${where}: call_indirect table ${tbl}`) }
      else if (op === 0x12 || op === 0x13) { use('tail-call', where); leb(); if (op === 0x13) leb() }
      else if (op === 0x06) { use('exceptions', `${where}: try`); blocktype(where) }
      else if (op >= 0x07 && op <= 0x09) { use('exceptions', `${where}: opcode 0x0${op.toString(16)}`); leb() }
      else if (op === 0x18) { use('exceptions', `${where}: delegate`); leb() }
      else if (op === 0x19) use('exceptions', `${where}: catch_all`)
      else if (op === 0x1c) { use('reference-types', `${where}: typed select`); for (let n = leb(); n > 0; n--) valtype(byte(), where) }
      else if (op >= 0x20 && op <= 0x24) leb()
      else if (op === 0x25 || op === 0x26) { use('reference-types', `${where}: table.get/set`); leb() }
      else if (op >= 0x28 && op <= 0x3e) memarg()
      else if (op === 0x3f || op === 0x40) byte()
      else if (op === 0x41) sleb()
      else if (op === 0x42) sleb()
      else if (op === 0x43) p += 4
      else if (op === 0x44) p += 8
      else if (op >= 0xc0 && op <= 0xc4) use('sign-ext', `${where}: opcode 0x${op.toString(16)}`)
      else if (op === 0xd0) { use('reference-types', where); byte() }
      else if (op === 0xd1) use('reference-types', where)
      else if (op === 0xd2) { use('reference-types', where); leb() }
      else if (op === 0xfc) {
        const sub = leb()
        if (sub <= 7) use('nontrapping-fptoint', `${where}: 0xfc ${sub}`)
        else if (sub === 8) { use('bulk-memory', where); leb(); byte() }
        else if (sub === 9) { use('bulk-memory', where); leb() }
        else if (sub === 10) { use('bulk-memory', where); byte(); byte() }
        else if (sub === 11) { use('bulk-memory', where); byte() }
        else if (sub === 12 || sub === 14) { use('bulk-memory', where); leb(); leb() }
        else if (sub === 13) { use('bulk-memory', where); leb() }
        else if (sub >= 15 && sub <= 17) { use('reference-types', `${where}: table.grow/size/fill`); leb() }
        else { use('unknown', `${where}: 0xfc ${sub}`); return }
      } else if (op === 0xfd) { use('simd', where); return }
      else if (op === 0xfe) { use('threads', where); return }
      else if (op === 0xfb) { use('gc', where); return }
      else if (op <= 0x01 || op === 0x05 || op === 0x0b || op === 0x0f || op === 0x1a || op === 0x1b || (op >= 0x45 && op <= 0xbf)) { /* no immediates */ }
      else { use('unknown', `${where}: opcode 0x${op.toString(16)} at ${p - 1}`); return }
    }
  }

  for (const g of exportedGlobals) {
    if (globalsMut[g.idx - nImportedGlobals]) use('mutable-globals', `export ${g.field}`)
  }
  // JS-boundary i64 (needs BigInt integration, Chrome 85) on imported or exported functions
  const sigOf = (t) => types[t] || { params: [], results: [] }
  for (const im of imports) {
    if (im.kind !== 0) continue
    const s = sigOf(im.type)
    if (s.params.includes(0x7e) || s.results.includes(0x7e)) use('bigint-i64-boundary', `import ${im.mod}.${im.field}`)
  }
  for (const ex of exports) {
    if (ex.kind !== 0) continue
    const s = sigOf(funcTypeIdx[ex.idx])
    if (s.params.includes(0x7e) || s.results.includes(0x7e)) use('bigint-i64-boundary', `export ${ex.field}`)
  }
  return { features, imports: imports.length, exports: exports.length, functions: funcTypeIdx.length, types: types.length }
}

/** Extract the first long base64 wasm literal from a JS bundle. */
export function extractWasmFromJs(src) {
  const m = src.match(/data:application\/octet-stream;base64,([A-Za-z0-9+/]{1000,}={0,2})/) ||
    src.match(/"([A-Za-z0-9+/]{10000,}={0,2})"/)
  if (!m) return null
  return Uint8Array.from(Buffer.from(m[1], 'base64'))
}

export function report(bytes) {
  const r = scanWasm(bytes)
  const used = [...r.features.keys()]
  const bad = used.filter(f => !ALLOWED.has(f))
  return { ...r, used, bad, ok: bad.length === 0 }
}

// CLI
import { fileURLToPath } from 'node:url'
if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const { readFileSync } = await import('node:fs')
  const file = process.argv[2]
  if (!file) { console.error('usage: node wasm-features.mjs <file.wasm|bundle.js>'); process.exit(2) }
  const buf = readFileSync(file)
  const bytes = buf[0] === 0 && buf[1] === 0x61 ? new Uint8Array(buf) : extractWasmFromJs(buf.toString('utf8'))
  if (!bytes) { console.error('no wasm found in ' + file); process.exit(2) }
  const r = report(bytes)
  console.log(`wasm ${bytes.length} B, ${r.types} types, ${r.functions} functions, ${r.imports} imports, ${r.exports} exports`)
  for (const [f, note] of r.features) console.log(`${ALLOWED.has(f) ? 'ok  ' : 'BAD '} ${f}  (${note})`)
  console.log(r.ok ? 'Chrome 80 / Safari 15 compatible' : 'NOT compatible: ' + r.bad.join(', '))
  process.exit(r.ok ? 0 : 1)
}
