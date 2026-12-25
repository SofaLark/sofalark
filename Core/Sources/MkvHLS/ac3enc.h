/* Samples to Dolby Digital (AC-3) frames, 48 kHz, stereo or 5.1. Own code, written from the public standard ATSC A/52. */
#ifndef AC3ENC_H
#define AC3ENC_H
#include <stddef.h>
#include <stdint.h>

#define AC3_FRAME 1536 /* samples in a frame */
#define AC3_DELAY 256  /* a frame is heard this many samples late */
#define AC3_BYTES 2560 /* the largest frame made here */

typedef struct Ac3 Ac3;
Ac3 *ac3_open(int channels); /* 2, or 6 */
void ac3_close(Ac3 *a);
void ac3_reset(Ac3 *a);
/* AC3_FRAME samples for every channel: L R, or L C R Ls Rs LFE. Returns the frame's length. */
size_t ac3_encode(Ac3 *a, const float *const *in, uint8_t out[AC3_BYTES]);
#endif
