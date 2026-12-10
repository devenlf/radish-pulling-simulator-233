/**
 * NanoVG/fontstash text layout, environment-free (no DOM) so Node tests can run it.
 *
 * Ports fontstash's iterator/bounds and nanovg's nvgText / nvgTextBounds / nvgTextBox /
 * nvgTextBoxBounds / nvgTextBreakLines rules, including the UrhoX CJK break-width fix
 * (breakWidth recorded *before* the CJK char is added to the row). Deliberate differences:
 *  - advances are exact (font units → float px) instead of fontstash's per-glyph rounding to whole
 *    device pixels; Canvas fillText positions glyphs the same way, so measure == render.
 *  - glyph quads (used for ink bounds) are the outline xMin/xMax plus 1 device px padding each
 *    side, without fontstash's pixel snapping.
 */
import { TtfFont } from './TtfFont'
import {
  ALIGN_BASELINE, ALIGN_BOTTOM, ALIGN_CENTER, ALIGN_CENTER_VISUAL, ALIGN_LEFT, ALIGN_MIDDLE, ALIGN_RIGHT, ALIGN_TOP,
} from './Util'

/** MiSans-Regular: hhea ascender 1160, descender -288, lineGap 0, unitsPerEm 1000. */
export const DEFAULT_ASCENDER = 1160 / 1448
export const DEFAULT_DESCENDER = -288 / 1448

/** One loaded font file (shared by every context/font name that points at the same path). */
export class FontFile {
  ttf: TtfFont | null = null
  /** fontstash-normalised metrics: (asc+gap)/(asc+gap-desc), desc/(asc+gap-desc); lineh is 1. */
  ascender = DEFAULT_ASCENDER
  descender = DEFAULT_DESCENDER
  failed = false
  /** CSS weight prefix for canvas fonts ('' or 'bold'): synthetic bold for stand-in faces. */
  weight = ''
  constructor(readonly path: string, readonly family: string) {}

  setData(ttf: TtfFont): void {
    this.ttf = ttf
    const asc = ttf.hheaAscender + ttf.hheaLineGap
    const fh = asc - ttf.hheaDescender
    if (fh > 0) {
      this.ascender = asc / fh
      this.descender = ttf.hheaDescender / fh
    }
  }
}

/**
 * Glyph metrics source for one NanoVG font id: primary file + fallback chain (nvgAddFallbackFont).
 * Values are in em units (multiply by the em size in px).
 */
export class GlyphSource {
  private slot = new Map<number, number>()
  private data: number[] = [] // adv, x0, x1, ink(0/1) per slot
  private epoch = -1
  private readonly tmp = [0, 0]

  constructor(public primary: FontFile, public fallbacks: FontFile[] = []) {}

  get ascender(): number { return this.primary.ascender }
  get descender(): number { return this.primary.descender }

  /** Drop cached glyphs (font data arrived, fallback list changed). */
  invalidate(epoch: number): void {
    if (epoch === this.epoch) return
    this.epoch = epoch
    this.slot.clear()
    this.data.length = 0
  }

  /** Returns the data index (adv = data[i], x0 = data[i+1], x1 = data[i+2], ink = data[i+3]). */
  lookup(cp: number): number {
    let i = this.slot.get(cp)
    if (i !== undefined) return i
    i = this.data.length
    let file: FontFile | null = null
    let gid = 0
    const p = this.primary.ttf
    if (p) {
      gid = p.glyphIndex(cp)
      if (gid !== 0) file = this.primary
      else {
        for (const f of this.fallbacks) {
          if (!f.ttf) continue
          const g = f.ttf.glyphIndex(cp)
          if (g !== 0) { file = f; gid = g; break }
        }
      }
      if (!file) { file = this.primary; gid = 0 }
    }
    if (file && file.ttf) {
      const t = file.ttf
      const inv = 1 / t.unitsPerEm
      const ink = t.inkX(gid, this.tmp)
      this.data.push(t.advance(gid) * inv, this.tmp[0] * inv, this.tmp[1] * inv, ink ? 1 : 0)
    } else {
      // Font bytes not loaded yet: rough MiSans-like widths so layout is not degenerate.
      const wide = isWide(cp)
      const adv = cp === 32 ? 0.24 : wide ? 1 : cp < 0x80 ? 0.56 : 0.6
      const ink = cp > 32 && cp !== 0xa0 && cp !== 0x3000
      this.data.push(adv, ink ? adv * 0.06 : 0, ink ? adv * 0.94 : 0, ink ? 1 : 0)
    }
    this.slot.set(cp, i)
    return i
  }

  get table(): number[] { return this.data }
}

