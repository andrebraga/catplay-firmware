/* bench_fdk — decode an ADTS AAC-LC file end-to-end, measure wall time. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <unistd.h>
#include "fdk-aac/aacdecoder_lib.h"

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s file.aac [iters]\n", argv[0]); return 2; }
    int iters = (argc >= 3) ? atoi(argv[2]) : 1;

    int fd = open(argv[1], O_RDONLY);
    if (fd < 0) { perror("open"); return 1; }
    struct stat st; fstat(fd, &st);
    unsigned char *file = mmap(NULL, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (file == MAP_FAILED) { perror("mmap"); return 1; }
    close(fd);

    INT_PCM pcm[8 * 2048];
    unsigned long frames = 0, total_samples = 0;

    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);

    for (int it = 0; it < iters; it++) {
        HANDLE_AACDECODER dec = aacDecoder_Open(TT_MP4_ADTS, 1);
        if (!dec) { fprintf(stderr, "aacDecoder_Open failed\n"); return 1; }
        unsigned char *p = file;
        UINT left = st.st_size;
        for (;;) {
            UINT valid = left;
            AAC_DECODER_ERROR err = aacDecoder_Fill(dec, &p, &left, &valid);
            if (err != AAC_DEC_OK) break;
            /* aacDecoder_Fill advances p by consumed = left - valid */
            UINT consumed = left - valid;
            p += consumed; left = valid;
            if (left == 0) break;
            err = aacDecoder_DecodeFrame(dec, pcm, sizeof(pcm) / sizeof(INT_PCM), 0);
            if (err == AAC_DEC_NOT_ENOUGH_BITS) continue;
            if (err != AAC_DEC_OK) {
                /* skip and resync */
                if (left > 0) { p++; left--; }
                continue;
            }
            CStreamInfo *info = aacDecoder_GetStreamInfo(dec);
            frames++;
            total_samples += info ? (unsigned)info->frameSize * info->numChannels : 0;
        }
        aacDecoder_Close(dec);
    }

    clock_gettime(CLOCK_MONOTONIC, &t1);
    double ms = (t1.tv_sec - t0.tv_sec) * 1000.0 + (t1.tv_nsec - t0.tv_nsec) / 1.0e6;

    printf("fdk: %lu frames, %lu samples, %.3f ms total, %.3f us/frame\n",
           frames, total_samples, ms, (ms * 1000.0) / (frames ? frames : 1));
    munmap(file, st.st_size);
    return 0;
}
