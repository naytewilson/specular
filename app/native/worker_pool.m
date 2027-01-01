#import "worker_pool.h"

#include <errno.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

extern char **environ;

static NSString *g_overrideWorkerPath = nil;
static double g_idleTTLSeconds = 4.0;
static BOOL g_useXPCService = NO;

static uint64_t swp_now_ns(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (mach_absolute_time() * tb.numer) / tb.denom;
}

static NSString *swp_dict_to_json(NSDictionary *dict) {
    if (!dict) return @"{\"ok\":false,\"executed\":false,\"error\":\"null_result\"}";
    NSData *d = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (!d) return @"{\"ok\":false,\"executed\":false,\"error\":\"json_encode_failed\"}";
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

static NSString *swp_resolve_worker_binary(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (g_overrideWorkerPath.length > 0 && [fm isExecutableFileAtPath:g_overrideWorkerPath]) {
        return g_overrideWorkerPath;
    }
    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
    if (bundlePath.length > 0) {
        NSString *xpcBin = [bundlePath stringByAppendingPathComponent:
                            @"Contents/XPCServices/org.macbrains.specular.worker.xpc/Contents/MacOS/org.macbrains.specular.worker"];
        if ([fm isExecutableFileAtPath:xpcBin]) return xpcBin;
    }
    NSString *execPath = [[NSBundle mainBundle] executablePath];
    if (execPath.length > 0) {
        NSString *dir = [execPath stringByDeletingLastPathComponent];
        NSString *sib1 = [dir stringByAppendingPathComponent:@"org.macbrains.specular.worker"];
        if ([fm isExecutableFileAtPath:sib1]) return sib1;
        NSString *sib2 = [dir stringByAppendingPathComponent:@"specular-worker"];
        if ([fm isExecutableFileAtPath:sib2]) return sib2;
    }
    return nil;
}

// Build child environment stripped of network proxy variables.
static char **swp_build_isolated_env(void) {
    NSArray<NSString *> *blocked = @[
        @"HTTP_PROXY", @"HTTPS_PROXY", @"ALL_PROXY", @"FTP_PROXY", @"NO_PROXY",
        @"http_proxy", @"https_proxy", @"all_proxy", @"ftp_proxy", @"no_proxy"
    ];
    NSMutableArray<NSString *> *entries = [NSMutableArray array];
    if (environ) {
        for (char **e = environ; *e != NULL; e++) {
            NSString *line = [NSString stringWithUTF8String:*e];
            if (!line) continue;
            NSRange eq = [line rangeOfString:@"="];
            if (eq.location == NSNotFound) continue;
            NSString *key = [line substringToIndex:eq.location];
            if ([blocked containsObject:key]) continue;
            [entries addObject:line];
        }
    }
    char **envp = (char **)calloc(entries.count + 1, sizeof(char *));
    if (!envp) return NULL;
    for (NSUInteger i = 0; i < entries.count; i++) {
        envp[i] = strdup([entries[i] UTF8String]);
    }
    envp[entries.count] = NULL;
    return envp;
}

static void swp_free_env(char **envp) {
    if (!envp) return;
    for (char **e = envp; *e != NULL; e++) {
        free(*e);
    }
    free(envp);
}

@interface SpecularWorkerPool : NSObject
+ (instancetype)sharedPool;
- (NSString *)runOp:(NSString *)op
               arg1:(NSString *)arg1
               arg2:(NSString *)arg2
               arg3:(NSString *)arg3
              okOut:(BOOL *)okOut;
- (NSUInteger)aliveCount;
- (void)evictNow;
@end

@implementation SpecularWorkerPool {
    dispatch_queue_t _queue;
    dispatch_source_t _idleTimer;         // single one-shot timer (DISPATCH_TIME_FOREVER interval)
    dispatch_source_t _memPressureSource; // WARN | CRITICAL immediate eviction
    pid_t _childPid;
    int _toChildFd;
    int _fromChildFd;
    uint64_t _nextReqId;
    NSMutableData *_readBuf;
}

+ (instancetype)sharedPool {
    static SpecularWorkerPool *pool = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        pool = [[SpecularWorkerPool alloc] init];
    });
    return pool;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("org.macbrains.specular.worker-pool", DISPATCH_QUEUE_SERIAL);
        _childPid = -1;
        _toChildFd = -1;
        _fromChildFd = -1;
        _nextReqId = 1;
        _readBuf = [NSMutableData data];
        [self _installMemoryPressureHandler];
    }
    return self;
}

