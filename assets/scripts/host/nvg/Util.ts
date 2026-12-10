/** Small shared helpers: NanoVG constants, affine math, packed colours. */

// ---- constants (values identical to the engine's NVG_* globals) ----
export const NVG_CCW = 1
export const NVG_CW = 2
export const NVG_BUTT = 0
export const NVG_ROUND = 1
export const NVG_SQUARE = 2
export const NVG_BEVEL = 3
export const NVG_MITER = 4
export const ALIGN_LEFT = 1
export const ALIGN_CENTER = 2
export const ALIGN_RIGHT = 4
export const ALIGN_TOP = 8
export const ALIGN_MIDDLE = 16
export const ALIGN_BOTTOM = 32
export const ALIGN_BASELINE = 64
export const ALIGN_CENTER_VISUAL = 128
export const IMAGE_REPEATX = 2
export const IMAGE_REPEATY = 4
export const IMAGE_FLIPY = 8
export const IMAGE_NEAREST = 32
export const SIZE_CHAR = 1
export const TEXT_SCALE_DPR_ONLY = 1

/** Paint kinds (also the first field of a Lua NVGpaint table). */
export const PAINT_COLOR = 0
export const PAINT_LINEAR = 1
export const PAINT_BOX = 2
export const PAINT_BOX_GAUSSIAN = 3
export const PAINT_RADIAL = 4
export const PAINT_IMAGE = 5
export const PAINT_IMAGE_TINTED = 6

/** Canvas globalCompositeOperation values indexed by NVGcompositeOperation (0..10). */
export const COMPOSITE_OPS: readonly string[] = [
  'source-over', 'source-in', 'source-out', 'source-atop', 'destination-over', 'destination-in',
  'destination-out', 'destination-atop', 'lighter', 'copy', 'xor',
]
/** Extra composite codes produced by nvgGlobalCompositeBlendFunc* approximations. */
export const COMP_MULTIPLY = 11
export const COMP_SCREEN = 12
export const COMPOSITE_EXTRA: readonly string[] = ['multiply', 'screen']
/** Ops that, in Canvas2D, also affect pixels outside the drawn shape (GL blending does not). */
export function isUnboundedComposite(op: number): boolean {
  return op === 1 || op === 2 || op === 5 || op === 7 || op === 9
}

// ---- NVGblendFactor bits ----
const ZERO = 1 << 0, ONE = 1 << 1, SRC_COLOR = 1 << 2, ONE_MINUS_SRC_COLOR = 1 << 3, DST_COLOR = 1 << 4
const SRC_ALPHA = 1 << 6, ONE_MINUS_SRC_ALPHA = 1 << 7, DST_ALPHA = 1 << 8, ONE_MINUS_DST_ALPHA = 1 << 9

/**
 * Map a GL blend-function pair onto the closest Canvas2D composite op (Canvas has no arbitrary
 * blend functions). Unknown pairs fall back to source-over.
 */
export function blendFuncToComposite(src: number, dst: number): number {
  if ((src === ONE || src === SRC_ALPHA) && dst === ONE_MINUS_SRC_ALPHA) return 0
  if ((src === ONE || src === SRC_ALPHA) && dst === ONE) return 8
  if (src === DST_COLOR && (dst === ZERO || dst === ONE_MINUS_SRC_ALPHA)) return COMP_MULTIPLY
  if (src === ZERO && dst === SRC_COLOR) return COMP_MULTIPLY
  if (src === ONE && dst === ONE_MINUS_SRC_COLOR) return COMP_SCREEN
  if (src === ZERO && dst === ONE_MINUS_SRC_ALPHA) return 6
  if (src === ZERO && dst === SRC_ALPHA) return 5
  if (src === ONE && dst === ZERO) return 9
  if (src === ONE_MINUS_DST_ALPHA && dst === ONE) return 4
  if (src === DST_ALPHA && dst === ZERO) return 1
  if (src === ONE_MINUS_DST_ALPHA && dst === ZERO) return 2
  if (src === DST_ALPHA && dst === ONE_MINUS_SRC_ALPHA) return 3
  if (src === ZERO && dst === ONE_MINUS_SRC_COLOR) return 6
  return 0
}

export function compositeName(op: number): string {
  return op < COMPOSITE_OPS.length ? COMPOSITE_OPS[op] : COMPOSITE_EXTRA[op - COMP_MULTIPLY] || 'source-over'
}

