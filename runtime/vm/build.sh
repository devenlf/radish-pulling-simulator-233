#!/usr/bin/env bash
# Build Lua 5.4.5 (official, unpatched) + host.c into runtime/vm/dist/luavm.js
# (emscripten MODULARIZE factory `createLuaVM`, wasm embedded, web + node).
#
#   runtime/vm/build.sh            build + verify
#   runtime/vm/build.sh --verify   verify the existing dist only
#
# emsdk is installed locally into .cache/emsdk (never system-wide). First run downloads
# ~1.8 GB; output goes to .cache/emsdk-install.log.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
EMSDK_VERSION=5.0.7   # last emscripten line that still targets Chrome < 85 (6.x requires 85+)
EMSDK="$ROOT/.cache/emsdk"
# .cache/emsdk may be shared (symlink) with another project: keep emscripten's system-library cache
# and Python bytecode out of it so a build here never rewrites the shared toolchain directory.
export EM_CACHE="$ROOT/.cache/emcache"
export PYTHONDONTWRITEBYTECODE=1
LUA_VERSION=5.4.5
LUA_SHA=59df426a3d50ea535a460a452315c4c0d4e1121ba72ff0bdde58c2ef31d6f444
WORK="$ROOT/.cache/vm"
OUT="$HERE/dist/luavm.js"

if [ "${1:-}" = "--verify" ]; then
  exec node "$HERE/verify.mjs" "$OUT"
fi

# ---- emsdk ---------------------------------------------------------------------------
if [ ! -x "$EMSDK/upstream/emscripten/emcc" ]; then
  echo "installing emsdk $EMSDK_VERSION into $EMSDK (log: $ROOT/.cache/emsdk-install.log)"
  mkdir -p "$ROOT/.cache"
  [ -d "$EMSDK/.git" ] || git clone --depth 1 https://github.com/emscripten-core/emsdk.git "$EMSDK"
  (cd "$EMSDK" && ./emsdk install "$EMSDK_VERSION" && ./emsdk activate "$EMSDK_VERSION") \
    > "$ROOT/.cache/emsdk-install.log" 2>&1
fi
export EM_CONFIG="$EMSDK/.emscripten"
export PATH="$EMSDK/upstream/emscripten:$EMSDK/upstream/bin:$PATH"
EMCC_VERSION=$(emcc --version | head -1)
case "$EMCC_VERSION" in
  *" $EMSDK_VERSION "*) ;;
  *) echo "expected emcc $EMSDK_VERSION, got: $EMCC_VERSION" >&2; exit 1 ;;
esac

# ---- Lua sources (same tarball/hash as tools/port/build_lua54.sh) ----------------------
mkdir -p "$ROOT/.cache/download" "$WORK" "$HERE/dist"
TARBALL="$ROOT/.cache/download/lua-$LUA_VERSION.tar.gz"
[ -f "$TARBALL" ] || curl -fsSL -o "$TARBALL" "https://www.lua.org/ftp/lua-$LUA_VERSION.tar.gz"
(cd "$ROOT/.cache/download" && echo "$LUA_SHA  lua-$LUA_VERSION.tar.gz" | shasum -a 256 -c - >/dev/null)
rm -rf "$WORK/lua-$LUA_VERSION"
tar xzf "$TARBALL" -C "$WORK"
SRC="$WORK/lua-$LUA_VERSION/src"
LUA_C=()
for f in "$SRC"/*.c; do
  case "$(basename "$f")" in lua.c|luac.c) ;; *) LUA_C+=("$f") ;; esac
done

# ---- compile + link -------------------------------------------------------------------
# Same defines as the reference interpreter (.cache/bin/lua5.4 / lua.org Makefile):
# LUA_COMPAT_5_3 + POSIX (no dlopen in wasm). No source patches.
# LUA_USE_JUMPTABLE=0: plain switch dispatch in lvm.c (computed goto has no wasm equivalent;
# measured equal or faster, e.g. integer arithmetic loops ~15%). Purely an implementation knob.
CFLAGS=(-O3 -std=gnu99 -DLUA_COMPAT_5_3 -DLUA_USE_POSIX -DLUA_USE_JUMPTABLE=0
        -Wall -Wextra -Wno-unused-parameter -fno-exceptions -mno-simd128)
EXPORTS='_luavm_scratch,_luavm_strbuf_reserve,_luavm_init,_luavm_close,_luavm_set_path,_luavm_register,_luavm_call,_luavm_callref,_luavm_dostring,_luavm_pop,_luavm_fetch,_luavm_unref,_luavm_gc,_malloc,_free'
LDFLAGS=(
  -sMODULARIZE=1 -sEXPORT_NAME=createLuaVM
  -sSINGLE_FILE=1 -sSINGLE_FILE_BINARY_ENCODE=0
  -sENVIRONMENT=web,node
  -sMIN_CHROME_VERSION=80 -sMIN_SAFARI_VERSION=150000 -sMIN_FIREFOX_VERSION=68
  -sWASM_BIGINT=0 -sSUPPORT_LONGJMP=emscripten
  -sALLOW_MEMORY_GROWTH=1 -sINITIAL_MEMORY=32MB -sSTACK_SIZE=1MB
  -sFILESYSTEM=1 -sEXIT_RUNTIME=0 -sNODEJS_CATCH_EXIT=0 -sNODEJS_CATCH_REJECTION=0
  -sDYNAMIC_EXECUTION=0 -sTEXTDECODER=2
  -sEXPORTED_FUNCTIONS="$EXPORTS"
  -sEXPORTED_RUNTIME_METHODS=HEAPU8,FS
  --js-library "$HERE/host_lib.js" --extern-post-js "$HERE/post.js"
  --no-entry
)
emcc "${CFLAGS[@]}" -I"$SRC" "${LUA_C[@]}" "$HERE/host.c" "${LDFLAGS[@]}" -o "$WORK/luavm.js"
cp "$WORK/luavm.js" "$OUT"

cat > "$HERE/dist/BUILD.txt" <<EOF
luavm.js  built $(date -u +%Y-%m-%dT%H:%M:%SZ)
lua       $LUA_VERSION (sha256 $LUA_SHA), unpatched
emcc      $EMCC_VERSION
cflags    ${CFLAGS[*]}
EOF
echo "built $OUT ($(wc -c < "$OUT" | tr -d ' ') bytes)"

node "$HERE/verify.mjs" "$OUT"
