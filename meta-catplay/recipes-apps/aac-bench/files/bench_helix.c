/* bench_helix — decode an ADTS AAC-LC file end-to-end, measure wall time. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <unistd.h>
#include "aacdec.h"

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: %s file.aac [iters]\n", argv[0]); return 2; }
    int iters = (argc >= 3) ? atoi(argv[2]) : 1;

    int fd = open(argv[1], O_RDONLY);
    if (fd < 0) { perror("open"); return 1; }
    struct stat st; fstat(fd, &st);
    unsigned char *file = mmap(NULL, st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (file == MAP_FAILED) { perror("mmap"); return 1; }
    close(fd);

    short pcm[AAC_MAX_NCHANS * AAC_MAX_NSAMPS];
    unsigned long frames = 0, total_samples = 0;

    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);

    for (int it = 0; it < iters; it++) {
        HAACDecoder dec = AACInitDecoder();
        if (!dec) { fprintf(stderr, "AACInitDecoder failed\n"); return 1; }
        unsigned char *p = file;
        int left = st.st_size;
        for (;;) {
            int off = AACFindSyncWord(p, left);
            if (off < 0) break;
            p += off; left -= off;
            int err = AACDecode(dec, &p, &left, pcm);
            if (err) { /* resync by skipping one byte */ p++; left--; continue; }
            AACFrameInfo info; AACGetLastFrameInfo(dec, &info);
            frames++;
            total_samples += info.outputSamps;
        }
        AACFreeDecoder(dec);
    }

    clock_gettime(CLOCK_MONOTONIC, &t1);
    double ms = (t1.tv_sec - t0.tv_sec) * 1000.0 + (t1.tv_nsec - t0.tv_nsec) / 1.0e6;

    printf("helix: %lu frames, %lu samples, %.3f ms total, %.3f us/frame\n",
           frames, total_samples, ms, (ms * 1000.0) / (frames ? frames : 1));
    munmap(file, st.st_size);
    return 0;
}
