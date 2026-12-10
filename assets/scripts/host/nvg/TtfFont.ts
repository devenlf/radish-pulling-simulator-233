/**
 * Minimal TrueType/OpenType (glyf) reader: just what NanoVG text layout needs.
 *   head (unitsPerEm, indexToLocFormat) · hhea (ascender/descender/lineGap, numberOfHMetrics)
 *   cmap (format 4 + 12) · hmtx (advance widths) · loca/glyf (per-glyph xMin/xMax for ink bounds)
 * No kerning: MiSans ships no legacy 'kern' table, and fontstash (the NanoVG text engine) only
 * reads 'kern' via FreeType's FT_Get_Kerning — so native rendering has no kerning either.
 * CFF fonts (no glyf) still work: ink bounds then fall back to the advance box.
 * Only compact per-glyph arrays are kept (~6 bytes/glyph), not the font file itself.
 */
export class TtfFont {
  readonly unitsPerEm: number
  /** hhea metrics in font units (FreeType face->ascender/descender/height use these). */
  readonly hheaAscender: number
  readonly hheaDescender: number
  readonly hheaLineGap: number
  readonly numGlyphs: number

  /** cmap subtable copied out of the file (the font bytes themselves are not retained). */
  private readonly dv: DataView
  private readonly cmapFmt: number
  private readonly cmapOff: number
  private readonly adv: Uint16Array
  /** xMin, xMax per glyph; xMin > xMax marks "no outline". */
  private readonly ink: Int16Array
  private readonly bmpCache: Int32Array

  constructor(data: ArrayBuffer | Uint8Array) {
    const u8 = data instanceof Uint8Array ? data : new Uint8Array(data)
    const dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength)
    const tag0 = dv.getUint32(0)
    if (tag0 !== 0x00010000 && tag0 !== 0x4f54544f && tag0 !== 0x74727565) throw new Error('TtfFont: not a TrueType/OpenType font')
    const numTables = dv.getUint16(4)
    const tables: Record<string, number> = {}
    for (let i = 0; i < numTables; i++) {
      const p = 12 + i * 16
      const tag = String.fromCharCode(dv.getUint8(p), dv.getUint8(p + 1), dv.getUint8(p + 2), dv.getUint8(p + 3))
      tables[tag] = dv.getUint32(p + 8)
    }
    const need = (t: string): number => {
      const o = tables[t]
      if (o === undefined) throw new Error(`TtfFont: missing '${t}' table`)
      return o
    }
    const head = need('head')
    this.unitsPerEm = dv.getUint16(head + 18) || 1000
    const longLoca = dv.getInt16(head + 50) === 1
    const hhea = need('hhea')
    this.hheaAscender = dv.getInt16(hhea + 4)
    this.hheaDescender = dv.getInt16(hhea + 6)
    this.hheaLineGap = dv.getInt16(hhea + 8)
    const numHMetrics = dv.getUint16(hhea + 34)
    const hmtx = need('hmtx')
    const maxp = tables['maxp']
    const ng = maxp !== undefined ? dv.getUint16(maxp + 4) : numHMetrics
    this.numGlyphs = ng
    const adv = new Uint16Array(ng)
    for (let g = 0; g < ng; g++) adv[g] = dv.getUint16(hmtx + (g < numHMetrics ? g : numHMetrics - 1) * 4)
    this.adv = adv
    const ink = new Int16Array(ng * 2)
    const loca = tables['loca'], glyf = tables['glyf']
    for (let g = 0; g < ng; g++) {
      if (loca === undefined || glyf === undefined) { ink[g * 2] = 0; ink[g * 2 + 1] = adv[g]; continue }
      const a = longLoca ? dv.getUint32(loca + g * 4) : dv.getUint16(loca + g * 2) * 2
      const b = longLoca ? dv.getUint32(loca + g * 4 + 4) : dv.getUint16(loca + g * 2 + 2) * 2
      if (b <= a) { ink[g * 2] = 1; ink[g * 2 + 1] = 0; continue }
      ink[g * 2] = dv.getInt16(glyf + a + 2)
      ink[g * 2 + 1] = dv.getInt16(glyf + a + 6)
    }
    this.ink = ink

