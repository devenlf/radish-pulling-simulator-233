/**
 * Canvas2D rasteriser: replays a Recording onto a CanvasRenderingContext2D.
 *
 * Paths arrive already transformed into frame space; the canvas transform is the "base"
 * (canvas px per frame unit). Paints are realised by switching the canvas transform to
 * base·paintXform after the path has been built (Canvas paths are fixed at construction time,
 * paint coordinates are interpreted at fill time).
 */
import {
  IMAGE_FLIPY, IMAGE_NEAREST, IMAGE_REPEATX, IMAGE_REPEATY, PAINT_BOX, PAINT_BOX_GAUSSIAN, PAINT_COLOR, PAINT_IMAGE,
  PAINT_IMAGE_TINTED, PAINT_LINEAR, PAINT_RADIAL, averageScale, colorCss, compositeName, isUnboundedComposite, mixColor,
} from './Util'
import { CMD_BEZIERTO, CMD_CLOSE, CMD_LINETO, CMD_MOVETO, OP_FILL, OP_STROKE, OP_TEXT, OP_TEXVER, Recording } from './Recording'

export type Ctx2D = CanvasRenderingContext2D
export type CanvasLike = HTMLCanvasElement | OffscreenCanvas

export interface ReplayImage {
  source: CanvasImageSource
  width: number
  height: number
  flags: number
  /** Unique per (source, content version) — keys derived caches (tint). */
  key: string
}

export interface ReplayResources {
  image(id: number): ReplayImage | null
  createCanvas(w: number, h: number): CanvasLike | null
}

export interface RenderStats {
  fills: number
  strokes: number
  texts: number
  images: number
  boxGradients: number
  boxTexturesBuilt: number
}

const CAPS: readonly CanvasLineCap[] = ['butt', 'round', 'square']
const JOINS: Record<number, CanvasLineJoin> = { 1: 'round', 3: 'bevel', 4: 'miter' }
const HUGE = 1e5

function ctx2d(c: CanvasLike): Ctx2D | null {
  return (c as HTMLCanvasElement).getContext('2d') as Ctx2D | null
}

function erf(x: number): number {
  // Abramowitz & Stegun 7.1.26 (|error| < 1.5e-7)
  const s = x < 0 ? -1 : 1
  x = Math.abs(x)
  const t = 1 / (1 + 0.3275911 * x)
  const y = 1 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * Math.exp(-x * x)
  return s * y
}

export class Renderer {
  readonly stats: RenderStats = { fills: 0, strokes: 0, texts: 0, images: 0, boxGradients: 0, boxTexturesBuilt: 0 }
  private boxCache = new Map<string, CanvasLike>()
  private tintCache = new Map<string, CanvasLike>()
  private patCache = new WeakMap<object, Map<string, CanvasPattern | null>>()
  private readonly pb = new Float64Array(16)
  private readonly mix = [0, 0, 0, 0]
  private readonly sci = new Float64Array(8)
  // cached canvas state (invalidated by restore)
  private curComp = -1
  private curAlpha = -1
  private curFont = ''

  private invalidate(): void {
    this.curComp = -1
    this.curAlpha = -1
    this.curFont = ''
  }

  private setComp(ctx: Ctx2D, comp: number): void {
    if (comp !== this.curComp) {
      ctx.globalCompositeOperation = compositeName(comp) as GlobalCompositeOperation
      this.curComp = comp
    }
  }

  private setAlpha(ctx: Ctx2D, a: number): void {
    if (a !== this.curAlpha) {
      ctx.globalAlpha = a < 0 ? 0 : a > 1 ? 1 : a
      this.curAlpha = a
    }
  }

