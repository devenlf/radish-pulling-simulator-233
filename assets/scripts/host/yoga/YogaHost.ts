/**
 * Yoga (flexbox) host: node handles for runtime/shim/yoga.lua on top of the raw embind module of
 * yoga-layout 3.2.1 (runtime/yoga/dist/fish-yoga.js → window.FishYoga, loaded as a classic script).
 *
 *   const yoga = await YogaHost.create()        // waits for FishYoga.load()
 *   yoga.register(vm)                           // before loading runtime/shim/yoga.lua
 *
 * Handles are positive integers, never reused. Parent/child links are tracked here (embind's
 * getParent/getChild return fresh wrappers). Calls that would trip a yoga assertion (which
 * aborts the whole wasm instance) are guarded: see docs/port/workstreams/2d.md.
 */
import type { HostFunction } from '../../vm/LuaVM'

/** The subset of yoga's embind Node used here. */
export interface YogaNodeRaw {
  reset(): void
  setPositionType(v: number): void
  setPosition(edge: number, v: number): void
  setPositionPercent(edge: number, v: number): void
  setPositionAuto(edge: number): void
  setAlignContent(v: number): void
  setAlignItems(v: number): void
  setAlignSelf(v: number): void
  setFlexDirection(v: number): void
  setFlexWrap(v: number): void
  setJustifyContent(v: number): void
  setMargin(edge: number, v: number): void
  setMarginPercent(edge: number, v: number): void
  setMarginAuto(edge: number): void
  setOverflow(v: number): void
  setDisplay(v: number): void
  setFlex(v: number): void
  setFlexBasis(v: number): void
  setFlexBasisPercent(v: number): void
  setFlexBasisAuto(): void
  setFlexGrow(v: number): void
  setFlexShrink(v: number): void
  setWidth(v: number): void
  setWidthPercent(v: number): void
  setWidthAuto(): void
  setHeight(v: number): void
  setHeightPercent(v: number): void
  setHeightAuto(): void
  setMinWidth(v: number): void
  setMinWidthPercent(v: number): void
  setMinHeight(v: number): void
  setMinHeightPercent(v: number): void
  setMaxWidth(v: number): void
  setMaxWidthPercent(v: number): void
  setMaxHeight(v: number): void
  setMaxHeightPercent(v: number): void
  setBoxSizing(v: number): void
  setAspectRatio(v: number): void
  setBorder(edge: number, v: number): void
  setPadding(edge: number, v: number): void
  setPaddingPercent(edge: number, v: number): void
  setGap(gutter: number, v: number): void
  setGapPercent(gutter: number, v: number): void
  setDirection(v: number): void
  getPositionType(): number
  getPosition(edge: number): YogaValue
  getAlignContent(): number
  getAlignItems(): number
  getAlignSelf(): number
  getFlexDirection(): number
  getFlexWrap(): number
  getJustifyContent(): number
  getMargin(edge: number): YogaValue
  getFlexBasis(): YogaValue
  getFlexGrow(): number
  getFlexShrink(): number
  getWidth(): YogaValue
  getHeight(): YogaValue
  getMinWidth(): YogaValue
  getMinHeight(): YogaValue
  getMaxWidth(): YogaValue
  getMaxHeight(): YogaValue
  getPadding(edge: number): YogaValue
  /** The raw embind binding returns the gap length only (no unit; percent gaps report their number). */
  getGap(gutter: number): number
  insertChild(child: YogaNodeRaw, index: number): void
  removeChild(child: YogaNodeRaw): void
  markDirty(): void
  isDirty(): boolean
  calculateLayout(width: number, height: number, direction: number): void
  getComputedLeft(): number
  getComputedRight(): number
  getComputedTop(): number
  getComputedBottom(): number
  getComputedWidth(): number
  getComputedHeight(): number
  getComputedMargin(edge: number): number
  getComputedBorder(edge: number): number
  getComputedPadding(edge: number): number
}

export interface YogaValue {
  unit: number
  value: number
}

export interface YogaConfigRaw {
  setPointScaleFactor(f: number): void
}

export interface YogaModule {
  Node: { createWithConfig(c: YogaConfigRaw): YogaNodeRaw; destroy(n: YogaNodeRaw): void }
  Config: { create(): YogaConfigRaw; destroy(c: YogaConfigRaw): void }
}

export interface FishYogaApi {
  version: string
  load(): Promise<YogaModule>
}

declare global {
  // eslint-disable-next-line no-var
  var FishYoga: FishYogaApi | undefined
}

interface Entry {
  node: YogaNodeRaw
  parent: number
  children: number[]
  baseline: number
}

