/* Film sound Apple's player doesn't take (DTS, Opus, MP3 in .mkv, plain PCM) to Dolby Digital, which it does. */
#ifndef SOUNDCONV_H
#define SOUNDCONV_H
#include <stddef.h>
#include <stdint.h>

#define SC_RATE 48000 /* what comes out: always 48 kHz ... */
#define SC_FRAME 1536 /* ... in frames of this many samples */

typedef struct SoundConv SoundConv;
/* One finished frame; at = the number of its first sample. Return 0, or <0 to stop. */
typedef int (*sc_frame_fn)(void *ctx, const uint8_t *data, size_t len, int64_t at);

int sc_supported(const char *codec, int depth);
/* setup = what the file's track header says about the codec; first = the first packet: tells the real number of speakers.
 * NULL = can't be converted. */
SoundConv *sc_open(const char *codec, int depth, const uint8_t *setup, size_t setup_len, int rate, int channels, const uint8_t *first, size_t len);
void sc_close(SoundConv *s);
/* A silent frame of the kind that comes out (describes the format). */
const uint8_t *sc_sample_frame(const SoundConv *s, size_t *len);
void sc_reset(SoundConv *s); /* the next packet comes from another place in the film */
/* One packet, starting at ns. A damaged one is skipped. <0 only when out() stopped or memory ran out. */
int sc_packet(SoundConv *s, const uint8_t *data, size_t len, int64_t ns, sc_frame_fn out, void *ctx);
int sc_finish(SoundConv *s, sc_frame_fn out, void *ctx); /* the end: what is left, filled up with silence */
#endif
