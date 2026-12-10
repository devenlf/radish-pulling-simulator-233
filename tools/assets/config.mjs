// Asset pipeline configuration (tools/assets/build-gamedata.mjs).
// Paths are relative to the project root. Globs: `*` (within a segment), `**` (any depth),
// `?`, `{a,b}`; matched against the ORIGINAL resource path (e.g. "model/tripo/x/Textures/y.png").
// Rule lists are applied in order; later matching rules override earlier ones field by field.

export default {
  /** Original game asset root (read-only). */
  source: '../TapTap/原版/assets',
  /** Static in-use inference: { assets: { "<path>": {how,size} } }. */
  inventory: 'docs/port/inventory.json',
  /** Output (copied into build/web-mobile/gamedata/ by the build) and content-hash cache. */
  out: '.cache/gamedata',
  cache: '.cache/gamedata-cache',
  /** Size report (markdown). */
  report: 'docs/port/workstreams/assets-size.md',

  /** Extra original paths to ship (beyond the inventory). Globs allowed (matched against all source files). */
  include: [
    // BLGL surface shaders are referenced from material XML via techniques the inventory cannot follow.
    'Shaders/BLGL/*.shader',
    // Game/Audio.lua builds names at runtime ('audio/'..name..'.wav').
    'audio/*.wav',
    // 榴弹器发射 / 爆炸音效（runtime/shared/assets，Game/BlastFX.lua；233 与 TapTap 共用，tools/sfx/blast-sfx.py 合成）
    'audio/blast_boom.wav',
    'audio/blast_launch.wav',
  ],
  /** Paths/globs to drop even if the inventory lists them. */
  exclude: [
    // Listed in Game/Assets.lua but never instantiated (World/Environment/Supply code paths checked):
    'models/M01_carrot/**',
    'models/M16_oak/**',
    // Only the _low LODs are loaded (Game/Performance.lua models{}).
    'models/M18_grass/Meshes/M18_grass.mdl',
    'models/M19_oak/Meshes/M19_oak.mdl',
  ],

  /**
   * Engine-provided files (UrhoX CoreData etc.). A path missing from `source` is looked up here.
   * With `autoReferenced`, files under the root are shipped when a game/urhox-libs Lua string literal or an
   * in-use text asset names them (e.g. "Textures/Spot.png" from KitchenFx.lua, "Techniques/PBR/PBRDiff.xml").
   */
  extraRoots: [
    { root: 'runtime/vendor/CoreData', autoReferenced: true },
    // 233 与 TapTap 共用的新资源（原版目录只读）
    { root: 'runtime/shared/assets' },
  ],
  /**
   * Lua sources scanned for string literals (font charset, CoreData auto-include):
   * the game's reachable modules (inventory `modules`, relative to `scripts`) plus library trees.
   */
  lua: {
    scripts: '../TapTap/原版/scripts',
    libs: ['runtime/vendor/urhox-libs', 'runtime/vendor/LuaScripts'],
    libsExclude: ['**/Examples/**', '**/Testing/**', '**/*.md'],
  },

  /** Pack all text assets (xml/json/prefab/lodgroup/shader…) into one textpack.json (one request at boot). */
  textPack: true,
  /** Ship identical output files once; manifest entries then share `out`. */
  dedupe: true,

  images: {
    /** Defaults for every .png/.jpg. `pot`: round 3D textures to a power of two ('nearest'|'floor'|false). */
    defaults: { maxSize: 1024, quality: 80, alphaQuality: 85, lossless: false, pot: 'nearest' },
    rules: [
      // Imported Tripo model maps (512–1024). Normal maps at 512 are enough at this camera distance.
      { match: 'models/**/*_N.png', maxSize: 512, quality: 86 },
      { match: 'models/**/*_D.png', maxSize: 512, quality: 82 },
      // Farm ground tiles (1254² source) are seen up close and tile across the field.
      { match: 'Textures/Farm/**', maxSize: 1024, quality: 84 },
      // UI icon atlas (4×4 cells, ≤30 CSS px each at dpr 3 → ~90 px/cell): no POT rounding.
      { match: 'ui/shared/images/icons-atlas.png', pot: false, maxSize: 512, quality: 90, alphaQuality: 95 },
    ],
  },

  audio: {
    defaults: { codec: 'mp3', bitrate: '64k', channels: 1, sampleRate: 44100 },
    rules: [
      { match: 'audio/farm_loop.wav', bitrate: '96k' },
    ],
    /** Looping sounds (game/SoundBank.lua loop=true). Manifest gets exact sample counts + mp3 start padding. */
    loops: [
      'audio/farm_loop.wav',
    ],
  },

  models: {
    /** 'umdz' = compact quantized container (MdlCompact.ts), 'mdl' = copy as-is. */
    defaults: { format: 'umdz', posPrecision: 0.0002, minPosBits: 12, texPrecision: 1 / 16384, normalBits: 10, tangentBits: 8, sortTriangles: true },
    rules: [],
    /** Report thresholds (tris) for the "suspicious poly count" list. */
    reportTris: 15000,
  },

  font: {
    /** Original resource path the game asks for → subset source file. */
    path: 'Fonts/MiSans-Regular.ttf',
    source: 'runtime/vendor/Fonts/MiSans-Regular.ttf', // 官方 engine-res 1.34.10 的真 MiSans（原来误放的是 Noto Sans SC Thin）
    out: 'Fonts/MiSans-Regular.ttf',
    family: 'MiSans',
    /**
     * 缺字回退：Twemoji Mozilla（来自官方 engine-res，原生引擎对 MiSans 没有的字符——如 ▶、⭐、emoji——用它兜底，
     * 所以原版的“▶ 看广告”是彩色图标）。只打包本作实际用到的字形。
     */
    fallbacks: [{ path: 'Fonts/Twemoji.Mozilla.ttf', source: 'runtime/vendor/Fonts/Twemoji.Mozilla.ttf', out: 'Fonts/Twemoji.Mozilla.ttf', family: 'Twemoji' }],
    /** Always included besides the collected literals. */
    ranges: [
      [0x20, 0x7e],       // ASCII printable
      [0xa0, 0xff],       // Latin-1 (×, ÷, °, ±, ·, ¥ …)
      [0x2010, 0x2027],   // dashes, quotes, bullets, ellipsis
      [0x2030, 0x203b],   // ‰ ′ ″ ※
      [0x2190, 0x2193],   // arrows
      [0x2460, 0x2473],   // ①..⑳
      [0x25a0, 0x25cf],   // geometric shapes (■ □ ▲ △ ▼ ○ ●)
      [0x2605, 0x2606],   // ★ ☆
      [0x3000, 0x303f],   // CJK symbols & punctuation
      [0xff01, 0xff5e],   // full-width ASCII forms
      [0xffe0, 0xffe6],   // full-width ￠￡￢￣￤￥
    ],
    /** Extra literal text to include (e.g. common name characters). */
    extraText: '',
    /**
     * Other font paths the game asks for that resolve to the same subset file. Game/Views.lua registers
     * weights { normal = MiSans-Regular, bold = MiSans-Bold }; the Bold file is not available to this port,
     * so it maps to Regular and the browser synthesises the bold weight (glyph advances stay Regular).
     */
    aliases: { 'Fonts/MiSans-Bold.ttf': { synthBold: true } },
  },

  /** Python venv for fonttools (created on first run). */
  venv: '.cache/venv',
}
