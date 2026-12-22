#include "h1.h"
#include <stdint.h>

/* The CLI renders one song per process: G1 uses static voice and FX state. */
int companion_start(const uint8_t *state, uint32_t ns, const uint8_t *song, uint32_t n) {
    h1_init(44100);
    if (h1_state_load(state, ns) != 0 || h1_loop_load(song, n) != 0)
        return -1;
    h1_master(1000);
    h1_button(H1_BTN_PLAY, 1);
    h1_button(H1_BTN_PLAY, 0);
    return 0;
}

void companion_render(int32_t *pcm, uint32_t n, uint32_t frame_ms) {
    static float gain_now;
    /* G1 app_render, MASTER at full scale, including MAX VOL and smoothing. */
    float cap = h1_volume_cap() * 0.001f;
    float gain = cap * cap;
    gain *= gain;
    h1_render(pcm, n);
    for (uint32_t i = 0; i < n; ++i) {
        gain_now += (gain - gain_now) * 0.004f;
        pcm[2*i] = (int32_t)(pcm[2*i] * gain_now);
        pcm[2*i+1] = (int32_t)(pcm[2*i+1] * gain_now);
    }
    if (frame_ms)
        h1_frame(frame_ms);
}
