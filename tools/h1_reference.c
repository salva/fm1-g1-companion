/* Host-only bench. app_render.inc is the original H1 function (see fidelity.py).
 * No companion ABI, audio driver, USB stems or hardware profiling timer. */
#include "h1.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static FILE *pre;

static void pcm24(FILE *out, const int32_t *lr, unsigned frames)
{
    unsigned char bytes[256 * 6];
    for (unsigned i = 0; i < frames * 2; ++i) {
        if (lr[i] < -8388608 || lr[i] > 8388607)
            exit(3);
        for (unsigned k = 0; k < 3; ++k)
            bytes[3*i+k] = (uint32_t)lr[i] >> (8*k);
    }
    if (fwrite(bytes, 6, frames, out) != frames)
        exit(4);
}

static void tap(int32_t *lr, uint32_t n)
{
    h1_render(lr, n);
    pcm24(pre, lr, n);
}

#define h1_render tap
#define PLAT_USB_CH 0
#define plat_ticks24() 0u
#define US(x) (x)
static uint32_t pf_audio, pf_blocks, pf_audio_max, pf_block_us;
#include "app_render.inc"
#undef h1_render

static FILE *open_file(const char *path, const char *mode)
{
    FILE *f = fopen(path, mode);
    if (!f) {
        perror(path);
        exit(4);
    }
    return f;
}

static unsigned load(const char *path, void *data, unsigned capacity)
{
    FILE *f = open_file(path, "rb");
    unsigned n = fread(data, 1, capacity, f);
    if (fgetc(f) != EOF || ferror(f) || fclose(f))
        exit(4);
    return n;
}

int main(int argc, char **argv)
{
    if (argc == 1) {
        uint32_t size;
        h1_init(44100);
        const void *state = h1_state(&size);
        return fwrite(state, 1, size, stdout) != size;
    }
    /* Repeat tuples in one process to probe h1_init after playback,
     * interrupted playback (short frame count), or a rejected load (0). */
    if ((argc - 1) % 5)
        return 2;
    for (int i = 1; i < argc; i += 5) {
        unsigned char state[3344], record[12 + 2048*8 + 2352];
        unsigned ns = load(argv[i], state, sizeof state);
        unsigned nr = load(argv[i+1], record, sizeof record);
        unsigned frames = strtoul(argv[i+2], NULL, 10);
        h1_init(44100);
        int rejected = h1_state_load(state, ns) || h1_loop_load(record, nr);
        if (rejected != (frames == 0))
            return 5;
        if (rejected)
            continue;
        pre = open_file(argv[i+3], "wbx");
        FILE *post = open_file(argv[i+4], "wbx");
        h1_master(1000);
        h1_button(H1_BTN_PLAY, 1);
        h1_button(H1_BTN_PLAY, 0);
        unsigned done = 0, next = 735;  /* 44100 / 60 */
        while (done < frames) {
            int32_t lr[512];
            unsigned n = frames - done;
            if (n > 256)
                n = 256;
            app_render(lr, n, 4096);
            pcm24(post, lr, n);
            done += n;
            if (done >= next) {
                h1_frame((uint64_t)next * 1000 / 44100);
                next += 735;
            }
        }
        if (fclose(pre) || fclose(post))
            return 4;
    }
    return 0;
}
