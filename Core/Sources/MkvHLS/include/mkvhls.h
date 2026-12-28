/* Repackages a Matroska (.mkv) film as fragmented MP4 pieces for Apple's player (HLS).
 * The picture is copied as it is, and so is the sound, except the kinds Apple does not play: those become Dolby Digital. */
#ifndef MKVHLS_H
#define MKVHLS_H

#include <stddef.h>
#include <stdint.h>

/* Reads up to len bytes at offset off. Returns the number of bytes (fewer than len only at the end of the file), <0 = error. */
typedef int64_t (*mkv_read_fn)(void *ctx, int64_t off, uint8_t *buf, int64_t len);

typedef struct MkvFile MkvFile;

/* Reads the track list and the index. NULL on failure, then err says why (plain English, for the viewer).
 * sound: the language to prefer, in all its codes ("fr,fre,fra"); "" = the film's own choice. */
MkvFile *mkv_open(mkv_read_fn read, void *ctx, const char *sound, char *err, size_t errlen);
void mkv_close(MkvFile *f);

int mkv_segment_count(const MkvFile *f);
double mkv_duration(const MkvFile *f);                 /* seconds */
const char *mkv_summary(const MkvFile *f);             /* e.g. "V_MPEG4/ISO/AVC 1920x1080, sound A_AC3 eng (2 sound tracks)" */
const char *mkv_silent_codec(const MkvFile *f);        /* "" or the sound format Apple cannot play when the film has no other */

/* Results are malloc'ed; the caller frees them. 0 = ok, <0 = read error or damaged file. */
int mkv_playlist(const MkvFile *f, char **out, size_t *len);
int mkv_init_segment(const MkvFile *f, uint8_t **out, size_t *len);
int mkv_segment(MkvFile *f, int index, uint8_t **out, size_t *len);

/* ---- subtitles ----
 * They lie between the pictures: every piece made brings the ones it passes. Text only; subtitles stored as pictures
 * (Blu-ray, DVD) are counted and otherwise left alone. */
typedef struct {
    const char *codec;                 /* S_TEXT/UTF8, S_TEXT/ASS, S_TEXT/SSA or S_TEXT/WEBVTT */
    const char *lang, *name;           /* as the file says: "eng", "Commentary"; "" = not said */
    int forced, is_default, hearing;   /* forced: only what isn't in the film's own language; hearing: for the hard of hearing */
    const uint8_t *setup; size_t setup_len; /* the styles of an ASS file */
} MkvSub;
typedef struct { int sub; double start, seconds; const uint8_t *text; size_t len; } MkvText; /* seconds < 0: not said */

int mkv_sub_count(const MkvFile *f);
int mkv_picture_subs(const MkvFile *f);
MkvSub mkv_sub(const MkvFile *f, int i);
double mkv_segment_start(const MkvFile *f, int index); /* seconds into the film */
/* What the last mkv_segment() call passed. Valid until the next one. */
int mkv_texts(const MkvFile *f, const MkvText **out);

#endif
