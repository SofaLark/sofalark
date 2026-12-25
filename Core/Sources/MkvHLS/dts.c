#include "dts.h"
#include "dtstables.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#define CH 5
#define BANDS 32
#define ROWS (DTS_MAX / BANDS) /* samples per band and frame */
#define PI 3.14159265358979323846

typedef struct { const uint8_t *p; size_t n, at; int bad; } Bits; /* at counts bits */

static uint32_t get(Bits *b, int n) {
    if (n <= 0) return 0;
    if (b->at + (size_t)n > b->n * 8) { b->bad = 1; b->at = b->n * 8; return 0; }
    uint32_t v = 0;
    while (n > 0) {
        int have = 8 - (int)(b->at & 7), take = n < have ? n : have;
        v = v << take | ((b->p[b->at >> 3] >> (have - take)) & ((1u << take) - 1));
        b->at += (size_t)take; n -= take;
    }
    return v;
}
static int32_t get_signed(Bits *b, int n) { uint32_t v = get(b, n), top = 1u << (n - 1); return (int32_t)(v ^ top) - (int32_t)top; }

typedef struct {
    float x[512], z[64]; int pos; /* the filter bank's memory */
} Bank;

struct Dts {
    int16_t node[BOOKS][2]; int16_t (*tree)[2]; /* the code books as one forest: >= 0 next node, < 0 value */
    float cosine[2][16][16], sum[16], diff[16];
    Bank bank[CH];
    float past[CH][BANDS][4];     /* the last four samples of each band, for the prediction */
    float low[8];                 /* the last LFE samples */
    float band[CH][ROWS][BANDS];
    float out[CH + 1][DTS_MAX], spare[DTS_MAX];
};

/* ---- code books ---- */
#define LEAF(v) ((int16_t)(-1 - ((v) + 128)))
static int grow_trees(Dts *d) {
    int cap = 2 * (int)(sizeof book_value / sizeof *book_value) + BOOKS, used = 0;
    if (!(d->tree = calloc((size_t)cap, sizeof *d->tree))) return 0;
    for (int k = 0; k < BOOKS; k++) {
        int root = used++;
        d->node[k][0] = (int16_t)root;
        for (int i = book_at[k][0]; i < book_at[k][0] + book_at[k][1]; i++) {
            int len = (int)(book_code[i] >> 16), at = root; uint32_t code = book_code[i] & 0xffff;
            while (len-- > 1) {
                int16_t *next = &d->tree[at][(code >> len) & 1];
                if (!*next) *next = (int16_t)used++;
                at = *next;
            }
            d->tree[at][code & 1] = LEAF(book_value[i]);
        }
    }
    return used <= cap;
}
static int symbol(Dts *d, Bits *b, int book) {
    int at = d->node[book][0];
    for (;;) {
        at = d->tree[at][get(b, 1)];
        if (at < 0) return -1 - at - 128;
        if (!at || b->bad) { b->bad = 1; return 0; }
    }
}

/* ---- filters ---- */
static void make_cosines(Dts *d) {
    for (int k = 0; k < 16; k++) {
        for (int i = 0; i < 16; i++) {
            d->cosine[0][k][i] = (float)cos((2 * i + 1) * (2 * k + 1) * PI / 64);
            d->cosine[1][k][i] = (float)cos(i * (2 * k + 1) * PI / 32);
        }
        d->sum[k] = (float)(0.25 / (2 * cos((2 * k + 1) * PI / 128)));
        d->diff[k] = (float)(-0.25 / (2 * sin((2 * k + 1) * PI / 128)));
    }
}
/* C.2.5: 32 bands back to 32 samples. */
static void synth(const Dts *d, Bank *m, const float *fir, const float *in, float *out) {
    m->pos = (m->pos - 32) & 511;
    float *x = m->x + m->pos;
    for (int k = 0; k < 16; k++) {
        float a = 0, b = in[0];
        for (int i = 0; i < 16; i++) a += (in[2 * i] + in[2 * i + 1]) * d->cosine[0][k][i];
        for (int i = 1; i < 16; i++) b += (in[2 * i] + in[2 * i - 1]) * d->cosine[1][k][i];
        x[k] = (a + b) * d->sum[k];
        x[31 - k] = (a - b) * d->diff[k];
    }
    for (int i = 0; i < 32; i++) {
        float s = m->z[i], t = 0;
        int p = m->pos + i, q = m->pos + 31 - i;
        for (int j = 0; j < 512; j += 64) {
            float u = m->x[(p + j) & 511], v = m->x[(q + j) & 511];
            /* the second half of the window looks 32 further back */
            s += fir[i + j] * (u - v);
            t += fir[32 + i + j] * (-u - v);
        }
        out[i] = s;
        m->z[i] = t;
    }
}

