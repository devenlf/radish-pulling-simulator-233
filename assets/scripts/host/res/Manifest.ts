// gamedata/manifest.json types + original-path resolution (no `cc`; Res.ts does the loading).
// Produced by tools/assets/build-gamedata.mjs — see docs/port/workstreams/assets.md.

export interface BaseEntry {
  /** output file, relative to the gamedata base URL (ASCII) */
  out: string;
  /** output bytes (text: UTF-8 bytes of the minified text inside the pack) */
  bytes: number;
}
export interface ImageEntry extends BaseEntry {
  kind: 'image';
  /** shipped WebP size (may be downscaled / rounded to POT) */
  width: number;
  height: number;
  /** original image size — report this to Lua/NanoVG (Texture2D:GetWidth, nvgImageSize, UI layout) */
  srcWidth: number;
  srcHeight: number;
  hasAlpha: boolean;
}
export interface AudioEntry extends BaseEntry {
  kind: 'audio';
  /** exact PCM length of the source in samples (at sampleRate) */
  samples: number;
  sampleRate: number;
  channels: number;
  duration: number;
  srcChannels: number;
  srcSampleRate: number;
  /** LAME gapless info of the mp3 (encoder delay / padding in samples) */
  mp3?: { delay: number; padding: number };
  /** listed as a looping sound in tools/assets/config.mjs */
  loop?: boolean;
}
export interface ModelEntry extends BaseEntry {
  kind: 'model';
  format: string;
  vertices: number;
  triangles: number;
  geometries: number;
  lods: number;
  bones: number;
  morphs: number;
  skinned: boolean;
  maxVertexBuffer: number;
  /** Urho-space AABB [minX, minY, minZ, maxX, maxY, maxZ] */
  bbox: number[];
}
export interface TextEntry extends BaseEntry {
  kind: 'text';
  /** true → content is in the text pack (manifest.textPack), keyed by original path */
  packed?: boolean;
  srcBytes?: number;
}
export interface FontEntry extends BaseEntry {
  kind: 'font';
  format: 'woff2' | 'ttf';
  /** CSS family to register the face under */
  family: string;
  /** alias entry: same file as this original path */
  aliasOf?: string;
  /** alias of a regular face standing in for a bold one: draw with CSS weight bold (synthetic) */
  synthBold?: boolean;
  /** family name inside the font file */
  fontName?: string;
  unitsPerEm: number;
  ascender: number;
  descender: number;
  lineGap: number;
  typoAscender: number;
  typoDescender: number;
  typoLineGap: number;
  winAscent: number;
  winDescent: number;
  capHeight: number;
  xHeight: number;
  chars: number;
  glyphs: number;
  glyphsFull: number;
  /** characters used by the game that the font itself lacks */
  missing: string;
  srcBytes: number;
}
export interface OtherEntry extends BaseEntry {
  kind: 'animation' | 'binary';
}
export type ManifestEntry = ImageEntry | AudioEntry | ModelEntry | TextEntry | FontEntry | OtherEntry;

export interface Manifest {
  version: number;
  pipeline: string;
  base: string;
  /** name of the text pack file (JSON object: original path → text), or null */
  textPack: string | null;
  /** original path (as used by Lua, relative to the resource dirs) → entry */
  files: Record<string, ManifestEntry>;
  /** `uuid://<id>` references (from material XML etc.) → original path */
  uuids: Record<string, string>;
}

/**
 * Normalise a resource name the way Urho's ResourceCache does (SanitateResourceName): backslashes
 * → '/', drop './', '../' and leading '/', collapse '//'. `uuid://` names are left for resolve().
 */
export function normalizePath(name: string): string {
  let p = name.trim().replace(/\\/g, '/');
  if (p.startsWith('uuid://')) return p;
  const out: string[] = [];
  for (const seg of p.split('/')) {
    if (seg === '' || seg === '.') continue;
    if (seg === '..') { out.pop(); continue; }
    out.push(seg);
  }
  p = out.join('/');
  return p;
}

/** Original-path lookup over a manifest (+ the text pack once loaded). */
export class GameDataIndex {
  private readonly lower = new Map<string, string>();
  private texts: Record<string, string> | null = null;

  constructor(readonly manifest: Manifest, readonly baseUrl = manifest.base || 'gamedata/') {
    for (const k of Object.keys(manifest.files)) {
      const l = k.toLowerCase();
      if (!this.lower.has(l)) this.lower.set(l, k);
    }
  }

  setTextPack(pack: Record<string, string>): void { this.texts = pack; }
  get textPackLoaded(): boolean { return this.texts !== null; }

  /**
   * Canonical manifest key for a resource name, or null. Accepts `uuid://…`, backslashes, './',
   * and falls back to a case-insensitive match (the original ran on case-insensitive file systems).
   */
  resolve(name: string): string | null {
    let p = normalizePath(name);
    if (p.startsWith('uuid://')) {
      const hit = this.manifest.uuids[p.slice(7)];
      if (!hit) return null;
      p = hit;
    }
    if (p in this.manifest.files) return p;
    return this.lower.get(p.toLowerCase()) ?? null;
  }

  has(name: string): boolean { return this.resolve(name) !== null; }

  entry(name: string): ManifestEntry | null {
    const k = this.resolve(name);
    return k === null ? null : this.manifest.files[k];
  }

  /** URL of the shipped file (relative to the page), or null. Packed text has no own file. */
  url(name: string): string | null {
    const e = this.entry(name);
    if (!e || (e.kind === 'text' && (e as TextEntry).packed)) return null;
    return this.baseUrl + e.out;
  }

  /** Text resource (xml/json/…, minified) from the text pack. Null if unknown or the pack is not loaded. */
  text(name: string): string | null {
    const k = this.resolve(name);
    if (k === null || !this.texts) return null;
    const t = this.texts[k];
    return t === undefined ? null : t;
  }

  /** All original paths (sorted), e.g. for directory scans Lua might do. */
  paths(): string[] { return Object.keys(this.manifest.files); }

  /** Paths under a directory prefix (Urho FileSystem:ScanDir replacement). */
  list(dir: string, recursive = false): string[] {
    const prefix = normalizePath(dir);
    const pre = prefix ? prefix + '/' : '';
    return this.paths().filter(p => p.startsWith(pre) && (recursive || !p.slice(pre.length).includes('/')));
  }
}

/**
 * Sample range of the real audio inside a decoded mp3, for gapless looping with WebAudio
 * (AudioBufferSourceNode.loopStart / loopEnd = start / sampleRate, end / sampleRate).
 * Browsers that honour the LAME tag (Chrome/Firefox) return exactly `samples` frames → [0, samples).
 * Others return every decoded frame: encoder delay + 529-sample decoder delay up front, the rest of
 * the padding at the end.
 */
export function mp3LoopRegion(entry: AudioEntry, decodedLength: number): { start: number; end: number } {
  const n = entry.samples;
  if (!entry.mp3 || Math.abs(decodedLength - n) < 64) return { start: 0, end: Math.min(n, decodedLength) };
  const tail = Math.max(0, entry.mp3.padding - 529);
  const start = Math.max(0, decodedLength - n - tail);
  return { start, end: Math.min(decodedLength, start + n) };
}
