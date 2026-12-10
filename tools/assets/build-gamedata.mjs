// Asset pipeline: in-use original resources → .cache/gamedata/ (+ manifest.json, textpack.json).
//
//   node tools/assets/build-gamedata.mjs [--force] [--jobs N] [--no-baseline] [--quiet]
//
// Policies live in tools/assets/config.mjs. Every conversion is cached by content hash under
// .cache/gamedata-cache/ (key = input sha256 + policy + tool versions + encoder source hash), so
// re-runs only redo what changed. Output is deterministic (sorted, no timestamps).
process.env.UV_THREADPOOL_SIZE ||= String(Math.max(4, (await import('node:os')).cpus().length))

import { readFile, writeFile, mkdir, readdir, stat, rm } from 'node:fs/promises'
import { existsSync, readFileSync } from 'node:fs'
import { join, resolve, dirname, extname, relative } from 'node:path'
import { fileURLToPath } from 'node:url'
import { promisify } from 'node:util'
import zlib from 'node:zlib'
import { cpus } from 'node:os'
import { build } from 'esbuild'
import config from './config.mjs'
import { matchGlob, resolvePolicy, sha256, run, pool, MB, asciiPath, luaStringLiterals } from './lib/util.mjs'
import { toolVersions, probeImage, encodeWebp, probeAudio, encodeMp3, lameGapless } from './lib/media.mjs'
import { minifyText } from './lib/text.mjs'

const PIPELINE_VERSION = 'gamedata-1'
const ROOT = fileURLToPath(new URL('../../', import.meta.url))
const abs = p => resolve(ROOT, p)
const argv = process.argv.slice(2)
const FORCE = argv.includes('--force')
const QUIET = argv.includes('--quiet')
const NO_BASELINE = argv.includes('--no-baseline')
const JOBS = Number(argv[argv.indexOf('--jobs') + 1]) || Math.max(2, cpus().length)
const deflate = promisify(zlib.deflateRaw)
const log = (...a) => { if (!QUIET) console.log(...a) }
const t0 = Date.now()

const IMAGE_EXT = new Set(['.png', '.jpg', '.jpeg'])
const AUDIO_EXT = new Set(['.wav', '.ogg', '.mp3'])
const TEXT_EXT = new Set(['.xml', '.json', '.prefab', '.lodgroup', '.shader', '.material', '.txt', '.glsl', '.hlsl', '.fsm', '.blendspace', '.csv'])
const kindOf = p => {
  const e = extname(p).toLowerCase()
  if (IMAGE_EXT.has(e)) return 'image'
  if (AUDIO_EXT.has(e)) return 'audio'
  if (e === '.mdl') return 'model'
  if (e === '.ani') return 'animation'
  if (TEXT_EXT.has(e)) return 'text'
  if (e === '.ttf' || e === '.otf') return 'font'
  return 'binary'
}

// ---- helpers ---------------------------------------------------------------

async function walk(dir, base = dir, out = []) {
  let entries
  try { entries = await readdir(dir, { withFileTypes: true }) } catch { return out }
  for (const e of entries) {
    const full = join(dir, e.name)
    if (e.isDirectory()) { if (e.name !== '__pycache__' && !e.name.startsWith('.')) await walk(full, base, out) } else if (!e.name.endsWith('.meta') && e.name !== '.DS_Store') out.push(relative(base, full).split('\\').join('/'))
  }
  return out
}

const cacheDir = abs(config.cache)
const objDir = join(cacheDir, 'obj')
await mkdir(objDir, { recursive: true })
const loadJson = async (p, fallback) => { try { return JSON.parse(await readFile(p, 'utf8')) } catch { return fallback } }
const hashIndexFile = join(cacheDir, 'input-hashes.json')
const deflateIndexFile = join(cacheDir, 'deflate-sizes.json')
const hashIndex = FORCE ? {} : await loadJson(hashIndexFile, {})
const deflateIndex = await loadJson(deflateIndexFile, {})

/** sha256 of a file, cached by (path, size, mtime). */
async function fileHash(full) {
  const st = await stat(full)
  const k = full
  const hit = hashIndex[k]
  if (hit && hit.size === st.size && hit.mtime === st.mtimeMs) return hit.sha
  const sha = sha256(await readFile(full))
  hashIndex[k] = { size: st.size, mtime: st.mtimeMs, sha }
  return sha
}

