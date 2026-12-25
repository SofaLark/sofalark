#include "ac3enc.h"
#include "ac3tables.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#define PI 3.14159265358979323846
#define BLOCKS 6
#define N 256
#define WIDE 48              /* chbwcod: sound up to 20 kHz */
#define TOP (37 + 3 * (WIDE + 12))
#define LFE_TOP 7

enum { REUSE, D15, D25, D45 };

struct Ac3 {
    int channels, main; /* main: without the LFE */
    size_t bytes;
    int kbit_code;
    float window[N];
    float re[128], im[128];     /* twiddles of the transform */
    float fre[64], fim[64];     /* and of the FFT inside it */
    uint8_t band_of[N + 1], band_at[51];
    float last[6][N];
    float coef[BLOCKS][6][N];
    uint8_t ex[BLOCKS][6][N], how[BLOCKS][6];
    int psd[BLOCKS][6][N], mask[BLOCKS][6][50];
    uint8_t bap[BLOCKS][6][N];
};

/* ---- transform ---- */
static void fft128(const Ac3 *a, float *r, float *i) {
    for (int n = 1, j = 0; n < 128; n++) {
        int b = 64;
        for (; j & b; b >>= 1) j ^= b;
        j ^= b;
        if (n < j) { float t = r[n]; r[n] = r[j]; r[j] = t; t = i[n]; i[n] = i[j]; i[j] = t; }
    }
    for (int len = 2; len <= 128; len <<= 1) for (int s = 0; s < 128; s += len) for (int k = 0; k < len / 2; k++) {
        float c = a->fre[k * (128 / len)], d = a->fim[k * (128 / len)];
        int p = s + k, q = p + len / 2;
        float x = r[q] * c - i[q] * d, y = r[q] * d + i[q] * c;
        r[q] = r[p] - x; i[q] = i[p] - y; r[p] += x; i[p] += y;
    }
}
/* 7.9.? of the standard, long blocks only: 512 samples in (before, now), 256 values out. */
static void transform(const Ac3 *a, const float *before, const float *now, float *out) {
    float u[N], r[128], i[128];
    for (int n = 0; n < 128; n++) { /* window and fold */
        float aa = before[n] * a->window[n], b = before[N - 1 - n] * a->window[N - 1 - n];
        float c = now[127 - n] * a->window[128 + n], d = now[128 + n] * a->window[127 - n];
        u[n] = -c - d; u[128 + n] = aa - b;
    }
    for (int n = 0; n < 128; n++) {
        float x = u[2 * n], y = u[N - 1 - 2 * n];
        r[n] = x * a->re[n] - y * a->im[n]; i[n] = x * a->im[n] + y * a->re[n];
    }
    fft128(a, r, i);
    for (int k = 0; k < 128; k++) {
        out[2 * k] = -(r[k] * a->re[k] - i[k] * a->im[k]) / N;
        out[N - 1 - 2 * k] = (r[k] * a->im[k] + i[k] * a->re[k]) / N;
    }
}

/* ---- exponents ---- */
static int top_of(const Ac3 *a, int c) { return c == a->main ? LFE_TOP : TOP; }

/* What the receiver will see: groups of 1, 2 or 4 share a value, and neighbours differ by 2 at most. */
static void shape(uint8_t *e, int top, int group) {
    if (e[0] > 15) e[0] = 15;
    for (int k = 1; k < top; k += group) {
        uint8_t low = e[k];
        for (int j = 1; j < group && k + j < top; j++) if (e[k + j] < low) low = e[k + j];
        for (int j = 0; j < group && k + j < top; j++) e[k + j] = low;
    }
    for (int k = 1; k < top; k += group) if (e[k] > e[k - 1] + 2) for (int j = 0; j < group && k + j < top; j++) e[k + j] = (uint8_t)(e[k - 1] + 2);
    int first = 1 + (top - 2) / group * group;
    for (int k = first; k >= 1; k -= group) if (k > 1 ? e[k - 1] > e[k] + 2 : e[0] > e[1] + 2) {
        if (k == 1) e[0] = (uint8_t)(e[1] + 2);
        else for (int j = 1; j <= group; j++) e[k - j] = (uint8_t)(e[k] + 2);
    }
}