function isWide(cp: number): boolean {
  return (cp >= 0x1100 && cp <= 0x11ff) || (cp >= 0x2e80 && cp <= 0xa4cf) || (cp >= 0xac00 && cp <= 0xd7af) ||
    (cp >= 0xf900 && cp <= 0xfaff) || (cp >= 0xfe30 && cp <= 0xfe4f) || (cp >= 0xff00 && cp <= 0xff60) ||
    (cp >= 0xffe0 && cp <= 0xffe6) || cp >= 0x20000
}

/** Resolved text style in *local* units (what nanovg divides back by its font scale). */
export interface TextStyle {
  src: GlyphSource
  /** Size used for vertical metrics (state fontSize). */
  size: number
  /** Em size for glyphs/advances (fontSize, ×96/72 for NVG_SIZE_CHAR). */
  em: number
  spacing: number
  align: number
  lineHeight: number
  /** One device pixel in local units (fontstash pads quads by 1px each side). */
  pad: number
}

export interface RunMetrics {
  /** fontstash advance (pen end − start), includes letter spacing between glyphs. */
  adv: number
  /** Quad extent relative to the run start (initialised at 0 like fontstash minx = maxx = x). */
  qmin: number
  qmax: number
  /** Pure outline extent relative to run start (NaN when no inked glyph). */
  inkMin: number
  inkMax: number
}

export function newRunMetrics(): RunMetrics {
  return { adv: 0, qmin: 0, qmax: 0, inkMin: NaN, inkMax: NaN }
}

/** Measure str[start, end) like fontstash's fonsTextBounds from x = 0 (left aligned). */
export function measureRun(st: TextStyle, str: string, start: number, end: number, out: RunMetrics): number {
  const tab = st.src.table
  const em = st.em
  const pad = st.pad
  let x = 0
  let qmin = 0
  let qmax = 0
  let imin = Infinity
  let imax = -Infinity
  let first = true
  for (let i = start; i < end; i++) {
    let cp = str.charCodeAt(i)
    if (cp >= 0xd800 && cp <= 0xdbff && i + 1 < end) {
      const lo = str.charCodeAt(i + 1)
      if (lo >= 0xdc00 && lo <= 0xdfff) { cp = ((cp - 0xd800) << 10) + (lo - 0xdc00) + 0x10000; i++ }
    }
    const g = st.src.lookup(cp)
    if (!first) x += st.spacing
    first = false
    let q0: number, q1: number
    if (tab[g + 3]) {
      const a = x + tab[g + 1] * em, b = x + tab[g + 2] * em
      if (a < imin) imin = a
      if (b > imax) imax = b
      q0 = a - pad; q1 = b + pad
    } else {
      q0 = x - pad; q1 = x + pad
    }
    if (q0 < qmin) qmin = q0
    if (q1 > qmax) qmax = q1
    x += tab[g] * em
  }
  out.adv = x
  out.qmin = qmin
  out.qmax = qmax
  out.inkMin = imin === Infinity ? NaN : imin
  out.inkMax = imax === -Infinity ? NaN : imax
  return x
}

/** fontstash horizontal alignment offset (plus UrhoX NVG_ALIGN_CENTER_VISUAL = ink centre). */
export function hAlignOffset(align: number, m: RunMetrics): number {
  if (align & ALIGN_LEFT) return 0
  if (align & ALIGN_RIGHT) return -m.adv
  if (align & ALIGN_CENTER) return -m.adv * 0.5
  if (align & ALIGN_CENTER_VISUAL) return m.inkMin === m.inkMin ? -(m.inkMin + m.inkMax) * 0.5 : -m.adv * 0.5
  return 0
}

/** fons__getVertAlign (FONS_ZERO_TOPLEFT): offset added to y. */
export function vAlignOffset(align: number, src: GlyphSource, size: number): number {
  if (align & ALIGN_TOP) return src.ascender * size
  if (align & ALIGN_MIDDLE) return (src.ascender + src.descender) * 0.5 * size
  if (align & ALIGN_BASELINE) return 0
  if (align & ALIGN_BOTTOM) return src.descender * size
  return 0
}

/** nvgTextBounds: returns advance; bounds → out[0..3]. */
export function textBounds(st: TextStyle, x: number, y: number, str: string, m: RunMetrics, out: number[]): number {
  measureRun(st, str, 0, str.length, m)
  const h = hAlignOffset(st.align, m)
  out[0] = x + m.qmin + h
  out[2] = x + m.qmax + h
  const miny = y + vAlignOffset(st.align, st.src, st.size) - st.src.ascender * st.size
  out[1] = miny
  out[3] = miny + st.size // fontstash lineh is normalised to 1.0
  return m.adv
}

