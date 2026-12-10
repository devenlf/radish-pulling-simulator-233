// Urho Sound / SoundSource / Audio → WebAudio。
// 时长与采样率在 sndLoad 时同步取自清单；解码异步进行，解码完成前的播放请求排队，完成后再开始。
// 每种声音类型（Master/Effect/Music/Voice/Ambient…）一条 GainNode 总线，Master 在最后。
import { mp3LoopRegion, type AudioEntry, type GameData } from './res/Res'
import { newHandle, type LogFn, type Register } from './HostTypes'

interface SoundRes {
  id: number
  path: string
  entry: AudioEntry
  looped: boolean
  buffer: AudioBuffer | null
  loading: Promise<AudioBuffer | null> | null
  loop: { start: number; end: number } | null
}

interface SourceRes {
  id: number
  type: string
  gain: number
  rate: number
  enabled: boolean
  sound: SoundRes | null
  looped: boolean
  node: AudioBufferSourceNode | null
  out: GainNode | null
  /** 已请求播放但声音尚未解码 */
  pending: boolean
  requestedAt: number
  playing: boolean
  serial: number
}

type Ctx = AudioContext

/** 解码完成晚于此时长（秒）的非循环音效不再补播 */
const LATE_ONESHOT_SEC = 0.6

export class AudioHost {
  private ctx: Ctx | null = null
  private master: GainNode | null = null
  private readonly buses = new Map<string, GainNode>()
  private readonly busGain = new Map<string, number>()
  private readonly pausedTypes = new Set<string>()
  private readonly sounds = new Map<number, SoundRes>()
  private readonly byPath = new Map<string, SoundRes>()
  private readonly sources = new Map<number, SourceRes>()
  private unlocked = false
  private hidden = false

  constructor(private readonly gd: GameData, private readonly log: LogFn) {
    const AC = (window as unknown as { AudioContext?: typeof AudioContext; webkitAudioContext?: typeof AudioContext }).AudioContext
      ?? (window as unknown as { webkitAudioContext?: typeof AudioContext }).webkitAudioContext
    if (!AC) { log('warn', '[audio] WebAudio 不可用，静音运行'); return }
    try {
      this.ctx = new AC()
      this.master = this.ctx.createGain()
      this.master.connect(this.ctx.destination)
    } catch (e) {
      log('warn', `[audio] AudioContext 创建失败：${String(e)}`)
      this.ctx = null
    }
    this.installUnlock()
  }

  register(reg: Register): void {
    reg('sndLoad', (path: string) => {
      const s = this.load(path)
      return s ? [s.id, s.entry.duration, s.entry.sampleRate] : undefined
    }, { floatResults: false })
    reg('sndParam', (id: number, looped: boolean) => { const s = this.sounds.get(id); if (s) s.looped = !!looped })
    reg('sndSourceNew', (type: string) => {
      const src: SourceRes = { id: newHandle(), type: type || 'Effect', gain: 1, rate: 1, enabled: true, sound: null, looped: false,
        node: null, out: null, pending: false, requestedAt: 0, playing: false, serial: 0 }
      this.sources.set(src.id, src)
      return src.id
    })
    reg('sndPlay', (id: number, sound: number, gain: number, rate: number, looped: boolean) =>
      this.play(id, sound, gain, rate, !!looped))
    reg('sndStop', (id: number) => { const s = this.sources.get(id); if (s) this.stop(s) })
    reg('sndIsPlaying', (id: number) => { const s = this.sources.get(id); return !!s && (s.playing || s.pending) })
    reg('sndSourceType', (id: number, type: string) => {
      const s = this.sources.get(id)
      if (!s) return
      s.type = type || 'Effect'
      if (s.out) { s.out.disconnect(); s.out.connect(this.bus(s.type)) }
    })
    reg('sndGain', (id: number, g: number) => { const s = this.sources.get(id); if (s) { s.gain = g; this.applyGain(s) } })
    reg('sndRate', (id: number, r: number) => {
      const s = this.sources.get(id)
      if (!s) return
      s.rate = r > 0 ? r : 1
      if (s.node) s.node.playbackRate.value = s.rate
    })
    reg('sndEnabled', (id: number, on: boolean) => { const s = this.sources.get(id); if (s) { s.enabled = !!on; this.applyGain(s) } })
    reg('sndSourceFree', (id: number) => {
      const s = this.sources.get(id)
      if (!s) return
      this.stop(s)
      this.sources.delete(id)
    })
    reg('audioMaster', (type: string, g: number) => {
      this.busGain.set(type, g)
      if (type === 'Master') { if (this.master) this.master.gain.value = g }
      else { const b = this.buses.get(type); if (b) b.gain.value = this.pausedTypes.has(type) ? 0 : g }
    })
    reg('audioPause', (type: string, paused: boolean) => {
      const types = type ? [type] : Array.from(new Set([...this.buses.keys(), ...this.pausedTypes]))
      for (const t of types) {
        if (paused) this.pausedTypes.add(t); else this.pausedTypes.delete(t)
        const b = this.buses.get(t)
        if (b) b.gain.value = paused ? 0 : this.busGain.get(t) ?? 1
      }
    })
  }

