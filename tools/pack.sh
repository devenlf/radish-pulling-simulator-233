#!/bin/sh
# 打 233 发布包并做结构检查；可选 PREVIEW=1 启动横屏预览（端口 18210，本项目端口段 18200–18299）。
set -e
cd "$(dirname "$0")/.."
ZIP="build/233/game-$(date +%Y%m%d-%H%M%S).zip"
mkdir -p build/233
./.233-agent/233 check >/dev/null
./.233-agent/233 bundle-pack build/web-mobile "$ZIP"
./.233-agent/233 bundle-check "$ZIP"
echo "zip=$ZIP"
if [ "${PREVIEW:-0}" = 1 ]; then
  pkill -f -- 'preview .*--port 18210' 2>/dev/null || true
  exec ./.233-agent/233 preview "$ZIP" --orientation landscape --port 18210
fi
