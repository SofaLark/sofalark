// Pictures for phones whose own decoders can't: FFmpeg decodes, this puts the result on the player's surface.
// Our own file, not part of Media3's extension.
#include <android/log.h>
#include <android/native_window.h>
#include <android/native_window_jni.h>
#include <dlfcn.h>
#include <jni.h>
#include <string.h>

#include <deque>
#include <map>
#include <mutex>

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
}

#define FN(R, NAME, ...) \
  extern "C" JNIEXPORT R JNICALL Java_com_sofalark_picture_PictureDecoder_##NAME(JNIEnv* env, jclass, ##__VA_ARGS__)

namespace {
struct Decoder {
  AVCodecContext* c = nullptr;
  AVPacket* packet = nullptr;
  std::deque<AVFrame*> ready;     // decoded, not yet asked for; only the decoding thread
  std::map<int, AVFrame*> given;  // in the player's hands
  int next = 1;
  std::mutex lock;                // guards `given`
  ANativeWindow* window = nullptr;
  jobject surface = nullptr;
  int w = 0, h = 0, space = -1;
};

const int kYV12 = 0x32315659;

// From android/data_space.h, which older NDK levels leave out.
enum {
  ADATASPACE_STANDARD_BT709 = 1 << 16, ADATASPACE_STANDARD_BT601_625 = 2 << 16, ADATASPACE_STANDARD_BT2020 = 6 << 16,
  ADATASPACE_TRANSFER_SMPTE_170M = 3 << 22, ADATASPACE_TRANSFER_ST2084 = 7 << 22, ADATASPACE_TRANSFER_HLG = 8 << 22,
  ADATASPACE_RANGE_FULL = 1 << 27, ADATASPACE_RANGE_LIMITED = 2 << 27
};

typedef int32_t (*SetDataSpace)(ANativeWindow*, int32_t);
SetDataSpace setDataSpace() {  // Android 9 and later
  static SetDataSpace f = reinterpret_cast<SetDataSpace>(dlsym(RTLD_DEFAULT, "ANativeWindow_setBuffersDataSpace"));
  return f;
}

int dataSpace(const AVFrame* f) {
  const int range = f->color_range == AVCOL_RANGE_JPEG ? ADATASPACE_RANGE_FULL : ADATASPACE_RANGE_LIMITED;
  if (f->colorspace == AVCOL_SPC_BT2020_NCL || f->colorspace == AVCOL_SPC_BT2020_CL) {
    const int transfer = f->color_trc == AVCOL_TRC_SMPTE2084 ? ADATASPACE_TRANSFER_ST2084
                       : f->color_trc == AVCOL_TRC_ARIB_STD_B67 ? ADATASPACE_TRANSFER_HLG : ADATASPACE_TRANSFER_SMPTE_170M;
    return ADATASPACE_STANDARD_BT2020 | transfer | range;
  }
  const bool sd = f->colorspace == AVCOL_SPC_BT470BG || f->colorspace == AVCOL_SPC_SMPTE170M ||
                  (f->colorspace == AVCOL_SPC_UNSPECIFIED && f->height < 700);
  return (sd ? ADATASPACE_STANDARD_BT601_625 : ADATASPACE_STANDARD_BT709) | ADATASPACE_TRANSFER_SMPTE_170M | range;
}

// One plane to 8 bits. Every `sx`th sample of every `sy`th line: other colour layouts become 4:2:0.
void plane(const uint8_t* src, int stride, uint8_t* dst, int dstStride, int w, int h, int bits, int sx, int sy) {
  // Four thresholds in turn keep skies from turning into stripes when two bits are dropped.
  static const uint8_t kSpread[2][2] = {{0, 2}, {3, 1}};
  for (int y = 0; y < h; y++, src += static_cast<ptrdiff_t>(stride) * sy, dst += dstStride) {
    if (bits == 8) {
      if (sx == 1) memcpy(dst, src, w);
      else for (int x = 0; x < w; x++) dst[x] = src[x * sx];
      continue;
    }
    const uint16_t* s = reinterpret_cast<const uint16_t*>(src);
    const int shift = bits - 8;
    const uint16_t a = (kSpread[y & 1][0] << shift) >> 2, b = (kSpread[y & 1][1] << shift) >> 2;
    if (sx == 1) {
      int x = 0;
      for (; x + 1 < w; x += 2) {
        const unsigned p = (s[x] + a) >> shift, q = (s[x + 1] + b) >> shift;
        dst[x] = p > 255 ? 255 : p; dst[x + 1] = q > 255 ? 255 : q;
      }
      if (x < w) { const unsigned p = (s[x] + a) >> shift; dst[x] = p > 255 ? 255 : p; }
    } else {
      for (int x = 0; x < w; x++) { const unsigned p = (s[x * sx] + a) >> shift; dst[x] = p > 255 ? 255 : p; }
    }
  }
}

void letGo(JNIEnv* env, Decoder* d) {
  if (d->window) ANativeWindow_release(d->window);
  if (d->surface) env->DeleteGlobalRef(d->surface);
  d->window = nullptr; d->surface = nullptr; d->w = d->h = 0; d->space = -1;
}
}  // namespace