  /** 后台预解码全部音频（不阻塞启动） */
  preloadAll(paths: string[], concurrency = 3): void {
    const queue = paths.slice()
    const next = (): void => {
      const p = queue.shift()
      if (!p) return
      const s = this.load(p)
      if (!s) { next(); return }
      void this.decode(s).then(next, next)
    }
    for (let i = 0; i < concurrency; i++) next()
  }

  private load(path: string): SoundRes | null {
    let s = this.byPath.get(path)
    if (s) return s
    let entry: AudioEntry
    try { entry = this.gd.audioEntry(path) } catch { return null }
    s = { id: newHandle(), path, entry, looped: !!entry.loop, buffer: null, loading: null, loop: null }
    this.sounds.set(s.id, s)
    this.byPath.set(path, s)
    return s
  }

  private decode(s: SoundRes): Promise<AudioBuffer | null> {
    if (s.loading) return s.loading
    const ctx = this.ctx
    if (!ctx) return (s.loading = Promise.resolve(null))
    s.loading = this.gd.arrayBuffer(s.path).then(data => new Promise<AudioBuffer | null>(resolve => {
      // Safari 15 以下只有回调形式；两种形式都兼容
      const ok = (b: AudioBuffer): void => resolve(b)
      const fail = (e: unknown): void => { this.log('warn', `[audio] 解码失败 ${s.path}: ${String(e)}`); resolve(null) }
      try {
        const r = ctx.decodeAudioData(data, ok, fail) as unknown as Promise<AudioBuffer> | undefined
        if (r && typeof r.catch === 'function') r.catch(fail)
      } catch (e) { fail(e) }
    }), e => { this.log('warn', `[audio] 载入失败 ${s.path}: ${String(e)}`); return null }).then(b => {
      s.buffer = b
      if (b) {
        const r = mp3LoopRegion(s.entry, b.length)
        s.loop = { start: r.start / b.sampleRate, end: r.end / b.sampleRate }
        this.flushPending(s)
      }
      return b
    })
    return s.loading
  }

  private bus(type: string): AudioNode {
    const ctx = this.ctx!
    let b = this.buses.get(type)
    if (!b) {
      b = ctx.createGain()
      b.gain.value = this.pausedTypes.has(type) ? 0 : this.busGain.get(type) ?? 1
      b.connect(this.master!)
      this.buses.set(type, b)
    }
    return b
  }

  private applyGain(s: SourceRes): void {
    if (s.out) s.out.gain.value = s.enabled ? Math.max(0, s.gain) : 0
  }