export interface TextRow {
  start: number
  end: number
  width: number
  minx: number
  maxx: number
  next: number
}

export function newRows(n: number): TextRow[] {
  const r: TextRow[] = []
  for (let i = 0; i < n; i++) r.push({ start: 0, end: 0, width: 0, minx: 0, maxx: 0, next: 0 })
  return r
}

const T_SPACE = 0, T_NEWLINE = 1, T_CHAR = 2, T_CJK = 3

function charType(cp: number, pcp: number): number {
  switch (cp) {
    case 9: case 11: case 12: case 32: case 0xa0: return T_SPACE
    case 10: return pcp === 13 ? T_SPACE : T_NEWLINE
    case 13: return pcp === 10 ? T_SPACE : T_NEWLINE
    case 0x85: return T_NEWLINE
  }
  if ((cp >= 0x4e00 && cp <= 0x9fff) || (cp >= 0x3000 && cp <= 0x30ff) || (cp >= 0xff00 && cp <= 0xffef) ||
    (cp >= 0x1100 && cp <= 0x11ff) || (cp >= 0x3130 && cp <= 0x318f) || (cp >= 0xac00 && cp <= 0xd7af)) return T_CJK
  return T_CHAR
}

/**
 * nvgTextBreakLines (left aligned iteration from x = 0). Rows are JS string indices.
 * Returns the number of rows written (≤ maxRows).
 */
export function breakLines(st: TextStyle, str: string, from: number, to: number, breakRowWidth: number,
  rows: TextRow[], maxRows: number): number {
  if (maxRows <= 0 || from >= to) return 0
  const tab = st.src.table
  const em = st.em
  const pad = st.pad
  let nrows = 0
  let rowStartX = 0, rowWidth = 0, rowMinX = 0, rowMaxX = 0
  let rowStart = -1, rowEnd = -1
  let wordStart = -1, wordStartX = 0, wordMinX = 0
  let breakEnd = -1, breakWidth = 0, breakMaxX = 0
  let type = T_SPACE, ptype = T_SPACE
  let pcp = 0
  let nextx = 0
  let first = true

  for (let i = from; i < to;) {
    const istr = i
    let cp = str.charCodeAt(i++)
    if (cp >= 0xd800 && cp <= 0xdbff && i < to) {
      const lo = str.charCodeAt(i)
      if (lo >= 0xdc00 && lo <= 0xdfff) { cp = ((cp - 0xd800) << 10) + (lo - 0xdc00) + 0x10000; i++ }
    }
    const inext = i
    // fontstash iterator step
    const ix = nextx
    let pen = ix
    if (!first) pen += st.spacing
    first = false
    const g = st.src.lookup(cp)
    let qx0: number, qx1: number
    if (tab[g + 3]) { qx0 = pen + tab[g + 1] * em - pad; qx1 = pen + tab[g + 2] * em + pad } else { qx0 = pen - pad; qx1 = pen + pad }
    nextx = pen + tab[g] * em

    type = charType(cp, pcp)
    if (type === T_NEWLINE) {
      const r = rows[nrows]
      r.start = rowStart >= 0 ? rowStart : istr
      r.end = rowEnd >= 0 ? rowEnd : istr
      r.width = rowWidth
      r.minx = rowMinX
      r.maxx = rowMaxX
      r.next = inext
      nrows++
      if (nrows >= maxRows) return nrows
      breakEnd = rowStart
      breakWidth = 0
      breakMaxX = 0
      rowStart = -1
      rowEnd = -1
      rowWidth = 0
      rowMinX = rowMaxX = 0
    } else if (rowStart < 0) {
      if (type === T_CHAR || type === T_CJK) {
        rowStartX = ix
        rowStart = istr
        rowEnd = inext
        rowWidth = nextx - rowStartX
        rowMinX = qx0 - rowStartX
        rowMaxX = qx1 - rowStartX
        wordStart = istr
        wordStartX = ix
        wordMinX = qx0 - rowStartX
        breakEnd = rowStart
        breakWidth = 0
        breakMaxX = 0
      }
    } else {
      const nextWidth = nextx - rowStartX
      // UrhoX fix: a CJK break point means "break before this char" → record the width first.
      if (type === T_CJK) {
        breakEnd = istr
        breakWidth = rowWidth
        breakMaxX = rowMaxX
      }
      if (type === T_CHAR || type === T_CJK) {
        rowEnd = inext
        rowWidth = nextx - rowStartX
        rowMaxX = qx1 - rowStartX
      }
      if ((ptype === T_CHAR || ptype === T_CJK) && type === T_SPACE) {
        breakEnd = istr
        breakWidth = rowWidth
        breakMaxX = rowMaxX
      }
      if ((ptype === T_SPACE && (type === T_CHAR || type === T_CJK)) || type === T_CJK) {
        wordStart = istr
        wordStartX = ix
        wordMinX = qx0 // (sic) upstream stores the absolute x here
      }
      if ((type === T_CHAR || type === T_CJK) && nextWidth > breakRowWidth) {
        const r = rows[nrows]
        if (breakEnd === rowStart) {
          r.start = rowStart
          r.end = istr
          r.width = rowWidth
          r.minx = rowMinX
          r.maxx = rowMaxX
          r.next = istr
          nrows++
          if (nrows >= maxRows) return nrows
          rowStartX = ix
          rowStart = istr
          rowEnd = inext
          rowWidth = nextx - rowStartX
          rowMinX = qx0 - rowStartX
          rowMaxX = qx1 - rowStartX
          wordStart = istr
          wordStartX = ix
          wordMinX = qx0 - rowStartX
        } else {
          r.start = rowStart
          r.end = breakEnd
          r.width = breakWidth
          r.minx = rowMinX
          r.maxx = breakMaxX
          r.next = wordStart
          nrows++
          if (nrows >= maxRows) return nrows
          rowStartX = wordStartX
          rowStart = wordStart
          rowEnd = inext
          rowWidth = nextx - rowStartX
          rowMinX = wordMinX - rowStartX
          rowMaxX = qx1 - rowStartX
        }
        breakEnd = rowStart
        breakWidth = 0
        breakMaxX = 0
      }
    }
    pcp = cp
    ptype = type
  }
  if (rowStart >= 0) {
    const r = rows[nrows]
    r.start = rowStart
    r.end = rowEnd
    r.width = rowWidth
    r.minx = rowMinX
    r.maxx = rowMaxX
    r.next = to
    nrows++
  }
  return nrows
}

