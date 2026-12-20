#ifndef FM1_H
#define FM1_H
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
enum { FM1_RUNNING=0, FM1_DONE=1, FM1_CANCELLED=2, FM1_CANCELLING=3,
       FM1_INVALID=-1, FM1_BUSY=-2, FM1_UNKNOWN=-3, FM1_INPUT=-4,
       FM1_PROJECT_ERROR=-5, FM1_EXPORT_ERROR=-6, FM1_SMALL=-7, FM1_INTERNAL=-8,
       FM1_EDIT_ERROR=-9 };
enum { FM1_INFO=1, FM1_PROJECT=2, FM1_MIDI=3, FM1_EDIT_MESSAGE=4 };
uint32_t fm1_abi_version(void);
/* Positive job ID or negative error. Borrowed UTF-8 bytes, no terminator. */
int64_t fm1_v1_open(const uint8_t *path, size_t length);
/* Copies both UTF-8 JSON inputs (1..4 MiB each). Same job lifecycle as open. */
int64_t fm1_v1_apply(const uint8_t *project, size_t length,
                     const uint8_t *action, size_t action_length);
int32_t fm1_v1_poll(int64_t job);
int32_t fm1_v1_cancel(int64_t job);
/* NULL,0 queries size. Otherwise copies to caller storage. Returns bytes or error.
   MIDI may be empty. EDIT_MESSAGE is available only after EDIT_ERROR. */
int64_t fm1_v1_read(int64_t job, uint32_t kind, uint8_t *out, size_t capacity);
/* Cancels pending work, joins the worker and releases all results. */
int32_t fm1_v1_close(int64_t job);
#ifdef __cplusplus
}
#endif
#endif
