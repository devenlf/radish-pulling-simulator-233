// DOM 输入 → Lua 输入事件队列（runtime/shim/input.lua 的 Lib.event 约定）。
// 坐标为物理像素（CSS 像素 × 渲染 DPR），与 gfxSize 一致。触摸只发 touch 事件、鼠标只发 mouse 事件，
// 不互相模拟（UI 库对两者都处理，模拟会导致重复点击）。
import type { Register } from './HostTypes'

type Ev = [string, unknown?, unknown?, unknown?, unknown?, unknown?]

const SDLK: Record<string, number> = {
  Enter: 13, NumpadEnter: 0x40000058, Escape: 27, Backspace: 8, Tab: 9, Space: 32, Delete: 127,
  ArrowRight: 0x4000004f, ArrowLeft: 0x40000050, ArrowDown: 0x40000051, ArrowUp: 0x40000052,
  Home: 0x4000004a, End: 0x4000004d, PageUp: 0x4000004b, PageDown: 0x4000004e, Insert: 0x40000049,
  ControlLeft: 0x400000e0, ShiftLeft: 0x400000e1, AltLeft: 0x400000e2, MetaLeft: 0x400000e3,
  ControlRight: 0x400000e4, ShiftRight: 0x400000e5, AltRight: 0x400000e6, MetaRight: 0x400000e7,
}
const SCAN: Record<string, number> = {
  Enter: 40, Escape: 41, Backspace: 42, Tab: 43, Space: 44, Delete: 76, ArrowRight: 79, ArrowLeft: 80, ArrowDown: 81,
  ArrowUp: 82, Home: 74, End: 77, PageUp: 75, PageDown: 78, Insert: 73,
  ControlLeft: 224, ShiftLeft: 225, AltLeft: 226, MetaLeft: 227, ControlRight: 228, ShiftRight: 229, AltRight: 230, MetaRight: 231,
}

function keyCodes(e: KeyboardEvent): [number, number] {
  const code = e.code || ''
  if (SDLK[code] !== undefined) return [SDLK[code], SCAN[code] ?? 0]
  let m = /^Key([A-Z])$/.exec(code)
  if (m) { const c = m[1].toLowerCase().charCodeAt(0); return [c, 4 + c - 97] }
  m = /^Digit([0-9])$/.exec(code)
  if (m) { const d = Number(m[1]); return [48 + d, d === 0 ? 39 : 29 + d] }
  m = /^F([0-9]{1,2})$/.exec(code)
  if (m) { const n = Number(m[1]); if (n >= 1 && n <= 12) return [0x4000003a + n - 1, 58 + n - 1] }
  const k = e.key || ''
  if (k.length === 1) { const c = k.toLowerCase().charCodeAt(0); return [c < 128 ? c : 0, 0] }
  return [0, 0]
}

export class InputHost {
  private readonly queue: Ev[] = []
  private readonly touchIds = new Map<number, number>()
  private nextTouch = 0
  private lastMouse: [number, number] | null = null
  private kbd: HTMLInputElement | null = null
  private hasTouch = false
  private focus = true

  constructor(private readonly el: HTMLElement, private readonly dpr: () => number) {
    this.hasTouch = 'ontouchstart' in window || (navigator.maxTouchPoints ?? 0) > 0
    el.style.touchAction = 'none'
    const opts = { passive: false } as AddEventListenerOptions
    el.addEventListener('pointerdown', e => this.pointer(e, 'down'), opts)
    window.addEventListener('pointermove', e => this.pointer(e, 'move'), opts)
    window.addEventListener('pointerup', e => this.pointer(e, 'up'), opts)
    window.addEventListener('pointercancel', e => this.pointer(e, 'up'), opts)
    el.addEventListener('wheel', e => { e.preventDefault(); this.push('wheel', e.deltaY < 0 ? 1 : e.deltaY > 0 ? -1 : 0) }, opts)
    el.addEventListener('contextmenu', e => e.preventDefault())
    // 阻止 iOS 双击缩放 / 长按菜单
    el.addEventListener('touchstart', e => { if (e.cancelable) e.preventDefault() }, opts)
    el.addEventListener('touchmove', e => { if (e.cancelable) e.preventDefault() }, opts)
    window.addEventListener('keydown', e => this.key(e, true))
    window.addEventListener('keyup', e => this.key(e, false))
    window.addEventListener('blur', () => this.setFocus(false, false))
    window.addEventListener('focus', () => this.setFocus(true, false))
    document.addEventListener('visibilitychange', () => {
      const hidden = document.visibilityState === 'hidden'
      this.setFocus(!hidden, hidden)
    })
  }

