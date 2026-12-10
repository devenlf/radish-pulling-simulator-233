/**
 * NanoVG front end for one context: state stack, path building (points transformed at append
 * time, like nanovg.c), text measurement, and recording of resolved draw commands.
 * Rasterisation happens later (Renderer.ts) from the Recording.
 */
import {
  ALIGN_BASELINE, ALIGN_LEFT, NVG_BUTT, NVG_CCW, NVG_CW, NVG_MITER, PAINT_BOX, PAINT_BOX_GAUSSIAN, PAINT_COLOR,
  PAINT_IMAGE, PAINT_IMAGE_TINTED, PAINT_LINEAR, PAINT_RADIAL, SIZE_CHAR, TEXT_SCALE_DPR_ONLY, Xform, averageScale,
  blendFuncToComposite, clamp, inverse, mul, premul, setIdentity,
} from './Util'
import {
  CMD_BEZIERTO, CMD_CLOSE, CMD_LINETO, CMD_MOVETO, CMD_WINDING, OP_FILL, OP_STROKE, OP_TEXT, Recording,
} from './Recording'
import {
  FontFile, GlyphSource, RunMetrics, TextRow, TextStyle, breakLines, forEachBoxRow, hAlignOffset, measureRun,
  newRows, newRunMetrics, textBounds, textBoxBounds, vAlignOffset,
} from './TextLayout'

const NVG_MAX_STATES = 32
const KAPPA90 = 0.5522847493
const PI = Math.PI

/** What a context needs from its owner (NvgHost). */
export interface ContextHost {
  readonly fontEpoch: number
  /** Resolve (and start loading) a font file; null when the path is unknown. */
  fontFile(path: string): FontFile | null
  /** Fallback faces appended to every font (native engine's emoji fallback). */
  defaultFallbacks?(): FontFile[]
  log(msg: string): void
}

export class Paint {
  kind = PAINT_COLOR
  /** CTM at the time the paint was set (nvgFillPaint multiplies the paint xform by it). */
  xf = new Float64Array([1, 0, 0, 1, 0, 0])
  p = new Float64Array(8)

  copyFrom(o: Paint): void {
    this.kind = o.kind
    this.xf.set(o.xf)
    this.p.set(o.p)
  }

  setColor(c: number): void {
    this.kind = PAINT_COLOR
    setIdentity(this.xf)
    this.p[0] = c
  }

  /** Inner colour (text is drawn with the fill paint's inner colour, like nanovg's text shader). */
  innerColor(): number {
    switch (this.kind) {
      case PAINT_COLOR: return this.p[0]
      case PAINT_LINEAR: case PAINT_RADIAL: return this.p[4]
      case PAINT_BOX: case PAINT_BOX_GAUSSIAN: return this.p[6]
      case PAINT_IMAGE_TINTED: return this.p[7]
      default: return 0xffffffff
    }
  }

  /** Conservative "draws nothing" test (all colours fully transparent). */
  invisible(): boolean {
    const a = (c: number) => ((c >>> 24) & 255) === 0
    switch (this.kind) {
      case PAINT_COLOR: return a(this.p[0])
      case PAINT_LINEAR: case PAINT_RADIAL: return a(this.p[4]) && a(this.p[5])
      case PAINT_BOX: case PAINT_BOX_GAUSSIAN: return a(this.p[6]) && a(this.p[7])
      case PAINT_IMAGE: return this.p[6] <= 0
      case PAINT_IMAGE_TINTED: return this.p[6] <= 0 || a(this.p[7])
      default: return false
    }
  }
}

class State {
  comp = 0
  fill = new Paint()
  stroke = new Paint()
  strokeWidth = 1
  miterLimit = 10
  lineJoin = NVG_MITER
  lineCap = NVG_BUTT
  alpha = 1
  xf = new Float64Array([1, 0, 0, 1, 0, 0])
  sciXf = new Float64Array([1, 0, 0, 1, 0, 0])
  sciEx = -1
  sciEy = -1
  fontSize = 16
  letterSpacing = 0
  lineHeight = 1
  fontBlur = 0
  textAlign = ALIGN_LEFT | ALIGN_BASELINE
  fontId = 0
  textScaleMode = 0
  shapeAA = 1

  reset(): void {
    this.comp = 0
    this.fill.setColor(0xffffffff)
    this.stroke.setColor(0xff000000)
    this.strokeWidth = 1
    this.miterLimit = 10
    this.lineJoin = NVG_MITER
    this.lineCap = NVG_BUTT
    this.alpha = 1
    setIdentity(this.xf)
    setIdentity(this.sciXf)
    this.sciEx = -1
    this.sciEy = -1
    this.fontSize = 16
    this.letterSpacing = 0
    this.lineHeight = 1
    this.fontBlur = 0
    this.textAlign = ALIGN_LEFT | ALIGN_BASELINE
    this.fontId = 0
    this.textScaleMode = 0
    this.shapeAA = 1
  }

