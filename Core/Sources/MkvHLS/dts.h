/* DTS sound (the core every DTS and DTS-HD track carries) to samples. Own code, written from the public standard
 * ETSI TS 102 114; the numbers in dtstables.h are from an MIT-licensed project. */
#ifndef DTS_H
#define DTS_H
#include <stddef.h>
#include <stdint.h>

enum { DTS_L, DTS_R, DTS_C, DTS_LFE, DTS_LS, DTS_RS, DTS_SPEAKERS };
#define DTS_MAX 4096 /* samples per frame, at most */

typedef struct Dts Dts;
typedef struct {
    int samples, rate;            /* samples per speaker; Hz */
    int channels;                 /* how many speakers have sound */
    const float *sound[DTS_SPEAKERS]; /* 1.0 = loudest; NULL = the film has nothing for this speaker */
} DtsFrame;

Dts *dts_open(void);
void dts_close(Dts *d);
void dts_reset(Dts *d); /* the next packet comes from another place */
/* One packet. 1 = decoded, 0 = nothing usable in it (damaged, or no core). */
int dts_packet(Dts *d, const uint8_t *p, size_t n, DtsFrame *out);
#endif