FN(jlong, open, jstring name, jbyteArray extra, jint threads) {
  const char* n = env->GetStringUTFChars(name, nullptr);
  const AVCodec* codec = avcodec_find_decoder_by_name(n);
  env->ReleaseStringUTFChars(name, n);
  if (!codec) return 0;
  Decoder* d = new Decoder();
  d->c = avcodec_alloc_context3(codec);
  d->packet = av_packet_alloc();
  if (extra) {
    const int size = env->GetArrayLength(extra);
    d->c->extradata = static_cast<uint8_t*>(av_mallocz(size + AV_INPUT_BUFFER_PADDING_SIZE));
    d->c->extradata_size = size;
    env->GetByteArrayRegion(extra, 0, size, reinterpret_cast<jbyte*>(d->c->extradata));
  }
  d->c->thread_count = threads;
  d->c->thread_type = FF_THREAD_FRAME | FF_THREAD_SLICE;
  d->c->pkt_timebase = AVRational{1, 1000000};
  if (avcodec_open2(d->c, codec, nullptr) < 0) {
    av_packet_free(&d->packet); avcodec_free_context(&d->c); delete d;
    return 0;
  }
  return reinterpret_cast<jlong>(d);
}

// Takes one packet in and hands at most one picture out. out: {id, width, height, time}. 1: a picture, 0: none yet, -1: a
// packet that made no sense (the next ones may).
FN(jint, decode, jlong ctx, jobject data, jint size, jlong time, jboolean skip, jlongArray out) {
  Decoder* d = reinterpret_cast<Decoder*>(ctx);
  int bad = 0;
  uint8_t* p = static_cast<uint8_t*>(env->GetDirectBufferAddress(data));
  if (p && size > 0 && av_new_packet(d->packet, size) == 0) {  // own copy: decoding goes on after this returns
    memcpy(d->packet->data, p, size);
    d->packet->pts = time;
    d->c->skip_frame = skip ? AVDISCARD_NONREF : AVDISCARD_DEFAULT;
    int r = 0;
    for (int n = 0; n < 64; n++) {
      r = avcodec_send_packet(d->c, d->packet);
      if (r != AVERROR(EAGAIN)) break;
      AVFrame* f = av_frame_alloc();
      if (avcodec_receive_frame(d->c, f) == 0) d->ready.push_back(f); else { av_frame_free(&f); break; }
    }
    if (r < 0 && r != AVERROR(EAGAIN)) bad = 1;
    av_packet_unref(d->packet);
  }
  while (true) {
    AVFrame* f = av_frame_alloc();
    if (avcodec_receive_frame(d->c, f) != 0) { av_frame_free(&f); break; }
    d->ready.push_back(f);
  }
  if (d->ready.empty()) return bad ? -1 : 0;
  AVFrame* f = d->ready.front(); d->ready.pop_front();
  jlong v[4];
  {
    std::lock_guard<std::mutex> g(d->lock);
    d->given[d->next] = f; v[0] = d->next++;
  }
  v[1] = f->width; v[2] = f->height;
  v[3] = f->best_effort_timestamp != AV_NOPTS_VALUE ? f->best_effort_timestamp : time;
  env->SetLongArrayRegion(out, 0, 4, v);
  return 1;
}

