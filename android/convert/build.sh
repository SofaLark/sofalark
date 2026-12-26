#!/usr/bin/env bash
# Builds the converter that gives a TV sound it can play for 64-bit Android phones: a small LGPL-only FFmpeg (libavformat, libavcodec,
# libswresample, libavutil as static libraries) plus our own converter code (dtsconv.c) and its JNI glue
# (dtsconv_jni.c), linked into ONE shared library, app/src/main/jniLibs/arm64-v8a/libdtsconv.so, that the
# app loads like any other native library (System.loadLibrary). No program is started by the app.
#
# FFmpeg contains only: reading TS/MKV/MP4/AVI/FLV/PS over http or from the app, the audio decoders
# DTS/TrueHD/AC3/E-AC3/AAC/MP3, the native AC3 (Dolby Digital) and AAC encoders, and the Matroska writer. No GPL or
# "nonfree" parts, plain http only (no TLS), no x264/fdk-aac: the build fails if the result says otherwise.
set -euo pipefail

FFMPEG_TAG="${FFMPEG_TAG:-release/6.0}"   # the same release as the in-player decoders (ffmpeg/build-ffmpeg.sh)
API="${ANDROID_API:-26}"
HERE="$(cd "$(dirname "$0")" && pwd)"
# EMULATOR=1: for an Intel computer's emulator, to try casting out. Phones have ARM chips.
if [ "${EMULATOR:-}" = 1 ]; then ABI=x86_64; TRIPLE=x86_64-linux-android; ARCH="--arch=x86_64 --cpu=x86-64 --disable-x86asm"; KIND="x86-64"; else ABI=arm64-v8a; TRIPLE=aarch64-linux-android; ARCH="--arch=aarch64 --cpu=armv8-a"; KIND="ARM aarch64"; fi
OUT="${1:-$HERE/../app/src/main/jniLibs/$ABI/libdtsconv.so}"
NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-${ANDROID_NDK_ROOT:-}}}"
[ -n "$NDK" ] && [ -d "$NDK" ] || { echo "Android NDK not found (set ANDROID_NDK_HOME)"; exit 1; }
TC="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
CC="$TC/bin/${TRIPLE}${API}-clang"
WORK="${WORK:-$(mktemp -d)}"
INST="$WORK/inst"

if [ ! -d "$WORK/ffmpeg" ]; then
  git clone --depth 1 --branch "$FFMPEG_TAG" https://github.com/FFmpeg/FFmpeg.git "$WORK/ffmpeg"
fi
cd "$WORK/ffmpeg"

./configure \
  --prefix="$INST" \
  --enable-cross-compile --target-os=android $ARCH \
  --cc="$CC" --cxx="$TC/bin/${TRIPLE}${API}-clang++" \
  --ar="$TC/bin/llvm-ar" --nm="$TC/bin/llvm-nm" --ranlib="$TC/bin/llvm-ranlib" --strip="$TC/bin/llvm-strip" \
  --disable-everything --disable-autodetect --disable-doc --disable-debug --enable-network \
  --disable-programs --disable-avdevice --disable-swscale --disable-avfilter \
  --enable-small --enable-pic --enable-static --disable-shared \
  --extra-cflags="-Os -fPIC -ffunction-sections -fdata-sections" \
  --enable-protocol=pipe,file,http,tcp \
  --enable-demuxer=mpegts,matroska,mov,avi,flv,mpegps \
  --enable-parser=h264,hevc,aac,aac_latm,ac3,dca,mlp,mpegaudio,mpeg4video,mpegvideo,vc1,vp9,av1 \
  --enable-decoder=dca,truehd,mlp,ac3,eac3,aac,mp3 \
  --enable-encoder=ac3,aac \
  --enable-muxer=matroska,null \
  --enable-bsf=h264_mp4toannexb,hevc_mp4toannexb,extract_extradata,null

make -j"$(nproc)" install

# Licence guard: this must be a plain LGPL build.
for flag in CONFIG_GPL CONFIG_NONFREE CONFIG_VERSION3 CONFIG_LIBX264 CONFIG_LIBX265 CONFIG_LIBFDK_AAC; do
  if grep -qE "^#define $flag 1" config.h; then echo "ERROR: $flag is on: not an LGPL-only build"; exit 1; fi
done

# Our code and the JNI glue, linked with the static FFmpeg libraries into one shared library.
LIB="$WORK/libdtsconv.so"
"$CC" -shared -fPIC -Os -ffunction-sections -fdata-sections -Wall \
  -I"$INST/include" "$HERE/dtsconv.c" "$HERE/dtsconv_jni.c" -o "$LIB" \
  -L"$INST/lib" -Wl,--start-group -lavformat -lavcodec -lswresample -lavutil -Wl,--end-group -lm \
  -Wl,-soname,libdtsconv.so -Wl,-z,max-page-size=16384 -Wl,-z,relro,-z,now \
  -Wl,--gc-sections -Wl,--exclude-libs,ALL
"$TC/bin/llvm-strip" --strip-unneeded "$LIB"

# Checks: a 64-bit ARM shared library that exports the JNI functions and needs only the system libraries.
file "$LIB" | grep -q "$KIND" || { echo "ERROR: not the right kind of library"; file "$LIB"; exit 1; }
file "$LIB" | grep -q "shared object" || { echo "ERROR: not a shared library"; file "$LIB"; exit 1; }
for fn in init create cancel destroy probe convert audio summary message; do
  "$TC/bin/llvm-nm" -D --defined-only "$LIB" | grep -q "Java_com_sofalark_app_cast_DtsNative_$fn" \
    || { echo "ERROR: JNI function $fn missing"; exit 1; }
done
needed="$("$TC/bin/llvm-readelf" -d "$LIB" | grep NEEDED | sed -E 's/.*\[(.*)\]/\1/' | tr '\n' ' ')"
echo "needs: $needed"
for lib in $needed; do
  case "$lib" in libc.so|libm.so|libdl.so) ;; *) echo "ERROR: unexpected dependency $lib"; exit 1 ;; esac
done

mkdir -p "$(dirname "$OUT")"
cp "$LIB" "$OUT"
ls -l "$OUT"