  copyFrom(o: State): void {
    this.comp = o.comp
    this.fill.copyFrom(o.fill)
    this.stroke.copyFrom(o.stroke)
    this.strokeWidth = o.strokeWidth
    this.miterLimit = o.miterLimit
    this.lineJoin = o.lineJoin
    this.lineCap = o.lineCap
    this.alpha = o.alpha
    this.xf.set(o.xf)
    this.sciXf.set(o.sciXf)
    this.sciEx = o.sciEx
    this.sciEy = o.sciEy
    this.fontSize = o.fontSize
    this.letterSpacing = o.letterSpacing
    this.lineHeight = o.lineHeight
    this.fontBlur = o.fontBlur
    this.textAlign = o.textAlign
    this.fontId = o.fontId
    this.textScaleMode = o.textScaleMode
    this.shapeAA = o.shapeAA
  }
}

interface CtxFont {
  name: string
  file: FontFile
  src: GlyphSource
  fallbacks: FontFile[]
  css: string
  deleted: boolean
}

/**
 * 画布字体串：字体文件标记为合成粗体（gamedata 里 synthBold，见 NvgHost.fontFile）时带 'bold ' 前缀，
 * 由 Renderer 拼到字号前面。注意：不要按字体名（"-bold"）加粗——原生 Runtime 对与常规体共用 TTF 的
 * "-bold" 字体并不加粗（2026-12-06 与 Maker 原版逐屏对比确认）。
 * fallbacks：缺字时依次回退（例如 Twemoji，与原生引擎的 emoji 兜底一致）。
 */
function fontCss(name: string, file: FontFile, fallbacks: FontFile[]): string {
  const bold = (file as FontFile & { weight?: string }).weight === 'bold'
  return (bold ? 'bold ' : '') + [file, ...fallbacks].map(x => quote(x.family)).join(', ') + ', sans-serif'
}

function quote(family: string): string {
  return `"${family}"`
}

export class NvgContext {
  readonly states: State[] = []
  nstates = 0
  // frame
  frameW = 0
  frameH = 0
  dpr = 1
  inFrame = false
  /** Frame being recorded, and the last completed frame. */
  rec = new Recording()
  last = new Recording()
  /** Serial of `last` (bumps only when the completed frame differs from the previous one). */
  lastSerial = 0
  lastW = 0
  lastH = 0
  /** Tick (NvgHost.tick) in which the last frame ended; -1 = never / cancelled. */
  endedTick = -1
  // config
  renderOrder = -1
  renderTarget = 0
  fontSizeMethod = 0
  forceAutoHint = 0
  bloom = false
  colorSpace = 0
  edgeAntiAlias: number
  // path
  private cmds = new Float64Array(256)
  private ncmds = 0
  private cmdx = 0
  private cmdy = 0
  /** Subpaths: start index into cmds, winding, closed flag, first/last point. */
  private spStart: number[] = []
  private spWinding: number[] = []
  private spClosed: number[] = []
  private spX0: number[] = []
  private spY0: number[] = []
  private spX1: number[] = []
  private spY1: number[] = []
  private nsp = 0
  private distTol = 0.01
  private fringe = 1
  // fonts
  readonly fonts: CtxFont[] = []
  // scratch
  private readonly st: TextStyle
  private readonly rm: RunMetrics = newRunMetrics()
  private readonly rows: TextRow[] = newRows(2)
  private readonly b4 = [0, 0, 0, 0]
  private readonly tmpXf = new Float64Array(6)
  private readonly tmpXf2 = new Float64Array(6)

  constructor(readonly id: number, readonly host: ContextHost, edgeAntiAlias = 1) {
    this.edgeAntiAlias = edgeAntiAlias
    for (let i = 0; i < NVG_MAX_STATES; i++) this.states.push(new State())
    this.nstates = 1
    this.states[0].reset()
    this.st = {
      src: new GlyphSource(new FontFile('', 'sans-serif')), size: 16, em: 16, spacing: 0, align: 0, lineHeight: 1, pad: 1,
    }
  }

  private get s(): State {
    return this.states[this.nstates - 1]
  }

  // ------------------------------------------------------------------ frame
  beginFrame(w: number, h: number, dpr: number): void {
    this.nstates = 0
    this.save()
    this.reset()
    this.setDpr(dpr)
    this.frameW = +w || 0
    this.frameH = +h || 0
    this.inFrame = true
    this.rec.reset()
    this.beginPath()
  }

  private setDpr(dpr: number): void {
    dpr = +dpr > 0 ? +dpr : 1
    this.dpr = dpr
    this.distTol = 0.01 / dpr
    this.fringe = 1 / dpr
  }

  cancelFrame(): void {
    this.inFrame = false
    this.rec.reset()
  }

  /** Finish the frame; returns true when it differs from the previous completed frame. */
  endFrame(tick: number): boolean {
    this.inFrame = false
    this.endedTick = tick
    const changed = !this.rec.equals(this.last) || this.lastW !== this.frameW || this.lastH !== this.frameH
    // swap buffers
    const t = this.last
    this.last = this.rec
    this.rec = t
    this.rec.reset()
    this.lastW = this.frameW
    this.lastH = this.frameH
    if (changed) this.lastSerial++
    return changed
  }

