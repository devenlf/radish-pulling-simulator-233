// Classic-script entry for the yoga-layout wasm build. Bundled by runtime/yoga/build.mjs into
// dist/fish-yoga.js (IIFE, no top-level await, wasm embedded as base64 and instantiated from
// bytes — no fetch). Exposes:
//   window.FishYoga = { version, load(): Promise<YogaModule> }
// YogaModule is the raw embind module (Node / Config classes); yoga-layout's JS wrapper
// (wrapAssembly) is intentionally not used — assets/scripts/host/yoga/YogaHost.ts talks to embind directly.
// 'yoga-wasm' → node_modules/yoga-layout/dist/binaries/yoga-wasm-base64-esm.js (resolved by build.mjs;
// the package's "exports" map hides that file from normal resolution)
import loadYoga from 'yoga-wasm'

let modulePromise = null

const FishYoga = {
  version: '3.2.1',
  load() {
    if (!modulePromise) {
      modulePromise = loadYoga({
        print: (s) => console.log('[yoga] ' + s),
        printErr: (s) => console.warn('[yoga] ' + s),
      })
    }
    return modulePromise
  },
}

const g = typeof globalThis !== 'undefined' ? globalThis : typeof window !== 'undefined' ? window : self
g.FishYoga = FishYoga
