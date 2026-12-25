#include "soundconv.h"
#include "ac3enc.h"
#include "dts.h"
#define MINIMP3_IMPLEMENTATION
#define MINIMP3_FLOAT_OUTPUT
#include "minimp3.h" /* public domain (CC0) */
#include <opus_multistream.h>

#include <math.h>
#include <stdlib.h>
#include <string.h>

/* To build Sofalark without DTS: define NO_DTS in Package.swift. Such films then play without sound, with a note. */
#ifdef NO_DTS
#define HAVE_DTS 0
#else
#define HAVE_DTS 1
#endif

#define MAX_JUMP (SC_RATE / 20) /* times in the file may be this far off (50 ms) before silence is added or sound dropped */
#define TAPS 32                 /* of the resampler, each side of a sample: 16 */
#define PHASES 256
#define PI 3.14159265358979323846

enum { DTS = 1, MP3, PCM, OPUS };
#define CAP 5760 /* samples of the longest packet part, per speaker */
enum { L, C, R, LS, RS, LFE }; /* Dolby's order */

struct SoundConv {
    int kind, depth, rate, channels; /* as the file says */
    int out;                         /* 2 or 6 */
    Dts *dts; mp3dec_t mp3; OpusMSDecoder *opus;
    Ac3 *enc;
    /* resampling: what is still needed of the input, and where the next sample is taken */
    float *wait[6]; int waiting, wait_cap; double take; int from_rate;
    float fir[PHASES + 1][TAPS];
    float *fifo[6]; int have, cap;   /* 48 kHz samples not encoded yet */
    int64_t at, in_at;               /* number of the first sample in fifo; where the next one belongs */
    int started;
    uint8_t silent[AC3_BYTES]; size_t silent_len;
};

static int kind_of(const char *c, int depth) {
    if (HAVE_DTS && !strncmp(c, "A_DTS", 5) && strcmp(c, "A_DTS/LOSSLESS") && strcmp(c, "A_DTS/EXPRESS")) return DTS;
    if (!strcmp(c, "A_MPEG/L3") || !strcmp(c, "A_MPEG/L2")) return MP3; /* minimp3 reads both */
    if (!strcmp(c, "A_OPUS")) return OPUS;
    if (!strcmp(c, "A_PCM/INT/LIT") && (depth == 16 || depth == 24)) return PCM;
    return 0;
}
int sc_supported(const char *codec, int depth) { return kind_of(codec, depth) != 0; }

static int room(float **b, int channels, int *cap, int want) {
    if (want <= *cap) return 1;
    for (int c = 0; c < channels; c++) {
        float *p = realloc(b[c], sizeof(float) * (size_t)want * 2);
        if (!p) return 0;
        b[c] = p;
    }
    *cap = want * 2;
    return 1;
}
static void drop(SoundConv *s, int n) {
    for (int c = 0; c < s->out; c++) memmove(s->fifo[c], s->fifo[c] + n, sizeof(float) * (size_t)(s->have - n));
    s->have -= n; s->at += n;
}
static int silence(SoundConv *s, int n) {
    if (!room(s->fifo, s->out, &s->cap, s->have + n)) return -1;
    for (int c = 0; c < s->out; c++) memset(s->fifo[c] + s->have, 0, sizeof(float) * (size_t)n);
    s->have += n; s->in_at += n;
    return 0;
}