  /** Replay a recording; bx/by = canvas pixels per frame unit. */
  replay(ctx: Ctx2D, rec: Recording, bx: number, by: number, res: ReplayResources): void {
    const f = rec.f
    const n = rec.n
    const pb = this.pb
    const sci = this.sci
    let clipped = false
    ctx.save()
    this.invalidate()
    ctx.setTransform(bx, 0, 0, by, 0, 0)
    ctx.textAlign = 'left'
    ctx.textBaseline = 'alphabetic'
    const fk = ctx as unknown as { fontKerning?: string }
    if (fk.fontKerning !== undefined) fk.fontKerning = 'none'
    let i = 0
    while (i < n) {
      const op = f[i++]
      if (op === OP_TEXVER) { i += 2; continue }
      const comp = f[i++]
      const alpha = f[i++]
      const hasSci = f[i++]
      if (hasSci) {
        let same = clipped
        for (let k = 0; k < 8; k++) if (sci[k] !== f[i + k]) { same = false; break }
        if (!same) {
          if (clipped) { ctx.restore(); this.invalidate() }
          ctx.save()
          for (let k = 0; k < 8; k++) sci[k] = f[i + k]
          ctx.setTransform(bx * sci[0], by * sci[1], bx * sci[2], by * sci[3], bx * sci[4], by * sci[5])
          ctx.beginPath()
          ctx.rect(-sci[6], -sci[7], sci[6] * 2, sci[7] * 2)
          ctx.clip()
          clipped = true
        }
        i += 8
      } else if (clipped) {
        ctx.restore()
        this.invalidate()
        clipped = false
      }

      if (op === OP_TEXT) {
        const color = f[i], fam = rec.s[f[i + 1]], em = f[i + 2], blur = f[i + 3]
        const a = f[i + 4], b = f[i + 5], c = f[i + 6], d = f[i + 7], e = f[i + 8], ff = f[i + 9]
        const x = f[i + 10], y = f[i + 11], text = rec.s[f[i + 12]]
        i += 13
        if (!(em > 0)) continue
        this.setComp(ctx, comp)
        this.setAlpha(ctx, alpha)
        // font css may carry a weight prefix ('bold "fam", …') for synthetic-bold stand-in faces
        const font = fam.startsWith('bold ') ? `bold ${+em.toFixed(3)}px ${fam.slice(5)}` : `${+em.toFixed(3)}px ${fam}`
        if (font !== this.curFont) { ctx.font = font; this.curFont = font }
        ctx.fillStyle = colorCss(color)
        if (blur > 0) {
          const s = averageScale([bx * a, by * b, bx * c, by * d])
          const D = 20000
          ctx.setTransform(bx * a, by * b, bx * c, by * d, bx * e - D, by * ff)
          ctx.shadowColor = colorCss(color)
          ctx.shadowBlur = 1.1547 * blur * s
          ctx.shadowOffsetX = D
          ctx.shadowOffsetY = 0
          ctx.fillText(text, x, y)
          ctx.shadowColor = 'rgba(0,0,0,0)'
          ctx.shadowBlur = 0
          ctx.shadowOffsetX = 0
        } else {
          ctx.setTransform(bx * a, by * b, bx * c, by * d, bx * e, by * ff)
          ctx.fillText(text, x, y)
        }
        this.stats.texts++
        continue
      }

      // ---- paint
      const kind = f[i++]
      let np = 0
      if (kind === PAINT_COLOR) np = 1
      else if (kind === PAINT_LINEAR || kind === PAINT_RADIAL) np = 12
      else np = 14
      for (let k = 0; k < np; k++) pb[k] = f[i + k]
      i += np
      let sw = 0, cap = 0, join = 4, miter = 10
      if (op === OP_STROKE) {
        sw = f[i]; cap = f[i + 1]; join = f[i + 2]; miter = f[i + 3]
        i += 4
      }
      const plen = f[i++]
      const pstart = i
      i += plen

      ctx.setTransform(bx, 0, 0, by, 0, 0)
      buildPath(ctx, f, pstart, plen)
      this.setComp(ctx, comp)
      this.setAlpha(ctx, alpha)
      const unbounded = isUnboundedComposite(comp)
      if (unbounded) { ctx.save(); ctx.clip() }

      if (op === OP_FILL) {
        this.stats.fills++
        this.fillPaint(ctx, kind, pb, bx, by, alpha, f, pstart, plen, res)
      } else if (op === OP_STROKE) {
        this.stats.strokes++
        ctx.lineWidth = sw
        ctx.lineCap = CAPS[cap] || 'butt'
        ctx.lineJoin = JOINS[join] || 'miter'
        ctx.miterLimit = miter
        this.strokePaint(ctx, kind, pb, bx, by, alpha, res)
      }
      if (unbounded) { ctx.restore(); this.invalidate() }
    }
    if (clipped) ctx.restore()
    ctx.restore()
    this.invalidate()
  }