static void exponents(Ac3 *a, int c) {
    int top = top_of(a, c);
    for (int b = 0; b < BLOCKS; b++) for (int k = 0; k < top; k++) {
        float v = fabsf(a->coef[b][c][k]);
        int e = 24;
        if (v > 5.9e-8f) { frexpf(v, &e); e = -e; }
        a->ex[b][c][k] = (uint8_t)(e < 0 ? 0 : e > 24 ? 24 : e);
    }
    for (int from = 0; from < BLOCKS;) {
        int to = from + 1;
        while (to < BLOCKS) { /* one set of exponents serves as long as the sound stays alike */
            int diff = 0;
            for (int k = 0; k < top; k++) diff += abs(a->ex[to][c][k] - a->ex[from][c][k]);
            if (c != a->main && diff > 3 * top) break;
            to++;
        }
        uint8_t *e = a->ex[from][c];
        for (int b = from + 1; b < to; b++) for (int k = 0; k < top; k++) if (a->ex[b][c][k] < e[k]) e[k] = a->ex[b][c][k];
        int how = c == a->main || to - from > 3 ? D15 : to - from > 1 ? D25 : D45;
        shape(e, top, how == D45 ? 4 : how);
        for (int b = from; b < to; b++) { a->how[b][c] = b == from ? (uint8_t)how : REUSE; if (b > from) memcpy(a->ex[b][c], e, (size_t)top); }
        from = to;
    }
}

/* ---- how many bits each value gets: 7.2, exactly as the receiver computes it ---- */
static int low_bands(int a, int b0, int b1, int k) {
    if (k < 20) return b0 + 256 == b1 ? (k < 7 ? 384 : 320) : b0 > b1 ? (a > 64 ? a - 64 : 0) : a;
    return a > 128 ? a - 128 : 0;
}
enum { SLOW_DECAY = 0x13, FAST_DECAY = 0x53, SLOW_GAIN = 0x4d8, FAST_GAIN = 0x280, KNEE = 0x900, FLOOR = 0x0f0 }; /* codes 2 1 1 4 2 6 */

static void masking(Ac3 *a, int b, int c) {
    int top = top_of(a, c), *psd = a->psd[b][c], *mask = a->mask[b][c], band[51], end = a->band_of[top - 1] + 1;
    for (int k = 0; k < top; k++) psd[k] = 3072 - (a->ex[b][c][k] << 7);
    for (int j = 0, k = 0; j < end; j++) {
        band[j] = psd[k++];
        for (; k < a->band_at[j + 1] && k < top; k++) {
            int d = band[j] - psd[k], at = abs(d) >> 1;
            band[j] = (d >= 0 ? band[j] : psd[k]) + log_add[at > 255 ? 255 : at];
        }
    }
    int low = 0, fast = 0, slow = 0, k = 0, x[50];
    low = low_bands(low, band[0], band[1], 0); x[0] = band[0] - FAST_GAIN - low;
    low = low_bands(low, band[1], band[2], 1); x[1] = band[1] - FAST_GAIN - low;
    int begin = 7;
    for (k = 2; k < 7; k++) {
        int more = end != 7 || k != 6;
        if (more) low = low_bands(low, band[k], band[k + 1], k);
        fast = band[k] - FAST_GAIN; slow = band[k] - SLOW_GAIN;
        x[k] = fast - low;
        if (more && band[k] <= band[k + 1]) { begin = k + 1; break; }
    }
    for (k = begin; k < end; k++) {
        if (k < 22) { if (end != 7 || k != 6) low = low_bands(low, band[k], band[k + 1], k); } else low = 0;
        fast -= FAST_DECAY; if (band[k] - FAST_GAIN > fast) fast = band[k] - FAST_GAIN;
        slow -= SLOW_DECAY; if (band[k] - SLOW_GAIN > slow) slow = band[k] - SLOW_GAIN;
        x[k] = fast - low > slow ? fast - low : slow;
    }
    for (k = 0; k < end; k++) {
        if (band[k] < KNEE) x[k] += (KNEE - band[k]) >> 2;
        mask[k] = x[k] > hearing[k] ? x[k] : hearing[k];
    }
}

/* Bits for all values of the frame at this quality; fills bap. */
static int spend(Ac3 *a, int quality) {
    static const uint8_t cost[16] = { 0, 0, 0, 3, 0, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 16 };
    int bits = 0, offset = (quality - 15 * 16) * 4;
    for (int b = 0; b < BLOCKS; b++) {
        int three = 0, five = 0, eleven = 0;
        for (int c = 0; c < a->channels; c++) {
            int top = top_of(a, c);
            for (int j = 0, k = 0; k < top; j++) {
                int m = a->mask[b][c][j] - offset - FLOOR;
                m = (m < 0 ? 0 : m & 0x1fe0) + FLOOR;
                for (; k < a->band_at[j + 1] && k < top; k++) {
                    int at = (a->psd[b][c][k] - m) >> 5, v = bap_of[at < 0 ? 0 : at > 63 ? 63 : at];
                    a->bap[b][c][k] = (uint8_t)v;
                    bits += cost[v]; three += v == 1; five += v == 2; eleven += v == 4;
                }
            }
        }
        bits += (three + 2) / 3 * 5 + (five + 2) / 3 * 7 + (eleven + 1) / 2 * 7;
    }
    return bits;
}