  private play(id: number, soundId: number, gain: number, rate: number, looped: boolean): void {
    const src = this.sources.get(id)
    const snd = this.sounds.get(soundId)
    if (!src || !snd) return
    this.stop(src)
    src.sound = snd
    src.gain = gain
    src.rate = rate > 0 ? rate : 1
    src.looped = looped || snd.looped
    src.playing = true
    if (!this.ctx) {  // 无音频：保持“播放中”语义，非循环按时长结束
      if (!src.looped) { src.pending = true; this.expire(src, snd.entry.duration / src.rate) }
      return
    }
    if (!snd.buffer) {
      src.pending = true
      src.requestedAt = this.ctx.currentTime
      void this.decode(snd)
      if (!src.looped) this.expire(src, snd.entry.duration / src.rate)
      return
    }
    this.start(src)
  }

  private flushPending(snd: SoundRes): void {
    const ctx = this.ctx
    if (!ctx) return
    this.sources.forEach(src => {
      if (!src.pending || src.sound !== snd) return
      src.pending = false
      if (!src.looped && ctx.currentTime - src.requestedAt > LATE_ONESHOT_SEC) return
      this.start(src)
    })
  }

  private start(src: SourceRes): void {
    const ctx = this.ctx!, snd = src.sound!, buf = snd.buffer!
    const node = ctx.createBufferSource()
    node.buffer = buf
    node.playbackRate.value = src.rate
    const out = ctx.createGain()
    node.connect(out)
    out.connect(this.bus(src.type))
    src.node = node
    src.out = out
    this.applyGain(src)
    const serial = ++src.serial
    const region = snd.loop ?? { start: 0, end: buf.duration }
    if (src.looped) {
      node.loop = true
      node.loopStart = region.start
      node.loopEnd = region.end
    }
    node.onended = () => {
      if (src.serial !== serial) return
      src.playing = false
      src.node = null
      out.disconnect()
      src.out = null
    }
    try {
      if (src.looped) node.start(0, region.start)
      else node.start(0, region.start, Math.max(0, region.end - region.start))
    } catch (e) {
      this.log('warn', `[audio] 播放失败 ${snd.path}: ${String(e)}`)
      src.playing = false
    }
  }

  /** 未解码就结束的非循环音效：按时长结束“播放中”状态（Lua 侧轮询 IsPlaying） */
  private expire(src: SourceRes, sec: number): void {
    const serial = src.serial
    setTimeout(() => {
      if (src.serial === serial && src.pending) { src.pending = false; src.playing = false }
    }, Math.max(0, sec) * 1000 + 50)
  }

  private stop(src: SourceRes): void {
    src.serial++
    src.pending = false
    src.playing = false
    const n = src.node
    src.node = null
    if (n) {
      n.onended = null
      try { n.stop() } catch { /* 已停止 */ }
      n.disconnect()
    }
    if (src.out) { src.out.disconnect(); src.out = null }
  }

  // ---------------------------------------------------------------- 解锁与前后台
  private installUnlock(): void {
    const ctx = this.ctx
    if (!ctx) return
    const unlock = (): void => {
      if (this.hidden) return
      if (ctx.state !== 'running') void ctx.resume().then(() => { this.unlocked = true }, () => undefined)
      else this.unlocked = true
    }
    for (const ev of ['pointerdown', 'touchend', 'mousedown', 'keydown']) {
      window.addEventListener(ev, unlock, { capture: true, passive: true })
    }
    document.addEventListener('visibilitychange', () => this.setHidden(document.visibilityState === 'hidden'))
    window.addEventListener('pagehide', () => this.setHidden(true))
    window.addEventListener('pageshow', () => this.setHidden(document.visibilityState === 'hidden'))
  }

  setHidden(hidden: boolean): void {
    const ctx = this.ctx
    if (!ctx || this.hidden === hidden) return
    this.hidden = hidden
    if (hidden) void ctx.suspend().catch(() => undefined)
    else if (this.unlocked) void ctx.resume().catch(() => undefined)
  }

  get running(): boolean { return this.ctx?.state === 'running' }
}