/* ---- another rate to 48 kHz ---- */
static void make_fir(SoundConv *s, int rate) {
    double cut = rate > SC_RATE ? .95 * SC_RATE / rate : .95;
    for (int p = 0; p <= PHASES; p++) {
        double sum = 0;
        for (int t = 0; t < TAPS; t++) {
            double x = t - (TAPS / 2 - 1) - (double)p / PHASES, w = .5 + .5 * cos(PI * x / (TAPS / 2 + 1));
            double v = fabs(x) < 1e-9 ? cut : sin(PI * cut * x) / (PI * x);
            s->fir[p][t] = (float)(v * w); sum += v * w;
        }
        for (int t = 0; t < TAPS; t++) s->fir[p][t] = (float)(s->fir[p][t] / sum);
    }
    s->from_rate = rate; s->waiting = TAPS / 2 - 1; s->take = 0;
}
static int resample(SoundConv *s, float *const *in, int n, int rate) {
    if (rate != s->from_rate) {
        make_fir(s, rate);
        if (!room(s->wait, s->out, &s->wait_cap, 4096)) return -1;
        for (int c = 0; c < s->out; c++) memset(s->wait[c], 0, sizeof(float) * TAPS);
    }
    double step = (double)rate / SC_RATE;
    if (!room(s->wait, s->out, &s->wait_cap, s->waiting + n) || !room(s->fifo, s->out, &s->cap, s->have + (int)(n / step) + 8)) return -1;
    for (int c = 0; c < s->out; c++) memcpy(s->wait[c] + s->waiting, in[c], sizeof(float) * (size_t)n);
    s->waiting += n;
    while ((int)s->take + TAPS <= s->waiting) {
        int i = (int)s->take;
        double f = (s->take - i) * PHASES;
        int p = (int)f;
        float g = (float)(f - p), *a = s->fir[p], *b = s->fir[p + 1];
        for (int c = 0; c < s->out; c++) {
            float v = 0, *x = s->wait[c] + i;
            for (int t = 0; t < TAPS; t++) v += x[t] * (a[t] + g * (b[t] - a[t]));
            s->fifo[c][s->have] = v;
        }
        s->have++; s->in_at++; s->take += step;
    }
    int used = (int)s->take;
    if (used > s->waiting) used = s->waiting;
    for (int c = 0; c < s->out; c++) memmove(s->wait[c], s->wait[c] + used, sizeof(float) * (size_t)(s->waiting - used));
    s->waiting -= used; s->take -= used;
    return 0;
}

/* ---- decoded sound ---- */
static int encode(SoundConv *s, sc_frame_fn out, void *ctx) {
    uint8_t frame[AC3_BYTES];
    int done = 0, rc = 0;
    while (rc >= 0 && s->have - done >= SC_FRAME) {
        const float *in[6];
        for (int c = 0; c < s->out; c++) in[c] = s->fifo[c] + done;
        size_t n = ac3_encode(s->enc, in, frame);
        int64_t at = s->at + done - AC3_DELAY; /* the time it really stands for */
        done += SC_FRAME;
        rc = out(ctx, frame, n, at);
    }
    if (done) drop(s, done);
    return rc;
}

/* Speakers of the film to the 2 or 6 that go out, then to 48 kHz. in: L C R Ls Rs LFE, NULL where the film has none. */
static int take(SoundConv *s, const float *const *in, int n, int rate, int64_t want) {
    float *to[6], *mem = malloc(sizeof(float) * (size_t)n * 6);
    if (!mem) return -1;
    for (int c = 0; c < 6; c++) to[c] = mem + c * n;
    const float half = .70710678f;
    if (s->out == 6) for (int c = 0; c < 6; c++) { if (in[c]) memcpy(to[c], in[c], sizeof(float) * (size_t)n); else memset(to[c], 0, sizeof(float) * (size_t)n); }
    else for (int i = 0; i < n; i++) {
        float mid = in[C] ? in[C][i] * half : 0, l = in[L] ? in[L][i] : 0, r = in[R] ? in[R][i] : 0;
        float a = l + mid + (in[LS] ? in[LS][i] * half : 0), b = r + mid + (in[RS] ? in[RS][i] * half : 0);
        to[0][i] = a > 1 ? 1 : a < -1 ? -1 : a; to[1][i] = b > 1 ? 1 : b < -1 ? -1 : b;
    }
    int rc = 0;
    if (want >= 0) {
        if (!s->started) { s->started = 1; s->at = s->in_at = want; s->have = 0; }
        int64_t held = rate == SC_RATE || rate != s->from_rate ? 0 : (int64_t)((s->waiting - s->take - (TAPS / 2 - 1)) * SC_RATE / rate), off = want - (s->in_at + held);
        if (off > MAX_JUMP) rc = silence(s, (int)(off > 30 * SC_RATE ? 30 * SC_RATE : off));
        else if (off < -MAX_JUMP) { free(mem); return 0; } /* heard already */
    }
    if (rc >= 0) {
        if (rate == SC_RATE) {
            if (!room(s->fifo, s->out, &s->cap, s->have + n)) rc = -1;
            else { for (int c = 0; c < s->out; c++) memcpy(s->fifo[c] + s->have, to[c], sizeof(float) * (size_t)n); s->have += n; s->in_at += n; }
        } else rc = resample(s, to, n, rate);
    }
    free(mem);
    return rc;
}