  // ------------------------------------------------------------------ state
  save(): void {
    if (this.nstates >= NVG_MAX_STATES) return
    if (this.nstates > 0) this.states[this.nstates].copyFrom(this.states[this.nstates - 1])
    this.nstates++
  }

  restore(): void {
    if (this.nstates <= 1) return
    this.nstates--
  }

  reset(): void {
    this.s.reset()
  }

  globalCompositeOperation(op: number): void {
    op = op | 0
    this.s.comp = op >= 0 && op <= 10 ? op : 0
  }

  globalCompositeBlendFunc(sf: number, df: number): void {
    this.s.comp = blendFuncToComposite(sf | 0, df | 0)
  }

  globalCompositeBlendFuncSeparate(srcRGB: number, dstRGB: number, _srcA: number, _dstA: number): void {
    this.s.comp = blendFuncToComposite(srcRGB | 0, dstRGB | 0)
  }

  shapeAntiAlias(on: unknown): void {
    this.s.shapeAA = on ? 1 : 0
  }

  strokeColor(c: number): void {
    this.s.stroke.setColor(+c || 0)
  }

  fillColor(c: number): void {
    this.s.fill.setColor(+c || 0)
  }

  private setPaint(dst: Paint, kind: number, a: number, b: number, c: number, d: number, e: number, f: number,
    g: number, h: number): void {
    const p = dst.p
    dst.kind = kind | 0
    p[0] = +a || 0; p[1] = +b || 0; p[2] = +c || 0; p[3] = +d || 0
    p[4] = +e || 0; p[5] = +f || 0; p[6] = +g || 0; p[7] = +h || 0
    dst.xf.set(this.s.xf)
    if (dst.kind === PAINT_IMAGE_TINTED && h === undefined) p[7] = 0xffffffff
  }

  fillPaint(kind: number, a: number, b: number, c: number, d: number, e: number, f: number, g: number, h: number): void {
    this.setPaint(this.s.fill, kind, a, b, c, d, e, f, g, h)
  }

  strokePaint(kind: number, a: number, b: number, c: number, d: number, e: number, f: number, g: number, h: number): void {
    this.setPaint(this.s.stroke, kind, a, b, c, d, e, f, g, h)
  }

  miterLimit(v: number): void { this.s.miterLimit = +v || 0 }
  strokeWidth(v: number): void { this.s.strokeWidth = +v || 0 }
  lineCap(v: number): void { this.s.lineCap = v | 0 }
  lineJoin(v: number): void { this.s.lineJoin = v | 0 }
  globalAlpha(v: number): void { this.s.alpha = +v || 0 }

  // ------------------------------------------------------------------ transforms
  resetTransform(): void { setIdentity(this.s.xf) }
  transform(a: number, b: number, c: number, d: number, e: number, f: number): void { premul(this.s.xf, a, b, c, d, e, f) }
  translate(x: number, y: number): void { premul(this.s.xf, 1, 0, 0, 1, +x || 0, +y || 0) }
  rotate(a: number): void {
    const cs = Math.cos(a), sn = Math.sin(a)
    premul(this.s.xf, cs, sn, -sn, cs, 0, 0)
  }
  skewX(a: number): void { premul(this.s.xf, 1, 0, Math.tan(a), 1, 0, 0) }
  skewY(a: number): void { premul(this.s.xf, 1, Math.tan(a), 0, 1, 0, 0) }
  scale(x: number, y: number): void { premul(this.s.xf, x, 0, 0, y, 0, 0) }
  currentTransform(): number[] {
    const t = this.s.xf
    return [t[0], t[1], t[2], t[3], t[4], t[5]]
  }

  // ------------------------------------------------------------------ scissor
  scissor(x: number, y: number, w: number, h: number): void {
    const s = this.s
    w = Math.max(0, +w || 0)
    h = Math.max(0, +h || 0)
    const t = s.sciXf
    setIdentity(t)
    t[4] = x + w * 0.5
    t[5] = y + h * 0.5
    mul(this.tmpXf, s.xf, t)
    t.set(this.tmpXf)
    s.sciEx = w * 0.5
    s.sciEy = h * 0.5
  }

  intersectScissor(x: number, y: number, w: number, h: number): void {
    const s = this.s
    if (s.sciEx < 0) {
      this.scissor(x, y, w, h)
      return
    }
    const inv = this.tmpXf2
    inverse(inv, s.xf)
    const p = this.tmpXf
    mul(p, inv, s.sciXf)
    const ex = s.sciEx, ey = s.sciEy
    const tex = ex * Math.abs(p[0]) + ey * Math.abs(p[2])
    const tey = ex * Math.abs(p[1]) + ey * Math.abs(p[3])
    const ax = p[4] - tex, ay = p[5] - tey
    const minx = Math.max(ax, x), miny = Math.max(ay, y)
    const maxx = Math.min(ax + tex * 2, x + w), maxy = Math.min(ay + tey * 2, y + h)
    this.scissor(minx, miny, Math.max(0, maxx - minx), Math.max(0, maxy - miny))
  }

  resetScissor(): void {
    const s = this.s
    setIdentity(s.sciXf)
    s.sciEx = -1
    s.sciEy = -1
  }