- (void)_installMemoryPressureHandler {
    _memPressureSource = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_MEMORYPRESSURE,
        0,
        DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
        _queue
    );
    if (!_memPressureSource) return;
    __weak SpecularWorkerPool *weakSelf = self;
    dispatch_source_set_event_handler(_memPressureSource, ^{
        [weakSelf _evictOnQueue];
    });
    dispatch_resume(_memPressureSource);
}

- (void)_cancelIdleTimerOnQueue {
    if (_idleTimer) {
        dispatch_source_cancel(_idleTimer);
        _idleTimer = nil;
    }
}

- (void)_armOneShotIdleTimerOnQueue {
    [self _cancelIdleTimerOnQueue];
    double ttl = g_idleTTLSeconds;
    if (ttl < 0.05) ttl = 0.05;
    _idleTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    if (!_idleTimer) return;
    dispatch_time_t fire = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ttl * (double)NSEC_PER_SEC));
    // Non-repeating one-shot timer: DISPATCH_TIME_FOREVER interval => 0 idle wakeups after eviction.
    dispatch_source_set_timer(_idleTimer, fire, DISPATCH_TIME_FOREVER, (uint64_t)(50 * NSEC_PER_MSEC));
    __weak SpecularWorkerPool *weakSelf = self;
    dispatch_source_set_event_handler(_idleTimer, ^{
        [weakSelf _evictOnQueue];
    });
    dispatch_resume(_idleTimer);
}

- (BOOL)_isChildAliveOnQueue {
    if (_childPid <= 0) return NO;
    int status = 0;
    pid_t r = waitpid(_childPid, &status, WNOHANG);
    if (r == 0) return YES;
    // Already exited/reaped.
    _childPid = -1;
    if (_toChildFd >= 0) { close(_toChildFd); _toChildFd = -1; }
    if (_fromChildFd >= 0) { close(_fromChildFd); _fromChildFd = -1; }
    [_readBuf setLength:0];
    return NO;
}

- (void)_evictOnQueue {
    [self _cancelIdleTimerOnQueue];
    if (_childPid <= 0) return;

    // Best-effort graceful shutdown RPC.
    if (_toChildFd >= 0) {
        const char *msg = "{\"id\":0,\"op\":\"shutdown\"}\n";
        (void)write(_toChildFd, msg, strlen(msg));
        close(_toChildFd);
        _toChildFd = -1;
    }
    if (_fromChildFd >= 0) {
        close(_fromChildFd);
        _fromChildFd = -1;
    }
    [_readBuf setLength:0];

    pid_t pid = _childPid;
    _childPid = -1;

    // Reap with short bounded wait; escalate to SIGTERM / SIGKILL if needed.
    int status = 0;
    BOOL reaped = NO;
    for (int i = 0; i < 20; i++) {
        pid_t r = waitpid(pid, &status, WNOHANG);
        if (r == pid || (r == -1 && errno == ECHILD)) {
            reaped = YES;
            break;
        }
        usleep(10000); // 10ms
    }
    if (!reaped) {
        kill(pid, SIGTERM);
        for (int i = 0; i < 15; i++) {
            pid_t r = waitpid(pid, &status, WNOHANG);
            if (r == pid || (r == -1 && errno == ECHILD)) {
                reaped = YES;
                break;
            }
            usleep(10000);
        }
    }
    if (!reaped) {
        kill(pid, SIGKILL);
        (void)waitpid(pid, &status, 0);
    }
}

