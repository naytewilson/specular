#import "worker_supervisor.h"

#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static uint64_t SpecularMonotonicMs(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) {
        mach_timebase_info(&tb);
    }
    uint64_t t = mach_absolute_time();
    return (uint64_t)(((__uint128_t)t * tb.numer) / ((__uint128_t)tb.denom * 1000000ULL));
}

@implementation SpecularSupervisorCancelToken {
    _Atomic(int) _cancelled;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        atomic_init(&_cancelled, 0);
    }
    return self;
}

- (void)cancel {
    atomic_store(&_cancelled, 1);
}

- (BOOL)isCancelled {
    return atomic_load(&_cancelled) != 0;
}

@end

@implementation SpecularSupervisorOptions

- (instancetype)init {
    self = [super init];
    if (self) {
        _timeoutSeconds = 30.0;
        _maxStdoutBytes = 1024U * 1024U;
        _maxStderrBytes = 1024U * 1024U;
        _requireJsonOk = NO;
    }
    return self;
}

@end

@implementation SpecularSupervisorResult

- (instancetype)init {
    self = [super init];
    if (self) {
        _stdoutString = @"";
        _stderrString = @"";
        _errorReason = @"";
    }
    return self;
}

@end

static uint64_t SpecularSamplePeakFootprint(pid_t pid) {
    struct rusage_info_v4 info;
    memset(&info, 0, sizeof(info));
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&info) == 0) {
        return info.ri_lifetime_max_phys_footprint > info.ri_phys_footprint
            ? info.ri_lifetime_max_phys_footprint
            : info.ri_phys_footprint;
    }
    return 0;
}

static void SpecularSetNonBlocking(int fd) {
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) {
        (void)fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }
    (void)fcntl(fd, F_SETFD, FD_CLOEXEC);
}

static void SpecularKillProcessGroup(pid_t pid) {
    if (pid <= 1) {
        return;
    }
    (void)killpg(pid, SIGTERM);
    usleep(150000);
    int st = 0;
    if (waitpid(pid, &st, WNOHANG) == 0) {
        (void)killpg(pid, SIGKILL);
    }
}

static dispatch_source_t SpecularAttachDrainSource(
    int readFd,
    NSString *streamName,
    size_t maxBytes,
    NSMutableData *buffer,
    uint64_t *totalBytes,
    BOOL *truncated,
    dispatch_queue_t queue,
    dispatch_group_t group,
    SpecularSupervisorProgressBlock progressBlock
) {
    dispatch_group_enter(group);
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)readFd, 0, queue);
    __block BOOL closed = NO;
    dispatch_source_set_cancel_handler(src, ^{
        if (!closed) {
            closed = YES;
            close(readFd);
            dispatch_group_leave(group);
        }
    });
    dispatch_source_set_event_handler(src, ^{
        uint8_t chunk[16384];
        for (;;) {
            ssize_t n = read(readFd, chunk, sizeof(chunk));
            if (n > 0) {
                *totalBytes += (uint64_t)n;
                if (buffer.length < maxBytes) {
                    size_t avail = maxBytes - buffer.length;
                    size_t copyLen = (size_t)n < avail ? (size_t)n : avail;
                    [buffer appendBytes:chunk length:copyLen];
                    if ((size_t)n > avail) {
                        *truncated = YES;
                    }
                } else {
                    *truncated = YES;
                }
                if (progressBlock) {
                    progressBlock(streamName, *totalBytes);
                }
            } else if (n == 0) {
                dispatch_source_cancel(src);
                return;
            } else {
                if (errno == EAGAIN || errno == EWOULDBLOCK) {
                    return;
                }
                if (errno == EINTR) {
                    continue;
                }
                dispatch_source_cancel(src);
                return;
            }
        }
    });
    dispatch_resume(src);
    return src;
}

static char **SpecularBuildArgv(NSString *exe, NSArray<NSString *> *args, size_t *outCount) {
    size_t count = 1 + args.count;
    char **argv = (char **)calloc(count + 1, sizeof(char *));
    if (!argv) {
        return NULL;
    }
    argv[0] = strdup(exe.fileSystemRepresentation);
    for (NSUInteger i = 0; i < args.count; i++) {
        argv[i + 1] = strdup(args[i].UTF8String ?: "");
    }
    argv[count] = NULL;
    if (outCount) *outCount = count;
    return argv;
}

static char **SpecularBuildEnvp(NSDictionary<NSString *, NSString *> *overrides, size_t *outCount) {
    NSMutableDictionary<NSString *, NSString *> *envMap = [NSMutableDictionary dictionary];
    for (char **p = environ; p && *p; p++) {
        NSString *entry = [NSString stringWithUTF8String:*p];
        if (!entry) continue;
        NSRange eq = [entry rangeOfString:@"="];
        if (eq.location != NSNotFound) {
            envMap[[entry substringToIndex:eq.location]] = [entry substringFromIndex:eq.location + 1];
        }
    }
    if (overrides) {
        [envMap addEntriesFromDictionary:overrides];
    }
    size_t count = envMap.count;
    char **envp = (char **)calloc(count + 1, sizeof(char *));
    if (!envp) {
        return NULL;
    }
    size_t idx = 0;
    for (NSString *k in envMap) {
        NSString *kv = [NSString stringWithFormat:@"%@=%@", k, envMap[k]];
        envp[idx++] = strdup(kv.UTF8String ?: "");
    }
    envp[count] = NULL;
    if (outCount) *outCount = count;
    return envp;
}