/* The speakers of a packet. Returns samples per speaker; 0 = nothing. buf holds them for PCM and MP3. */
static int decode(SoundConv *s, const uint8_t **p, size_t *len, const float *in[6], int *rate, float *buf, int cap) {
    memset(in, 0, 6 * sizeof *in);
    if (s->kind == DTS) {
        DtsFrame f;
        if (*len < 16) { *len = 0; return 0; }
        /* several frames in one packet are possible: go on after this one */
        size_t bytes = ((size_t)((*p)[5] & 3) << 12 | (size_t)(*p)[6] << 4 | (*p)[7] >> 4) + 1;
        int ok = dts_packet(s->dts, *p, *len, &f);
        size_t skip = ok && bytes < *len ? bytes : *len;
        *p += skip; *len -= skip;
        if (!ok) return 0;
        in[L] = f.sound[DTS_L]; in[R] = f.sound[DTS_R]; in[C] = f.sound[DTS_C]; in[LFE] = f.sound[DTS_LFE]; in[LS] = f.sound[DTS_LS]; in[RS] = f.sound[DTS_RS];
        *rate = f.rate;
        return f.samples;
    }
    if (s->kind == MP3) {
        mp3dec_frame_info_t info;
        float x[MINIMP3_MAX_SAMPLES_PER_FRAME];
        int n = mp3dec_decode_frame(&s->mp3, *p, (int)*len, x, &info);
        size_t skip = info.frame_bytes > 0 ? (size_t)info.frame_bytes : *len;
        *p += skip; *len -= skip;
        if (n <= 0 || n > cap) return 0;
        for (int i = 0; i < n; i++) { buf[i] = x[i * info.channels]; buf[cap + i] = x[i * info.channels + info.channels - 1]; }
        in[L] = buf; in[R] = buf + cap; *rate = info.hz;
        return n;
    }
    if (s->kind == OPUS) {
        /* the order Opus has them in; 7.1 has two more behind, which join the surround speakers */
        static const uint8_t to[9][8] = { { 0 }, { C }, { L, R }, { L, C, R }, { L, R, LS, RS }, { L, C, R, LS, RS }, { L, C, R, LS, RS, LFE }, { 0 }, { L, C, R, LS, RS, LS, RS, LFE } };
        float *x = malloc(sizeof(float) * CAP * 8);
        int n = x ? opus_multistream_decode_float(s->opus, *p, *len > 1 << 20 ? 0 : (opus_int32)*len, x, CAP, 0) : 0;
        *len = 0;
        if (n > 0) for (int c = 0; c < s->channels; c++) {
            int q = to[s->channels][c];
            float *o = buf + q * cap;
            if (!in[q]) memset(o, 0, sizeof(float) * (size_t)n);
            for (int i = 0; i < n; i++) o[i] += x[i * s->channels + c] * (s->channels == 8 && (q == LS || q == RS) ? .70710678f : 1.f);
            in[q] = o;
        }
        free(x);
        *rate = SC_RATE;
        return n > 0 ? n : 0;
    }
    static const uint8_t order[7][6] = { { 0 }, { C }, { L, R }, { L, R, C }, { L, R, LS, RS }, { L, R, C, LS, RS }, { L, R, C, LFE, LS, RS } };
    int b = s->depth / 8, n = (int)(*len / (size_t)(b * s->channels));
    if (n > cap) n = cap;
    for (int c = 0; c < s->channels; c++) {
        float *o = buf + c * cap;
        for (int i = 0; i < n; i++) {
            const uint8_t *q = *p + (i * s->channels + c) * b;
            o[i] = b == 2 ? (float)(int16_t)(q[0] | q[1] << 8) / 32768.f : (float)((int32_t)((uint32_t)q[0] << 8 | (uint32_t)q[1] << 16 | (uint32_t)q[2] << 24) >> 8) / 8388608.f;
        }
        in[order[s->channels][c]] = o;
    }
    *p += (size_t)(n * b * s->channels); *len -= (size_t)(n * b * s->channels);
    if (!n) *len = 0;
    *rate = s->rate;
    return n;
}