/* ---- writing ---- */
typedef struct { uint8_t *p; int at; } Out;
static void w(Out *o, uint32_t v, int n) {
    while (n-- > 0) { if ((v >> n) & 1) o->p[o->at >> 3] |= (uint8_t)(0x80 >> (o->at & 7)); o->at++; }
}
static uint32_t crc(uint32_t s, const uint8_t *p, size_t n) {
    while (n--) { s ^= (uint32_t)*p++ << 8; for (int i = 0; i < 8; i++) s = (s & 0x8000 ? s << 1 ^ 0x8005 : s << 1) & 0xffff; }
    return s;
}

static int side_bits(const Ac3 *a) { /* everything but the values, padding included */
    int six = a->channels == 6, n = 16 + 16 + 8 + 5 + 3 + 3 + (six ? 4 : 2) + 1 + 5 + 3 + 2 + 2 + 1 + 18;
    for (int b = 0; b < BLOCKS; b++) {
        n += 2 * a->main + 1 + 1 + (b == 0) + (six ? 0 : 1 + 4 * (b == 0)) + 2 * a->main + six + 1 + 11 * (b == 0) + 1 + (b == 0) * (6 + 7 * a->channels) + 2;
        for (int c = 0; c < a->channels; c++) {
            int how = a->how[b][c];
            if (how) n += c == a->main ? 4 + 14 : 6 + 4 + 2 + 7 * ((TOP - 1 + (how == D45 ? 9 : how == D25 ? 3 : 0)) / (how == D45 ? 12 : 3 * how));
        }
    }
    return n;
}

static void write_values(Ac3 *a, Out *o, int b) {
    static const uint8_t bits[16] = { 0, 5, 7, 3, 7, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 16 }, levels[6] = { 0, 3, 5, 7, 11, 15 }, group[6] = { 0, 3, 3, 1, 2, 1 };
    static const uint8_t none[6] = { 0, 1, 2, 0, 5, 0 };
    int n = 0, left[6] = { 0 };
    uint8_t kind[5 * TOP + LFE_TOP]; float v[5 * TOP + LFE_TOP];
    for (int c = 0; c < a->channels; c++) for (int k = 0; k < top_of(a, c); k++) if (a->bap[b][c][k]) {
        kind[n] = a->bap[b][c][k];
        v[n++] = ldexpf(a->coef[b][c][k], a->ex[b][c][k]);
    }
    for (int i = 0; i < n; i++) {
        int t = kind[i];
        if (t > 5) {
            int half = 1 << (bits[t] - 1), q = (int)lrintf(v[i] * (float)half);
            w(o, (uint32_t)(q >= half ? half - 1 : q < -half ? -half : q) & ((1u << bits[t]) - 1), bits[t]);
            continue;
        }
        if (left[t]) { left[t]--; continue; } /* went out with the first of its group */
        uint32_t code = 0;
        for (int g = 0, j = i; g < group[t]; g++) {
            int q = none[t];
            while (j < n && kind[j] != t) j++;
            if (j < n) { q = (int)floorf((v[j++] + 1.f) * (float)levels[t] * .5f); q = q < 0 ? 0 : q >= levels[t] ? levels[t] - 1 : q; }
            code = code * levels[t] + (uint32_t)q;
        }
        left[t] = group[t] - 1;
        w(o, code, bits[t]);
    }
}