  // ------------------------------------------------------------------ paths
  beginPath(): void {
    this.ncmds = 0
    this.nsp = 0
    this.pendingCommands = 0
  }

  private ensureCmds(k: number): void {
    if (this.ncmds + k <= this.cmds.length) return
    const n = new Float64Array(Math.max(this.cmds.length * 2, this.ncmds + k))
    n.set(this.cmds.subarray(0, this.ncmds))
    this.cmds = n
  }

  private pt(x: number, y: number): void {
    const t = this.s.xf
    const c = this.cmds
    c[this.ncmds++] = x * t[0] + y * t[2] + t[4]
    c[this.ncmds++] = x * t[1] + y * t[3] + t[5]
  }

  private lastPoint(): void {
    const i = this.nsp - 1
    this.spX1[i] = this.cmds[this.ncmds - 2]
    this.spY1[i] = this.cmds[this.ncmds - 1]
  }

  moveTo(x: number, y: number): void {
    this.ensureCmds(3)
    const i = this.nsp++
    this.spStart[i] = this.ncmds
    this.spWinding[i] = NVG_CCW
    this.spClosed[i] = 0
    this.cmds[this.ncmds++] = CMD_MOVETO
    this.pt(x, y)
    this.spX0[i] = this.spX1[i] = this.cmds[this.ncmds - 2]
    this.spY0[i] = this.spY1[i] = this.cmds[this.ncmds - 1]
    this.cmdx = x
    this.cmdy = y
  }

  lineTo(x: number, y: number): void {
    this.cmdx = x
    this.cmdy = y
    if (this.nsp === 0) { this.markCommand(); return } // nanovg drops points before the first moveTo
    this.ensureCmds(3)
    this.cmds[this.ncmds++] = CMD_LINETO
    this.pt(x, y)
    this.lastPoint()
  }

  /** nanovg counts commands even when flattening later drops them (affects nvgArc's move/line choice). */
  private pendingCommands = 0
  private markCommand(): void { this.pendingCommands++ }
  private hasCommands(): boolean { return this.ncmds > 0 || this.pendingCommands > 0 }

  bezierTo(c1x: number, c1y: number, c2x: number, c2y: number, x: number, y: number): void {
    this.cmdx = x
    this.cmdy = y
    if (this.nsp === 0) { this.markCommand(); return }
    this.ensureCmds(7)
    this.cmds[this.ncmds++] = CMD_BEZIERTO
    this.pt(c1x, c1y)
    this.pt(c2x, c2y)
    this.pt(x, y)
    this.lastPoint()
  }

  quadTo(cx: number, cy: number, x: number, y: number): void {
    const x0 = this.cmdx, y0 = this.cmdy
    this.bezierTo(x0 + 2 / 3 * (cx - x0), y0 + 2 / 3 * (cy - y0), x + 2 / 3 * (cx - x), y + 2 / 3 * (cy - y), x, y)
  }

  arcTo(x1: number, y1: number, x2: number, y2: number, radius: number): void {
    if (!this.hasCommands()) return
    const x0 = this.cmdx, y0 = this.cmdy
    const tol = this.distTol
    if (ptEquals(x0, y0, x1, y1, tol) || ptEquals(x1, y1, x2, y2, tol) ||
      distPtSeg(x1, y1, x0, y0, x2, y2) < tol * tol || radius < tol) {
      this.lineTo(x1, y1)
      return
    }
    let dx0 = x0 - x1, dy0 = y0 - y1, dx1 = x2 - x1, dy1 = y2 - y1
    let d0 = Math.sqrt(dx0 * dx0 + dy0 * dy0)
    if (d0 > 1e-6) { dx0 /= d0; dy0 /= d0 }
    d0 = Math.sqrt(dx1 * dx1 + dy1 * dy1)
    if (d0 > 1e-6) { dx1 /= d0; dy1 /= d0 }
    const a = Math.acos(clamp(dx0 * dx1 + dy0 * dy1, -1, 1))
    const d = radius / Math.tan(a / 2)
    if (d > 10000) {
      this.lineTo(x1, y1)
      return
    }
    let cx: number, cy: number, a0: number, a1: number, dir: number
    if (dx1 * dy0 - dx0 * dy1 > 0) {
      cx = x1 + dx0 * d + dy0 * radius
      cy = y1 + dy0 * d + -dx0 * radius
      a0 = Math.atan2(dx0, -dy0)
      a1 = Math.atan2(-dx1, dy1)
      dir = NVG_CW
    } else {
      cx = x1 + dx0 * d + -dy0 * radius
      cy = y1 + dy0 * d + dx0 * radius
      a0 = Math.atan2(-dx0, dy0)
      a1 = Math.atan2(dx1, -dy1)
      dir = NVG_CCW
    }
    this.arc(cx, cy, radius, a0, a1, dir)
  }

  closePath(): void {
    if (this.nsp === 0) { this.markCommand(); return }
    this.ensureCmds(1)
    this.cmds[this.ncmds++] = CMD_CLOSE
    this.spClosed[this.nsp - 1] = 1
  }