- (BOOL)_spawnWorkerOnQueue:(NSString **)errOut {
    if ([self _isChildAliveOnQueue]) return YES;

    NSString *binPath = swp_resolve_worker_binary();
    if (!binPath) {
        if (errOut) *errOut = @"worker_binary_not_found";
        return NO;
    }

    int inPipe[2] = {-1, -1};
    int outPipe[2] = {-1, -1};
    if (pipe(inPipe) != 0 || pipe(outPipe) != 0) {
        if (inPipe[0] >= 0) close(inPipe[0]);
        if (inPipe[1] >= 0) close(inPipe[1]);
        if (outPipe[0] >= 0) close(outPipe[0]);
        if (outPipe[1] >= 0) close(outPipe[1]);
        if (errOut) *errOut = @"pipe_create_failed";
        return NO;
    }

    fcntl(inPipe[1], F_SETFD, FD_CLOEXEC);
    fcntl(outPipe[0], F_SETFD, FD_CLOEXEC);

    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, inPipe[0], STDIN_FILENO);
    posix_spawn_file_actions_adddup2(&fa, outPipe[1], STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&fa, inPipe[0]);
    posix_spawn_file_actions_addclose(&fa, inPipe[1]);
    posix_spawn_file_actions_addclose(&fa, outPipe[0]);
    posix_spawn_file_actions_addclose(&fa, outPipe[1]);

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);

    const char *cBin = [binPath fileSystemRepresentation];
    char *argv[] = { (char *)cBin, (char *)"--stdio-pool-daemon", NULL };
    char **envp = swp_build_isolated_env();

    pid_t pid = -1;
    int rc = posix_spawn(&pid, cBin, &fa, &attr, argv, envp ? envp : environ);

    swp_free_env(envp);
    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&fa);

    close(inPipe[0]);
    close(outPipe[1]);

    if (rc != 0 || pid <= 0) {
        close(inPipe[1]);
        close(outPipe[0]);
        if (errOut) *errOut = [NSString stringWithFormat:@"posix_spawn_failed:%d", rc];
        return NO;
    }

    _childPid = pid;
    _toChildFd = inPipe[1];
    _fromChildFd = outPipe[0];
    [_readBuf setLength:0];
    return YES;
}

- (BOOL)_writeAll:(int)fd bytes:(const void *)buf len:(size_t)len {
    const uint8_t *p = (const uint8_t *)buf;
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = write(fd, p + sent, len - sent);
        if (n > 0) {
            sent += (size_t)n;
        } else if (n == -1 && errno == EINTR) {
            continue;
        } else {
            return NO;
        }
    }
    return YES;
}

- (NSData *)_readLineOnQueue:(double)timeoutSec {
    if (_fromChildFd < 0) return nil;
    uint64_t deadlineNs = swp_now_ns() + (uint64_t)(timeoutSec * 1e9);

    while (1) {
        const uint8_t *bytes = (const uint8_t *)_readBuf.bytes;
        NSUInteger len = _readBuf.length;
        for (NSUInteger i = 0; i < len; i++) {
            if (bytes[i] == '\n') {
                NSData *line = [_readBuf subdataWithRange:NSMakeRange(0, i)];
                [_readBuf replaceBytesInRange:NSMakeRange(0, i + 1) withBytes:NULL length:0];
                return line;
            }
        }

        uint64_t nowNs = swp_now_ns();
        if (nowNs >= deadlineNs) return nil;
        double remSec = (double)(deadlineNs - nowNs) / 1e9;

        fd_set rfds;
        FD_ZERO(&rfds);
        FD_SET(_fromChildFd, &rfds);
        struct timeval tv;
        tv.tv_sec = (time_t)remSec;
        tv.tv_usec = (suseconds_t)((remSec - (double)tv.tv_sec) * 1e6);
        int sel = select(_fromChildFd + 1, &rfds, NULL, NULL, &tv);
        if (sel == 0) return nil;
        if (sel < 0) {
            if (errno == EINTR) continue;
            return nil;
        }

        uint8_t chunk[8192];
        ssize_t r = read(_fromChildFd, chunk, sizeof(chunk));
        if (r > 0) {
            [_readBuf appendBytes:chunk length:(NSUInteger)r];
        } else if (r == -1 && errno == EINTR) {
            continue;
        } else {
            return nil;
        }
    }
}