/* ---- one frame ---- */
typedef struct { int samples; uint8_t have; } Layout;
static const uint8_t layouts[10][CH] = { /* 5.3.1, table 5-4: which speaker each channel is for */
    { DTS_C }, { DTS_L, DTS_R }, { DTS_L, DTS_R }, { DTS_L, DTS_R }, { DTS_L, DTS_R }, { DTS_C, DTS_L, DTS_R }, { DTS_L, DTS_R, DTS_LS },
    { DTS_C, DTS_L, DTS_R, DTS_LS }, { DTS_L, DTS_R, DTS_LS, DTS_RS }, { DTS_C, DTS_L, DTS_R, DTS_LS, DTS_RS } };
static const uint8_t channel_count[10] = { 1, 2, 2, 2, 2, 3, 3, 4, 4, 5 };
static const int rates[16] = { 0, 8000, 16000, 32000, 0, 0, 11025, 22050, 44100, 0, 0, 12000, 24000, 48000, 0, 0 };
static const uint8_t levels[8] = { 1, 3, 5, 7, 9, 13, 17, 25 }, block_bits[8] = { 0, 7, 10, 12, 13, 15, 17, 19 };
static const uint8_t choices[10] = { 1, 3, 3, 3, 3, 7, 7, 7, 7, 7 }; /* code books per resolution; one more value: no book */
static const float adjust[4] = { 1.f, 1.125f, 1.25f, 1.4375f };

static int scale(Dts *d, Bits *b, int how, int *sum, float *out) {
    if (how < 5) *sum += symbol(d, b, BOOK_SCALES + how); else *sum = (int)get(b, how + 1);
    if (*sum < 0 || *sum > (how == 6 ? 124 : 62)) return 0;
    *out = (float)(how == 6 ? rms7 : rms6)[*sum];
    return 1;
}

/* The next sample of a band; w: it was sent as the difference from a prediction. */
static inline float step_on(float *past, float v, const int16_t *w) {
    if (w) v += (past[0] * w[0] + past[1] * w[1] + past[2] * w[2] + past[3] * w[3]) / 8192.f;
    if (!(v < 3e7f && v > -3e7f)) v = 0; /* only damaged sound gets this loud: it must not ring on for ever */
    past[3] = past[2]; past[2] = past[1]; past[1] = past[0]; past[0] = v;
    return v;
}