  // ------------------------------------------------------------------ fills
  private fillPaint(ctx: Ctx2D, kind: number, p: Float64Array, bx: number, by: number, alpha: number,
    f: Float64Array, pstart: number, plen: number, res: ReplayResources): void {
    if (kind === PAINT_COLOR) {
      ctx.fillStyle = colorCss(p[0])
      ctx.fill()
      return
    }
    // paint transform T = base · xf
    const T0 = bx * p[0], T1 = by * p[1], T2 = bx * p[2], T3 = by * p[3], T4 = bx * p[4], T5 = by * p[5]
    if (kind === PAINT_LINEAR || kind === PAINT_RADIAL) {
      ctx.setTransform(T0, T1, T2, T3, T4, T5)
      ctx.fillStyle = kind === PAINT_LINEAR ? this.linear(ctx, p, 6) : this.radial(ctx, p, 6, 1)
      ctx.fill()
      return
    }
    if (kind === PAINT_BOX || kind === PAINT_BOX_GAUSSIAN) {
      this.stats.boxGradients++
      this.boxFill(ctx, [T0, T1, T2, T3, T4, T5], p, kind === PAINT_BOX_GAUSSIAN, res)
      return
    }
    // image pattern: ox oy ex ey angle image alpha tint
    const img = res.image(p[11])
    if (!img || !(img.width > 0) || !(img.height > 0)) return
    this.stats.images++
    const src = kind === PAINT_IMAGE_TINTED ? this.tinted(img, p[13], res) : img.source
    const tintA = kind === PAINT_IMAGE_TINTED ? ((p[13] >>> 24) & 255) / 255 : 1
    this.setAlpha(ctx, alpha * p[12] * tintA)
    const ang = p[10]
    const cs = Math.cos(ang), sn = Math.sin(ang)
    const ox = p[6], oy = p[7]
    // M = T · translate(ox, oy) · rotate(ang) · scale(ex/iw, ey/ih) [· flipY]
    const R0 = T0 * cs + T2 * sn, R1 = T1 * cs + T3 * sn, R2 = T0 * -sn + T2 * cs, R3 = T1 * -sn + T3 * cs
    const R4 = T0 * ox + T2 * oy + T4, R5 = T1 * ox + T3 * oy + T5
    const kx = p[8] / img.width, ky = p[9] / img.height
    let M0 = R0 * kx, M1 = R1 * kx, M2 = R2 * ky, M3 = R3 * ky, M4 = R4, M5 = R5
    if (img.flags & IMAGE_FLIPY) { M4 += M2 * img.height; M5 += M3 * img.height; M2 = -M2; M3 = -M3 }
    const nearest = (img.flags & IMAGE_NEAREST) !== 0
    if (nearest) ctx.imageSmoothingEnabled = false
    const rep = img.flags & (IMAGE_REPEATX | IMAGE_REPEATY)
    // fast path: axis-aligned rect path inside the image → drawImage
    if (!rep && M1 === 0 && M2 === 0 && M0 > 0 && M3 > 0 && plen === 13) {
      const r = rectOf(f, pstart)
      if (r) {
        const dx = r[0] * bx, dy = r[1] * by, dw = r[2] * bx, dh = r[3] * by
        const sx = (dx - M4) / M0, sy = (dy - M5) / M3, sw = dw / M0, sh = dh / M3
        const eps = 0.5
        if (sx >= -eps && sy >= -eps && sx + sw <= img.width + eps && sy + sh <= img.height + eps && sw > 0 && sh > 0) {
          const csx = Math.max(0, sx), csy = Math.max(0, sy)
          ctx.setTransform(1, 0, 0, 1, 0, 0)
          ctx.drawImage(src, csx, csy, Math.min(sw, img.width - csx), Math.min(sh, img.height - csy), dx, dy, dw, dh)
          if (nearest) ctx.imageSmoothingEnabled = true
          return
        }
      }
    }
    const pat = this.pattern(ctx, src, rep)
    if (pat) {
      ctx.setTransform(M0, M1, M2, M3, M4, M5)
      ctx.fillStyle = pat
      ctx.fill()
    }
    if (nearest) ctx.imageSmoothingEnabled = true
  }