    // Pick the best Unicode cmap subtable: (3,10)/(0,4..6) format 12, else (3,1)/(0,x) format 4.
    const cmap = need('cmap')
    const n = dv.getUint16(cmap + 2)
    let best = -1
    let bestFmt = 0
    for (let i = 0; i < n; i++) {
      const pid = dv.getUint16(cmap + 4 + i * 8)
      const eid = dv.getUint16(cmap + 6 + i * 8)
      const off = cmap + dv.getUint32(cmap + 8 + i * 8)
      const fmt = dv.getUint16(off)
      const unicode = pid === 0 || (pid === 3 && (eid === 1 || eid === 10))
      if (!unicode) continue
      if (fmt === 12 && bestFmt !== 12) { best = off; bestFmt = 12 }
      else if (fmt === 4 && bestFmt === 0) { best = off; bestFmt = 4 }
    }
    if (best < 0) throw new Error('TtfFont: no Unicode cmap (format 4/12)')
    const len = bestFmt === 12 ? dv.getUint32(best + 4) : dv.getUint16(best + 2)
    const copy = u8.slice(best, best + len)
    this.dv = new DataView(copy.buffer)
    this.cmapFmt = bestFmt
    this.cmapOff = 0
    this.bmpCache = new Int32Array(0x10000).fill(-1)
  }

  /** Glyph index for a code point (0 = .notdef / missing). */
  glyphIndex(cp: number): number {
    if (cp < 0x10000) {
      const c = this.bmpCache[cp]
      if (c >= 0) return c
      const g = this.lookup(cp)
      this.bmpCache[cp] = g
      return g
    }
    return this.lookup(cp)
  }

  private lookup(cp: number): number {
    const dv = this.dv
    const o = this.cmapOff
    if (this.cmapFmt === 12) {
      const nGroups = dv.getUint32(o + 12)
      let lo = 0
      let hi = nGroups - 1
      while (lo <= hi) {
        const mid = (lo + hi) >> 1
        const p = o + 16 + mid * 12
        const start = dv.getUint32(p)
        const end = dv.getUint32(p + 4)
        if (cp < start) hi = mid - 1
        else if (cp > end) lo = mid + 1
        else return dv.getUint32(p + 8) + (cp - start)
      }
      return 0
    }
    if (cp > 0xffff) return 0
    const segX2 = dv.getUint16(o + 6)
    const ends = o + 14
    const starts = ends + segX2 + 2
    const deltas = starts + segX2
    const ranges = deltas + segX2
    let lo = 0
    let hi = segX2 / 2 - 1
    while (lo <= hi) {
      const mid = (lo + hi) >> 1
      const end = dv.getUint16(ends + mid * 2)
      const start = dv.getUint16(starts + mid * 2)
      if (cp > end) lo = mid + 1
      else if (cp < start) hi = mid - 1
      else {
        const delta = dv.getInt16(deltas + mid * 2)
        const ro = dv.getUint16(ranges + mid * 2)
        if (ro === 0) return (cp + delta) & 0xffff
        const gp = ranges + mid * 2 + ro + (cp - start) * 2
        const g = dv.getUint16(gp)
        return g === 0 ? 0 : (g + delta) & 0xffff
      }
    }
    return 0
  }

  /** Advance width in font units. */
  advance(gid: number): number {
    return gid < this.numGlyphs ? this.adv[gid] : 0
  }

  /**
   * Horizontal ink extent [xMin, xMax] in font units written to out; false when the glyph has
   * no outline (space) — fontstash then produces an empty bitmap.
   */
  inkX(gid: number, out: number[]): boolean {
    if (gid >= this.numGlyphs) { out[0] = out[1] = 0; return false }
    const a = this.ink[gid * 2], b = this.ink[gid * 2 + 1]
    if (a > b) { out[0] = out[1] = 0; return false }
    out[0] = a
    out[1] = b
    return true
  }
}