/** Calls fn(rowStartIndex, rowEndIndex, dx, y) for each row of nvgTextBox; returns the number of rows. */
export function forEachBoxRow(st: TextStyle, x: number, y: number, breakRowWidth: number, str: string, rows: TextRow[],
  fn: (row: TextRow, rx: number, ry: number) => void): number {
  const halign = st.align & (ALIGN_LEFT | ALIGN_CENTER | ALIGN_RIGHT)
  const lineStep = st.size * st.lineHeight
  let pos = 0
  let count = 0
  const end = str.length
  for (let guard = 0; guard < 100000; guard++) {
    const n = breakLines(st, str, pos, end, breakRowWidth, rows, 2)
    if (n === 0) break
    for (let i = 0; i < n; i++) {
      const row = rows[i]
      let rx = x
      if (halign & ALIGN_LEFT) rx = x
      else if (halign & ALIGN_CENTER) rx = x + breakRowWidth * 0.5 - row.width * 0.5
      else if (halign & ALIGN_RIGHT) rx = x + breakRowWidth - row.width
      else rx = NaN // no horizontal flag: nvgTextBox draws nothing for this row
      fn(row, rx, y)
      y += lineStep
      count++
    }
    const next = rows[n - 1].next
    if (next <= pos) break
    pos = next
  }
  return count
}

/** nvgTextBoxBounds → out[0..3]. */
export function textBoxBounds(st: TextStyle, x: number, y: number, breakRowWidth: number, str: string, rows: TextRow[],
  out: number[]): void {
  const halign = st.align & (ALIGN_LEFT | ALIGN_CENTER | ALIGN_RIGHT)
  // fonsLineBounds(0) with align LEFT|valign
  const rminy = vAlignOffset(st.align, st.src, st.size) - st.src.ascender * st.size
  const rmaxy = rminy + st.size
  let minx = x, maxx = x, miny = y, maxy = y
  forEachBoxRow(st, x, y, breakRowWidth, str, rows, (row, _rx, ry) => {
    let dx = 0
    if (halign & ALIGN_LEFT) dx = 0
    else if (halign & ALIGN_CENTER) dx = breakRowWidth * 0.5 - row.width * 0.5
    else if (halign & ALIGN_RIGHT) dx = breakRowWidth - row.width
    const rminx = x + row.minx + dx
    const rmaxx = x + row.maxx + dx
    if (rminx < minx) minx = rminx
    if (rmaxx > maxx) maxx = rmaxx
    if (ry + rminy < miny) miny = ry + rminy
    if (ry + rmaxy > maxy) maxy = ry + rmaxy
  })
  out[0] = minx
  out[1] = miny
  out[2] = maxx
  out[3] = maxy
}