  private pattern(ctx: Ctx2D, src: CanvasImageSource, rep: number): CanvasPattern | null {
    const mode = rep === (IMAGE_REPEATX | IMAGE_REPEATY) ? 'repeat' : rep === IMAGE_REPEATX ? 'repeat-x' : rep === IMAGE_REPEATY ? 'repeat-y' : 'no-repeat'
    const key = src as unknown as object
    let m = this.patCache.get(key)
    if (!m) { m = new Map(); this.patCache.set(key, m) }
    let pat = m.get(mode)
    if (pat === undefined) {
      try { pat = ctx.createPattern(src, mode) } catch { pat = null }
      // video/render-target sources change content: do not cache their patterns
      if (!(isCanvasLike(src))) m.set(mode, pat)
    }
    return pat
  }

  /** Linear gradient in paint space from p[o..]: sx sy ex ey icol ocol (nanovg feather semantics). */
  private linear(ctx: Ctx2D, p: Float64Array, o: number): CanvasGradient {
    const sx = p[o], sy = p[o + 1], ex = p[o + 2], ey = p[o + 3]
    let dx = ex - sx, dy = ey - sy
    const d = Math.sqrt(dx * dx + dy * dy)
    if (d > 0.0001) { dx /= d; dy /= d } else { dx = 0; dy = 1 }
    const F = Math.max(1, d)
    const t0 = d * 0.5 - F * 0.5, t1 = d * 0.5 + F * 0.5
    const g = ctx.createLinearGradient(sx + dx * t0, sy + dy * t0, sx + dx * t1, sy + dy * t1)
    this.stops(g, p[o + 4], p[o + 5], 0, 1)
    return g
  }