  pathWinding(dir: number): void {
    if (this.nsp === 0) { this.markCommand(); return }
    this.spWinding[this.nsp - 1] = (dir | 0) === NVG_CW ? NVG_CW : NVG_CCW
  }

  arc(cx: number, cy: number, r: number, a0: number, a1: number, dir: number): void {
    this.ellipseArcImpl(cx, cy, r, r, 0, a0, a1, dir)
  }

  ellipseArc(cx: number, cy: number, rx: number, ry: number, rotation: number, a0: number, a1: number, dir: number): void {
    this.ellipseArcImpl(cx, cy, rx, ry, +rotation || 0, a0, a1, dir)
  }

  private ellipseArcImpl(cx: number, cy: number, rx: number, ry: number, rot: number, a0: number, a1: number, dir: number): void {
    const move = this.hasCommands() ? CMD_LINETO : CMD_MOVETO
    let da = a1 - a0
    if ((dir | 0) === NVG_CW) {
      if (Math.abs(da) >= PI * 2) da = PI * 2
      else while (da < 0) da += PI * 2
    } else {
      if (Math.abs(da) >= PI * 2) da = -PI * 2
      else while (da > 0) da -= PI * 2
    }
    const ndivs = Math.max(1, Math.min(Math.trunc(Math.abs(da) / (PI * 0.5) + 0.5), 5))
    const hda = (da / ndivs) / 2
    let kappa = Math.abs(4 / 3 * (1 - Math.cos(hda)) / Math.sin(hda))
    if ((dir | 0) === NVG_CCW) kappa = -kappa
    const cr = Math.cos(rot), sr = Math.sin(rot)
    let px = 0, py = 0, ptx = 0, pty = 0
    for (let i = 0; i <= ndivs; i++) {
      const a = a0 + da * (i / ndivs)
      const dx = Math.cos(a), dy = Math.sin(a)
      // point & tangent on the unrotated ellipse, then rotate around (cx, cy)
      const ex = dx * rx, ey = dy * ry
      const tx0 = -dy * rx * kappa, ty0 = dx * ry * kappa
      const x = cx + ex * cr - ey * sr, y = cy + ex * sr + ey * cr
      const tanx = tx0 * cr - ty0 * sr, tany = tx0 * sr + ty0 * cr
      if (i === 0) {
        if (move === CMD_MOVETO) this.moveTo(x, y)
        else this.lineTo(x, y)
      } else {
        this.bezierTo(px + ptx, py + pty, x - tanx, y - tany, x, y)
      }
      px = x; py = y; ptx = tanx; pty = tany
    }
  }

  rect(x: number, y: number, w: number, h: number): void {
    this.moveTo(x, y)
    this.lineTo(x, y + h)
    this.lineTo(x + w, y + h)
    this.lineTo(x + w, y)
    this.closePath()
  }

  roundedRect(x: number, y: number, w: number, h: number, r: number): void {
    this.roundedRectVarying(x, y, w, h, r, r, r, r)
  }

  roundedRectVarying(x: number, y: number, w: number, h: number, tl: number, tr: number, br: number, bl: number): void {
    if (tl < 0.1 && tr < 0.1 && br < 0.1 && bl < 0.1) {
      this.rect(x, y, w, h)
      return
    }
    const hw = Math.abs(w) * 0.5, hh = Math.abs(h) * 0.5
    const sw = w >= 0 ? 1 : -1, sh = h >= 0 ? 1 : -1
    const rxBL = Math.min(bl, hw) * sw, ryBL = Math.min(bl, hh) * sh
    const rxBR = Math.min(br, hw) * sw, ryBR = Math.min(br, hh) * sh
    const rxTR = Math.min(tr, hw) * sw, ryTR = Math.min(tr, hh) * sh
    const rxTL = Math.min(tl, hw) * sw, ryTL = Math.min(tl, hh) * sh
    const k = 1 - KAPPA90
    this.moveTo(x, y + ryTL)
    this.lineTo(x, y + h - ryBL)
    this.bezierTo(x, y + h - ryBL * k, x + rxBL * k, y + h, x + rxBL, y + h)
    this.lineTo(x + w - rxBR, y + h)
    this.bezierTo(x + w - rxBR * k, y + h, x + w, y + h - ryBR * k, x + w, y + h - ryBR)
    this.lineTo(x + w, y + ryTR)
    this.bezierTo(x + w, y + ryTR * k, x + w - rxTR * k, y, x + w - rxTR, y)
    this.lineTo(x + rxTL, y)
    this.bezierTo(x + rxTL * k, y, x, y + ryTL * k, x, y + ryTL)
    this.closePath()
  }

  ellipse(cx: number, cy: number, rx: number, ry: number): void {
    const k = KAPPA90
    this.moveTo(cx - rx, cy)
    this.bezierTo(cx - rx, cy + ry * k, cx - rx * k, cy + ry, cx, cy + ry)
    this.bezierTo(cx + rx * k, cy + ry, cx + rx, cy + ry * k, cx + rx, cy)
    this.bezierTo(cx + rx, cy - ry * k, cx + rx * k, cy - ry, cx, cy - ry)
    this.bezierTo(cx - rx * k, cy - ry, cx - rx, cy - ry * k, cx - rx, cy)
    this.closePath()
  }

