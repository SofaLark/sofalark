#include "mkvhls.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static FILE *F; static long long last=-1; static int jumps, reads;
static int64_t rdr(void *c,int64_t o,uint8_t*b,int64_t n){ if(o!=last){jumps++; if(getenv("V"))fprintf(stderr,"jump %lld->%lld\n",last,(long long)o);} reads++; fseeko(F,o,SEEK_SET); int64_t r=fread(b,1,n,F); last=o+r; return r; }
int main(int c,char**v){ F=fopen(v[1],"rb"); char e[256]; MkvFile*f=mkv_open(rdr,0,"en,eng",e,sizeof e); if(!f){printf("OPEN FAIL: %s\n",e);return 1;}
 printf("%s | dur %.3f | silent '%s' | open jumps %d\n",mkv_summary(f),mkv_duration(f),mkv_silent_codec(f),jumps); jumps=0;
 char path[300]; uint8_t*o; size_t n; char*pl;
 mkv_playlist(f,&pl,&n); snprintf(path,300,"%s/index.m3u8",v[2]); FILE*g=fopen(path,"wb"); fwrite(pl,1,n,g); fclose(g); free(pl);
 mkv_init_segment(f,&o,&n); snprintf(path,300,"%s/init.mp4",v[2]); g=fopen(path,"wb"); fwrite(o,1,n,g); fclose(g); free(o);
 int rev=c>3; int N=mkv_segment_count(f);
 for(int k=0;k<N;k++){ int i=rev?N-1-k:k; if(mkv_segment(f,i,&o,&n)){printf("SEG %d FAIL\n",i);return 1;} snprintf(path,300,"%s/seg-%d.m4s",v[2],i); g=fopen(path,"wb"); fwrite(o,1,n,g); fclose(g); free(o);} 
 printf("segments %d, jumps while playing %d\n",N,jumps); mkv_close(f); return 0; }
