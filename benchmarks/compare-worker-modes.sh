#!/bin/sh
set -eu

# Controlled E02 worker-mode & concurrency burst benchmark on macOS arm64:
# 1. Compares (a) ephemeral subprocess, (b) warm persistent worker (5s idle TTL),
#    and (c) anonymous NSXPCListener worker across identical burst jobs.
# 2. When --spec-bin and --fixture-pdf are provided, runs real Specular --worker
#    concurrent transform bursts across 1, 2, and 3 workers and records median/range
#    latency plus peak parent+child ri_phys_footprint.

BURST=10
SPEC_BIN=""
FIXTURE_PDF=""

while [ $# -gt 0 ]; do
    case "$1" in
        --burst) BURST="$2"; shift 2 ;;
        --spec-bin) SPEC_BIN="$2"; shift 2 ;;
        --fixture-pdf) FIXTURE_PDF="$2"; shift 2 ;;
        [0-9]*) BURST="$1"; shift ;;
        *) echo "compare-worker-modes.sh: unknown option: $1" >&2; exit 2 ;;
    esac
done

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/specular-wmodes.XXXXXX")"
trap 'rm -rf "$TMPD"' EXIT

cat > "$TMPD/worker_modes.m" <<'EOF'
#import <Foundation/Foundation.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static uint64_t ms_now(void) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (uint64_t)(((__uint128_t)mach_absolute_time() * tb.numer) / ((__uint128_t)tb.denom * 1000000ULL));
}

static uint64_t pid_fp_kib(pid_t pid) {
    struct rusage_info_v4 info;
    memset(&info, 0, sizeof(info));
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&info) == 0) {
        uint64_t b = info.ri_lifetime_max_phys_footprint > info.ri_phys_footprint
            ? info.ri_lifetime_max_phys_footprint : info.ri_phys_footprint;
        return b / 1024ULL;
    }
    return 0;
}

static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

static void print_stats(const char *mode, uint64_t *lat, int n, uint64_t peak_kib) {
    qsort(lat, (size_t)n, sizeof(uint64_t), cmp_u64);
    uint64_t med = lat[n / 2];
    printf("%-22s | n=%2d | median=%3llums | range=[%llu..%llu]ms | peak_fp=%llu KiB\n",
           mode, n, med, lat[0], lat[n - 1], peak_kib);
}

@protocol SpecularEchoXPC
- (void)echo:(NSString *)msg withReply:(void (^)(NSString *reply))reply;
@end

@interface SpecularEchoService : NSObject <SpecularEchoXPC, NSXPCListenerDelegate>
@end

@implementation SpecularEchoService
- (void)echo:(NSString *)msg withReply:(void (^)(NSString *reply))reply {
    reply([NSString stringWithFormat:@"ok:%@", msg]);
}
- (BOOL)listener:(NSXPCListener *)listener shouldAcceptNewConnection:(NSXPCConnection *)conn {
    (void)listener;
    conn.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(SpecularEchoXPC)];
    conn.exportedObject = self;
    [conn resume];
    return YES;
}
@end