// ---- affine transforms [a, b, c, d, e, f]: x' = a*x + c*y + e, y' = b*x + d*y + f ----
export type Xform = Float64Array

export function setIdentity(t: Xform): void {
  t[0] = 1; t[1] = 0; t[2] = 0; t[3] = 1; t[4] = 0; t[5] = 0
}

/** t = t · M (M applied first) — nanovg's nvgTransformPremultiply(state->xform, M). */
export function premul(t: Xform, a: number, b: number, c: number, d: number, e: number, f: number): void {
  const t0 = t[0], t1 = t[1], t2 = t[2], t3 = t[3]
  t[0] = t0 * a + t2 * b
  t[1] = t1 * a + t3 * b
  t[2] = t0 * c + t2 * d
  t[3] = t1 * c + t3 * d
  t[4] = t0 * e + t2 * f + t[4]
  t[5] = t1 * e + t3 * f + t[5]
}

/** out = A · B (B applied first). out may alias neither input. */
export function mul(out: Xform | number[], A: ArrayLike<number>, B: ArrayLike<number>): void {
  out[0] = A[0] * B[0] + A[2] * B[1]
  out[1] = A[1] * B[0] + A[3] * B[1]
  out[2] = A[0] * B[2] + A[2] * B[3]
  out[3] = A[1] * B[2] + A[3] * B[3]
  out[4] = A[0] * B[4] + A[2] * B[5] + A[4]
  out[5] = A[1] * B[4] + A[3] * B[5] + A[5]
}

export function inverse(out: Xform | number[], t: ArrayLike<number>): boolean {
  const det = t[0] * t[3] - t[2] * t[1]
  if (det > -1e-6 && det < 1e-6) {
    out[0] = 1; out[1] = 0; out[2] = 0; out[3] = 1; out[4] = 0; out[5] = 0
    return false
  }
  const inv = 1 / det
  out[0] = t[3] * inv
  out[2] = -t[2] * inv
  out[4] = (t[2] * t[5] - t[3] * t[4]) * inv
  out[1] = -t[1] * inv
  out[3] = t[0] * inv
  out[5] = (t[1] * t[4] - t[0] * t[5]) * inv
  return true
}

export function averageScale(t: ArrayLike<number>): number {
  return (Math.sqrt(t[0] * t[0] + t[2] * t[2]) + Math.sqrt(t[1] * t[1] + t[3] * t[3])) * 0.5
}

// ---- colours: packed r | g<<8 | b<<16 | a<<24 (0..255 each) ----
const cssCache = new Map<number, string>()

export function colorCss(c: number): string {
  let s = cssCache.get(c)
  if (s === undefined) {
    const r = c & 255, g = (c >>> 8) & 255, b = (c >>> 16) & 255, a = (c >>> 24) & 255
    s = a === 255 ? `rgb(${r},${g},${b})` : `rgba(${r},${g},${b},${+(a / 255).toFixed(4)})`
    if (cssCache.size > 4096) cssCache.clear()
    cssCache.set(c, s)
  }
  return s
}

export function colorAlpha(c: number): number {
  return ((c >>> 24) & 255) / 255
}

/** Premultiplied mix like the NanoVG shader: mix(premul(a), premul(b), t), returned straight (unpremultiplied) into out[0..3] (0..255, alpha 0..1). */
export function mixColor(a: number, b: number, t: number, out: number[]): void {
  const aa = ((a >>> 24) & 255) / 255, ba = ((b >>> 24) & 255) / 255
  const u = 1 - t
  const alpha = aa * u + ba * t
  out[3] = alpha
  if (alpha <= 0) { out[0] = out[1] = out[2] = 0; return }
  const ia = 1 / alpha
  out[0] = ((a & 255) * aa * u + (b & 255) * ba * t) * ia
  out[1] = (((a >>> 8) & 255) * aa * u + ((b >>> 8) & 255) * ba * t) * ia
  out[2] = (((a >>> 16) & 255) * aa * u + ((b >>> 16) & 255) * ba * t) * ia
}

export function packColor(r: number, g: number, b: number, a255: number): number {
  const q = (v: number) => (v <= 0 ? 0 : v >= 255 ? 255 : Math.round(v))
  return (q(r) | (q(g) << 8) | (q(b) << 16)) + q(a255) * 0x1000000
}

export function clamp(v: number, lo: number, hi: number): number {
  return v < lo ? lo : v > hi ? hi : v
}