  circle(cx: number, cy: number, r: number): void {
    this.ellipse(cx, cy, r, r)
  }

  // ------------------------------------------------------------------ recording
  private header(op: number, alpha: number): void {
    const s = this.s
    const r = this.rec
    r.ensure(16)
    const f = r.f
    let n = r.n
    f[n++] = op
    f[n++] = s.comp
    f[n++] = alpha
    if (s.sciEx < 0) f[n++] = 0
    else {
      f[n++] = 1
      const t = s.sciXf
      f[n++] = t[0]; f[n++] = t[1]; f[n++] = t[2]; f[n++] = t[3]; f[n++] = t[4]; f[n++] = t[5]
      f[n++] = s.sciEx; f[n++] = s.sciEy
    }
    r.n = n
  }

  private writePaint(p: Paint): void {
    const r = this.rec
    r.ensure(16)
    const f = r.f
    let n = r.n
    f[n++] = p.kind
    if (p.kind === PAINT_COLOR) {
      f[n++] = p.p[0]
    } else {
      const t = p.xf
      f[n++] = t[0]; f[n++] = t[1]; f[n++] = t[2]; f[n++] = t[3]; f[n++] = t[4]; f[n++] = t[5]
      const cnt = p.kind === PAINT_LINEAR || p.kind === PAINT_RADIAL ? 6 : 8
      for (let i = 0; i < cnt; i++) f[n++] = p.p[i]
      if (p.kind === PAINT_IMAGE || p.kind === PAINT_IMAGE_TINTED) {
        if (p.kind === PAINT_IMAGE) f[n - 1] = 0xffffffff
        r.images.push(p.p[5])
      }
    }
    r.n = n
  }

  private scissorEmpty(): boolean {
    const s = this.s
    return s.sciEx === 0 || s.sciEy === 0
  }

  /** Copy the current path into the recording; fill → enforce windings, stroke → close loops. */
  private writePath(forFill: boolean): void {
    const r = this.rec
    const c = this.cmds
    r.ensure(this.ncmds + 2 + this.nsp)
    const lenAt = r.n++
    const start = r.n
    const f = r.f
    let n = r.n
    const multi = forFill && this.nsp > 1
    for (let sp = 0; sp < this.nsp; sp++) {
      const a = this.spStart[sp]
      const b = sp + 1 < this.nsp ? this.spStart[sp + 1] : this.ncmds
      let reverse = false
      if (multi) {
        const area = polyArea(c, a, b)
        const w = this.spWinding[sp]
        reverse = (w === NVG_CCW && area < 0) || (w === NVG_CW && area > 0)
      }
      if (!reverse) {
        for (let i = a; i < b; i++) f[n++] = c[i]
      } else {
        n = writeReversed(c, a, b, f, n)
      }
      if (!forFill && !this.spClosed[sp] && b - a > 3 &&
        ptEquals(this.spX0[sp], this.spY0[sp], this.spX1[sp], this.spY1[sp], this.distTol)) f[n++] = CMD_CLOSE
    }
    r.n = n
    f[lenAt] = n - start
  }

  fill(): void {
    const s = this.s
    if (this.nsp === 0 || this.scissorEmpty()) return
    if (s.comp === 0 && (s.alpha <= 0 || s.fill.invisible())) return
    this.header(OP_FILL, s.alpha)
    this.writePaint(s.fill)
    this.writePath(true)
  }

  stroke(): void {
    const s = this.s
    if (this.nsp === 0 || this.scissorEmpty()) return
    const scale = averageScale(s.xf)
    let w = clamp(s.strokeWidth * scale, 0, 200)
    let alpha = s.alpha
    if (w < this.fringe) {
      const a = clamp(w / this.fringe, 0, 1)
      alpha *= a * a
      w = this.fringe
    }
    if (s.comp === 0 && (alpha <= 0 || s.stroke.invisible())) return
    this.header(OP_STROKE, alpha)
    this.writePaint(s.stroke)
    const r = this.rec
    r.ensure(4)
    const f = r.f
    f[r.n++] = w
    f[r.n++] = s.lineCap
    f[r.n++] = s.lineJoin
    f[r.n++] = s.miterLimit
    this.writePath(false)
  }

  // ------------------------------------------------------------------ fonts & text
  createFont(name: string, path: string): number {
    const file = this.host.fontFile(String(path))
    if (!file) return -1
    const id = this.fonts.length
    const fbs = (this.host.defaultFallbacks ? this.host.defaultFallbacks() : []).filter(x => x !== file)
    this.fonts.push({
      name: String(name), file, src: new GlyphSource(file, fbs.slice()), fallbacks: fbs, css: fontCss(String(name), file, fbs), deleted: false,
    })
    return id
  }

  findFont(name: string): number {
    for (let i = 0; i < this.fonts.length; i++) if (!this.fonts[i].deleted && this.fonts[i].name === name) return i
    return -1
  }