int sc_packet(SoundConv *s, const uint8_t *data, size_t len, int64_t ns, sc_frame_fn out, void *ctx) {
    float *buf = malloc(sizeof(float) * CAP * 6);
    if (!buf) return -1;
    int64_t want = (int64_t)floor((double)ns * SC_RATE / 1e9 + .5);
    if (want < 0) want = 0;
    int rc = 0;
    while (rc >= 0 && len) {
        const float *in[6];
        int rate = 0, n = decode(s, &data, &len, in, &rate, buf, CAP);
        if (!n || rate < 8000 || rate > 192000) continue;
        if ((rc = take(s, in, n, rate, want)) < 0) break;
        want = -1; /* only the first frame of a packet has a time */
        int64_t rest = s->at % SC_FRAME; /* after a start: begin on the next multiple, so frames never overlap */
        if (rest) { int k = (int)(SC_FRAME - rest); if (s->have < k) continue; drop(s, k); }
        rc = encode(s, out, ctx);
    }
    free(buf);
    return rc;
}

int sc_finish(SoundConv *s, sc_frame_fn out, void *ctx) {
    int rc = 0;
    if (s->started && s->have && s->at % SC_FRAME == 0) {
        if (s->have % SC_FRAME) rc = silence(s, SC_FRAME - s->have % SC_FRAME);
        if (rc >= 0) rc = encode(s, out, ctx);
    }
    sc_reset(s);
    return rc;
}

void sc_reset(SoundConv *s) {
    if (s->dts) dts_reset(s->dts);
    if (s->opus) opus_multistream_decoder_ctl(s->opus, OPUS_RESET_STATE);
    mp3dec_init(&s->mp3);
    ac3_reset(s->enc);
    s->have = s->waiting = s->from_rate = s->started = 0; s->at = s->in_at = 0;
}

static int keep(void *ctx, const uint8_t *d, size_t n, int64_t at) {
    SoundConv *s = ctx; (void)at;
    memcpy(s->silent, d, n); s->silent_len = n;
    return 0;
}

SoundConv *sc_open(const char *codec, int depth, const uint8_t *setup, size_t setup_len, int rate, int channels, const uint8_t *first, size_t len) {
    int kind = kind_of(codec, depth);
    if (!kind || rate <= 0 || rate > 192000 || (kind == PCM && (channels < 1 || channels > 6))) return NULL;
    SoundConv *s = calloc(1, sizeof *s);
    if (!s) return NULL;
    s->kind = kind; s->depth = depth; s->rate = rate; s->channels = channels;
    if (kind == DTS && !(s->dts = dts_open())) { sc_close(s); return NULL; }
    mp3dec_init(&s->mp3);
    if (kind == DTS) { /* more than two speakers in the film: 5.1 */
        DtsFrame f;
        if (!dts_packet(s->dts, first, len, &f)) { sc_close(s); return NULL; } /* no core: a kind of DTS we don't know */
        channels = f.channels;
    }
    if (kind == OPUS) { /* RFC 7845, 5.1 */
        uint8_t map[8] = { 0, 1 };
        int streams = 1, pairs, bad = 0;
        channels = setup_len >= 19 && !memcmp(setup, "OpusHead", 8) ? setup[9] : 0;
        pairs = channels - 1;
        if (channels && setup[18]) { /* more than two speakers */
            if (channels > 8 || setup_len < 21 + (size_t)channels) channels = 0;
            else { streams = setup[19]; pairs = setup[20]; memcpy(map, setup + 21, (size_t)channels); }
        } else if (channels > 2) channels = 0;
        s->channels = channels;
        if (channels && channels != 7) s->opus = opus_multistream_decoder_create(SC_RATE, channels, streams, pairs, map, &bad);
        if (!s->opus || bad) { sc_close(s); return NULL; }
    }
    s->out = kind != MP3 && channels > 2 ? 6 : 2;
    if (!(s->enc = ac3_open(s->out)) || silence(s, SC_FRAME) < 0 || encode(s, keep, s) < 0) { sc_close(s); return NULL; }
    sc_reset(s);
    return s;
}
const uint8_t *sc_sample_frame(const SoundConv *s, size_t *len) { *len = s->silent_len; return s->silent; }

void sc_close(SoundConv *s) {
    if (!s) return;
    dts_close(s->dts); ac3_close(s->enc); if (s->opus) opus_multistream_decoder_destroy(s->opus);
    for (int c = 0; c < 6; c++) { free(s->fifo[c]); free(s->wait[c]); }
    free(s);
}