// Units
const UNIT_UNDEFINED = 0
const UNIT_POINT = 1
// Edges valid for layout getters (Left..End); Horizontal/Vertical/All assert in yoga.
const MAX_LAYOUT_EDGE = 5

export interface YogaHostStats {
  /** Calls with a freed/unknown node handle (ignored). */
  invalidHandles: number
  /** Guarded calls that would have aborted yoga (insert of an owned child, reset of attached node, markDirty without measure). */
  guarded: number
}

export class YogaHost {
  readonly stats: YogaHostStats = { invalidHandles: 0, guarded: 0 }
  private readonly nodes = new Map<number, Entry>()
  private nextId = 1
  private pointScale = 1
  private readonly config: YogaConfigRaw

  constructor(private readonly mod: YogaModule, private readonly log: (msg: string) => void = (m) => console.warn(`[yoga] ${m}`)) {
    this.config = mod.Config.create()
  }

  /** Load the wasm module from window.FishYoga (or an explicit api) and create the host. */
  static async create(api?: FishYogaApi, log?: (msg: string) => void): Promise<YogaHost> {
    const a = api || globalThis.FishYoga
    if (!a) throw new Error('YogaHost: window.FishYoga missing (load runtime/yoga/dist/fish-yoga.js first)')
    return new YogaHost(await a.load(), log)
  }

  get liveCount(): number {
    return this.nodes.size
  }

  private get(id: number): Entry | null {
    const e = this.nodes.get(id)
    if (!e) { this.stats.invalidHandles++; return null }
    return e
  }

  newNode(): number {
    const id = this.nextId++
    this.nodes.set(id, { node: this.mod.Node.createWithConfig(this.config), parent: 0, children: [], baseline: NaN })
    return id
  }

  private detachFromParent(id: number, e: Entry): void {
    if (!e.parent) return
    const p = this.nodes.get(e.parent)
    if (p) {
      p.node.removeChild(e.node)
      const i = p.children.indexOf(id)
      if (i >= 0) p.children.splice(i, 1)
    }
    e.parent = 0
  }

  freeNode(id: number): void {
    const e = this.get(id)
    if (!e) return
    // YGNodeFree: removes the node from its owner and orphans its children
    this.detachFromParent(id, e)
    for (const c of e.children) {
      const ce = this.nodes.get(c)
      if (ce) { e.node.removeChild(ce.node); ce.parent = 0 }
    }
    e.children.length = 0
    this.mod.Node.destroy(e.node)
    this.nodes.delete(id)
  }

  freeRecursive(id: number): void {
    const e = this.get(id)
    if (!e) return
    const kids = e.children.slice()
    for (const c of kids) {
      const ce = this.nodes.get(c)
      if (ce) { e.node.removeChild(ce.node); ce.parent = 0 }
    }
    e.children.length = 0
    for (const c of kids) if (this.nodes.has(c)) this.freeRecursive(c)
    this.freeNode(id)
  }

  resetNode(id: number): void {
    const e = this.get(id)
    if (!e) return
    if (e.parent || e.children.length) {
      // yoga asserts here (would abort the wasm instance); native UrhoX would crash too
      this.stats.guarded++
      this.log(`YGNodeReset on an attached node ${id} ignored`)
      return
    }
    e.node.reset()
    e.baseline = NaN
  }

  insertChild(id: number, child: number, index: number): void {
    const e = this.get(id), c = this.get(child)
    if (!e || !c || id === child) return
    if (c.parent) {
      // yoga asserts "Child already has a owner"; move it instead
      this.stats.guarded++
      this.detachFromParent(child, c)
    }
    let i = Math.trunc(+index || 0)
    if (i < 0) i = 0
    if (i > e.children.length) i = e.children.length
    e.node.insertChild(c.node, i)
    e.children.splice(i, 0, child)
    c.parent = id
  }

  removeChild(id: number, child: number): void {
    const e = this.get(id), c = this.get(child)
    if (!e || !c || c.parent !== id) return
    this.detachFromParent(child, c)
  }

  removeAllChildren(id: number): void {
    const e = this.get(id)
    if (!e) return
    for (const c of e.children) {
      const ce = this.nodes.get(c)
      if (ce) { e.node.removeChild(ce.node); ce.parent = 0 }
    }
    e.children.length = 0
  }

  getChild(id: number, index: number): number {
    const e = this.get(id)
    if (!e) return 0
    return e.children[Math.trunc(+index || 0)] || 0
  }

  childCount(id: number): number {
    const e = this.get(id)
    return e ? e.children.length : 0
  }