  deleteFont(id: number): number {
    const f = this.fonts[id | 0]
    if (!f || f.deleted) return 0
    f.deleted = true
    return 1
  }

  addFallbackFontId(base: number, fb: number): number {
    const b = this.fonts[base | 0], f = this.fonts[fb | 0]
    if (!b || !f || b.deleted || f.deleted) return 0
    b.fallbacks.push(f.file)
    b.src = new GlyphSource(b.file, b.fallbacks.slice())
    b.css = fontCss(b.name, b.file, b.fallbacks)
    return 1
  }

  addFallbackFont(base: string, fb: string): number {
    const b = this.findFont(base), f = this.findFont(fb)
    if (b < 0 || f < 0) return 0
    return this.addFallbackFontId(b, f)
  }

  fontSize(v: number): void { this.s.fontSize = +v || 0 }
  getFontSize(): number { return this.s.fontSize }
  fontBlur(v: number): void { this.s.fontBlur = +v || 0 }
  textLetterSpacing(v: number): void { this.s.letterSpacing = +v || 0 }
  textLineHeight(v: number): void { this.s.lineHeight = +v || 0 }
  textAlign(v: number): void { this.s.textAlign = v | 0 }
  fontFaceId(id: number): void { this.s.fontId = id | 0 }
  fontFace(name: string): void { this.s.fontId = this.findFont(String(name)) }
  textScaleMode(m: number): void { this.s.textScaleMode = m | 0 }

  private font(): CtxFont | null {
    const f = this.fonts[this.s.fontId]
    return f && !f.deleted ? f : null
  }

  /** Fill this.st for the current state; null when the font id is invalid. */
  private style(): TextStyle | null {
    const font = this.font()
    if (!font) return null
    const s = this.s
    const st = this.st
    font.src.invalidate(this.host.fontEpoch)
    st.src = font.src
    st.size = s.fontSize
    st.em = this.fontSizeMethod === SIZE_CHAR ? s.fontSize * (96 / 72) : s.fontSize
    st.spacing = s.letterSpacing
    st.align = s.textAlign
    st.lineHeight = s.lineHeight
    const fs = s.textScaleMode === TEXT_SCALE_DPR_ONLY ? 1 : Math.min(Math.round(averageScale(s.xf) * 100) / 100, 4)
    const scale = fs * this.dpr
    st.pad = scale > 0 ? 1 / scale : 1
    return st
  }

  /** Record a text run whose pen starts at (x, y) baseline, left aligned. */
  private recordRun(font: CtxFont, st: TextStyle, x: number, y: number, str: string, a: number, b: number): void {
    const s = this.s
    if (a >= b || this.scissorEmpty()) return
    const color = s.fill.innerColor()
    if (s.comp === 0 && (s.alpha <= 0 || ((color >>> 24) & 255) === 0)) return
    if (st.spacing === 0) {
      this.textOp(font, st, x, y, b - a === str.length ? str : str.substring(a, b), color)
      return
    }
    // letter spacing: one op per glyph at fontstash pen positions (Chrome 80 has no ctx.letterSpacing)
    const tab = st.src.table
    let pen = x
    let first = true
    for (let i = a; i < b;) {
      const j = i
      let cp = str.charCodeAt(i++)
      if (cp >= 0xd800 && cp <= 0xdbff && i < b) {
        const lo = str.charCodeAt(i)
        if (lo >= 0xdc00 && lo <= 0xdfff) { cp = ((cp - 0xd800) << 10) + (lo - 0xdc00) + 0x10000; i++ }
      }
      if (!first) pen += st.spacing
      first = false
      const g = st.src.lookup(cp)
      if (tab[g + 3]) this.textOp(font, st, pen, y, str.substring(j, i), color)
      pen += tab[g] * st.em
    }
  }

  private textOp(font: CtxFont, st: TextStyle, x: number, y: number, text: string, color: number): void {
    const s = this.s
    this.header(OP_TEXT, s.alpha)
    const r = this.rec
    r.ensure(14)
    const f = r.f
    let n = r.n
    f[n++] = color
    f[n++] = r.str(font.css)
    f[n++] = st.em
    f[n++] = s.fontBlur
    const t = s.xf
    f[n++] = t[0]; f[n++] = t[1]; f[n++] = t[2]; f[n++] = t[3]; f[n++] = t[4]; f[n++] = t[5]
    f[n++] = x
    f[n++] = y
    f[n++] = r.str(text)
    r.n = n
  }

  text(x: number, y: number, str: string): number {
    x = +x || 0
    y = +y || 0
    const font = this.font()
    const st = this.style()
    if (!font || !st) return x
    const m = this.rm
    measureRun(st, str, 0, str.length, m)
    const sx = x + hAlignOffset(st.align, m)
    const sy = y + vAlignOffset(st.align, st.src, st.size)
    this.recordRun(font, st, sx, sy, str, 0, str.length)
    return sx + m.adv
  }