- (NSString *)_runViaXPC:(NSString *)op
                    arg1:(NSString *)arg1
                    arg2:(NSString *)arg2
                    arg3:(NSString *)arg3
                   okOut:(BOOL *)okOut {
    NSXPCConnection *conn = [[NSXPCConnection alloc] initWithServiceName:@"org.macbrains.specular.worker"];
    conn.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(SpecularWorkerXPCProtocol)];
    [conn resume];

    __block BOOL doneOk = NO;
    __block NSString *doneJSON = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);

    id<SpecularWorkerXPCProtocol> proxy = [conn remoteObjectProxyWithErrorHandler:^(NSError *error) {
        doneOk = NO;
        doneJSON = swp_dict_to_json(@{
            @"ok": @NO,
            @"executed": @NO,
            @"error": error.localizedDescription ?: @"xpc_error"
        });
        dispatch_semaphore_signal(sem);
    }];

    [proxy runOperation:op ?: @""
                   arg1:arg1 ?: @""
                   arg2:arg2 ?: @""
                   arg3:arg3 ?: @""
                  reply:^(BOOL ok, NSString *jsonResult) {
        doneOk = ok;
        doneJSON = jsonResult ?: @"{\"ok\":false,\"executed\":false,\"error\":\"empty_xpc_reply\"}";
        dispatch_semaphore_signal(sem);
    }];

    long waited = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC)));
    [conn invalidate];
    if (waited != 0) {
        if (okOut) *okOut = NO;
        return swp_dict_to_json(@{@"ok": @NO, @"executed": @NO, @"error": @"xpc_timeout"});
    }
    if (okOut) *okOut = doneOk;
    return doneJSON;
}

- (NSString *)runOp:(NSString *)op
               arg1:(NSString *)arg1
               arg2:(NSString *)arg2
               arg3:(NSString *)arg3
              okOut:(BOOL *)okOut {
    if (g_useXPCService) {
        return [self _runViaXPC:op arg1:arg1 arg2:arg2 arg3:arg3 okOut:okOut];
    }

    __block BOOL localOk = NO;
    __block NSString *localResult = nil;
    dispatch_sync(_queue, ^{
        if ([op isEqualToString:@"shutdown"]) {
            [self _evictOnQueue];
            localOk = YES;
            localResult = @"{\"ok\":true,\"executed\":true,\"op\":\"shutdown\"}";
            return;
        }

        NSString *spawnErr = nil;
        if (![self _spawnWorkerOnQueue:&spawnErr]) {
            localOk = NO;
            localResult = swp_dict_to_json(@{
                @"ok": @NO,
                @"executed": @NO,
                @"op": op ?: @"",
                @"error": spawnErr ?: @"worker_spawn_failed"
            });
            return;
        }

        uint64_t reqId = _nextReqId++;
        NSDictionary *req = @{
            @"id": @(reqId),
            @"op": op ?: @"",
            @"arg1": arg1 ?: @"",
            @"arg2": arg2 ?: @"",
            @"arg3": arg3 ?: @""
        };
        NSData *reqData = [NSJSONSerialization dataWithJSONObject:req options:0 error:nil];
        if (!reqData) {
            localOk = NO;
            localResult = @"{\"ok\":false,\"executed\":false,\"error\":\"request_encode_failed\"}";
            return;
        }
        NSMutableData *line = [reqData mutableCopy];
        [line appendBytes:"\n" length:1];

        if (![self _writeAll:_toChildFd bytes:line.bytes len:line.length]) {
            [self _evictOnQueue];
            localOk = NO;
            localResult = @"{\"ok\":false,\"executed\":false,\"error\":\"worker_write_failed\"}";
            return;
        }

        NSData *respLine = [self _readLineOnQueue:60.0];
        if (!respLine) {
            [self _evictOnQueue];
            localOk = NO;
            localResult = @"{\"ok\":false,\"executed\":false,\"error\":\"worker_read_timeout_or_eof\"}";
            return;
        }

        id obj = [NSJSONSerialization JSONObjectWithData:respLine options:0 error:nil];
        if (![obj isKindOfClass:[NSDictionary class]]) {
            [self _evictOnQueue];
            localOk = NO;
            localResult = @"{\"ok\":false,\"executed\":false,\"error\":\"worker_bad_response\"}";
            return;
        }
        NSDictionary *resp = (NSDictionary *)obj;
        localOk = [resp[@"ok"] boolValue];
        id res = resp[@"result"];
        if ([res isKindOfClass:[NSString class]]) {
            localResult = (NSString *)res;
        } else {
            localResult = swp_dict_to_json(@{@"ok": @(localOk), @"executed": @(localOk)});
        }

        // Reset single one-shot idle TTL timer on every completed request.
        [self _armOneShotIdleTimerOnQueue];
    });
    if (okOut) *okOut = localOk;
    return localResult;
}

