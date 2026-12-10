// Small shared helpers for the asset pipeline (Node only).
import { createHash } from 'node:crypto'
import { spawn } from 'node:child_process'
import { cpus } from 'node:os'

/** Glob → RegExp. Supports `**`, `*`, `?`, `{a,b}`. Matches the whole path. */
export function globToRegExp(glob) {
  let re = ''
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i]
    if (c === '*') {
      if (glob[i + 1] === '*') {
        i++
        if (glob[i + 1] === '/') { i++; re += '(?:.*/)?' } else re += '.*'
      } else re += '[^/]*'
    } else if (c === '?') re += '[^/]'
    else if (c === '{') {
      const end = glob.indexOf('}', i)
      if (end < 0) { re += '\\{'; continue }
      re += '(?:' + glob.slice(i + 1, end).split(',').map(s => globToRegExp(s).source.slice(1, -1)).join('|') + ')'
      i = end
    } else re += /[.+^$()|[\]\\]/.test(c) ? '\\' + c : c
  }
  return new RegExp('^' + re + '$')
}

const globCache = new Map()
export function matchGlob(glob, path) {
  let re = globCache.get(glob)
  if (!re) { re = globToRegExp(glob); globCache.set(glob, re) }
  return re.test(path)
}

/** Merge `defaults` with every rule whose `match` (string or array) matches `path`, in order. */
export function resolvePolicy(section, path) {
  const out = { ...(section.defaults || {}) }
  for (const rule of section.rules || []) {
    const globs = Array.isArray(rule.match) ? rule.match : [rule.match]
    if (globs.some(g => matchGlob(g, path))) {
      for (const [k, v] of Object.entries(rule)) if (k !== 'match') out[k] = v
    }
  }
  return out
}

export const sha256 = (...parts) => {
  const h = createHash('sha256')
  for (const p of parts) h.update(typeof p === 'string' ? p : p)
  return h.digest('hex')
}

/** Run a command; resolve { code, stdout (Buffer), stderr (string) }; reject on spawn failure or non-zero exit. */
export function run(cmd, args, { input, allowFail = false } = {}) {
  return new Promise((resolve, reject) => {
    const p = spawn(cmd, args, { stdio: ['pipe', 'pipe', 'pipe'] })
    const out = [], err = []
    p.stdout.on('data', d => out.push(d))
    p.stderr.on('data', d => err.push(d))
    p.on('error', reject)
    p.on('close', code => {
      const res = { code, stdout: Buffer.concat(out), stderr: Buffer.concat(err).toString() }
      if (code !== 0 && !allowFail) reject(new Error(`${cmd} ${args.join(' ')} → exit ${code}\n${res.stderr.slice(-2000)}`))
      else resolve(res)
    })
    if (input) p.stdin.end(input); else p.stdin.end()
  })
}

/** Run async jobs with bounded concurrency; preserves result order. */
export async function pool(items, worker, concurrency = Math.max(2, cpus().length)) {
  const results = new Array(items.length)
  let next = 0
  const runners = Array.from({ length: Math.min(concurrency, items.length) }, async () => {
    for (;;) {
      const i = next++
      if (i >= items.length) return
      results[i] = await worker(items[i], i)
    }
  })
  await Promise.all(runners)
  return results
}

export const MB = b => (b / 1e6).toFixed(2) + ' MB'
export const KB = b => (b / 1e3).toFixed(1) + ' KB'

/**
 * ASCII-safe output path: every segment must match [A-Za-z0-9._-]; other segments are
 * replaced by "u_<sha1 prefix>" (+ the original extension if it is safe).
 */
export function asciiPath(path) {
  return path.split('/').map(seg => {
    if (/^[A-Za-z0-9._-]+$/.test(seg)) return seg
    const dot = seg.lastIndexOf('.')
    const ext = dot > 0 && /^\.[A-Za-z0-9]+$/.test(seg.slice(dot)) ? seg.slice(dot) : ''
    return 'u_' + createHash('sha1').update(seg).digest('hex').slice(0, 12) + ext
  }).join('/')
}

/**
 * Extract string literals from Lua source (long brackets, quoted strings with escapes decoded to UTF-8).
 * Comments are skipped.
 */
export function luaStringLiterals(text) {
  const out = []
  let i = 0
  const n = text.length
  while (i < n) {
    const c = text[i]
    if (c === '-' && text[i + 1] === '-') {
      const m = /^--\[(=*)\[/.exec(text.slice(i, i + 64))
      if (m) {
        const end = text.indexOf(']' + m[1] + ']', i)
        i = end < 0 ? n : end + m[1].length + 2
      } else {
        const end = text.indexOf('\n', i)
        i = end < 0 ? n : end
      }
      continue
    }
    if (c === '[') {
      const m = /^\[(=*)\[/.exec(text.slice(i, i + 64))
      if (m) {
        const end = text.indexOf(']' + m[1] + ']', i)
        const stop = end < 0 ? n : end
        out.push(text.slice(i + m[0].length, stop))
        i = stop + m[1].length + 2
        continue
      }
    }
    if (c === '"' || c === "'") {
      let j = i + 1
      const bytes = []
      const pushStr = s => { for (const b of Buffer.from(s, 'utf8')) bytes.push(b) }
      while (j < n && text[j] !== c && text[j] !== '\n') {
        if (text[j] === '\\' && j + 1 < n) {
          const e = text[j + 1]
          const simple = { n: 10, t: 9, r: 13, a: 7, b: 8, f: 12, v: 11, '\\': 92, '"': 34, "'": 39, '\n': 10 }
          if (e in simple) { bytes.push(simple[e]); j += 2 } else if (e === 'x') { bytes.push(parseInt(text.slice(j + 2, j + 4), 16) || 0); j += 4 } else if (e === 'u') {
            const m = /^\\u\{([0-9a-fA-F]+)\}/.exec(text.slice(j, j + 16))
            if (m) { pushStr(String.fromCodePoint(parseInt(m[1], 16))); j += m[0].length } else j += 2
          } else if (e === 'z') {
            j += 2
            while (j < n && /\s/.test(text[j])) j++
          } else if (/[0-9]/.test(e)) {
            const m = /^\\([0-9]{1,3})/.exec(text.slice(j, j + 4))
            bytes.push(Number(m[1]) & 255); j += m[0].length
          } else { pushStr(e); j += 2 }
        } else {
          const cp = text.codePointAt(j)
          const s = String.fromCodePoint(cp)
          pushStr(s)
          j += s.length
        }
      }
      out.push(Buffer.from(bytes).toString('utf8'))
      i = j + 1
      continue
    }
    i++
  }
  return out
}
