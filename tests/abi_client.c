#include "fm1.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* Pass an absolute path to a G1 project or verified G1 snapshot ZIP. */
int main(int argc, char **argv) {
    assert(argc == 2 && fm1_abi_version() == 1);
    const uint8_t *path = (const uint8_t *)argv[1];
    size_t length = strlen(argv[1]);
    for (int i = 0; i < 100; ++i) {
        int64_t job = fm1_v1_open(path, length);
        assert(job > 0);
        int state = fm1_v1_cancel(job);
        assert(state == FM1_CANCELLING || state == FM1_CANCELLED);
        assert(fm1_v1_close(job) == 0);
        assert(fm1_v1_poll(job) == FM1_UNKNOWN);
    }
    int64_t job = fm1_v1_open(path, length);
    assert(job > 0);
    struct timespec delay = {0, 1000000};
    for (int i = 0; i < 5000 && fm1_v1_poll(job) == FM1_RUNNING; ++i)
        nanosleep(&delay, NULL);
    assert(fm1_v1_poll(job) == FM1_DONE);
    assert(fm1_v1_cancel(job) == FM1_DONE);
    assert(fm1_v1_read(job, 0, NULL, 0) == FM1_INVALID);
    for (unsigned kind = FM1_INFO; kind <= FM1_MIDI; ++kind) {
        int64_t size = fm1_v1_read(job, kind, NULL, 0);
        assert(size > 4);
        uint8_t *data = calloc(size + 1, 1);
        assert(data);
        assert(fm1_v1_read(job, kind, data, size - 1) == FM1_SMALL);
        assert(data[0] == 0);
        assert(fm1_v1_read(job, kind, data, size) == size);
        assert(data[size] == 0);
        assert(kind == FM1_MIDI ? !memcmp(data, "MThd", 4) : data[0] == '{');
        if (kind == FM1_PROJECT) {
            assert(strstr((const char *)data, "\"g1\""));
            assert(strstr((const char *)data, "\"G1W1\""));
        }
        free(data);
    }
    assert(fm1_v1_close(job) == 0);
}
