#!/bin/sh
# 把 TapTap 已发布的素材转成 233 上架素材（用户 2026-12-06 要求：上架素材直接用 TapTap 发布素材，真机视频也直接用）。
# 由农场工程的 tools/store/taptap-assets.sh 改来，牛排 / 拔萝卜 / 忍者三个工程各放一份（内容相同），修了三处：
#   1. 图标取 TapTap 商店页上正在用的图标（og:image）；原版 project.json 的 icon_url 可能是 Maker 默认占位图。
#   2. 视频按分辨率挑最高档（原脚本按 BANDWIDTH 挑，牛排会挑到 360p）。
#   3. 竖屏游戏（taptap_publish.screen_orientation = portrait）截图和视频按 9:16 处理；cover2 始终 16:9。
#
#   sh tools/store/taptap-assets.sh <原版目录> <输出目录> [截图序号 …]
#
# 输出：<输出目录>/taptap/      原样下载 + list.txt（来源地址）
#       <输出目录>/taptap-233/  233 规格：icon-512.png、cover2-1920x1080.jpg、snapshot-N.jpg、gameplay-video.mp4
# 处理原则：不裁内容、不改画面。比例不对的上下（或左右）补同画面模糊底；已经是目标比例的原样用（视频只重封装）。
set -eu
SRC=${1:?原版目录}; OUT=${2:?输出目录}; shift 2
RAW="$OUT/taptap"; DST="$OUT/taptap-233"
mkdir -p "$RAW" "$DST"
UA="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Safari/537.36"

python3 - "$SRC/.project/project.json" > "$RAW/list.txt" <<'EOF'
import json, sys
p = json.load(open(sys.argv[1], encoding='utf-8'))
a, t = p['assets'], p.get('taptap_publish', {})
print('app_id', t.get('app_id', ''))
print('video_id', t.get('gameplay_demo_video_id', ''))
print('orientation', t.get('screen_orientation', 'landscape'))
if a.get('promotional_image_url'): print('promo.jpg', a['promotional_image_url'])
for i, u in enumerate(a.get('screenshot_urls') or []): print('shot%02d.jpg' % (i + 1), u)
EOF
APP=$(awk '$1=="app_id"{print $2}' "$RAW/list.txt")
VID=$(awk '$1=="video_id"{print $2}' "$RAW/list.txt")
ORI=$(awk '$1=="orientation"{print $2}' "$RAW/list.txt")
grep -v '^app_id\|^video_id\|^orientation' "$RAW/list.txt" | while read -r name url; do curl -fsS -m 60 -o "$RAW/$name" "$url"; done

curl -fsS -m 30 -A "$UA" -o "$RAW/page.html" "https://www.taptap.cn/app/$APP"
ICON=$(python3 - "$RAW/page.html" <<'EOF'
import re, sys
s = open(sys.argv[1], encoding='utf-8').read()
m = re.search(r'property="og:image"[^>]*content="([^"]+)"', s) or re.search(r'content="([^"]+)"[^>]*property="og:image"', s)
print(re.sub(r'/_tap_[a-z_]+\.jpg$', '', m.group(1)) if m else '')
EOF
)
[ -n "$ICON" ] || { echo "商店页里没找到图标" >&2; exit 1; }
echo "icon-store $ICON" >> "$RAW/list.txt"
curl -fsS -m 60 -o "$RAW/icon-store" "$ICON"
sips -Z 512 -s format png "$RAW/icon-store" --out "$DST/icon-512.png" >/dev/null