size_t ac3_encode(Ac3 *a, const float *const *in, uint8_t out[AC3_BYTES]) {
    int six = a->channels == 6;
    for (int c = 0; c < a->channels; c++) {
        for (int b = 0; b < BLOCKS; b++) transform(a, b ? in[c] + (b - 1) * N : a->last[c], in[c] + b * N, a->coef[b][c]);
        memcpy(a->last[c], in[c] + (BLOCKS - 1) * N, sizeof a->last[c]);
        exponents(a, c);
        for (int b = 0; b < BLOCKS; b++) {
            if (a->how[b][c]) masking(a, b, c);
            else { memcpy(a->psd[b][c], a->psd[b - 1][c], sizeof a->psd[b][c]); memcpy(a->mask[b][c], a->mask[b - 1][c], sizeof a->mask[b][c]); }
        }
    }
    int room = (int)a->bytes * 8 - side_bits(a), lo = 0, hi = 1023;
    while (lo < hi) { int m = (lo + hi + 1) / 2; if (spend(a, m) <= room) lo = m; else hi = m - 1; }
    spend(a, lo);

    memset(out, 0, a->bytes);
    Out o = { out, 0 };
    w(&o, 0x0B77, 16); w(&o, 0, 16); w(&o, 0, 2); w(&o, (uint32_t)a->kbit_code, 6);
    w(&o, 8, 5); w(&o, 0, 3); w(&o, six ? 7 : 2, 3);
    if (six) { w(&o, 0, 2); w(&o, 0, 2); } else w(&o, 0, 2); /* how to fold 5.1 down: centre and rear 3 dB quieter */
    w(&o, (uint32_t)six, 1); w(&o, 31, 5); w(&o, 0, 3); w(&o, 0, 1); w(&o, 1, 1); w(&o, 0, 3);
    for (int b = 0; b < BLOCKS; b++) {
        w(&o, 0, a->main); w(&o, (1u << a->main) - 1, a->main); /* long blocks; noise in place of values left out */
        w(&o, 0, 1);
        if (b == 0) w(&o, 2, 2); else w(&o, 0, 1); /* no channels joined */
        if (!six) { if (b == 0) w(&o, 16, 5); else w(&o, 0, 1); }
        for (int c = 0; c < a->main; c++) w(&o, a->how[b][c], 2);
        if (six) w(&o, a->how[b][a->main] != REUSE, 1);
        for (int c = 0; c < a->main; c++) if (a->how[b][c]) w(&o, WIDE, 6);
        for (int c = 0; c < a->channels; c++) if (a->how[b][c]) {
            const uint8_t *e = a->ex[b][c];
            int top = top_of(a, c), g = a->how[b][c] == D45 ? 4 : a->how[b][c];
            w(&o, e[0], 4);
            for (int k = 1, before = e[0]; k < top; k += 3 * g) {
                uint32_t code = 0;
                for (int j = 0; j < 3; j++) { int now = k + j * g < top ? e[k + j * g] : before; code = code * 5 + (uint32_t)(now - before + 2); before = now; }
                w(&o, code, 7);
            }
            if (c != a->main) w(&o, 0, 2);
        }
        w(&o, b == 0, 1);
        if (b == 0) { w(&o, 2, 2); w(&o, 1, 2); w(&o, 1, 2); w(&o, 2, 2); w(&o, 6, 3); }
        w(&o, b == 0, 1);
        if (b == 0) { w(&o, (uint32_t)lo >> 4, 6); for (int c = 0; c < a->channels; c++) { w(&o, (uint32_t)lo & 15, 4); w(&o, 4, 3); } }
        w(&o, 0, 2);
        write_values(a, &o, b);
    }
    /* checksums: the second at the end; the first covers 5/8 of the frame and stands before them, so it is computed backwards */
    size_t part = (a->bytes / 4 + a->bytes / 16) * 2;
    uint32_t s = crc(0, out + 4, part - 4);
    for (size_t i = 0; i < (part - 2) * 8; i++) s = s & 1 ? (s ^ 0x8005) >> 1 | 0x8000 : s >> 1;
    out[2] = (uint8_t)(s >> 8); out[3] = (uint8_t)s;
    s = crc(0, out + 2, a->bytes - 4);
    out[a->bytes - 2] = (uint8_t)(s >> 8); out[a->bytes - 1] = (uint8_t)s;
    return a->bytes;
}

Ac3 *ac3_open(int channels) {
    Ac3 *a = channels == 2 || channels == 6 ? calloc(1, sizeof *a) : NULL;
    if (!a) return NULL;
    a->channels = channels; a->main = channels == 6 ? 5 : 2;
    a->bytes = channels == 6 ? 2560 : 1280; a->kbit_code = channels == 6 ? 36 : 26; /* 640 and 320 kbit/s */
    /* the window: Kaiser-Bessel, 5 */
    double sum = 0, run = 0, bessel[N + 1];
    for (int n = 0; n <= N; n++) {
        double x = 5 * PI * sqrt(1 - pow(2. * n / N - 1, 2)), term = 1;
        bessel[n] = 1;
        for (int k = 1; k < 60; k++) { term *= x / 2 / k * (x / 2 / k); bessel[n] += term; }
        sum += bessel[n];
    }
    for (int n = 0; n < N; n++) { run += bessel[n]; a->window[n] = (float)sqrt(run / sum); }
    for (int n = 0; n < 128; n++) { a->re[n] = (float)cos(-PI * (4 * n + 1) / (4 * N)); a->im[n] = (float)sin(-PI * (4 * n + 1) / (4 * N)); }
    for (int n = 0; n < 64; n++) { a->fre[n] = (float)cos(-2 * PI * n / 128); a->fim[n] = (float)sin(-2 * PI * n / 128); }
    for (int j = 0, k = 0; j < 50; j++) { a->band_at[j] = (uint8_t)k; for (int i = 0; i < band_size[j] && k < N; i++) a->band_of[k++] = (uint8_t)j; }
    a->band_at[50] = 253;
    return a;
}
void ac3_close(Ac3 *a) { free(a); }
void ac3_reset(Ac3 *a) { memset(a->last, 0, sizeof a->last); }
