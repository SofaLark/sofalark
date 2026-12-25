#!/bin/sh
# Repackages films and compares every picture with the original. ./run.sh a.mkv b.mkv (needs gcc and ffmpeg)
M="$(cd "$(dirname "$0")/../../Core/Sources/MkvHLS" && pwd)"; T="$(mktemp -d)"
gcc -g -O1 -fsanitize=address,undefined -fno-sanitize=shift-base -w -I"$M/include" "$(dirname "$0")/compare.c" "$M"/*.c -o "$T/t" -lm || exit 1
for f in "$@"; do for m in "" rev; do
  d="$T/$(basename "$f")$m"; mkdir "$d"; "$T/t" "$f" "$d" $m > /dev/null || { echo "$f: not repackaged"; continue; }
  sum() { ffmpeg -v error -i "$1" -map 0:v -fps_mode passthrough -f framemd5 - | grep -v '^#' | awk -F, '{print $6}'; }
  sum "$f" > "$T/a"; sum "$d/index.m3u8" > "$T/b"; cmp -s "$T/a" "$T/b" && echo "$f $m: identical, $(wc -l < "$T/a") pictures" || echo "$f $m: DIFFERENT"
done; done