async function deflatedSize(sha, getBytes) {
  if (deflateIndex[sha] !== undefined) return deflateIndex[sha]
  const bytes = await getBytes()
  const n = (await deflate(bytes, { level: 9 })).length
  deflateIndex[sha] = n
  return n
}

/** Cached conversion: returns { bytes, meta }. */
async function cached(key, ext, produce) {
  const file = join(objDir, key + ext), metaFile = file + '.json'
  if (!FORCE && existsSync(file) && existsSync(metaFile)) return { bytes: await readFile(file), meta: JSON.parse(await readFile(metaFile, 'utf8')), hit: true }
  const { bytes, meta } = await produce()
  await writeFile(file, bytes)
  await writeFile(metaFile, JSON.stringify(meta))
  return { bytes, meta, hit: false }
}

// ---- 1. in-use set -----------------------------------------------------------

const inventory = JSON.parse(await readFile(abs(config.inventory), 'utf8'))
const sourceRoot = abs(config.source)
const sourceFiles = await walk(sourceRoot)
const sourceSet = new Set(sourceFiles)
const reasons = new Map() // path → why it is shipped
for (const p of Object.keys(inventory.assets)) reasons.set(p, 'inventory:' + inventory.assets[p].how)
for (const inc of config.include || []) {
  if (/[*?{]/.test(inc)) { for (const f of sourceFiles) if (matchGlob(inc, f) && !reasons.has(f)) reasons.set(f, 'config.include') } else if (!reasons.has(inc)) reasons.set(inc, 'config.include')
}
const excluded = []
for (const p of [...reasons.keys()]) if ((config.exclude || []).some(g => matchGlob(g, p))) { reasons.delete(p); excluded.push(p) }

// Lua literals (font charset + engine file references)
const luaLiterals = []
for (const m of inventory.modules || []) luaLiterals.push(...luaStringLiterals(await readFile(join(abs(config.lua.scripts), m.path), 'utf8')))
const libLuaFiles = []
for (const lib of config.lua.libs || []) {
  for (const f of await walk(abs(lib))) {
    if (!f.endsWith('.lua') || (config.lua.libsExclude || []).some(g => matchGlob(g, f))) continue
    libLuaFiles.push(join(abs(lib), f))
  }
}
for (const f of libLuaFiles) luaLiterals.push(...luaStringLiterals(await readFile(f, 'utf8')))
const literalSet = new Set(luaLiterals.map(s => s.trim().replace(/^\/+/, '')))

// resolve sources (game assets first, then engine roots)
const extraRoots = (config.extraRoots || []).map(r => ({ ...r, abs: abs(r.root) }))
const extraIndex = []
for (const r of extraRoots) extraIndex.push({ root: r, files: await walk(r.abs) })
function locate(p) {
  if (sourceSet.has(p)) return join(sourceRoot, p)
  for (const { root, files } of extraIndex) if (files.includes(p)) return join(root.abs, p)
  return null
}

const fontPath = config.font?.path
const textOf = async p => { const f = locate(p); return f ? readFile(f, 'utf8') : '' }

// engine files named by Lua literals or by in-use text assets; texture parameter sidecars
async function autoInclude() {
  const textBlobs = []
  for (const p of reasons.keys()) if (kindOf(p) === 'text') textBlobs.push(await textOf(p))
  const blob = textBlobs.join('\n')
  for (const { root, files } of extraIndex) {
    if (!root.autoReferenced) continue
    for (const f of files) {
      if (reasons.has(f) || sourceSet.has(f)) continue
      if (literalSet.has(f)) reasons.set(f, `engine:${root.root} (Lua literal)`)
      else if (blob.includes(f)) reasons.set(f, `engine:${root.root} (referenced by text asset)`)
    }
  }
  // Urho loads "<name>.xml" next to a texture as its parameter file.
  for (const p of [...reasons.keys()]) {
    if (kindOf(p) !== 'image') continue
    const side = p.replace(/\.[^.]+$/, '.xml')
    if (!reasons.has(side) && locate(side)) reasons.set(side, 'texture parameters of ' + p)
  }
}
await autoInclude()

// uuid:// references (Maker editor imports) → original paths, via the .meta sidecars
const uuids = {}
{
  const refs = new Set()
  for (const p of reasons.keys()) if (kindOf(p) === 'text') for (const m of (await textOf(p)).matchAll(/uuid:\/\/([A-Za-z0-9_-]+)/g)) refs.add(m[1])
  if (refs.size) {
    const byUuid = new Map()
    await pool(sourceFiles, async f => {
      try {
        const meta = JSON.parse(await readFile(join(sourceRoot, f + '.meta'), 'utf8'))
        if (meta && refs.has(meta.uuid)) byUuid.set(meta.uuid, f)
      } catch { /* no sidecar */ }
    }, 32)
    for (const u of [...refs].sort()) {
      const p = byUuid.get(u)
      if (!p) { console.warn(`warning: uuid://${u} not found`); continue }
      uuids[u] = p
      if (!reasons.has(p)) reasons.set(p, `uuid://${u}`)
    }
  }
}

const allPaths = [...reasons.keys()].filter(p => p !== fontPath).sort()
const missing = allPaths.filter(p => !locate(p))
if (missing.length) console.warn(`warning: ${missing.length} in-use paths have no source file:\n  ` + missing.slice(0, 20).join('\n  '))
const paths = allPaths.filter(p => locate(p))
log(`in-use: ${paths.length} files (${Object.keys(inventory.assets).length} inventory, ${paths.length - Object.keys(inventory.assets).length + excluded.length} added, ${excluded.length} excluded)`)

// ---- 2. tools ----------------------------------------------------------------

const tools = await toolVersions()
if (/missing/.test(tools.magick) || /missing/.test(tools.ffmpeg)) throw new Error('ImageMagick (magick) and ffmpeg are required')
const encoderSrc = ['tools/assets/lib/mdl-encode.ts', 'assets/scripts/host/res/MdlCompact.ts', 'assets/scripts/host/res/Mdl.ts', 'assets/scripts/host/res/MdlFormat.ts']
const encoderHash = sha256(...await Promise.all(encoderSrc.map(f => readFile(abs(f)))))
const bundled = await build({ entryPoints: [abs('tools/assets/lib/models-entry.ts')], bundle: true, format: 'esm', platform: 'node', write: false, logLevel: 'error' })
const M = await import('data:text/javascript;base64,' + Buffer.from(bundled.outputFiles[0].contents).toString('base64'))
const tmpDir = join(cacheDir, 'tmp')
await mkdir(tmpDir, { recursive: true })

// ---- 3. convert --------------------------------------------------------------

const loops = new Set(config.audio?.loops || [])
const entries = {} // path → manifest entry (without out/bytes until written)
const outputs = new Map() // path → { bytes, ext, meta }
const texts = {} // path → minified text (text pack)
const stats = { hits: 0, misses: 0 }
let done = 0
const progress = () => { done++; if (!QUIET && (done % 200 === 0 || done === paths.length)) process.stdout.write(`  ${done}/${paths.length} (${((Date.now() - t0) / 1000).toFixed(0)}s)\n`) }

async function convert(p) {
  const src = locate(p)
  const kind = kindOf(p)
  const inSha = await fileHash(src)
  const tag = (pol, tool) => sha256(PIPELINE_VERSION, kind, JSON.stringify(pol), tool, inSha)
  let res
  if (kind === 'image') {
    const pol = resolvePolicy(config.images, p)
    res = await cached(tag(pol, tools.magick), '.webp', async () => {
      const info = await probeImage(src)
      const enc = await encodeWebp(src, join(tmpDir, inSha.slice(0, 16) + '-' + Math.random().toString(36).slice(2) + '.webp'), info, pol)
      return { bytes: enc.bytes, meta: { width: enc.width, height: enc.height, srcWidth: info.width, srcHeight: info.height, hasAlpha: info.hasAlpha } }
    })
    outputs.set(p, { bytes: res.bytes, ext: '.webp' })
    entries[p] = { kind, ...res.meta }
  } else if (kind === 'audio') {
    const pol = resolvePolicy(config.audio, p)
    res = await cached(tag(pol, tools.ffmpeg), '.mp3', async () => {
      const info = await probeAudio(src)
      const bytes = await encodeMp3(src, join(tmpDir, inSha.slice(0, 16) + '-' + Math.random().toString(36).slice(2) + '.mp3'), pol)
      const gap = lameGapless(bytes)
      return { bytes, meta: { samples: Math.round(info.samples * pol.sampleRate / info.sampleRate), sampleRate: pol.sampleRate, channels: pol.channels, duration: +info.duration.toFixed(6), srcChannels: info.channels, srcSampleRate: info.sampleRate, mp3: gap ? { delay: gap.delay, padding: gap.padding } : null } }
    })
    outputs.set(p, { bytes: res.bytes, ext: '.mp3' })
    entries[p] = { kind, ...res.meta, ...(loops.has(p) ? { loop: true } : {}) }
  } else if (kind === 'model') {
    const pol = resolvePolicy(config.models, p)
    res = await cached(tag(pol, encoderHash), pol.format === 'umdz' ? '.mdz' : '.mdl', async () => {
      const raw = await readFile(src)
      const model = M.parseMdl(raw)
      const meta = modelStats(model)
      if (pol.format !== 'umdz') return { bytes: raw, meta: { ...meta, format: model.format } }
      const { bytes } = M.encodeCompactModel(M.parseMdl(raw), pol)
      return { bytes: Buffer.from(bytes), meta: { ...meta, format: 'UMDZ' } }
    })
    outputs.set(p, { bytes: res.bytes, ext: pol.format === 'umdz' ? '.mdz' : '.mdl' })
    entries[p] = { kind, ...res.meta }
  } else if (kind === 'animation') {
    const raw = await readFile(src)
    const a = M.parseAni(raw)
    outputs.set(p, { bytes: raw, ext: extname(p) })
    entries[p] = { kind, tracks: a.tracks.length, length: a.length }
    res = { hit: true }
  } else if (kind === 'text') {
    const raw = await readFile(src)
    const text = raw.toString('utf8')
    const valid = Buffer.from(text, 'utf8').equals(raw)
    const min = valid ? minifyText(p, text) : null
    if (config.textPack && valid) {
      texts[p] = min
      entries[p] = { kind, packed: true, srcBytes: raw.length }
    } else {
      outputs.set(p, { bytes: valid ? Buffer.from(min, 'utf8') : raw, ext: extname(p) })
      entries[p] = { kind }
    }
    res = { hit: true }
  } else {
    outputs.set(p, { bytes: await readFile(src), ext: extname(p) })
    entries[p] = { kind }
    res = { hit: true }
  }
  if (res.hit) stats.hits++; else stats.misses++
  progress()
}

function modelStats(m) {
  const lods = Math.max(0, ...m.geometries.map(g => g.lods.length))
  return {
    vertices: m.vertexBuffers.reduce((s, vb) => s + vb.vertexCount, 0),
    triangles: M.triangleCount(m),
    geometries: m.geometries.length,
    lods,
    bones: m.bones.length,
    morphs: m.morphs.length,
    skinned: M.isSkinned(m),
    maxVertexBuffer: Math.max(0, ...m.vertexBuffers.map(vb => vb.vertexCount)),
    bbox: [...m.boundingBox.min, ...m.boundingBox.max].map(v => +v.toFixed(4)),
  }
}

log(`converting (${JOBS} jobs)…`)
// models are CPU-bound in-process; media jobs are child processes
const heavy = paths.filter(p => kindOf(p) === 'image' || kindOf(p) === 'audio')
const light = paths.filter(p => !(kindOf(p) === 'image' || kindOf(p) === 'audio'))
await Promise.all([pool(heavy, convert, JOBS), (async () => { for (const p of light) await convert(p) })()])

// ---- 4. font -----------------------------------------------------------------

let fontEntry = null
let fontChars = ''
if (config.font) {
  const f = config.font
  const chars = new Set()
  const add = s => { for (const ch of s) { const cp = ch.codePointAt(0); if (cp >= 0x20 && cp !== 0x7f && !(cp >= 0xd800 && cp <= 0xdfff)) chars.add(ch) } }
  for (const s of luaLiterals) add(s)
  for (const p of paths) if (kindOf(p) === 'text' && texts[p] !== undefined) add(texts[p])
  for (const [a, b] of f.ranges || []) for (let cp = a; cp <= b; cp++) chars.add(String.fromCodePoint(cp))
  add(f.extraText || '')
  fontChars = [...chars].sort((x, y) => x.codePointAt(0) - y.codePointAt(0)).join('')
  const fontSrc = abs(f.source)
  const fontSha = await fileHash(fontSrc)
  const subsetScript = abs('tools/assets/lib/font_subset.py')
  const key = sha256(PIPELINE_VERSION, 'font', fontSha, fontChars, readFileSync(subsetScript, 'utf8'))
  const py = join(abs(config.venv), 'bin', 'python')
  const fontExt = f.out.endsWith('.woff2') ? '.woff2' : '.ttf'
  const res = await cached(key + fontExt, fontExt, async () => {
    if (!existsSync(py)) {
      log(`creating ${config.venv} (fonttools, brotli)…`)
      await run('python3', ['-m', 'venv', abs(config.venv)])
      await run(py, ['-m', 'pip', 'install', '-q', 'fonttools', 'brotli'])
    }
    const charsFile = join(tmpDir, 'font-chars.txt')
    const outFile = join(tmpDir, 'font' + fontExt)
    await writeFile(charsFile, fontChars)
    const { stdout } = await run(py, ['-I', subsetScript, fontSrc, charsFile, outFile])
    const meta = JSON.parse(stdout.toString())
    const bytes = await readFile(outFile)
    await rm(outFile, { force: true })
    return { bytes, meta }
  })
  outputs.set(f.path, { bytes: res.bytes, ext: fontExt, fixedOut: f.out })
  // `family` = the CSS family to register (config); `fontName` = name table family of the file
  fontEntry = { kind: 'font', format: fontExt === '.woff2' ? 'woff2' : 'ttf', ...res.meta, fontName: res.meta.family, family: f.family || res.meta.family, srcBytes: (await stat(fontSrc)).size }
  entries[f.path] = fontEntry
  // 回退字体（如 Twemoji）：与主字体同一字符表子集化，只留下它实际有的字形；运行时作为每个字体的缺字兜底
  for (const fb of f.fallbacks || []) {
    const fbSrc = abs(fb.source)
    const fbKey = sha256(PIPELINE_VERSION, 'font-fallback', await fileHash(fbSrc), fontChars, readFileSync(subsetScript, 'utf8'))
    const fbRes = await cached(fbKey + '.ttf', '.ttf', async () => {
      const charsFile = join(tmpDir, 'font-chars-fallback.txt')
      const outFile = join(tmpDir, 'font-fallback.ttf')
      await writeFile(charsFile, fontChars)
      const { stdout } = await run(py, ['-I', subsetScript, fbSrc, charsFile, outFile])
      const meta = JSON.parse(stdout.toString())
      const bytes = await readFile(outFile)
      await rm(outFile, { force: true })
      return { bytes, meta }
    })
    outputs.set(fb.path, { bytes: fbRes.bytes, ext: '.ttf', fixedOut: fb.out })
    entries[fb.path] = { kind: 'font', format: 'ttf', ...fbRes.meta, fontName: fbRes.meta.family, family: fb.family || fbRes.meta.family, srcBytes: (await stat(fbSrc)).size }
  }
  await writeFile(join(cacheDir, 'font-chars.txt'), fontChars)
}

// ---- 5. outputs: naming, dedupe, write -------------------------------------------

const outDir = abs(config.out)
await mkdir(outDir, { recursive: true })
const outNames = new Map()
// 233 bundle-check 只收这些扩展名；其余（.mdz/.mdl/.ani …）补 .bin。运行时按清单里的 out 加载，不看扩展名。
const SHIP_EXT = new Set('.html .js .mjs .css .json .png .jpg .jpeg .webp .svg .ico .woff .woff2 .ttf .otf .mp3 .ogg .wav .m4a .mp4 .webm .gif .bin .txt .md .xml .atlas .fnt'.split(' '))
const shipName = n => SHIP_EXT.has(extname(n).toLowerCase()) ? n : n + '.bin'
{
  const want = new Map()
  for (const [p, o] of outputs) {
    const name = shipName(o.fixedOut || asciiPath(p.replace(/\.[^./]+$/, '') + o.ext))
    if (!want.has(name)) want.set(name, [])
    want.get(name).push(p)
  }
  for (const [name, ps] of want) {
    if (ps.length === 1) outNames.set(ps[0], name)
    else for (const p of ps) outNames.set(p, shipName(asciiPath(p + outputs.get(p).ext))) // a.png + a.jpg → a.png.webp, a.jpg.webp
  }
}
const written = new Map() // out → { bytes, sha }
const byContent = new Map() // sha → out
for (const p of [...outputs.keys()].sort()) {
  const o = outputs.get(p)
  const sha = sha256(o.bytes)
  let out = outNames.get(p)
  if (config.dedupe && byContent.has(sha)) out = byContent.get(sha)
  else { byContent.set(sha, out); written.set(out, { bytes: o.bytes, sha }) }
  entries[p] = { out, bytes: o.bytes.length, ...entries[p] }
}
if (fontEntry) fontEntry = entries[config.font.path]
// font aliases: same shipped file under another original path (+ per-alias flags such as synthBold)
if (fontEntry) for (const [alias, extra] of Object.entries(config.font.aliases || {})) {
  entries[alias] = { ...fontEntry, ...extra, aliasOf: config.font.path }
}
// text pack
const TEXTPACK = 'textpack.json'
if (config.textPack) {
  const sorted = Object.fromEntries(Object.keys(texts).sort().map(k => [k, texts[k]]))
  const bytes = Buffer.from(JSON.stringify(sorted), 'utf8')
  written.set(TEXTPACK, { bytes, sha: sha256(bytes) })
  for (const p of Object.keys(texts)) entries[p] = { out: TEXTPACK, bytes: Buffer.byteLength(texts[p], 'utf8'), ...entries[p] }
}
// manifest
const manifest = {
  version: 1,
  pipeline: PIPELINE_VERSION,
  base: 'gamedata/',
  textPack: config.textPack ? TEXTPACK : null,
  files: Object.fromEntries(Object.keys(entries).sort().map(p => [p, entries[p]])),
  uuids,
}
const manifestBytes = Buffer.from(JSON.stringify(manifest), 'utf8')
written.set('manifest.json', { bytes: manifestBytes, sha: sha256(manifestBytes) })

// write changed files, delete stale ones
let changed = 0
for (const [out, { bytes }] of written) {
  if (!/^[A-Za-z0-9._\/-]+$/.test(out)) throw new Error('non-ASCII output path: ' + out)
  const file = join(outDir, out)
  try { const cur = await readFile(file); if (cur.equals(bytes)) continue } catch { /* new */ }
  await mkdir(dirname(file), { recursive: true })
  await writeFile(file, bytes)
  changed++
}
let removed = 0
for (const f of await walk(outDir)) if (!written.has(f)) { await rm(join(outDir, f)); removed++ }

// ---- 6. sizes, zip estimate, report ------------------------------------------------

const ZIP_PREFIX = 'gamedata/'
const zipEntry = (name, deflated) => deflated + 30 + 46 + 2 * Buffer.byteLength(ZIP_PREFIX + name)
const outInfo = await pool([...written.entries()], async ([out, { bytes, sha }]) => ({ out, bytes: bytes.length, zipped: zipEntry(out, await deflatedSize(sha, async () => bytes)) }), 16)
const zipTotal = outInfo.reduce((s, x) => s + x.zipped, 0) + 22
const rawTotal = outInfo.reduce((s, x) => s + x.bytes, 0)

// baseline: original in-use files (+ full TTF) as they would ship unconverted
let baseline = null
if (!NO_BASELINE) {
  const list = [...paths, ...(config.font ? [config.font.path] : [])]
  const rows = await pool(list, async p => {
    const full = p === config.font?.path ? abs(config.font.source) : locate(p)
    const sha = await fileHash(full)
    const size = (await stat(full)).size
    return { p, size, zipped: zipEntry(p, await deflatedSize(sha, () => readFile(full))) }
  }, 16)
  baseline = rows
}
await writeFile(hashIndexFile, JSON.stringify(hashIndex))
await writeFile(deflateIndexFile, JSON.stringify(deflateIndex))

const typeOf = p => {
  const k = kindOf(p)
  return k === 'image' ? extname(p).toLowerCase().replace('.jpeg', '.jpg') : k === 'text' ? 'text (xml/json/prefab/…)' : k === 'audio' ? '.wav' : k === 'model' ? '.mdl' : k === 'font' ? 'font' : extname(p)
}
const zipByOut = new Map(outInfo.map(x => [x.out, x]))
const byType = new Map()
const bump = (t, field, n) => { if (!byType.has(t)) byType.set(t, { files: 0, before: 0, beforeZip: 0, after: 0, afterZip: 0 }); byType.get(t)[field] += n }
if (baseline) for (const r of baseline) { const t = typeOf(r.p); bump(t, 'files', 1); bump(t, 'before', r.size); bump(t, 'beforeZip', r.zipped) }
const counted = new Set()
for (const [p, e] of Object.entries(entries)) {
  const t = typeOf(p)
  if (!baseline) bump(t, 'files', 1)
  if (counted.has(e.out)) continue
  counted.add(e.out)
  const z = zipByOut.get(e.out)
  if (e.out === TEXTPACK) continue
  bump(t, 'after', z.bytes); bump(t, 'afterZip', z.zipped)
}
for (const name of [TEXTPACK, 'manifest.json']) {
  const z = zipByOut.get(name)
  if (!z) continue
  const t = name === TEXTPACK ? 'text (xml/json/prefab/…)' : 'manifest.json'
  bump(t, 'after', z.bytes); bump(t, 'afterZip', z.zipped)
}

const models = Object.entries(entries).filter(([, e]) => e.kind === 'model')
const report = []
const mb = b => (b / 1e6).toFixed(1)
report.push('# 资源管线体积报告', '', `由 \`node tools/assets/build-gamedata.mjs\` 生成（${PIPELINE_VERSION}）。zip 估算 = 每个文件 deflate level 9（与 \`233 bundle-pack\` 相同）+ zip 头，路径前缀 \`gamedata/\`。`, '')
report.push(`- 在用资源：${paths.length} 个原路径（另含字体 1 个）；输出文件 ${written.size} 个（去重后，含 manifest/textpack）`)
if (baseline) report.push(`- **原样打包**：${mb(baseline.reduce((s, r) => s + r.size, 0))} MB，zip ≈ **${mb(baseline.reduce((s, r) => s + r.zipped, 0))} MB**`)
report.push(`- **管线输出**：${mb(rawTotal)} MB，zip ≈ **${mb(zipTotal)} MB**`, '')
report.push('## 按类型', '', '| 类型 | 文件数 | 原始 | 原始 zip | 输出 | 输出 zip |', '|---|---:|---:|---:|---:|---:|')
for (const [t, v] of [...byType.entries()].sort((a, b) => b[1].beforeZip - a[1].beforeZip || b[1].afterZip - a[1].afterZip)) {
  const sz = n => n >= 1e6 ? mb(n) + ' MB' : (n / 1e3).toFixed(0) + ' KB'
  report.push(`| ${t} | ${t === 'manifest.json' ? '(1)' : v.files} | ${baseline ? sz(v.before) : '—'} | ${baseline ? sz(v.beforeZip) : '—'} | ${sz(v.after)} | ${sz(v.afterZip)} |`)
}
report.push('', '## 输出最大的 30 个文件', '', '| 输出 | 体积 | zip | 原路径（之一） |', '|---|---:|---:|---|')
const firstSrc = new Map()
for (const [p, e] of Object.entries(entries)) if (!firstSrc.has(e.out)) firstSrc.set(e.out, p)
for (const x of [...outInfo].sort((a, b) => b.zipped - a.zipped).slice(0, 30)) report.push(`| \`${x.out}\` | ${(x.bytes / 1e3).toFixed(0)} KB | ${(x.zipped / 1e3).toFixed(0)} KB | \`${firstSrc.get(x.out) || '—'}\` |`)
// models
const tris = config.models.reportTris || 15000
report.push('', '## 模型', '', `- ${models.length} 个 .mdl；转为 UMDZ（量化 + 三角形重排，见 workstreams/assets.md）。`)
if (baseline) {
  const mb0 = baseline.filter(r => kindOf(r.p) === 'model')
  report.push(`- 原始 ${mb(mb0.reduce((s, r) => s + r.size, 0))} MB / zip ${mb(mb0.reduce((s, r) => s + r.zipped, 0))} MB → 输出 ${mb(byType.get('.mdl')?.after || 0)} MB / zip ${mb(byType.get('.mdl')?.afterZip || 0)} MB`)
}
const over64k = models.filter(([, e]) => e.maxVertexBuffer > 65535)
report.push(`- 单个顶点缓冲超过 65535 顶点：${over64k.length ? over64k.map(([p, e]) => `\`${p}\` (${e.maxVertexBuffer})`).join('、') : '无'}`)
report.push(`- 蒙皮模型：${models.filter(([, e]) => e.skinned).map(([p, e]) => `\`${p}\`（${e.bones} 骨骼）`).join('、') || '无'}；带 LOD：${models.filter(([, e]) => e.lods > 1).length} 个；morph：${models.filter(([, e]) => e.morphs).length} 个`)
report.push('', `### 面数最高的 30 个（≥ ${tris} 三角形的共 ${models.filter(([, e]) => e.triangles >= tris).length} 个）`, '', '| 模型 | 三角形 | 顶点 | 尺寸 (m) | 输出 |', '|---|---:|---:|---|---:|')
for (const [p, e] of [...models].sort((a, b) => b[1].triangles - a[1].triangles).slice(0, 30)) {
  const b = e.bbox
  report.push(`| \`${p}\` | ${e.triangles} | ${e.vertices} | ${(b[3] - b[0]).toFixed(2)}×${(b[4] - b[1]).toFixed(2)}×${(b[5] - b[2]).toFixed(2)} | ${(e.bytes / 1e3).toFixed(0)} KB |`)
}
// audio / font / misc
const audio = Object.entries(entries).filter(([, e]) => e.kind === 'audio')
report.push('', '## 音频', '', `- ${audio.length} 个 wav → mp3（单声道；音乐 96 kbps，音效 64 kbps）。循环：${audio.filter(([, e]) => e.loop).map(([p, e]) => `\`${p}\`（${e.duration.toFixed(2)} s，${e.samples} 样本）`).join('、')}`)
if (fontEntry) report.push('', '## 字体', '', `- \`${config.font.path}\` → \`${config.font.out}\`：${fontEntry.chars} 字符 / ${fontEntry.glyphs} 字形（原 ${fontEntry.glyphsFull}），${(fontEntry.srcBytes / 1e6).toFixed(1)} MB → ${(fontEntry.bytes / 1e3).toFixed(0)} KB。字符表：\`${config.cache}/font-chars.txt\`。字体缺字：${fontEntry.missing ? '`' + fontEntry.missing + '`' : '无'}`)
const nonAscii = Object.entries(entries).filter(([p]) => !/^[\x20-\x7e]*$/.test(p))
report.push('', '## 其他', '', `- 非 ASCII 原路径 → ASCII 输出：${nonAscii.length} 个（manifest 里查）`)
report.push(`- 额外加入（非清单）：${[...reasons.entries()].filter(([, r]) => !r.startsWith('inventory')).map(([p, r]) => `\`${p}\`（${r}）`).join('、') || '无'}`)
report.push(`- 去重：${outputs.size - [...written.keys()].filter(k => k !== TEXTPACK && k !== 'manifest.json').length} 个文件与其他文件内容相同，只发一份`)
if (missing.length) report.push(`- **缺源文件**：${missing.map(p => '`' + p + '`').join('、')}`)
if (excluded.length) report.push(`- 配置排除：${excluded.length} 个`)
await mkdir(dirname(abs(config.report)), { recursive: true })
await writeFile(abs(config.report), report.join('\n') + '\n')

log(`wrote ${changed} changed / ${written.size} files to ${relative(ROOT, outDir)} (removed ${removed} stale); cache ${stats.hits} hit / ${stats.misses} converted`)
if (baseline) log(`before: ${MB(baseline.reduce((s, r) => s + r.size, 0))} (zip ≈ ${MB(baseline.reduce((s, r) => s + r.zipped, 0))})`)
log(`after:  ${MB(rawTotal)} (zip ≈ ${MB(zipTotal)})   report: ${config.report}   ${((Date.now() - t0) / 1000).toFixed(1)}s`)
