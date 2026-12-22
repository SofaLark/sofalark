#ifndef GUNZIP_H
#define GUNZIP_H
/* Unpacks a .gz file (TV guides often come as guide.xml.gz). A file that is not packed is copied. Stops at max bytes.
 * 0 = ok, <0 = could not read, write or unpack. */
int gunzip_file(const char *from, const char *to, long long max);
#endif
