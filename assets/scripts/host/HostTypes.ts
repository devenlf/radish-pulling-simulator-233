// 宿主函数注册与资源句柄的公共类型（不依赖 cc）。
// Lua 侧调用见 runtime/shim/**，清单见 docs/port/HOST-API.md。

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type HostFn = (...args: any[]) => any

export interface RegisterOptions {
  /** 数值结果一律作为 Lua 浮点返回 */
  floatResults?: boolean
  /** 字符串参数以 Uint8Array（原始字节）传入，用于二进制数据 */
  bytes?: boolean
}

export type Register = (name: string, fn: HostFn, opts?: RegisterOptions) => void

/** 全局唯一的宿主句柄（所有类型共用一个计数器，便于排查串号） */
let nextHandle = 1
export function newHandle(): number {
  return nextHandle++
}

/** 资源状态变化时通知使用者（材质换 effect、贴图载入完成、模型网格就绪…） */
export class Watched {
  private readonly subs = new Set<() => void>()
  watch(fn: () => void): void { this.subs.add(fn) }
  unwatch(fn: () => void): void { this.subs.delete(fn) }
  notify(): void { for (const f of Array.from(this.subs)) f() }
}

export type LogFn = (level: 'info' | 'warn' | 'error', msg: string) => void