  /** Radial gradient: cx cy inr outr icol ocol; k scales radii (stroke approximation). */
  private radial(ctx: Ctx2D, p: Float64Array, o: number, k: number): CanvasGradient {
    const cx = p[o], cy = p[o + 1], inr = p[o + 2] * k, outr = p[o + 3] * k
    const r = (inr + outr) * 0.5
    const F = Math.max(1, outr - inr)
    const r0 = r - F * 0.5, r1 = r + F * 0.5
    if (r1 <= 0) {
      const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, 1e-3)
      this.stops(g, p[o + 4], p[o + 5], 1, 1)
      return g
    }
    if (r0 >= 0) {
      const g = ctx.createRadialGradient(cx, cy, r0, cx, cy, r1)
      this.stops(g, p[o + 4], p[o + 5], 0, 1)
      return g
    }
    const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, r1)
    this.stops(g, p[o + 4], p[o + 5], -r0 / F, 1)
    return g
  }

  /** Colour stops reproducing premultiplied interpolation between t0 (offset 0) and t1 (offset 1). */
  private stops(g: CanvasGradient, icol: number, ocol: number, t0: number, t1: number): void {
    const ia = (icol >>> 24) & 255, oa = (ocol >>> 24) & 255
    if (t0 === 0 && t1 === 1 && (ia === oa || ia === 0 || oa === 0)) {
      // straight interpolation is exact when alphas match; for a transparent end reuse the other rgb
      const a = ia === 0 ? ((ocol & 0xffffff) >>> 0) : ((icol & 0xffffff) >>> 0)
      const b = oa === 0 ? ((icol & 0xffffff) >>> 0) : ((ocol & 0xffffff) >>> 0)
      g.addColorStop(0, colorCss(a + ia * 0x1000000))
      g.addColorStop(1, colorCss(b + oa * 0x1000000))
      return
    }
    const m = this.mix
    const N = 8
    for (let k = 0; k <= N; k++) {
      const t = t0 + (t1 - t0) * (k / N)
      mixColor(icol, ocol, t < 0 ? 0 : t > 1 ? 1 : t, m)
      g.addColorStop(k / N, `rgba(${Math.round(m[0])},${Math.round(m[1])},${Math.round(m[2])},${m[3].toFixed(4)})`)
    }
  }

  // ------------------------------------------------------------------ box gradients
  private boxFill(ctx: Ctx2D, T: number[], p: Float64Array, gauss: boolean, res: ReplayResources): void {
    const x = p[6], y = p[7], w = p[8], h = p[9], r = p[10], F = Math.max(1, p[11]), icol = p[12], ocol = p[13]
    const spread = (gauss ? 1.5 * F : 0.5 * F) + 1
    let s = Math.sqrt(Math.abs(T[0] * T[3] - T[1] * T[2]))
    if (!(s > 0)) return
    const tw = w + spread * 2, th = h + spread * 2
    const maxDim = 2048
    if (tw * s > maxDim) s = maxDim / tw
    if (th * s > maxDim) s = maxDim / th
    const W = Math.max(1, Math.ceil(tw * s)), H = Math.max(1, Math.ceil(th * s))
    const key = `${gauss ? 'g' : 'l'}|${w.toFixed(2)}|${h.toFixed(2)}|${r.toFixed(2)}|${F.toFixed(2)}|${icol}|${ocol}|${W}|${H}`
    let tex = this.boxCache.get(key)
    if (!tex) {
      const built = this.buildBox(W, H, tw, th, w, h, r, F, gauss, icol, ocol, spread, res)
      if (!built) {
        // no offscreen canvas available: approximate with the inner colour
        ctx.fillStyle = colorCss(icol)
        ctx.fill()
        return
      }
      tex = built
      this.stats.boxTexturesBuilt++
      if (this.boxCache.size >= 96) {
        const first = this.boxCache.keys().next().value
        if (first !== undefined) this.boxCache.delete(first)
      }
      this.boxCache.set(key, tex)
    }
    ctx.save()
    ctx.clip()
    ctx.setTransform(T[0], T[1], T[2], T[3], T[4], T[5])
    ctx.drawImage(tex as CanvasImageSource, x - spread, y - spread, tw, th)
    if (((ocol >>> 24) & 255) > 0) {
      // outside the texture the gradient is the outer colour
      const ins = 1 / s
      ctx.beginPath()
      ctx.rect(-HUGE, -HUGE, HUGE * 2, HUGE * 2)
      ctx.rect(x - spread + ins, y - spread + ins, tw - 2 * ins, th - 2 * ins)
      ctx.fillStyle = colorCss(ocol)
      ctx.fill('evenodd')
    }
    ctx.restore()
    this.invalidate()
  }

  private buildBox(W: number, H: number, tw: number, th: number, w: number, h: number, r: number, F: number,
    gauss: boolean, icol: number, ocol: number, spread: number, res: ReplayResources): CanvasLike | null {
    const cv = res.createCanvas(W, H)
    const c = cv && ctx2d(cv)
    if (!cv || !c) return null
    const sxu = tw / W, syu = th / H // paint units per texture px
    const hw = w * 0.5, hh = h * 0.5
    const ex = hw - r, ey = hh - r
    const sig = F * 0.5
    const inv = 1 / (sig * Math.SQRT2)
    const m = this.mix
    // colour at texture pixel (px, py) of the full texture
    const raster = (img: ImageData, ox: number, oy: number, mapX: (px: number) => number, mapY: (py: number) => number) => {
      const d = img.data
      for (let j = 0; j < img.height; j++) {
        const py = mapY(j + oy)
        const ay = Math.abs((py + 0.5) * syu - spread - hh) - ey
        for (let i = 0; i < img.width; i++) {
          const px = mapX(i + ox)
          const ax = Math.abs((px + 0.5) * sxu - spread - hw) - ex
          const dist = Math.min(Math.max(ax, ay), 0) + Math.sqrt(Math.max(ax, 0) ** 2 + Math.max(ay, 0) ** 2) - r
          const t = gauss ? 0.5 * (1 + erf(dist * inv)) : Math.min(1, Math.max(0, (dist + F * 0.5) / F))
          mixColor(icol, ocol, t, m)
          const k = (j * img.width + i) * 4
          d[k] = m[0]; d[k + 1] = m[1]; d[k + 2] = m[2]; d[k + 3] = m[3] * 255
        }
      }
    }
    const ident = (v: number) => v
    const cornerX = Math.ceil((spread * 2 + r) / sxu) + 2
    const cornerY = Math.ceil((spread * 2 + r) / syu) + 2
    if (W * H <= 512 * 512 || 2 * cornerX + 1 >= W || 2 * cornerY + 1 >= H) {
      const img = c.createImageData(W, H)
      raster(img, 0, 0, ident, ident)
      c.putImageData(img, 0, 0)
      return cv
    }
    // 9-slice: rasterise a (2cw+1)×(2ch+1) mini texture whose middle row/column stand for the straight edges
    const cw = cornerX, ch = cornerY
    const mw = 2 * cw + 1, mh = 2 * ch + 1
    const mini = res.createCanvas(mw, mh)
    const mc = mini && ctx2d(mini)
    if (!mini || !mc) return null
    const img = mc.createImageData(mw, mh)
    const mapX = (v: number) => (v < cw ? v : v === cw ? Math.floor(W / 2) : W - mw + v)
    const mapY = (v: number) => (v < ch ? v : v === ch ? Math.floor(H / 2) : H - mh + v)
    raster(img, 0, 0, mapX, mapY)
    mc.putImageData(img, 0, 0)
    c.imageSmoothingEnabled = false
    const src = mini as CanvasImageSource
    const midW = W - 2 * cw, midH = H - 2 * ch
    c.drawImage(src, 0, 0, cw, ch, 0, 0, cw, ch)
    c.drawImage(src, cw + 1, 0, cw, ch, W - cw, 0, cw, ch)
    c.drawImage(src, 0, ch + 1, cw, ch, 0, H - ch, cw, ch)
    c.drawImage(src, cw + 1, ch + 1, cw, ch, W - cw, H - ch, cw, ch)
    c.drawImage(src, cw, 0, 1, ch, cw, 0, midW, ch)
    c.drawImage(src, cw, ch + 1, 1, ch, cw, H - ch, midW, ch)
    c.drawImage(src, 0, ch, cw, 1, 0, ch, cw, midH)
    c.drawImage(src, cw + 1, ch, cw, 1, W - cw, ch, cw, midH)
    c.drawImage(src, cw, ch, 1, 1, cw, ch, midW, midH)
    return cv
  }

  // ------------------------------------------------------------------ tinted images
  private tinted(img: ReplayImage, tint: number, res: ReplayResources): CanvasImageSource {
    const rgb = tint & 0xffffff
    if (rgb === 0xffffff) return img.source
    const key = `${img.key}|${rgb}`
    const hit = this.tintCache.get(key)
    if (hit) return hit as CanvasImageSource
    const cv = res.createCanvas(img.width, img.height)
    const c = cv && ctx2d(cv)
    if (!cv || !c) return img.source
    c.drawImage(img.source, 0, 0, img.width, img.height)
    const r = (tint & 255) / 255, g = ((tint >>> 8) & 255) / 255, b = ((tint >>> 16) & 255) / 255
    try {
      const d = c.getImageData(0, 0, img.width, img.height)
      const a = d.data
      for (let k = 0; k < a.length; k += 4) { a[k] *= r; a[k + 1] *= g; a[k + 2] *= b }
      c.putImageData(d, 0, 0)
    } catch {
      // tainted canvas: multiply blend + alpha restore (slightly off on semi-transparent pixels)
      c.globalCompositeOperation = 'multiply'
      c.fillStyle = colorCss(rgb + 0xff000000)
      c.fillRect(0, 0, img.width, img.height)
      c.globalCompositeOperation = 'destination-in'
      c.drawImage(img.source, 0, 0, img.width, img.height)
    }
    if (this.tintCache.size >= 64) {
      const first = this.tintCache.keys().next().value
      if (first !== undefined) this.tintCache.delete(first)
    }
    this.tintCache.set(key, cv)
    return cv as CanvasImageSource
  }

  // ------------------------------------------------------------------ strokes
  private strokePaint(ctx: Ctx2D, kind: number, p: Float64Array, bx: number, by: number, alpha: number,
    res: ReplayResources): void {
    // canvas transform stays at base (line width is interpreted in the current transform)
    if (kind === PAINT_COLOR) {
      ctx.strokeStyle = colorCss(p[0])
    } else if (kind === PAINT_LINEAR) {
      // map gradient geometry into frame space (exact for any affine xf)
      const sx = p[6], sy = p[7], ex = p[8], ey = p[9]
      const ax = p[0] * sx + p[2] * sy + p[4], ay = p[1] * sx + p[3] * sy + p[5]
      const qx = p[0] * ex + p[2] * ey + p[4], qy = p[1] * ex + p[3] * ey + p[5]
      // iso-lines are perpendicular to (e - s) in paint space; transform that direction
      const ux = -(ey - sy), uy = ex - sx
      const tux = p[0] * ux + p[2] * uy, tuy = p[1] * ux + p[3] * uy
      let nx = tuy, ny = -tux
      const nl = Math.sqrt(nx * nx + ny * ny)
      if (nl > 1e-9) { nx /= nl; ny /= nl }
      const proj = (qx - ax) * nx + (qy - ay) * ny
      const q = new Float64Array([ax, ay, ax + nx * proj, ay + ny * proj, p[10], p[11]])
      ctx.strokeStyle = this.linear(ctx, q, 0)
    } else if (kind === PAINT_RADIAL) {
      const cx = p[6], cy = p[7]
      const q = new Float64Array([p[0] * cx + p[2] * cy + p[4], p[1] * cx + p[3] * cy + p[5], p[8], p[9], p[10], p[11]])
      ctx.strokeStyle = this.radial(ctx, q, 0, averageScale(p))
    } else if (kind === PAINT_BOX || kind === PAINT_BOX_GAUSSIAN) {
      ctx.strokeStyle = colorCss(p[12])
    } else {
      const img = res.image(p[11])
      if (!img || !(img.width > 0)) return
      const src = kind === PAINT_IMAGE_TINTED ? this.tinted(img, p[13], res) : img.source
      const pat = this.pattern(ctx, src, img.flags & (IMAGE_REPEATX | IMAGE_REPEATY))
      const G = globalThis as unknown as { DOMMatrix?: new (init: number[]) => DOMMatrix }
      if (!pat || !G.DOMMatrix || !pat.setTransform) return
      const ang = p[10], cs = Math.cos(ang), sn = Math.sin(ang)
      const R0 = p[0] * cs + p[2] * sn, R1 = p[1] * cs + p[3] * sn, R2 = -p[0] * sn + p[2] * cs, R3 = -p[1] * sn + p[3] * cs
      const kx = p[8] / img.width, ky = p[9] / img.height
      pat.setTransform(new G.DOMMatrix([R0 * kx, R1 * kx, R2 * ky, R3 * ky,
        p[0] * p[6] + p[2] * p[7] + p[4], p[1] * p[6] + p[3] * p[7] + p[5]]))
      this.setAlpha(ctx, alpha * p[12])
      ctx.strokeStyle = pat
    }
    ctx.stroke()
  }
}