# 补底：背景是同画面放大模糊压暗，前景等比缩到画布内居中（不裁内容）
fill() { echo "[0:v]scale=$1:$2:force_original_aspect_ratio=increase,crop=$1:$2,boxblur=30:2,eq=brightness=-0.12[bg];[0:v]scale=$1:$2:force_original_aspect_ratio=decrease:force_divisible_by=2[fg];[bg][fg]overlay=(W-w)/2:(H-h)/2"; }
dims() { sips -g pixelWidth -g pixelHeight "$1" | awk '/pixel/{printf "%s ", $2}'; }
fit() { # <in> <out> <W> <H>
  if [ "$(dims "$1")" = "$3 $4 " ]; then cp "$1" "$2"; else ffmpeg -loglevel error -y -i "$1" -filter_complex "$(fill "$3" "$4")" -q:v 2 "$2"; fi
}
if [ "$ORI" = "portrait" ]; then SW=1080; SH=1920; else SW=1920; SH=1080; fi
[ -f "$RAW/promo.jpg" ] && fit "$RAW/promo.jpg" "$DST/cover2-1920x1080.jpg" 1920 1080
[ $# -gt 0 ] || set -- 01 02 03 04 05
rm -f "$DST"/snapshot-*.jpg
n=1
for i in "$@"; do fit "$RAW/shot$i.jpg" "$DST/snapshot-$n.jpg" $SW $SH; n=$((n + 1)); done

# 真机视频：商店页里 video_id 对应的 HLS（签名地址每次现取），H.264 里分辨率最高的一档
if [ -n "$VID" ] && [ -n "$APP" ]; then
  M3U8=$(python3 - "$RAW/page.html" "$VID" <<'EOF'
import re, sys
s = open(sys.argv[1], encoding='utf-8').read().replace('\\u002F', '/')
i = s.find(',%s,' % sys.argv[2])
urls = re.findall(r'https://pl\.taptap\.cn/hls/[^"\s]+\.m3u8\?[^"\s]+', s[i:] if i >= 0 else s)
print(next((u for u in urls if '.h265.' not in u), ''))
EOF
)
  [ -n "$M3U8" ] || { echo "商店页里没找到视频 $VID" >&2; exit 1; }
  BEST=$(curl -fsS -m 30 -A "$UA" -e https://www.taptap.cn/ "$M3U8" | awk '/^#EXT-X-STREAM-INF/{r=$0; sub(/.*RESOLUTION=/, "", r); sub(/,.*/, "", r); split(r, d, "x"); px=d[1]*d[2]; getline u; if (px > max) {max = px; best = u}} END{print best}')
  ffmpeg -loglevel error -y -user_agent "$UA" -headers "Referer: https://www.taptap.cn/" -i "$BEST" -c copy -bsf:a aac_adtstoasc "$RAW/gameplay-video-taptap.mp4"
  VW=$(ffprobe -v error -select_streams v:0 -show_entries stream=width -of csv=p=0 "$RAW/gameplay-video-taptap.mp4")
  VH=$(ffprobe -v error -select_streams v:0 -show_entries stream=height -of csv=p=0 "$RAW/gameplay-video-taptap.mp4")
  if [ "$ORI" = "portrait" ]; then
    if [ "$VW" -ge 1080 ]; then TW=1080; TH=1920; else TW=720; TH=1280; fi
    OK=$([ $((VW * 16)) -eq $((VH * 9)) ] && echo y || echo n)
  else
    if [ "$VW" -ge 1920 ]; then TW=1920; TH=1080; else TW=1280; TH=720; fi
    OK=$([ $((VW * 9)) -eq $((VH * 16)) ] && echo y || echo n)
  fi
  rm -f "$DST"/gameplay-video*.mp4
  if [ "$OK" = y ]; then
    ffmpeg -loglevel error -y -i "$RAW/gameplay-video-taptap.mp4" -c copy -movflags +faststart "$DST/gameplay-video.mp4"
  else
    ffmpeg -loglevel error -y -i "$RAW/gameplay-video-taptap.mp4" -filter_complex "$(fill $TW $TH),format=yuv420p" \
      -c:v libx264 -preset medium -crf 18 -profile:v high -c:a copy -movflags +faststart "$DST/gameplay-video.mp4"
  fi
fi

for f in "$DST"/*; do
  case "$f" in
    *.mp4) size=$(ffprobe -v error -show_entries stream=codec_name,width,height:format=duration -of csv=p=0:s=x "$f" | paste -sd ' ' -) ;;
    *) size=$(dims "$f" | sed 's/ $//; s/ /×/') ;;
  esac
  echo "$(basename "$f")  $size  $(stat -f %z "$f") B"
done
