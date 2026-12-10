/** Integration hooks for the NanoVG host (everything environment-specific is injected). */
import type { CanvasLike } from './Renderer'

export interface Size {
  width: number
  height: number
}

export interface NvgHooks {
  /**
   * Synchronous size of an image resource path (from the asset manifest). Return null/undefined
   * for unknown paths → nvgCreateImage returns -1 (like a missing file on native).
   */
  imageInfo(path: string): Size | null | undefined
  /** Decode an image resource. Nothing is drawn for that image until the promise resolves. */
  loadImage(path: string): Promise<CanvasImageSource>
  /** URL of a font resource path (e.g. "Fonts/MiSans-Regular.ttf"); null/undefined → nvgCreateFont returns -1. */
  fontSource(path: string): string | null | undefined
  /** 每个字体默认追加的回退字体（gamedata 路径），对应原生引擎缺字时的 emoji 兜底（Twemoji）。 */
  fallbackFonts?(): string[]
  /** True when the font path is a regular face standing in for a bold one (draw with synthetic bold). */
  fontSynthBold?(path: string): boolean
  /** Fetch font bytes. Default: fetch(url).arrayBuffer(). */
  loadFontData?(url: string): Promise<ArrayBuffer>
  /** Make `family` usable in CSS/canvas fonts. Default: new FontFace(family, data) → load() → document.fonts.add. */
  registerFontFace?(family: string, data: ArrayBuffer): Promise<void>
  /** Offscreen canvas factory (render targets, box-gradient/tint caches). Default: document canvas / OffscreenCanvas. Return null for headless. */
  createCanvas?(width: number, height: number): CanvasLike | null
  /** Size of an engine texture (render targets, nvgCreateVideo). */
  textureInfo?(handle: number): Size | null | undefined
  /**
   * Current pixels of an engine texture that is NOT a NanoVG render target (e.g. a 3D scene
   * render texture) for nvgCreateVideo images. `version` must change whenever the content changes.
   */
  textureSource?(handle: number): { source: CanvasImageSource; version: number } | null | undefined
  /** A NanoVG context with nvgSetRenderTarget(handle) finished (re)drawing into `canvas`. */
  onRenderTarget?(handle: number, canvas: CanvasLike, version: number): void
  log?(msg: string): void
}

export interface PresentStats {
  presents: number
  /** Presents skipped because every context's frame was identical to the previous one. */
  skipped: number
  /** Last raster time (ms) when not skipped. */
  lastRasterMs: number
  /** Total recorded values in the last present (frame size indicator). */
  lastValues: number
}