static void run_concurrency_sweep(const char *spec, const char *fix, const char *tmp) {
    printf("\n=== E02 Real Specular --worker Concurrency Sweep (1/2/3 workers) ===\n");
    printf("concurrency | median_ms | range_ms    | peak_parent_child_fp_kib | all_ok\n");
    const int trials = 3;
    for (int c = 1; c <= 3; c++) {
        uint64_t wall[3];
        uint64_t peak_sum = 0;
        int all_ok = 1;
        for (int t = 0; t < trials; t++) {
            pid_t pids[3] = {-1, -1, -1};
            uint64_t t0 = ms_now();
            for (int i = 0; i < c; i++) {
                char out_path[512];
                snprintf(out_path, sizeof(out_path), "%s/out-%d-%d-%d.pdf", tmp, c, t, i);
                char *av[] = {(char *)spec, "--worker", "pdf-op", "compact-pdf", (char *)fix, out_path, NULL};
                posix_spawn_file_actions_t fa;
                posix_spawn_file_actions_init(&fa);
                posix_spawn_file_actions_addopen(&fa, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
                posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
                posix_spawn(&pids[i], spec, &fa, NULL, av, environ);
                posix_spawn_file_actions_destroy(&fa);
            }
            int remaining = c;
            while (remaining > 0) {
                uint64_t snap = pid_fp_kib(getpid());
                for (int i = 0; i < c; i++) {
                    if (pids[i] > 0) {
                        snap += pid_fp_kib(pids[i]);
                        int st = 0;
                        if (waitpid(pids[i], &st, WNOHANG) == pids[i]) {
                            if (!(WIFEXITED(st) && WEXITSTATUS(st) == 0)) all_ok = 0;
                            pids[i] = -1;
                            remaining--;
                        }
                    }
                }
                if (snap > peak_sum) peak_sum = snap;
                usleep(5000);
            }
            wall[t] = ms_now() - t0;
        }
        qsort(wall, (size_t)trials, sizeof(uint64_t), cmp_u64);
        printf("     %d      | %5llums   | [%3llu..%3llu]ms | %8llu KiB            | %s\n",
               c, wall[1], wall[0], wall[2], peak_sum, all_ok ? "YES" : "NO");
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        int n = (argc >= 2) ? atoi(argv[1]) : 10;
        if (n < 1) n = 10;
        uint64_t *lat = (uint64_t *)calloc((size_t)n, sizeof(uint64_t));

        // Mode A: ephemeral subprocess
        uint64_t fp_a = 0;
        for (int i = 0; i < n; i++) {
            uint64_t t0 = ms_now();
            pid_t pid = -1;
            char *av[] = {"/usr/bin/true", NULL};
            posix_spawn(&pid, "/usr/bin/true", NULL, NULL, av, environ);
            int st = 0;
            waitpid(pid, &st, 0);
            lat[i] = ms_now() - t0;
            uint64_t cur = pid_fp_kib(getpid());
            if (cur > fp_a) fp_a = cur;
        }
        print_stats("a_ephemeral", lat, n, fp_a);

        // Mode B: warm persistent subprocess (5s idle TTL model)
        int to_child[2], from_child[2];
        pipe(to_child);
        pipe(from_child);
        posix_spawn_file_actions_t fa;
        posix_spawn_file_actions_init(&fa);
        posix_spawn_file_actions_adddup2(&fa, to_child[0], STDIN_FILENO);
        posix_spawn_file_actions_adddup2(&fa, from_child[1], STDOUT_FILENO);
        posix_spawn_file_actions_addclose(&fa, to_child[0]);
        posix_spawn_file_actions_addclose(&fa, to_child[1]);
        posix_spawn_file_actions_addclose(&fa, from_child[0]);
        posix_spawn_file_actions_addclose(&fa, from_child[1]);
        pid_t wpid = -1;
        char *wav[] = {"/bin/cat", NULL};
        posix_spawn(&wpid, "/bin/cat", &fa, NULL, wav, environ);
        posix_spawn_file_actions_destroy(&fa);
        close(to_child[0]);
        close(from_child[1]);

        uint64_t fp_b = 0;
        char buf[32];
        for (int i = 0; i < n; i++) {
            uint64_t t0 = ms_now();
            (void)write(to_child[1], "ok\n", 3);
            (void)read(from_child[0], buf, 3);
            lat[i] = ms_now() - t0;
            uint64_t tot = pid_fp_kib(getpid()) + pid_fp_kib(wpid);
            if (tot > fp_b) fp_b = tot;
        }
        close(to_child[1]);
        close(from_child[0]);
        waitpid(wpid, NULL, 0);
        print_stats("b_warm_5s_ttl", lat, n, fp_b);

        // Mode C: anonymous NSXPCListener round-trip
        NSXPCListener *listener = [NSXPCListener anonymousListener];
        SpecularEchoService *svc = [[SpecularEchoService alloc] init];
        listener.delegate = svc;
        [listener resume];
        NSXPCConnection *conn = [[NSXPCConnection alloc] initWithListenerEndpoint:listener.endpoint];
        conn.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(SpecularEchoXPC)];
        [conn resume];
        id<SpecularEchoXPC> proxy = [conn remoteObjectProxy];
        uint64_t fp_c = 0;
        for (int i = 0; i < n; i++) {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            uint64_t t0 = ms_now();
            [proxy echo:@"ping" withReply:^(NSString *reply) {
                (void)reply;
                dispatch_semaphore_signal(sem);
            }];
            dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
            lat[i] = ms_now() - t0;
            uint64_t cur = pid_fp_kib(getpid());
            if (cur > fp_c) fp_c = cur;
        }
        [conn invalidate];
        [listener invalidate];
        print_stats("c_anonymous_nsxpc", lat, n, fp_c);

        if (argc >= 5 && strlen(argv[2]) > 0 && strlen(argv[3]) > 0) {
            run_concurrency_sweep(argv[2], argv[3], argv[4]);
        }

        free(lat);
    }
    return 0;
}
EOF

/usr/bin/clang -fobjc-arc -O2 -framework Foundation "$TMPD/worker_modes.m" -o "$TMPD/worker_modes"
echo "=== E02 Controlled Worker-Mode Burst Benchmark (burst=$BURST) ==="
"$TMPD/worker_modes" "$BURST" "$SPEC_BIN" "$FIXTURE_PDF" "$TMPD"
echo "Default policy: ephemeral (max_heavy_normal=2 on 8 GB Neo; zero idle child resident memory)"
