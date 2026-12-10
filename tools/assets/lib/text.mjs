// Safe whitespace minifiers. Values are never re-serialized (numbers keep their exact
// spelling, so Lua/cjson integer-vs-float semantics are unchanged).

/** Drop whitespace outside JSON strings. Throws if the result is not valid JSON. */
export function minifyJson(text) {
  let out = ''
  let inStr = false
  for (let i = 0; i < text.length; i++) {
    const c = text[i]
    if (inStr) {
      out += c
      if (c === '\\') { out += text[++i] ?? '' } else if (c === '"') inStr = false
    } else if (c === '"') { inStr = true; out += c } else if (c !== ' ' && c !== '\n' && c !== '\r' && c !== '\t') out += c
  }
  JSON.parse(out)
  return out
}

/**
 * Urho data XML (materials, prefabs, texture params, scenes): strip comments and whitespace-only
 * text between tags. Leaves the document untouched if it has CDATA / processing content we don't know.
 */
export function minifyXml(text) {
  if (text.includes('<![CDATA[') || text.includes('<!DOCTYPE')) return text
  let out = ''
  let i = 0
  const n = text.length
  while (i < n) {
    if (text.startsWith('<!--', i)) {
      const end = text.indexOf('-->', i + 4)
      if (end < 0) return text
      i = end + 3
      continue
    }
    if (text[i] === '<') {
      // copy the tag verbatim, honouring quoted attribute values
      let j = i + 1, quote = ''
      while (j < n) {
        const c = text[j]
        if (quote) { if (c === quote) quote = '' } else if (c === '"' || c === "'") quote = c
        else if (c === '>') break
        j++
      }
      if (j >= n) return text
      out += text.slice(i, j + 1)
      i = j + 1
      continue
    }
    // text node: keep unless whitespace-only
    let j = i
    while (j < n && text[j] !== '<') j++
    const t = text.slice(i, j)
    if (t.trim()) out += t
    i = j
  }
  return out
}

export function minifyText(path, text) {
  const lower = path.toLowerCase()
  if (lower.endsWith('.json')) {
    try { return minifyJson(text) } catch { return text }
  }
  if (/\.(xml|prefab|lodgroup|material)$/.test(lower) && text.trimStart().startsWith('<')) return minifyXml(text)
  return text
}
