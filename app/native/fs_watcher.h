#ifndef SPECULAR_FS_WATCHER_H
#define SPECULAR_FS_WATCHER_H

#import <Foundation/Foundation.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Event-driven FSEvents watcher (0.25 s coalescing latency, zero periodic polling timers).
// Blocks on a private dispatch semaphore for watchMs milliseconds, coalescing file
// create/modify/rename/delete paths before stopping and invalidating the stream cleanly.
NSArray<NSString *> *SpecularFSWatchCapturePaths(NSArray<NSString *> *dirs, uint64_t watchMs);

// Blood-callable C ABI:
//   dirs_nl: newline-separated UTF-8 directory paths (length dirs_len)
//   watch_ms: duration in milliseconds to listen for coalesced FSEvents
//   out_json: destination buffer receiving {"ok":true,"events":[...],"event_count":N}
// Returns bytes written on success, or negative error code on failure.
int64_t specular_host_watch_for_ms(
    const uint8_t *dirs_nl,
    size_t dirs_len,
    uint64_t watch_ms,
    uint8_t *out_json,
    size_t out_cap
);

#ifdef __cplusplus
}
#endif

#endif // SPECULAR_FS_WATCHER_H
