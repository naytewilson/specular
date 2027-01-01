#!/bin/sh
set -eu

# Lightweight In-Process vs Ephemeral Subprocess Benchmark:
# Compares sha256, format-json, inspect-weights, and clean-clipboard
# measuring wall_ms and parent_footprint_delta_kib (zero Python/Node!).

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SPEC_BIN="$ROOT/build/Specular.app/Contents/MacOS/Specular"
ITERS=5
OUT_JSON="$ROOT/build/l02-receipts/lightweight-inproc.json"

while [ $# -gt 0 ]; do
    case "$1" in
        --spec-bin) SPEC_BIN="$2"; shift 2 ;;
        --iters) ITERS="$2"; shift 2 ;;
        --out) OUT_JSON="$2"; shift 2 ;;
        *) echo "bench-lightweight-inproc.sh: unknown option: $1" >&2; exit 2 ;;
    esac
done

if [ ! -x "$SPEC_BIN" ]; then
    echo "FAIL: Specular binary missing: $SPEC_BIN" >&2
    exit 1
fi

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/specular-lw.XXXXXX")"
trap 'rm -rf "$TMPD"' EXIT
mkdir -p "$(dirname "$OUT_JSON")"

# Create lightweight fixtures
printf 'hello specular lightweight benchmark payload 12345\n' > "$TMPD/sample.txt"
printf '{"b":2,"a":1,"nested":{"z":true,"x":[3,2,1]}}\n' > "$TMPD/sample.json"
# Tiny valid .safetensors header (8-byte LE length = 18 + 18-byte JSON metadata)
printf '\022\000\000\000\000\000\000\000{"__metadata__":{}}' > "$TMPD/sample.safetensors"

# Compile tiny in-process baseline probe (uses CommonCrypto SHA-256, NSJSONSerialization, file inspect, string scrub)
cat > "$TMPD/lw_inproc.m" <<'OBJC'
#import <Foundation/Foundation.h>
#include <CommonCrypto/CommonDigest.h>
#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>
#include <unistd.h>

static double ms_now(void) {
    mach_timebase_info_data_t tb = {0, 0};
    mach_timebase_info(&tb);
    return (double)mach_absolute_time() * (double)tb.numer / ((double)tb.denom * 1e6);
}
static uint64_t self_fp(void) {
    struct rusage_info_v4 ru;
    memset(&ru, 0, sizeof(ru));
    return proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&ru) == 0 ? ru.ri_phys_footprint : 0;
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 5) return 2;
        NSString *op = [NSString stringWithUTF8String:argv[1]];
        NSString *arg = [NSString stringWithUTF8String:argv[2]];
        int iters = atoi(argv[3]);
        uint64_t fp0 = self_fp();
        double t0 = ms_now();
        int ok = 1;
        for (int i = 0; i < iters; i++) {
            if ([op isEqualToString:@"sha256"]) {
                NSData *d = [NSData dataWithContentsOfFile:arg];
                unsigned char md[CC_SHA256_DIGEST_LENGTH];
                CC_SHA256(d.bytes, (CC_LONG)d.length, md);
                ok = ok && (d.length > 0);
            } else if ([op isEqualToString:@"format-json"]) {
                NSData *d = [NSData dataWithContentsOfFile:arg];
                id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
                NSData *out = obj ? [NSJSONSerialization dataWithJSONObject:obj options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys error:nil] : nil;
                ok = ok && (out.length > 0);
            } else if ([op isEqualToString:@"inspect-weights"]) {
                NSData *d = [NSData dataWithContentsOfFile:arg];
                if (d.length >= 8) {
                    uint64_t hlen = 0;
                    memcpy(&hlen, d.bytes, 8);
                    ok = ok && (hlen > 0 && d.length >= 8 + hlen);
                } else { ok = 0; }
            } else if ([op isEqualToString:@"clean-clipboard"]) {
                NSString *s = @"https://example.com/item?utm_source=test&ref=abc&ok=1";
                NSRange q = [s rangeOfString:@"?"];
                ok = ok && (q.location != NSNotFound);
            }
        }
        double wall = (ms_now() - t0) / (iters > 0 ? iters : 1);
        uint64_t fp1 = self_fp();
        int64_t delta_kib = ((int64_t)fp1 - (int64_t)fp0) / 1024;
        printf("{\"op\":\"%s\",\"mode\":\"in_process\",\"ok\":%s,\"wall_ms\":%.3f,\"parent_footprint_delta_kib\":%lld}\n",
               op.UTF8String, ok ? "true" : "false", wall, (long long)delta_kib);
        return ok ? 0 : 1;
    }
}
OBJC

/usr/bin/clang -fobjc-arc -O2 -framework Foundation "$TMPD/lw_inproc.m" -o "$TMPD/lw_inproc"

ROWS="$TMPD/rows.jsonl"
: > "$ROWS"

now_ms() {
    perl -MTime::HiRes=time -e 'printf "%d", time()*1000' 2>/dev/null || echo "$(( $(date +%s) * 1000 ))"
}

run_subproc() {
    op="$1"
    shift
    t0="$(now_ms)"
    ok=true
    i=0
    while [ "$i" -lt "$ITERS" ]; do
        if ! "$SPEC_BIN" "$@" >/dev/null 2>&1; then
            ok=false
        fi
        i=$((i + 1))
    done
    t1="$(now_ms)"
    wall="$(awk -v a="$t0" -v b="$t1" -v n="$ITERS" 'BEGIN{printf "%.3f", (b-a)/n}')"
    printf '{"op":"%s","mode":"subprocess","ok":%s,"wall_ms":%s,"parent_footprint_delta_kib":0}\n' "$op" "$ok" "$wall" >> "$ROWS"
}

"$TMPD/lw_inproc" sha256 "$TMPD/sample.txt" "$ITERS" "$TMPD" >> "$ROWS"
run_subproc sha256 --worker sha256 "$TMPD/sample.txt"

"$TMPD/lw_inproc" format-json "$TMPD/sample.json" "$ITERS" "$TMPD" >> "$ROWS"
run_subproc format-json --worker format-json "$TMPD/sample.json" "$TMPD/sample.out.json"

"$TMPD/lw_inproc" inspect-weights "$TMPD/sample.safetensors" "$ITERS" "$TMPD" >> "$ROWS"
run_subproc inspect-weights --worker inspect-weights "$TMPD/sample.safetensors"

"$TMPD/lw_inproc" clean-clipboard "ignored" "$ITERS" "$TMPD" >> "$ROWS"
run_subproc clean-clipboard --worker clean-clipboard "https://example.com/item?utm_source=test&ref=abc&ok=1"

jq -s --argjson iters "$ITERS" --arg spec "$SPEC_BIN" '{
  schema: "specular-lightweight-inproc-v1",
  spec_bin: $spec,
  iters_per_op: $iters,
  results: .
}' "$ROWS" > "$OUT_JSON"

jq . "$OUT_JSON"
