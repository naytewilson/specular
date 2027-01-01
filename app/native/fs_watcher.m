#import "fs_watcher.h"
#import <CoreServices/CoreServices.h>
#include <os/lock.h>
#include <string.h>

typedef struct {
    __unsafe_unretained NSMutableSet<NSString *> *seenPaths;
    __unsafe_unretained NSMutableArray<NSString *> *orderedPaths;
    os_unfair_lock lock;
} SpecularFSWatchContext;

static void SpecularFSWatchCallback(
    ConstFSEventStreamRef streamRef,
    void *clientCallBackInfo,
    size_t numEvents,
    void *eventPaths,
    const FSEventStreamEventFlags eventFlags[],
    const FSEventStreamEventId eventIds[]
) {
    (void)streamRef;
    (void)eventFlags;
    (void)eventIds;

    SpecularFSWatchContext *ctx = (SpecularFSWatchContext *)clientCallBackInfo;
    if (!ctx || numEvents == 0) {
        return;
    }

    CFArrayRef pathsArray = (CFArrayRef)eventPaths;
    if (!pathsArray) {
        return;
    }

    os_unfair_lock_lock(&ctx->lock);
    for (size_t i = 0; i < numEvents; i++) {
        CFStringRef cfPath = (CFStringRef)CFArrayGetValueAtIndex(pathsArray, (CFIndex)i);
        if (!cfPath) {
            continue;
        }
        NSString *path = (__bridge NSString *)cfPath;
        if (path.length == 0) {
            continue;
        }
        if (![ctx->seenPaths containsObject:path]) {
            [ctx->seenPaths addObject:path];
            [ctx->orderedPaths addObject:path];
        }
    }
    os_unfair_lock_unlock(&ctx->lock);
}

NSArray<NSString *> *SpecularFSWatchCapturePaths(NSArray<NSString *> *dirs, uint64_t watchMs) {
    if (dirs.count == 0 || watchMs == 0) {
        return @[];
    }

    NSMutableArray<NSString *> *validDirs = [NSMutableArray arrayWithCapacity:dirs.count];
    for (NSString *dir in dirs) {
        NSString *trimmed = [dir stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0) {
            continue;
        }
        NSString *resolved = [trimmed stringByStandardizingPath];
        if (resolved.length > 0) {
            [validDirs addObject:resolved];
        }
    }
    if (validDirs.count == 0) {
        return @[];
    }

    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSMutableArray<NSString *> *ordered = [NSMutableArray array];
    SpecularFSWatchContext ctx;
    ctx.seenPaths = seen;
    ctx.orderedPaths = ordered;
    ctx.lock = OS_UNFAIR_LOCK_INIT;

    FSEventStreamContext streamCtx;
    memset(&streamCtx, 0, sizeof(streamCtx));
    streamCtx.version = 0;
    streamCtx.info = &ctx;

    const CFTimeInterval coalescingLatency = 0.25;
    FSEventStreamCreateFlags flags = kFSEventStreamCreateFlagFileEvents |
                                     kFSEventStreamCreateFlagUseCFTypes |
                                     kFSEventStreamCreateFlagNoDefer;

    FSEventStreamRef stream = FSEventStreamCreate(
        kCFAllocatorDefault,
        &SpecularFSWatchCallback,
        &streamCtx,
        (__bridge CFArrayRef)validDirs,
        kFSEventStreamEventIdSinceNow,
        coalescingLatency,
        flags
    );
    if (!stream) {
        return @[];
    }

    dispatch_queue_t queue = dispatch_queue_create("com.specular.fs_watcher", DISPATCH_QUEUE_SERIAL);
    FSEventStreamSetDispatchQueue(stream, queue);
    BOOL started = FSEventStreamStart(stream);
    if (started) {
        // Pure event-driven wait window (zero periodic polling timers).
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(watchMs * NSEC_PER_MSEC));
        dispatch_semaphore_wait(done, deadline);
        FSEventStreamFlushSync(stream);
    }

    FSEventStreamStop(stream);
    FSEventStreamInvalidate(stream);
    FSEventStreamRelease(stream);

    // Ensure any queued callback finishes before returning local context storage.
    dispatch_sync(queue, ^{});

    os_unfair_lock_lock(&ctx.lock);
    NSArray<NSString *> *result = [ordered copy];
    os_unfair_lock_unlock(&ctx.lock);
    return result;
}

static int64_t write_json_bytes(NSData *jsonData, uint8_t *out_json, size_t out_cap) {
    if (!out_json || out_cap == 0 || !jsonData) {
        return -1;
    }
    if (jsonData.length >= out_cap) {
        return -2;
    }
    memcpy(out_json, jsonData.bytes, jsonData.length);
    out_json[jsonData.length] = '\0';
    return (int64_t)jsonData.length;
}

int64_t specular_host_watch_for_ms(
    const uint8_t *dirs_nl,
    size_t dirs_len,
    uint64_t watch_ms,
    uint8_t *out_json,
    size_t out_cap
) {
    if (!out_json || out_cap == 0) {
        return -1;
    }
    @autoreleasepool {
        NSMutableArray<NSString *> *dirs = [NSMutableArray array];
        if (dirs_nl && dirs_len > 0) {
            NSString *raw = [[NSString alloc] initWithBytes:dirs_nl length:dirs_len encoding:NSUTF8StringEncoding];
            if (raw.length > 0) {
                NSArray<NSString *> *lines = [raw componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
                for (NSString *line in lines) {
                    NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if (trimmed.length > 0) {
                        [dirs addObject:trimmed];
                    }
                }
            }
        }

        NSArray<NSString *> *events = SpecularFSWatchCapturePaths(dirs, watch_ms);
        NSDictionary *payload = @{
            @"ok": @YES,
            @"events": events ?: @[],
            @"event_count": @(events.count)
        };
        NSError *err = nil;
        NSData *jsonData = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&err];
        if (!jsonData || err) {
            const char *fallback = "{\"ok\":false,\"events\":[],\"event_count\":0}";
            size_t flen = strlen(fallback);
            if (flen >= out_cap) {
                return -2;
            }
            memcpy(out_json, fallback, flen + 1);
            return (int64_t)flen;
        }
        return write_json_bytes(jsonData, out_json, out_cap);
    }
}
