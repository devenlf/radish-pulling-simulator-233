#!/bin/sh
# Build the Lua 5.4.5 interpreter embedded by the original UrhoX runtime into .cache/bin/lua5.4.
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SHA=59df426a3d50ea535a460a452315c4c0d4e1121ba72ff0bdde58c2ef31d6f444
mkdir -p "$ROOT/.cache/download" "$ROOT/.cache/bin"
cd "$ROOT/.cache/download"
[ -f lua-5.4.5.tar.gz ] || curl -fsSL -o lua-5.4.5.tar.gz https://www.lua.org/ftp/lua-5.4.5.tar.gz
echo "$SHA  lua-5.4.5.tar.gz" | shasum -a 256 -c -
rm -rf lua-5.4.5 && tar xzf lua-5.4.5.tar.gz
cd lua-5.4.5/src
cc -std=gnu99 -O2 -DLUA_COMPAT_5_3 -DLUA_USE_MACOSX -o "$ROOT/.cache/bin/lua5.4" $(ls *.c | grep -v '^luac.c$') -lm
"$ROOT/.cache/bin/lua5.4" -v