static void SpecularFreeStrArray(char **arr, size_t count) {
    if (!arr) return;
    for (size_t i = 0; i < count; i++) {
        free(arr[i]);
    }
    free(arr);
}

SpecularSupervisorResult *SpecularSupervisorRun(
    NSString *executablePath,
    NSArray<NSString *> *arguments,
    SpecularSupervisorOptions *options
) {
    SpecularSupervisorResult *res = [[SpecularSupervisorResult alloc] init];
    SpecularSupervisorOptions *opts = options ?: [[SpecularSupervisorOptions alloc] init];
    NSTimeInterval timeoutSec = opts.timeoutSeconds > 0.0 ? opts.timeoutSeconds : 30.0;
    size_t maxOut = opts.maxStdoutBytes > 0 ? opts.maxStdoutBytes : (1024U * 1024U);
    size_t maxErr = opts.maxStderrBytes > 0 ? opts.maxStderrBytes : (1024U * 1024U);

    if (executablePath.length == 0 || access(executablePath.fileSystemRepresentation, X_OK) != 0) {
        res.ok = NO;
        res.exitCode = -1;
        res.errorReason = @"executable_missing_or_not_executable";
        return res;
    }

    int outFds[2] = {-1, -1};
    int errFds[2] = {-1, -1};
    if (pipe(outFds) != 0) {
        res.ok = NO;
        res.exitCode = -1;
        res.errorReason = @"stdout_pipe_failed";
        return res;
    }
    if (pipe(errFds) != 0) {
        close(outFds[0]);
        close(outFds[1]);
        res.ok = NO;
        res.exitCode = -1;
        res.errorReason = @"stderr_pipe_failed";
        return res;
    }

    SpecularSetNonBlocking(outFds[0]);
    SpecularSetNonBlocking(errFds[0]);
    (void)fcntl(outFds[1], F_SETFD, FD_CLOEXEC);
    (void)fcntl(errFds[1], F_SETFD, FD_CLOEXEC);

    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, outFds[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&fa, errFds[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&fa, outFds[0]);
    posix_spawn_file_actions_addclose(&fa, outFds[1]);
    posix_spawn_file_actions_addclose(&fa, errFds[0]);
    posix_spawn_file_actions_addclose(&fa, errFds[1]);

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);
    posix_spawnattr_setpgroup(&attr, 0);

    size_t argc = 0;
    size_t envc = 0;
    char **argv = SpecularBuildArgv(executablePath, arguments ?: @[], &argc);
    char **envp = SpecularBuildEnvp(opts.environmentOverrides, &envc);

    uint64_t startMs = SpecularMonotonicMs();
    pid_t pid = -1;
    int spawnRc = posix_spawn(&pid, executablePath.fileSystemRepresentation, &fa, &attr, argv, envp);

    posix_spawn_file_actions_destroy(&fa);
    posix_spawnattr_destroy(&attr);
    SpecularFreeStrArray(argv, argc);
    SpecularFreeStrArray(envp, envc);

    close(outFds[1]);
    close(errFds[1]);

    if (spawnRc != 0 || pid <= 0) {
        close(outFds[0]);
        close(errFds[0]);
        res.ok = NO;
        res.exitCode = -1;
        res.errorReason = [NSString stringWithFormat:@"posix_spawn_failed_%d", spawnRc];
        return res;
    }
    res.childPid = pid;
    uint64_t spawnMs = SpecularMonotonicMs() - startMs;

    dispatch_queue_t drainQ = dispatch_queue_create("com.specular.worker.supervisor.drain", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t drainGroup = dispatch_group_create();
    NSMutableData *outBuf = [NSMutableData dataWithCapacity:MIN(maxOut, 16384U)];
    NSMutableData *errBuf = [NSMutableData dataWithCapacity:MIN(maxErr, 4096U)];
    __block uint64_t outTotal = 0;
    __block uint64_t errTotal = 0;
    __block BOOL outTrunc = NO;
    __block BOOL errTrunc = NO;

    dispatch_source_t outSrc = SpecularAttachDrainSource(
        outFds[0], @"stdout", maxOut, outBuf, &outTotal, &outTrunc, drainQ, drainGroup, opts.progressBlock
    );
    dispatch_source_t errSrc = SpecularAttachDrainSource(
        errFds[0], @"stderr", maxErr, errBuf, &errTotal, &errTrunc, drainQ, drainGroup, opts.progressBlock
    );

    uint64_t deadlineMs = startMs + (uint64_t)(timeoutSec * 1000.0);
    uint64_t peakFootprint = 0;
    uint64_t peakSimultaneous = 0;
    int status = 0;
    BOOL reaped = NO;
    BOOL timedOut = NO;
    BOOL cancelled = NO;

    for (;;) {
        uint64_t fp = SpecularSamplePeakFootprint(pid);
        uint64_t pfp = SpecularSamplePeakFootprint(getpid());
        if (fp > peakFootprint) {
            peakFootprint = fp;
        }
        if (pfp + fp > peakSimultaneous) {
            peakSimultaneous = pfp + fp;
        }
        pid_t w = waitpid(pid, &status, WNOHANG);
        if (w == pid) {
            reaped = YES;
            break;
        }
        if (w < 0 && errno != EINTR) {
            break;
        }
        if (opts.cancelToken && opts.cancelToken.isCancelled) {
            cancelled = YES;
            SpecularKillProcessGroup(pid);
            break;
        }
        if (SpecularMonotonicMs() >= deadlineMs) {
            timedOut = YES;
            SpecularKillProcessGroup(pid);
            break;
        }
        usleep(5000);
    }

    if (!reaped) {
        for (;;) {
            pid_t w = waitpid(pid, &status, 0);
            if (w == pid || (w < 0 && errno != EINTR)) {
                reaped = (w == pid);
                break;
            }
        }
    }

    // Wait briefly for drain sources to flush EOF after child exit.
    long drained = dispatch_group_wait(drainGroup, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(500 * NSEC_PER_MSEC)));
    if (drained != 0) {
        dispatch_source_cancel(outSrc);
        dispatch_source_cancel(errSrc);
        (void)dispatch_group_wait(drainGroup, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(500 * NSEC_PER_MSEC)));
    }
    (void)outSrc;
    (void)errSrc;

    res.wallMs = SpecularMonotonicMs() - startMs;
    res.spawnMs = spawnMs;
    res.peakFootprintBytes = peakFootprint;
    res.peakSimultaneousBytes = peakSimultaneous;
    res.timedOut = timedOut;
    res.cancelled = cancelled;
    res.stdoutTotalBytes = outTotal;
    res.stderrTotalBytes = errTotal;
    res.stdoutTruncated = outTrunc;
    res.stderrTruncated = errTrunc;
    res.stdoutString = [[NSString alloc] initWithData:outBuf encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithData:outBuf encoding:NSISOLatin1StringEncoding] ?: @"";
    res.stderrString = [[NSString alloc] initWithData:errBuf encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithData:errBuf encoding:NSISOLatin1StringEncoding] ?: @"";

    if (reaped) {
        if (WIFEXITED(status)) {
            res.exitCode = WEXITSTATUS(status);
        } else if (WIFSIGNALED(status)) {
            res.signalNumber = WTERMSIG(status);
            res.exitCode = 128 + res.signalNumber;
        }
    } else {
        res.exitCode = -1;
    }

    if (opts.requireJsonOk) {
        NSData *jsonData = outTrunc ? nil : outBuf;
        if (jsonData && jsonData.length > 0) {
            NSError *jerr = nil;
            id parsed = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:&jerr];
            if (!jerr && [parsed isKindOfClass:[NSDictionary class]]) {
                res.jsonValid = YES;
                res.jsonOk = [((NSDictionary *)parsed)[@"ok"] boolValue];
            }
        }
    }

    if (timedOut) {
        res.ok = NO;
        res.errorReason = @"worker_timeout";
    } else if (cancelled) {
        res.ok = NO;
        res.errorReason = @"worker_cancelled";
    } else if (res.signalNumber != 0) {
        res.ok = NO;
        res.errorReason = [NSString stringWithFormat:@"worker_signal_%d", res.signalNumber];
    } else if (res.exitCode != 0) {
        res.ok = NO;
        res.errorReason = [NSString stringWithFormat:@"worker_exit_%d", res.exitCode];
    } else if (opts.requireJsonOk && !res.jsonValid) {
        res.ok = NO;
        res.errorReason = @"invalid_or_truncated_json";
    } else if (opts.requireJsonOk && !res.jsonOk) {
        res.ok = NO;
        res.errorReason = @"json_ok_false";
    } else {
        res.ok = YES;
        res.errorReason = @"";
    }

    return res;
}

NSString *SpecularSupervisorRunCLI(
    NSString *executablePath,
    NSArray<NSString *> *arguments,
    NSTimeInterval timeoutSeconds,
    int *outExitCode,
    NSString **outError
) {
    SpecularSupervisorOptions *opts = [[SpecularSupervisorOptions alloc] init];
    opts.timeoutSeconds = timeoutSeconds;
    SpecularSupervisorResult *res = SpecularSupervisorRun(executablePath, arguments, opts);
    if (outExitCode) {
        *outExitCode = res.exitCode;
    }
    if (outError) {
        *outError = res.ok ? @"" : (res.errorReason.length > 0 ? res.errorReason : res.stderrString);
    }
    return res.stdoutString ?: @"";
}
