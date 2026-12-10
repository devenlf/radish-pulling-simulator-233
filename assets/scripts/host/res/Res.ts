// Loading game data by **original path** (as Lua uses it) through gamedata/manifest.json.
//
//   const gd = await GameData.load()                 // manifest + text pack (≈ 0.3 MB zipped)
//   gd.text('Materials/Foo.xml')                      // sync, from the text pack
//   await gd.model('model/x/Meshes/catch.mdl')        // MdlModel (Urho space) → MeshBuilder.buildMesh
//   await gd.texture('Textures/Spot.png')             // cc.Texture2D (cached per path)
//   await gd.imageAsset('image/ui/btn.png')           // cc.ImageAsset (.data is the HTMLImageElement)
//   await gd.audioClip('audio/v18/fry_loop.wav')      // cc.AudioClip (mp3 inside)
//   await gd.arrayBuffer('…')                         // raw bytes of the shipped file
//   await gd.loadFont()                               // registers the subset WOFF2 via FontFace
//
// Images: report entry.srcWidth/srcHeight to game code, not the texture size (textures may be
// downscaled / rounded to a power of two). Paths accept `uuid://…`, backslashes and wrong case.

import { assetManager, AudioClip, ImageAsset, Texture2D } from 'cc';
import { parseMdl } from './Mdl';
import type { MdlModel } from './MdlFormat';
import { GameDataIndex } from './Manifest';
import type { AudioEntry, FontEntry, ImageEntry, Manifest, ManifestEntry } from './Manifest';

export * from './Manifest';

function xhr<T extends 'arraybuffer' | 'text'>(url: string, type: T): Promise<T extends 'text' ? string : ArrayBuffer> {
  // XHR rather than fetch: works for file:// and custom-scheme WebViews the same way Cocos' downloader does.
  return new Promise((resolve, reject) => {
    const req = new XMLHttpRequest();
    req.open('GET', url, true);
    req.responseType = type;
    req.onload = () => {
      if (req.status === 200 || (req.status === 0 && req.response)) resolve(req.response);
      else reject(new Error(`GET ${url}: HTTP ${req.status}`));
    };
    req.onerror = () => reject(new Error(`GET ${url}: network error`));
    req.send();
  });
}

function loadRemote<T extends ImageAsset | AudioClip>(url: string, ext: string): Promise<T> {
  return new Promise((resolve, reject) => {
    assetManager.loadRemote<T>(url, { ext }, (err, asset) => (err ? reject(err) : resolve(asset)));
  });
}

export class ResourceNotFound extends Error {}

export interface TextureOptions {
  /** default: true for POT images (WebGL1 cannot mip NPOT) */
  mipmaps?: boolean;
  /** default: 'repeat' for POT images, 'clamp' otherwise (WebGL1 requires clamp for NPOT) */
  wrap?: 'repeat' | 'clamp' | 'mirror';
  /** default 'linear' */
  filter?: 'linear' | 'nearest';
}

const isPot = (n: number): boolean => n > 0 && (n & (n - 1)) === 0;

export class GameData {
  private readonly textures = new Map<string, Promise<Texture2D>>();
  private readonly images = new Map<string, Promise<ImageAsset>>();
  private fontPromise: Promise<FontEntry | null> | null = null;

  private constructor(readonly index: GameDataIndex) {}

  /** Load manifest.json (and the text pack unless `textPack: false`) from `base` (default 'gamedata/'). */
  static async load(base = 'gamedata/', options: { textPack?: boolean } = {}): Promise<GameData> {
    const b = base.endsWith('/') ? base : base + '/';
    const manifest = JSON.parse(await xhr(b + 'manifest.json', 'text')) as Manifest;
    const gd = new GameData(new GameDataIndex(manifest, b));
    if (options.textPack !== false) await gd.loadTextPack();
    return gd;
  }

  async loadTextPack(): Promise<void> {
    const name = this.index.manifest.textPack;
    if (!name || this.index.textPackLoaded) return;
    this.index.setTextPack(JSON.parse(await xhr(this.index.baseUrl + name, 'text')) as Record<string, string>);
  }

  has(path: string): boolean { return this.index.has(path); }
  entry(path: string): ManifestEntry | null { return this.index.entry(path); }
  /** Canonical original path (resolves uuid://, case), or null */
  resolve(path: string): string | null { return this.index.resolve(path); }
  url(path: string): string | null { return this.index.url(path); }

  private need(path: string): { key: string; entry: ManifestEntry } {
    const key = this.index.resolve(path);
    if (key === null) throw new ResourceNotFound(`resource not found: ${path}`);
    return { key, entry: this.index.manifest.files[key] };
  }

