// decodes a .dts file and compares with ffmpeg's floats (order L R C LFE Ls Rs of those present)
#include "dts.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
int main(int c, char **v) {
    FILE *f = fopen(v[1], "rb"); fseek(f, 0, 2); long n = ftell(f); rewind(f); uint8_t *p = malloc(n); fread(p, 1, n, f); fclose(f);
    f = fopen(v[2], "rb"); fseek(f, 0, 2); long m = ftell(f) / 4; rewind(f); float *r = malloc(m * 4 + 4); fread(r, 4, m, f); fclose(f);
    Dts *d = dts_open(); long at = 0, frames = 0, lost = 0; double sig[6] = {0}, err[6] = {0}, cross[6] = {0}, own[6] = {0}; int ch = 0, rate = 0;
    for (long i = 0; i + 16 < n;) {
        if (p[i] != 0x7f || p[i+1] != 0xfe || p[i+2] != 0x80 || p[i+3] != 1) { i++; continue; }
        int bytes = ((p[i+5] & 3) << 12 | p[i+6] << 4 | p[i+7] >> 4) + 1; DtsFrame o;
        frames++;
        if (!dts_packet(d, p + i, n - i < bytes ? n - i : bytes, &o)) { lost++; i += bytes; if (ch) at += 512; continue; }
        ch = o.channels; rate = o.rate;
        for (int s = 0; s < o.samples && (at + 1) * ch <= m; s++, at++) { int k = 0; for (int q = 0; q < 6; q++) if (o.sound[q] && k < ch) { double a = o.sound[q][s], b = r[at * ch + k]; sig[k] += b * b; own[k] += a * a; err[k] += (a - b) * (a - b); cross[k] += a * b; k++; } }
        i += bytes;
    }
    printf("%-34s %d Hz %d ch, %ld frames, %ld lost:", strrchr(v[1], '/') ? strrchr(v[1], '/') + 1 : v[1], rate, ch, frames, lost);
    for (int k = 0; k < ch; k++) { double g = cross[k] / (own[k] + 1e-30); double e = sig[k] - 2 * g * cross[k] + g * g * own[k]; printf("  %.1f dB (gain %.5f: %.0f)", 10 * log10((sig[k] + 1e-30) / (err[k] + 1e-30)), g, 10 * log10((sig[k] + 1e-30) / (fabs(e) + 1e-30))); }
    puts(""); dts_close(d); free(p); free(r); return 0; }