int dts_packet(Dts *d, const uint8_t *data, size_t size, DtsFrame *f) {
    memset(f, 0, sizeof *f);
    Bits b = { data, size, 0, 0 };
    if (size < 16 || get(&b, 32) != 0x7FFE8001u) return 0;
    int normal = (int)get(&b, 1), shortage = (int)get(&b, 5), crc = (int)get(&b, 1), rows = (int)get(&b, 7) + 1, bytes = (int)get(&b, 14) + 1;
    int mode = (int)get(&b, 6), rate = rates[get(&b, 4)], speed = (int)get(&b, 5);
    get(&b, 1);
    int drc = (int)get(&b, 1);
    get(&b, 1 + 1 + 1 + 3 + 1); /* time stamp, auxiliary data, HDCD, extensions */
    int often = (int)get(&b, 1), lfe = (int)get(&b, 2), history = (int)get(&b, 1);
    if (crc) get(&b, 16);
    const float *fir = get(&b, 1) ? fir_exact : fir_plain;
    int version = (int)get(&b, 4);
    get(&b, 2 + 3);
    int front = (int)get(&b, 1), rear = (int)get(&b, 1);
    get(&b, 4);
    (void)shortage;
    if (b.bad || mode > 9 || !rate || lfe == 3 || rows < 6 || rows > ROWS || (normal && rows % 8) || version > 7 || bytes < 96) return 0;
    if ((size_t)bytes < size) b.n = (size_t)bytes; /* what follows is an extension */

    int parts = (int)get(&b, 4) + 1, n = (int)get(&b, 3) + 1;
    if (n != channel_count[mode]) return 0;
    int bands[CH], coded[CH], joint[CH], tbook[CH], sbook[CH], bbook[CH], book[CH][11];
    float gain[CH][11];
    for (int c = 0; c < n; c++) if ((bands[c] = (int)get(&b, 5) + 2) > BANDS) return 0;
    for (int c = 0; c < n; c++) if ((coded[c] = (int)get(&b, 5) + 1) > bands[c]) coded[c] = bands[c];
    for (int c = 0; c < n; c++) if ((joint[c] = (int)get(&b, 3)) > n || joint[c] == c + 1) return 0;
    for (int c = 0; c < n; c++) tbook[c] = (int)get(&b, 2);
    for (int c = 0; c < n; c++) if ((sbook[c] = (int)get(&b, 3)) == 7) return 0;
    for (int c = 0; c < n; c++) if ((bbook[c] = (int)get(&b, 3)) == 7) return 0;
    for (int i = 0; i < 10; i++) for (int c = 0; c < n; c++) book[c][i + 1] = (int)get(&b, i == 0 ? 1 : i < 5 ? 2 : 3);
    for (int i = 0; i < 10; i++) for (int c = 0; c < n; c++) gain[c][i + 1] = book[c][i + 1] < choices[i] ? adjust[get(&b, 2)] : 1.f;
    if (crc) get(&b, 16);
    if (b.bad) return 0;
    if (!history) memset(d->past, 0, sizeof d->past);

    const uint32_t *steps = speed == 31 ? step_lossless : step_lossy;
    int row = 0, nlow = 0, per_low = lfe == 1 ? 128 : 64;
    float lows[8 + 2 * ROWS];
    memcpy(lows, d->low, sizeof d->low);
    memset(d->band, 0, sizeof d->band);

    for (int part = 0; part < parts; part++) {
        int eights = (int)get(&b, 2) + 1, extra = (int)get(&b, 3);
        uint8_t predicted[CH][BANDS] = { { 0 } }, bitsof[CH][BANDS] = { { 0 } }, turn[CH][BANDS] = { { 0 } };
        uint16_t vec[CH][BANDS];
        float sc[CH][BANDS][2], js[CH][BANDS];
        if (row + eights * 8 > rows) return 0;
        for (int c = 0; c < n; c++) for (int k = 0; k < bands[c]; k++) predicted[c][k] = (uint8_t)get(&b, 1);
        for (int c = 0; c < n; c++) for (int k = 0; k < bands[c]; k++) if (predicted[c][k]) vec[c][k] = (uint16_t)get(&b, 12);
        for (int c = 0; c < n; c++) for (int k = 0; k < coded[c]; k++) {
            int v = bbook[c] < 5 ? symbol(d, &b, BOOK_ABITS + bbook[c]) : (int)get(&b, bbook[c] - 1);
            if (v > 26) return 0;
            bitsof[c][k] = (uint8_t)v;
        }
        if (eights > 1) for (int c = 0; c < n; c++) for (int k = 0; k < coded[c]; k++) if (bitsof[c][k]) turn[c][k] = (uint8_t)symbol(d, &b, BOOK_TMODE + tbook[c]);
        memset(sc, 0, sizeof sc);
        for (int c = 0; c < n; c++) {
            int sum = 0;
            for (int k = 0; k < bands[c]; k++) {
                if (k < coded[c] && !bitsof[c][k]) continue;
                if (!scale(d, &b, sbook[c], &sum, &sc[c][k][0])) return 0;
                sc[c][k][1] = sc[c][k][0];
                if (k < coded[c] && turn[c][k] && !scale(d, &b, sbook[c], &sum, &sc[c][k][1])) return 0;
            }
        }
        int jbook[CH] = { 0 };
        for (int c = 0; c < n; c++) if (joint[c] && (jbook[c] = (int)get(&b, 3)) == 7) return 0;
        for (int c = 0; c < n; c++) if (joint[c]) for (int k = bands[c]; k < bands[joint[c] - 1]; k++) {
            int v = 64 + (jbook[c] < 5 ? symbol(d, &b, BOOK_SCALES + jbook[c]) : (int)get(&b, jbook[c] + 1));
            if (v < 0 || v > 128) return 0;
            js[c][k] = joint_scale[v];
        }
        if (drc) get(&b, 8); /* a quieter mix for small speakers: not applied, the film sounds as it was mixed */
        if (crc) get(&b, 16);

        for (int c = 0; c < n; c++) for (int k = coded[c]; k < bands[c]; k++) {
            const int8_t *v = high_vq[get(&b, 10)];
            float *past = d->past[c][k];
            for (int i = 0; i < eights * 8; i++) d->band[c][row + i][k] = step_on(past, (float)v[i] * sc[c][k][0] / 16.f, predicted[c][k] ? predict_vq[vec[c][k]] : NULL);
        }
        if (lfe) {
            int count = 2 * lfe * eights;
            int8_t raw[16];
            for (int i = 0; i < count; i++) raw[i] = (int8_t)get(&b, 8);
            uint32_t at = get(&b, 8);
            if (at > 127) return 0;
            for (int i = 0; i < count && nlow < 2 * ROWS; i++) lows[8 + nlow++] = (float)raw[i] * (float)rms7[at] * .035f;
        }
        for (int e = 0; e < eights; e++, row += 8) {
            for (int c = 0; c < n; c++) for (int k = 0; k < coded[c]; k++) {
                int bits = bitsof[c][k], q[8];
                float *past = d->past[c][k], s = 0;
                if (!bits) memset(q, 0, sizeof q);
                else {
                    s = (float)steps[bits] / 4194304.f * sc[c][k][turn[c][k] && e >= turn[c][k]];
                    if (bits <= 10 && book[c][bits] < choices[bits - 1]) {
                        static const uint8_t first[11] = { 0, BOOK_Q3, BOOK_Q5, BOOK_Q7, BOOK_Q9, BOOK_Q13, BOOK_Q17, BOOK_Q25, BOOK_Q33, BOOK_Q65, BOOK_Q129 };
                        for (int i = 0; i < 8; i++) q[i] = symbol(d, &b, first[bits] + book[c][bits]);
                        s *= gain[c][bits];
                    } else if (bits <= 7) {
                        for (int i = 0; i < 8; i += 4) {
                            uint32_t v = get(&b, block_bits[bits]);
                            for (int j = 0; j < 4; j++) { q[i + j] = (int)(v % levels[bits]) - levels[bits] / 2; v /= levels[bits]; }
                            if (v) return 0;
                        }
                    } else for (int i = 0; i < 8; i++) q[i] = get_signed(&b, bits - 3);
                }
                const int16_t *w = predicted[c][k] ? predict_vq[vec[c][k]] : NULL;
                for (int i = 0; i < 8; i++) d->band[c][row + i][k] = step_on(past, (float)q[i] * s, w);
            }
            if ((e == eights - 1 || often) && get(&b, 16) != 0xFFFF) return 0;
        }
        for (int c = 0; c < n; c++) {
            if (joint[c]) for (int k = bands[c]; k < bands[joint[c] - 1]; k++)
                for (int i = row - eights * 8; i < row; i++) d->band[c][i][k] = d->band[joint[c] - 1][i][k] * js[c][k];
        }
        /* bands that came from another channel, or are silent, are what the next frame predicts from, too */
        for (int c = 0; c < n; c++) for (int k = bands[c]; k < BANDS; k++) for (int i = 0; i < 4; i++) d->past[c][k][i] = d->band[c][row - 1 - i][k];
        if (b.bad) return 0;
        (void)extra;
    }

    /* sum and difference back to two speakers */
    for (int pair = 0; pair < 2; pair++) {
        int a = pair ? n - 2 : (mode == 5 || mode == 7 || mode == 9);
        if (pair ? !(rear && mode >= 8) : !((front || mode == 3) && mode > 0)) continue;
        for (int i = 0; i < row; i++) for (int k = 0; k < BANDS; k++) {
            float s = d->band[a][i][k], t = d->band[a + 1][i][k];
            d->band[a][i][k] = s + t; d->band[a + 1][i][k] = s - t;
        }
    }
    float unit = 1.f / (32768.f * 1.41421356237f);
    for (int c = 0; c < n; c++) {
        for (int i = 0; i < row; i++) synth(d, &d->bank[c], fir, d->band[c][i], d->out[c] + i * 32);
        for (int i = 0; i < row * 32; i++) d->out[c][i] *= unit;
        f->sound[layouts[mode][c]] = d->out[c];
    }
    if (mode == 6 || mode == 7) { /* one speaker behind: both, quieter */
        for (int i = 0; i < row * 32; i++) d->out[n - 1][i] *= .70710678f;
        f->sound[DTS_RS] = d->out[n - 1];
    }
    if (lfe) {
        const float *w = lfe == 1 ? fir_lfe128 : fir_lfe64;
        int taps = 512 / per_low;
        for (int i = 0; i < row * 32; i++) {
            int at = i / per_low, k = i % per_low;
            float s = 0;
            if (at < nlow) for (int j = 0; j < taps; j++) s += w[j * per_low + k] * lows[8 + at - j];
            d->out[CH][i] = s / 8388608.f;
        }
        memcpy(d->low, lows + nlow, sizeof d->low);
        f->sound[DTS_LFE] = d->out[CH];
    }
    f->samples = row * 32; f->rate = rate; f->channels = n + (lfe > 0);
    return row > 0;
}

Dts *dts_open(void) {
    Dts *d = calloc(1, sizeof *d);
    if (!d) return NULL;
    if (!grow_trees(d)) { dts_close(d); return NULL; }
    make_cosines(d);
    return d;
}
void dts_close(Dts *d) { if (d) free(d->tree); free(d); }
void dts_reset(Dts *d) {
    memset(d->bank, 0, sizeof d->bank); memset(d->past, 0, sizeof d->past); memset(d->low, 0, sizeof d->low);
}
