#!/bin/sh
# 无头冒烟：打包 Lua（含 lua-patches）后用桩宿主跑 N 帧，汇总输出。
#   sh tools/port/headless.sh [frames=60] [driver.lua]
set -e
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
node tools/pack-lua.mjs >/dev/null
export FP_PROJECT="$ROOT" FP_ORIGIN="$ROOT/../TapTap/原版" FP_PACK="$ROOT/.cache/gamedata/lua-pack.json"
mkdir -p .cache
.cache/bin/lua5.4 tools/port/headless.lua "${1:-60}" $2 > .cache/headless.log 2>&1 || true
grep -v '^[[:space:]]*$' .cache/headless.log | sort | uniq -c | sort -rn | head -60