  register(reg: Register): void {
    reg('inputNext', () => {
      const e = this.queue.shift()
      return e ? (e as Array<string | number | boolean | undefined>) : undefined
    })
    reg('inputMouseMode', () => undefined)
    reg('inputMouseVisible', () => undefined)
    reg('inputHasTouch', () => this.hasTouch)
    reg('inputScreenKeyboard', (v: boolean) => this.screenKeyboard(!!v))
  }

  push(...e: Ev): void {
    if (this.queue.length > 4000) this.queue.splice(0, this.queue.length - 4000)
    this.queue.push(e)
  }

  /** Engine 在画布尺寸变化时调用（物理像素） */
  resized(w: number, h: number, dpr: number): void { this.push('resize', w, h, dpr) }

  private pos(e: { clientX: number; clientY: number }): [number, number] {
    const r = this.el.getBoundingClientRect()
    const d = this.dpr()
    return [Math.round((e.clientX - r.left) * d), Math.round((e.clientY - r.top) * d)]
  }

  private pointer(e: PointerEvent, phase: 'down' | 'move' | 'up'): void {
    if (e.pointerType === 'touch') {
      let id = this.touchIds.get(e.pointerId)
      if (phase === 'down') {
        if (id === undefined) { id = this.allocTouch(); this.touchIds.set(e.pointerId, id) }
        const [x, y] = this.pos(e)
        this.push('touchstart', id, x, y, e.pressure || 1)
        this.hasTouch = true
        if (e.cancelable) e.preventDefault()
        return
      }
      if (id === undefined) return
      const [x, y] = this.pos(e)
      if (phase === 'move') this.push('touchmove', id, x, y, e.pressure || 1)
      else { this.push('touchend', id, x, y); this.touchIds.delete(e.pointerId) }
      if (e.cancelable) e.preventDefault()
      return
    }
    const [x, y] = this.pos(e)
    const button = e.button === 2 ? 4 : e.button === 1 ? 2 : 1
    if (phase === 'down') {
      try { this.el.setPointerCapture(e.pointerId) } catch { /* 忽略 */ }
      this.push('mousedown', button, x, y)
      this.lastMouse = [x, y]
      return
    }
    if (phase === 'up') { this.push('mouseup', button, x, y); this.lastMouse = [x, y]; return }
    const [lx, ly] = this.lastMouse ?? [x, y]
    if (lx === x && ly === y) return
    this.push('mousemove', x, y, x - lx, y - ly)
    this.lastMouse = [x, y]
  }

  private allocTouch(): number {
    const used = new Set(this.touchIds.values())
    let id = this.nextTouch
    while (used.has(id)) id++
    this.nextTouch = used.size === 0 ? 0 : id + 1
    return id
  }

  private key(e: KeyboardEvent, down: boolean): void {
    if (e.target === this.kbd && down && e.key !== 'Backspace' && e.key !== 'Enter') return
    const [key, sc] = keyCodes(e)
    if (!key && !sc) return
    if (down) this.push('keydown', key, sc, e.repeat)
    else this.push('keyup', key, sc)
    if (e.key === 'Tab' || e.key === 'Backspace' && e.target !== this.kbd) e.preventDefault()
  }

  private setFocus(focus: boolean, minimized: boolean): void {
    if (focus === this.focus && !minimized) return
    this.focus = focus
    // 失焦时释放所有触摸
    if (!focus) { this.touchIds.clear() }
    this.push('focus', focus, minimized)
  }

  // ---------------------------------------------------------------- 屏幕键盘：隐藏的 input 承接输入法
  private screenKeyboard(show: boolean): void {
    if (show) {
      if (!this.kbd) {
        const k = document.createElement('input')
        k.type = 'text'
        k.autocomplete = 'off'
        k.setAttribute('autocapitalize', 'off')
        k.setAttribute('autocorrect', 'off')
        k.setAttribute('spellcheck', 'false')
        Object.assign(k.style, { position: 'fixed', left: '0', bottom: '0', width: '1px', height: '1px', opacity: '0',
          border: '0', padding: '0', fontSize: '16px', zIndex: '-1' })
        let composing = false
        k.addEventListener('compositionstart', () => { composing = true })
        k.addEventListener('compositionend', () => { composing = false; this.flushText(k) })
        k.addEventListener('input', () => { if (!composing) this.flushText(k) })
        document.body.appendChild(k)
        this.kbd = k
      }
      this.kbd.value = ''
      this.kbd.focus()
    } else if (this.kbd) {
      this.kbd.blur()
      this.kbd.value = ''
    }
  }

  private flushText(k: HTMLInputElement): void {
    const t = k.value
    if (t) this.push('text', t)
    k.value = ''
  }
}