function isCanvasLike(src: CanvasImageSource): boolean {
  const G = globalThis as unknown as { HTMLCanvasElement?: { prototype: object }; OffscreenCanvas?: { prototype: object } }
  return (!!G.HTMLCanvasElement && src instanceof (G.HTMLCanvasElement as unknown as new () => object)) ||
    (!!G.OffscreenCanvas && src instanceof (G.OffscreenCanvas as unknown as new () => object))
}

export function buildPath(ctx: Ctx2D, f: Float64Array, start: number, len: number): void {
  ctx.beginPath()
  const end = start + len
  for (let i = start; i < end;) {
    switch (f[i]) {
      case CMD_MOVETO: ctx.moveTo(f[i + 1], f[i + 2]); i += 3; break
      case CMD_LINETO: ctx.lineTo(f[i + 1], f[i + 2]); i += 3; break
      case CMD_BEZIERTO: ctx.bezierCurveTo(f[i + 1], f[i + 2], f[i + 3], f[i + 4], f[i + 5], f[i + 6]); i += 7; break
      case CMD_CLOSE: ctx.closePath(); i++; break
      default: i++
    }
  }
}

/** Axis-aligned rectangle [x, y, w, h] when the 13-value path is MOVETO + 3 LINETO + CLOSE forming one. */
function rectOf(f: Float64Array, i: number): number[] | null {
  if (f[i] !== CMD_MOVETO || f[i + 3] !== CMD_LINETO || f[i + 6] !== CMD_LINETO || f[i + 9] !== CMD_LINETO || f[i + 12] !== CMD_CLOSE) return null
  const x0 = f[i + 1], y0 = f[i + 2], x1 = f[i + 4], y1 = f[i + 5], x2 = f[i + 7], y2 = f[i + 8], x3 = f[i + 10], y3 = f[i + 11]
  const ok = (x0 === x1 && y1 === y2 && x2 === x3 && y3 === y0) || (y0 === y1 && x1 === x2 && y2 === y3 && x3 === x0)
  if (!ok) return null
  const minx = Math.min(x0, x2), miny = Math.min(y0, y2)
  return [minx, miny, Math.abs(x2 - x0), Math.abs(y2 - y0)]
}