FN(void, flush, jlong ctx) {
  Decoder* d = reinterpret_cast<Decoder*>(ctx);
  avcodec_flush_buffers(d->c);
  for (AVFrame* f : d->ready) av_frame_free(&f);
  d->ready.clear();
}

FN(void, drop, jlong ctx, jint id) {
  Decoder* d = reinterpret_cast<Decoder*>(ctx);
  std::lock_guard<std::mutex> g(d->lock);
  auto i = d->given.find(id);
  if (i != d->given.end()) { av_frame_free(&i->second); d->given.erase(i); }
}

FN(jboolean, show, jlong ctx, jint id, jobject surface) {
  Decoder* d = reinterpret_cast<Decoder*>(ctx);
  AVFrame* f = nullptr;
  {
    std::lock_guard<std::mutex> g(d->lock);
    auto i = d->given.find(id);
    if (i != d->given.end()) f = av_frame_clone(i->second);
  }
  if (!f) return JNI_FALSE;
  const AVPixFmtDescriptor* k = av_pix_fmt_desc_get(static_cast<AVPixelFormat>(f->format));
  bool ok = k && (k->flags & AV_PIX_FMT_FLAG_PLANAR) && !(k->flags & (AV_PIX_FMT_FLAG_RGB | AV_PIX_FMT_FLAG_BE)) && k->nb_components >= 3;
  if (ok && (!d->surface || !env->IsSameObject(d->surface, surface))) {
    letGo(env, d);
    d->window = ANativeWindow_fromSurface(env, surface);
    d->surface = env->NewGlobalRef(surface);
  }
  ok = ok && d->window;
  if (ok && (d->w != f->width || d->h != f->height)) {
    ok = ANativeWindow_setBuffersGeometry(d->window, f->width, f->height, kYV12) == 0;
    d->w = f->width; d->h = f->height; d->space = -1;
  }
  const int space = ok ? dataSpace(f) : 0;
  if (ok && space != d->space) { if (setDataSpace()) setDataSpace()(d->window, space); d->space = space; }
  ANativeWindow_Buffer b;
  if (ok && ANativeWindow_lock(d->window, &b, nullptr) == 0 && b.bits) {
    const int bits = k->comp[0].depth, w = f->width < b.width ? f->width : b.width, h = f->height < b.height ? f->height : b.height;
    uint8_t* y = static_cast<uint8_t*>(b.bits);
    const int cs = (b.stride / 2 + 15) & ~15, ch = (b.height + 1) / 2;
    uint8_t* v = y + static_cast<ptrdiff_t>(b.stride) * b.height;
    uint8_t* u = v + static_cast<ptrdiff_t>(cs) * ch;
    const int sx = k->log2_chroma_w ? 1 : 2, sy = k->log2_chroma_h ? 1 : 2;
    plane(f->data[0], f->linesize[0], y, b.stride, w, h, bits, 1, 1);
    plane(f->data[1], f->linesize[1], u, cs, (w + 1) / 2, (h + 1) / 2, bits, sx, sy);
    plane(f->data[2], f->linesize[2], v, cs, (w + 1) / 2, (h + 1) / 2, bits, sx, sy);
    ok = ANativeWindow_unlockAndPost(d->window) == 0;
  } else ok = false;
  av_frame_free(&f);
  return ok ? JNI_TRUE : JNI_FALSE;
}

FN(void, close, jlong ctx) {
  Decoder* d = reinterpret_cast<Decoder*>(ctx);
  letGo(env, d);
  for (AVFrame* f : d->ready) av_frame_free(&f);
  for (auto& i : d->given) av_frame_free(&i.second);
  av_packet_free(&d->packet);
  avcodec_free_context(&d->c);
  delete d;
}
