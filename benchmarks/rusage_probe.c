#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>

static double ns_from_mach(uint64_t ticks, mach_timebase_info_data_t tb) {
    return (double)ticks * (double)tb.numer / (double)tb.denom;
}

int main(int argc, char **argv) {
    if (argc < 3) {
        fprintf(stderr, "Usage: rusage_probe <pid> <elapsed_sec> [settle_sec]\n");
        return 2;
    }
    pid_t pid = (pid_t)atoi(argv[1]);
    double window_sec = atof(argv[2]);
    double settle_sec = (argc >= 4) ? atof(argv[3]) : 2.0;
    if (pid <= 0 || window_sec <= 0.0) {
        fprintf(stderr, "rusage_probe: invalid arguments\n");
        return 2;
    }

    mach_timebase_info_data_t tb = {0, 0};
    mach_timebase_info(&tb);

    if (settle_sec > 0.0) {
        usleep((useconds_t)(settle_sec * 1000000.0));
    }

    struct rusage_info_v4 before, after;
    memset(&before, 0, sizeof(before));
    memset(&after, 0, sizeof(after));

    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&before) != 0) {
        fprintf(stderr, "rusage_probe: initial proc_pid_rusage failed for pid %d\n", pid);
        return 1;
    }
    uint64_t t0 = mach_absolute_time();
    usleep((useconds_t)(window_sec * 1000000.0));
    uint64_t t1 = mach_absolute_time();
    if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&after) != 0) {
        fprintf(stderr, "rusage_probe: final proc_pid_rusage failed for pid %d\n", pid);
        return 1;
    }

    double elapsed_sec = ns_from_mach(t1 - t0, tb) / 1e9;
    double user_ns = (double)(after.ri_user_time >= before.ri_user_time ? after.ri_user_time - before.ri_user_time : 0);
    double sys_ns = (double)(after.ri_system_time >= before.ri_system_time ? after.ri_system_time - before.ri_system_time : 0);
    double cpu_pct = elapsed_sec > 0.0 ? ((user_ns + sys_ns) / (elapsed_sec * 1e9)) * 100.0 : 0.0;
    uint64_t wkups = after.ri_interrupt_wkups >= before.ri_interrupt_wkups
        ? after.ri_interrupt_wkups - before.ri_interrupt_wkups : 0;
    double wkups_per_sec = elapsed_sec > 0.0 ? (double)wkups / elapsed_sec : 0.0;
    double fp_kib = (double)after.ri_phys_footprint / 1024.0;
    double peak_kib = (double)after.ri_lifetime_max_phys_footprint / 1024.0;

    printf("{\"pid\":%d,\"elapsed_sec\":%.3f,\"mean_idle_cpu_pct\":%.4f,\"interrupt_wkups_delta\":%llu,\"wakeups_per_sec\":%.3f,\"footprint_kib\":%.1f,\"peak_footprint_kib\":%.1f}\n",
           pid, elapsed_sec, cpu_pct, (unsigned long long)wkups, wkups_per_sec, fp_kib, peak_kib);
    return 0;
}