  parentOf(id: number): number {
    const e = this.get(id)
    return e ? e.parent : 0
  }

  calculateLayout(id: number, w: unknown, h: unknown, dir: unknown): void {
    const e = this.get(id)
    if (!e) return
    const W = typeof w === 'number' ? w : NaN
    const Hh = typeof h === 'number' ? h : NaN
    const D = typeof dir === 'number' ? dir | 0 : 1
    e.node.calculateLayout(W, Hh, D)
  }

  markDirty(id: number): void {
    // yoga only allows markDirty on leaves with a measure function (otherwise it asserts and
    // aborts); this binding never installs measure functions, and style setters already dirty.
    if (this.get(id)) this.stats.guarded++
  }

  setPointScaleFactor(f: number): void {
    this.pointScale = +f || 0
    this.config.setPointScaleFactor(this.pointScale)
  }

  // ------------------------------------------------------------------ host functions
  hostFunctions(): { fns: Record<string, HostFunction>; floatResults: string[] } {
    const N = (id: number): YogaNodeRaw | null => {
      const e = this.get(id)
      return e ? e.node : null
    }
    const num = (v: unknown): number => (typeof v === 'number' ? v : NaN)
    const fns: Record<string, HostFunction> = {
      yg_configSetPointScaleFactor: (_c, f) => { this.setPointScaleFactor(f) },
      yg_configGetPointScaleFactor: () => this.pointScale,
      yg_nodeNew: () => this.newNode(),
      yg_nodeFree: (n) => { this.freeNode(n) },
      yg_nodeFreeRecursive: (n) => { this.freeRecursive(n) },
      yg_nodeReset: (n) => { this.resetNode(n) },
      yg_insertChild: (n, c, i) => { this.insertChild(n, c, i) },
      yg_removeChild: (n, c) => { this.removeChild(n, c) },
      yg_removeAllChildren: (n) => { this.removeAllChildren(n) },
      yg_getChild: (n, i) => this.getChild(n, i),
      yg_getChildCount: (n) => this.childCount(n),
      yg_getParent: (n) => this.parentOf(n),
      yg_calculateLayout: (n, w, h, d) => { this.calculateLayout(n, w, h, d) },
      yg_markDirty: (n) => { this.markDirty(n) },
      yg_isDirty: (n) => { const x = N(n); return x ? x.isDirty() : false },
      yg_liveCount: () => this.liveCount,
      yg_setBaseline: (n, v) => { const e = this.get(n); if (e) e.baseline = num(v) },
      yg_clearBaseline: (n) => { const e = this.get(n); if (e) e.baseline = NaN },
      yg_getBaseline: (n) => { const e = this.get(n); return e && e.baseline === e.baseline ? e.baseline : undefined },
      // layout
      yg_layoutLeft: (n) => { const x = N(n); return x ? x.getComputedLeft() : 0 },
      yg_layoutTop: (n) => { const x = N(n); return x ? x.getComputedTop() : 0 },
      yg_layoutRight: (n) => { const x = N(n); return x ? x.getComputedRight() : 0 },
      yg_layoutBottom: (n) => { const x = N(n); return x ? x.getComputedBottom() : 0 },
      yg_layoutWidth: (n) => { const x = N(n); return x ? x.getComputedWidth() : 0 },
      yg_layoutHeight: (n) => { const x = N(n); return x ? x.getComputedHeight() : 0 },
      yg_layoutMargin: (n, edge) => { const x = N(n); return x && edge >= 0 && edge <= MAX_LAYOUT_EDGE ? x.getComputedMargin(edge | 0) : 0 },
      yg_layoutPadding: (n, edge) => { const x = N(n); return x && edge >= 0 && edge <= MAX_LAYOUT_EDGE ? x.getComputedPadding(edge | 0) : 0 },
      yg_layoutBorder: (n, edge) => { const x = N(n); return x && edge >= 0 && edge <= MAX_LAYOUT_EDGE ? x.getComputedBorder(edge | 0) : 0 },
      /** [left, top, width, height] in one call. */
      yg_layoutRect: (n) => {
        const x = N(n)
        return x ? [x.getComputedLeft(), x.getComputedTop(), x.getComputedWidth(), x.getComputedHeight()] : [0, 0, 0, 0]
      },
    }

    // enum / number setters: yg_<method>(node, v)
    const setters1: (keyof YogaNodeRaw)[] = [
      'setDirection', 'setFlexDirection', 'setJustifyContent', 'setAlignContent', 'setAlignItems', 'setAlignSelf',
      'setPositionType', 'setFlexWrap', 'setOverflow', 'setDisplay', 'setFlex', 'setFlexGrow', 'setFlexShrink',
      'setFlexBasis', 'setFlexBasisPercent', 'setWidth', 'setWidthPercent', 'setHeight', 'setHeightPercent',
      'setMinWidth', 'setMinWidthPercent', 'setMinHeight', 'setMinHeightPercent', 'setMaxWidth', 'setMaxWidthPercent',
      'setMaxHeight', 'setMaxHeightPercent', 'setAspectRatio', 'setBoxSizing',
    ]
    for (const m of setters1) {
      fns[`yg_${m}`] = (n, v) => {
        const x = N(n)
        if (x) (x[m] as (v: number) => void).call(x, num(v))
      }
    }
    // edge / gutter setters: yg_<method>(node, edge, v)
    const setters2: (keyof YogaNodeRaw)[] = [
      'setPosition', 'setPositionPercent', 'setMargin', 'setMarginPercent', 'setPadding', 'setPaddingPercent',
      'setBorder', 'setGap', 'setGapPercent',
    ]
    for (const m of setters2) {
      fns[`yg_${m}`] = (n, edge, v) => {
        const x = N(n)
        if (x) (x[m] as (e: number, v: number) => void).call(x, (+edge || 0) | 0, num(v))
      }
    }
    // no-argument / edge-only keyword setters
    fns.yg_setFlexBasisAuto = (n) => { const x = N(n); if (x) x.setFlexBasisAuto() }
    fns.yg_setWidthAuto = (n) => { const x = N(n); if (x) x.setWidthAuto() }
    fns.yg_setHeightAuto = (n) => { const x = N(n); if (x) x.setHeightAuto() }
    fns.yg_setMarginAuto = (n, edge) => { const x = N(n); if (x) x.setMarginAuto((+edge || 0) | 0) }
    fns.yg_setPositionAuto = (n, edge) => { const x = N(n); if (x) x.setPositionAuto((+edge || 0) | 0) }

    // getters
    const getters0: (keyof YogaNodeRaw)[] = [
      'getFlexDirection', 'getJustifyContent', 'getAlignContent', 'getAlignItems', 'getAlignSelf', 'getPositionType',
      'getFlexWrap', 'getFlexGrow', 'getFlexShrink',
    ]
    for (const m of getters0) {
      fns[`yg_${m}`] = (n) => { const x = N(n); return x ? (x[m] as () => number).call(x) : 0 }
    }
    const value = (v: YogaValue | null): number[] => (v ? [v.value, v.unit] : [NaN, UNIT_UNDEFINED])
    const getters1: (keyof YogaNodeRaw)[] = ['getFlexBasis', 'getWidth', 'getHeight', 'getMinWidth', 'getMinHeight', 'getMaxWidth', 'getMaxHeight']
    for (const m of getters1) {
      fns[`yg_${m}`] = (n) => { const x = N(n); return value(x ? (x[m] as () => YogaValue).call(x) : null) }
    }
    const getters2: (keyof YogaNodeRaw)[] = ['getPosition', 'getMargin', 'getPadding']
    for (const m of getters2) {
      fns[`yg_${m}`] = (n, edge) => { const x = N(n); return value(x ? (x[m] as (e: number) => YogaValue).call(x, (+edge || 0) | 0) : null) }
    }
    fns.yg_getGap = (n, gutter) => {
      const x = N(n)
      const v = x ? x.getGap((+gutter || 0) | 0) : NaN
      return [v, v === v ? UNIT_POINT : UNIT_UNDEFINED]
    }

    const floatResults = [
      'yg_configGetPointScaleFactor', 'yg_layoutLeft', 'yg_layoutTop', 'yg_layoutRight', 'yg_layoutBottom', 'yg_layoutWidth',
      'yg_layoutHeight', 'yg_layoutMargin', 'yg_layoutPadding', 'yg_layoutBorder', 'yg_layoutRect', 'yg_getFlexGrow',
      'yg_getFlexShrink', 'yg_getBaseline',
      ...getters1.map((m) => `yg_${m}`), ...getters2.map((m) => `yg_${m}`), 'yg_getGap',
    ]
    return { fns, floatResults }
  }

  register(vm: { registerHost(name: string, fn: HostFunction, opts?: { floatResults?: boolean }): void }): void {
    const t = this.hostFunctions()
    const fl = new Set(t.floatResults)
    for (const name of Object.keys(t.fns)) vm.registerHost(name, t.fns[name], fl.has(name) ? { floatResults: true } : undefined)
  }
}