- (NSUInteger)aliveCount {
    __block NSUInteger count = 0;
    dispatch_sync(_queue, ^{
        count = [self _isChildAliveOnQueue] ? 1 : 0;
    });
    return count;
}

- (void)evictNow {
    dispatch_sync(_queue, ^{
        [self _evictOnQueue];
    });
}

@end

// =============================================================================
// Public C API
// =============================================================================

NSString *SpecularWorkerPoolRunJSON(NSString *op,
                                    NSString * _Nullable arg1,
                                    NSString * _Nullable arg2,
                                    NSString * _Nullable arg3,
                                    BOOL * _Nullable okOut) {
    return [[SpecularWorkerPool sharedPool] runOp:op ?: @""
                                             arg1:arg1 ?: @""
                                             arg2:arg2 ?: @""
                                             arg3:arg3 ?: @""
                                            okOut:okOut];
}

NSUInteger SpecularWorkerPoolAliveCount(void) {
    return [[SpecularWorkerPool sharedPool] aliveCount];
}

void SpecularWorkerPoolEvictNow(void) {
    [[SpecularWorkerPool sharedPool] evictNow];
}

void SpecularWorkerPoolSetWorkerBinaryPath(NSString * _Nullable path) {
    g_overrideWorkerPath = [path copy];
}

void SpecularWorkerPoolSetIdleTTL(double seconds) {
    g_idleTTLSeconds = (seconds >= 0.05) ? seconds : 0.05;
}

void SpecularWorkerPoolSetUseXPCService(BOOL useXPC) {
    g_useXPCService = useXPC;
}

static BOOL swp_write_test_ocr_png(NSString *path) {
    const size_t w = 900, h = 240;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return NO;

    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h));

    CTFontRef font = CTFontCreateWithName(CFSTR("Helvetica-Bold"), 44.0, NULL);
    CGColorRef black = CGColorCreateGenericRGB(0.05, 0.07, 0.12, 1.0);
    NSDictionary *attrs = @{
        (__bridge NSString *)kCTFontAttributeName: (__bridge id)font,
        (__bridge NSString *)kCTForegroundColorAttributeName: (__bridge id)black
    };
    CFAttributedStringRef line1 = CFAttributedStringCreate(NULL, CFSTR("Specular v3.1 Warm Pool OCR"), (__bridge CFDictionaryRef)attrs);
    CTLineRef ct1 = CTLineCreateWithAttributedString(line1);
    CGContextSetTextPosition(ctx, 48, 138);
    CTLineDraw(ct1, ctx);
    CFRelease(ct1);
    CFRelease(line1);

    CFAttributedStringRef line2 = CFAttributedStringCreate(NULL, CFSTR("Zero idle wakeups · 4.0s TTL"), (__bridge CFDictionaryRef)attrs);
    CTLineRef ct2 = CTLineCreateWithAttributedString(line2);
    CGContextSetTextPosition(ctx, 48, 68);
    CTLineDraw(ct2, ctx);
    CFRelease(ct2);
    CFRelease(line2);

    CGColorRelease(black);
    CFRelease(font);

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!img) return NO;

    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
                                                               (__bridge CFStringRef)UTTypePNG.identifier,
                                                               1,
                                                               NULL);
    if (!dest) {
        CGImageRelease(img);
        return NO;
    }
    CGImageDestinationAddImage(dest, img, NULL);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(img);
    return ok;
}

