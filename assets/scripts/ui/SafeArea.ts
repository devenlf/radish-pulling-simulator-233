export interface SafeInsets {
  top: number
  right: number
  bottom: number
  left: number
}

/**
 * 233 横屏安全区：左右至少 47 CSS px、底部至少 21 CSS px。这里沿用大海捞针已通过
 * 233 预览检查的取值（左右 50、底 22、顶 10），并与系统 env(safe-area-inset-*) 取大。
 */
const LANDSCAPE_MIN: SafeInsets = { top: 10, right: 50, bottom: 22, left: 50 }
const PORTRAIT_MIN: SafeInsets = { top: 62, right: 12, bottom: 36, left: 12 }
/**
 * 虎扑 Shaper（由本包转换，桥接脚本 hupu-bridge.js 先于游戏加载并设置 window.__HUPU_DIAG__）：
 * 没有 233 左右 47 px 的要求；容器的状态栏 / 角落工具由桥接脚本换算进 env 安全距离（横屏时在左边），
 * 这里只留常规小边距，右边不再空出 50。
 */
const HUPU_LANDSCAPE_MIN: SafeInsets = { top: 8, right: 12, bottom: 12, left: 12 }

function isHupu(): boolean {
  return typeof window !== 'undefined' && (window as unknown as { __HUPU_DIAG__?: unknown }).__HUPU_DIAG__ !== undefined
}

let probe: HTMLDivElement | null = null

function envInsets(): SafeInsets {
  if (!probe) {
    probe = document.createElement('div')
    probe.style.cssText = 'position:fixed;left:0;top:0;width:0;height:0;visibility:hidden;pointer-events:none;z-index:-1;' +
      'padding:env(safe-area-inset-top,0px) env(safe-area-inset-right,0px) env(safe-area-inset-bottom,0px) env(safe-area-inset-left,0px);'
    document.body.appendChild(probe)
  }
  const cs = window.getComputedStyle(probe)
  return {
    top: parseFloat(cs.paddingTop) || 0,
    right: parseFloat(cs.paddingRight) || 0,
    bottom: parseFloat(cs.paddingBottom) || 0,
    left: parseFloat(cs.paddingLeft) || 0,
  }
}

export function viewportSize() {
  return {
    width: Math.max(1, window.innerWidth || document.documentElement.clientWidth || 852),
    height: Math.max(1, window.innerHeight || document.documentElement.clientHeight || 393),
  }
}

export function measureSafeInsets(): SafeInsets {
  const { width, height } = viewportSize()
  const min = width >= height ? (isHupu() ? HUPU_LANDSCAPE_MIN : LANDSCAPE_MIN) : PORTRAIT_MIN
  const env = envInsets()
  return {
    top: Math.ceil(Math.max(env.top, min.top)),
    right: Math.ceil(Math.max(env.right, min.right)),
    bottom: Math.ceil(Math.max(env.bottom, min.bottom)),
    left: Math.ceil(Math.max(env.left, min.left)),
  }
}

export function disposeSafeAreaProbe() {
  probe?.remove()
  probe = null
}
