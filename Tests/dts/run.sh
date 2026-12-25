#!/bin/sh
# Writes DTS streams that use every part of the format and compares our decoder with FFmpeg's. Needs gcc, python3, ffmpeg.
# Good: 50 dB and more everywhere. Known: one rear speaker (m6, m7) is 3 dB quieter here on purpose (gain 1.41).
D="$(cd "$(dirname "$0")" && pwd)"; M="$D/../../Core/Sources/MkvHLS"; T="$(mktemp -d)"
gcc -O2 -w -fsanitize=address,undefined -I"$M" "$D/compare.c" "$M/dts.c" -o "$T/c" -lm && python3 "$D/make.py" 0 "${1:-20}" "$T" || exit 1
for f in "$T"/*.dts; do ffmpeg -cpuflags 0 -v error -y -f dts -i "$f" -f f32le "$T/r.f32"; "$T/c" "$f" "$T/r.f32"; done