  textBox(x: number, y: number, breakRowWidth: number, str: string): void {
    const font = this.font()
    const st = this.style()
    if (!font || !st) return
    const oldAlign = st.align
    // rows are drawn LEFT|valign at the computed x
    const valign = oldAlign & (8 | 16 | 32 | 64)
    const vy = vAlignOffset(valign, st.src, st.size)
    forEachBoxRow(st, +x || 0, +y || 0, +breakRowWidth || 0, str, this.rows, (row, rx, ry) => {
      if (rx === rx) this.recordRun(font, st, rx, ry + vy, str, row.start, row.end)
    })
  }

  /** → [advance, xmin, ymin, xmax, ymax] */
  textBounds(x: number, y: number, str: string): number[] {
    const st = this.style()
    if (!st) return [0, 0, 0, 0, 0]
    const b = this.b4
    const adv = textBounds(st, +x || 0, +y || 0, str, this.rm, b)
    return [adv, b[0], b[1], b[2], b[3]]
  }

  textBoxBounds(x: number, y: number, breakRowWidth: number, str: string): number[] {
    const st = this.style()
    if (!st) return [0, 0, 0, 0]
    const b = this.b4
    textBoxBounds(st, +x || 0, +y || 0, +breakRowWidth || 0, str, this.rows, b)
    return [b[0], b[1], b[2], b[3]]
  }

  /** → [ascender, descender, lineh] (nothing when the font is invalid). */
  textMetrics(): number[] | undefined {
    const st = this.style()
    if (!st) return undefined
    return [st.src.ascender * st.size, st.src.descender * st.size, st.size]
  }

  /** Exposed for tests: nvgTextBreakLines rows (JS string indices). */
  breakLinesForTest(str: string, width: number, maxRows: number): TextRow[] {
    const st = this.style()
    if (!st) return []
    const rows = newRows(maxRows)
    const n = breakLines(st, str, 0, str.length, width, rows, maxRows)
    return rows.slice(0, n)
  }
}

function ptEquals(x1: number, y1: number, x2: number, y2: number, tol: number): boolean {
  const dx = x2 - x1, dy = y2 - y1
  return dx * dx + dy * dy < tol * tol
}

function distPtSeg(x: number, y: number, px: number, py: number, qx: number, qy: number): number {
  const pqx = qx - px, pqy = qy - py
  let dx = x - px, dy = y - py
  const d = pqx * pqx + pqy * pqy
  let t = pqx * dx + pqy * dy
  if (d > 0) t /= d
  t = clamp(t, 0, 1)
  dx = px + t * pqx - x
  dy = py + t * pqy - y
  return dx * dx + dy * dy
}

/** Signed area (nanovg convention) of the control polygon of cmds[a, b). */
function polyArea(c: Float64Array, a: number, b: number): number {
  let ax = 0, ay = 0, px = 0, py = 0, area = 0, cnt = 0
  const add = (x: number, y: number) => {
    if (cnt === 0) { ax = x; ay = y } else if (cnt >= 2) {
      // triarea2(a, prev, cur)
      area += (x - ax) * (py - ay) - (px - ax) * (y - ay)
    }
    px = x; py = y; cnt++
  }
  for (let i = a; i < b;) {
    const cmd = c[i]
    if (cmd === CMD_MOVETO || cmd === CMD_LINETO) { add(c[i + 1], c[i + 2]); i += 3 }
    else if (cmd === CMD_BEZIERTO) { add(c[i + 1], c[i + 2]); add(c[i + 3], c[i + 4]); add(c[i + 5], c[i + 6]); i += 7 }
    else if (cmd === CMD_WINDING) i += 2
    else i++
  }
  return area * 0.5
}

/** Write subpath cmds[a, b) reversed into f at n; returns the new n. */
function writeReversed(c: Float64Array, a: number, b: number, f: Float64Array, n: number): number {
  // collect segments
  const segs: number[] = [] // index of each segment command after the MOVETO
  let closed = false
  for (let i = a + 3; i < b;) {
    const cmd = c[i]
    if (cmd === CMD_LINETO) { segs.push(i); i += 3 }
    else if (cmd === CMD_BEZIERTO) { segs.push(i); i += 7 }
    else { if (cmd === CMD_CLOSE) closed = true; i += cmd === CMD_WINDING ? 2 : 1 }
  }
  const endOf = (i: number): number => (c[i] === CMD_LINETO ? i + 1 : i + 5)
  const last = segs.length ? endOf(segs[segs.length - 1]) : a + 1
  f[n++] = CMD_MOVETO
  f[n++] = c[last]
  f[n++] = c[last + 1]
  for (let k = segs.length - 1; k >= 0; k--) {
    const i = segs[k]
    const prev = k > 0 ? endOf(segs[k - 1]) : a + 1
    if (c[i] === CMD_LINETO) {
      f[n++] = CMD_LINETO
      f[n++] = c[prev]
      f[n++] = c[prev + 1]
    } else {
      f[n++] = CMD_BEZIERTO
      f[n++] = c[i + 3]; f[n++] = c[i + 4]
      f[n++] = c[i + 1]; f[n++] = c[i + 2]
      f[n++] = c[prev]; f[n++] = c[prev + 1]
    }
  }
  if (closed) f[n++] = CMD_CLOSE
  return n
}