NSString *SpecularWorkerPoolBenchJSON(NSString *scratchDir) {
    NSString *dir = (scratchDir.length > 0) ? scratchDir : NSTemporaryDirectory();
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    NSString *pngPath = [dir stringByAppendingPathComponent:@"specular_pool_bench.png"];
    if (!swp_write_test_ocr_png(pngPath)) {
        return swp_dict_to_json(@{@"ok": @NO, @"executed": @NO, @"error": @"bench_png_create_failed"});
    }

    // Ensure cold start.
    SpecularWorkerPoolEvictNow();

    BOOL coldOk = NO;
    uint64_t t0 = swp_now_ns();
    NSString *coldRes = SpecularWorkerPoolRunJSON(@"ocr", pngPath, nil, nil, &coldOk);
    uint64_t t1 = swp_now_ns();
    double coldMs = (double)(t1 - t0) / 1e6;

    NSMutableArray<NSNumber *> *warmMsArr = [NSMutableArray array];
    BOOL allWarmOk = YES;
    for (int i = 0; i < 4; i++) {
        BOOL wOk = NO;
        uint64_t wt0 = swp_now_ns();
        (void)SpecularWorkerPoolRunJSON(@"ocr", pngPath, nil, nil, &wOk);
        uint64_t wt1 = swp_now_ns();
        if (!wOk) allWarmOk = NO;
        [warmMsArr addObject:@(round(((double)(wt1 - wt0) / 1e6) * 100.0) / 100.0)];
    }

    NSUInteger aliveRightAfter = SpecularWorkerPoolAliveCount();

    NSArray<NSNumber *> *sorted = [warmMsArr sortedArrayUsingSelector:@selector(compare:)];
    double warmMedianMs = 0.0;
    if (sorted.count >= 4) {
        warmMedianMs = ([sorted[1] doubleValue] + [sorted[2] doubleValue]) * 0.5;
    }

    // Wait past idle TTL (default 4.0s -> 4.3s).
    double waitSec = g_idleTTLSeconds + 0.35;
    usleep((useconds_t)(waitSec * 1e6));
    NSUInteger aliveAfterTTL = SpecularWorkerPoolAliveCount();

    [[NSFileManager defaultManager] removeItemAtPath:pngPath error:nil];

    BOOL ok = (coldOk && allWarmOk && aliveAfterTTL == 0);
    double speedup = (warmMedianMs > 0.01) ? (coldMs / warmMedianMs) : 0.0;
    return swp_dict_to_json(@{
        @"ok": @(ok),
        @"executed": @YES,
        @"op": @"pool-bench",
        @"cold_ok": @(coldOk),
        @"warm_all_ok": @(allWarmOk),
        @"cold_ms": @(round(coldMs * 100.0) / 100.0),
        @"warm_runs_ms": warmMsArr,
        @"warm_median_ms": @(round(warmMedianMs * 100.0) / 100.0),
        @"speedup_x": @(round(speedup * 100.0) / 100.0),
        @"ttl_seconds": @(g_idleTTLSeconds),
        @"warm_workers_alive_during": @(aliveRightAfter),
        @"warm_workers_alive_after_ttl": @(aliveAfterTTL),
        @"cold_sample_len": @(coldRes.length)
    });
}
