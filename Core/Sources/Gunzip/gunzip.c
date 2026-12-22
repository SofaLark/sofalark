#include "gunzip.h"
#include <stdio.h>
#include <zlib.h>

int gunzip_file(const char *from, const char *to, long long max) {
    gzFile in = gzopen(from, "rb");
    if (!in) return -1;
    FILE *out = fopen(to, "wb");
    if (!out) { gzclose(in); return -2; }
    static const int size = 64 * 1024;
    unsigned char buf[64 * 1024];
    long long total = 0;
    int n, rc = 0;
    while ((n = gzread(in, buf, size)) > 0) {
        total += n;
        if (total > max) { rc = -3; break; }
        if (fwrite(buf, 1, (size_t)n, out) != (size_t)n) { rc = -2; break; }
    }
    if (n < 0) rc = -4;
    gzclose(in);
    if (fclose(out) != 0 && rc == 0) rc = -2;
    return rc;
}
