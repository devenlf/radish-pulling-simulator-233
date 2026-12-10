/**
 * One frame's resolved draw-command stream: a flat Float64Array plus a string table.
 * Frames are compared bit-for-bit (Int32 view, so NaN compares equal to NaN) to skip
 * re-rasterising identical frames.
 *
 * Layout (all numbers):
 *   draw header  : op, composite, alpha, scissorFlag [, sx a b c d e f, ex, ey]
 *   OP_FILL      : header, paint, path
 *   OP_STROKE    : header, paint, width, cap, join, miterLimit, path
 *   OP_TEXT      : header, color, familyStr, emPx, blur, a b c d e f, x, y, textStr
 *   OP_TEXVER    : imageId, version            (texture/RT versions used by the frame)
 *   paint        : kind, then COLOR: c | LINEAR: xf6 sx sy ex ey icol ocol
 *                  | BOX(_GAUSSIAN): xf6 x y w h r f icol ocol | RADIAL: xf6 cx cy inr outr icol ocol
 *                  | IMAGE(_TINTED): xf6 ox oy ex ey angle image alpha tint
 *   path         : ncmd-values, then MOVETO x y | LINETO x y | BEZIERTO c1x c1y c2x c2y x y | CLOSE
 */
export const OP_FILL = 1
export const OP_STROKE = 2
export const OP_TEXT = 3
export const OP_TEXVER = 4

export const CMD_MOVETO = 0
export const CMD_LINETO = 1
export const CMD_BEZIERTO = 2
export const CMD_CLOSE = 3
export const CMD_WINDING = 4

export class Recording {
  f: Float64Array
  n = 0
  s: string[] = []
  ns = 0
  /** Image ids referenced by paints this frame (for load/texture version tracking). */
  images: number[] = []
  private i32: Int32Array

  constructor(cap = 1024) {
    this.f = new Float64Array(cap)
    this.i32 = new Int32Array(this.f.buffer)
  }

  reset(): void {
    this.n = 0
    this.ns = 0
    this.images.length = 0
  }

  ensure(k: number): void {
    if (this.n + k <= this.f.length) return
    let cap = this.f.length * 2
    while (cap < this.n + k) cap *= 2
    const nf = new Float64Array(cap)
    nf.set(this.f.subarray(0, this.n))
    this.f = nf
    this.i32 = new Int32Array(nf.buffer)
  }

  str(v: string): number {
    this.s[this.ns] = v
    return this.ns++
  }

  equals(o: Recording): boolean {
    if (this.n !== o.n || this.ns !== o.ns) return false
    const a = this.i32, b = o.i32
    for (let i = 0, m = this.n * 2; i < m; i++) if (a[i] !== b[i]) return false
    const sa = this.s, sb = o.s
    for (let i = 0; i < this.ns; i++) if (sa[i] !== sb[i]) return false
    return true
  }

  copyFrom(o: Recording): void {
    this.reset()
    this.ensure(o.n)
    this.f.set(o.f.subarray(0, o.n))
    this.n = o.n
    for (let i = 0; i < o.ns; i++) this.s[i] = o.s[i]
    this.ns = o.ns
    for (let i = 0; i < o.images.length; i++) this.images.push(o.images[i])
  }
}