  /** Text resource (sync). Null when unknown. */
  text(path: string): string | null { return this.index.text(path); }

  json<T = unknown>(path: string): T | null {
    const t = this.text(path);
    return t === null ? null : (JSON.parse(t) as T);
  }

  /** Raw bytes of the shipped file (for packed text: the UTF-8 text). */
  async arrayBuffer(path: string): Promise<ArrayBuffer> {
    const { key, entry } = this.need(path);
    if (entry.kind === 'text' && entry.packed) {
      await this.loadTextPack();
      const bytes = new TextEncoder().encode(this.index.text(key) ?? '');
      return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
    }
    return xhr(this.index.baseUrl + entry.out, 'arraybuffer');
  }

  /** Parsed model in Urho space (feed to MeshBuilder.buildMesh). Not cached: callers keep the cc.Mesh. */
  async model(path: string): Promise<MdlModel> {
    return parseMdl(await this.arrayBuffer(path));
  }

  imageEntry(path: string): ImageEntry {
    const { entry } = this.need(path);
    if (entry.kind !== 'image') throw new Error(`not an image: ${path}`);
    return entry;
  }

  /** cc.ImageAsset of the WebP (cached per path). */
  imageAsset(path: string): Promise<ImageAsset> {
    const { key, entry } = this.need(path);
    let p = this.images.get(key);
    if (!p) {
      p = loadRemote<ImageAsset>(this.index.baseUrl + entry.out, '.webp');
      this.images.set(key, p);
      p.catch(() => this.images.delete(key));
    }
    return p;
  }

  /** cc.Texture2D for the image (cached per path; options only apply on first load). */
  texture(path: string, options: TextureOptions = {}): Promise<Texture2D> {
    const { key } = this.need(path);
    let p = this.textures.get(key);
    if (!p) {
      p = this.imageAsset(key).then(img => {
        const e = this.imageEntry(key);
        const pot = isPot(e.width) && isPot(e.height);
        const tex = new Texture2D();
        const F = Texture2D.Filter, W = Texture2D.WrapMode;
        const f = options.filter === 'nearest' ? F.NEAREST : F.LINEAR;
        tex.setFilters(f, f);
        tex.setMipFilter((options.mipmaps ?? pot) ? F.LINEAR : F.NONE); // must precede `image =` to allocate mips
        const wrap = options.wrap ?? (pot ? 'repeat' : 'clamp');
        const w = wrap === 'repeat' ? W.REPEAT : wrap === 'mirror' ? W.MIRRORED_REPEAT : W.CLAMP_TO_EDGE;
        tex.setWrapMode(w, w);
        tex.image = img;
        return tex;
      });
      this.textures.set(key, p);
      p.catch(() => this.textures.delete(key));
    }
    return p;
  }

  audioEntry(path: string): AudioEntry {
    const { entry } = this.need(path);
    if (entry.kind !== 'audio') throw new Error(`not audio: ${path}`);
    return entry;
  }

  /** cc.AudioClip (Cocos caches by URL in assetManager). For seamless loops see mp3LoopRegion(). */
  audioClip(path: string): Promise<AudioClip> {
    const { entry } = this.need(path);
    return loadRemote<AudioClip>(this.index.baseUrl + entry.out, '.mp3');
  }

  /** The (single) font entry, e.g. for metrics. */
  fontEntry(): FontEntry | null {
    for (const e of Object.values(this.index.manifest.files)) if (e.kind === 'font') return e;
    return null;
  }

  /** Register the subset font with document.fonts (FontFace API) and wait until it is usable. */
  loadFont(): Promise<FontEntry | null> {
    this.fontPromise ??= (async () => {
      const e = this.fontEntry();
      if (!e || typeof FontFace === 'undefined') return e;
      const face = new FontFace(e.family, `url(${this.index.baseUrl + e.out}) format('${e.format === 'woff2' ? 'woff2' : 'truetype'}')`);
      await face.load();
      (document.fonts as unknown as { add(f: FontFace): void }).add(face);
      return e;
    })();
    return this.fontPromise;
  }

  /** Drop cached textures/images for a path (destroys the Texture2D). */
  release(path: string): void {
    const key = this.index.resolve(path);
    if (key === null) return;
    const t = this.textures.get(key);
    if (t) { this.textures.delete(key); void t.then(tex => tex.destroy(), () => undefined); }
    const i = this.images.get(key);
    if (i) { this.images.delete(key); void i.then(img => assetManager.releaseAsset(img), () => undefined); }
  }
}
