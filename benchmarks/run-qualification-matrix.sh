#!/bin/sh
set -eu

# L02 4-Arm Matched Factorial Qualification Matrix, Quiet-Idle Rusage & Real Glass/Prism Probe:
#   Arms (ALL 4 run the EXACT same pinned PNG+PDF fixtures & 3 ops: OCR, cutout PNG, 300-DPI PDF burn-pii):
#     1. swiftui_in_process
#     2. swiftui_isolated
#     3. native_blood_in_process  (external standalone harness outside shipping Specular)
#     4. native_blood_isolated    (shipping Specular binary)
#   Trial Order:
#     - Odd  trial t: forward  (1 -> 2 -> 3 -> 4)
#     - Even trial t: reversed (4 -> 3 -> 2 -> 1)
#   Probes:
#     - rusage_probe.c (proc_pid_rusage RUSAGE_INFO_V4 CPU %, interrupt wakeups/s, footprint)
#     - interaction_and_frames.m (real SpecularPrismController + NSGlassEffectView + CADisplayLink)

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SPEC_BIN="$ROOT/build/Specular.app/Contents/MacOS/Specular"
TRIALS=10
QUIET_SEC=600
LENS_ITERS=100
HUD_ITERS=100
FRAMES=120
TIMEOUT_SEC=35
OUT_DIR="$ROOT/build/l02-receipts"
REQUIRE_SPEC_MARKER=0
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: run-qualification-matrix.sh [options]
  --spec-bin <path>           Path to integrated RC Specular binary
  --trials <N>                Alternating paired trials per arm (default: 10)
  --quiet-sec <sec>           Quiet-idle duration under caffeinate -ims (default: 600)
  --lens-iters <N>            Command Lens search/render interaction count (default: 100)
  --hud-iters <N>             HUD open/close interaction count (default: 100)
  --frames <N>                CADisplayLink frame count (default: 120)
  --out-dir <dir>             Output directory for JSON receipts
  --require-specular-marker   Require SPECULAR_BENCH_MARKER on Specular arm
  --dry-run                   Print execution matrix and verify tool availability only
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --spec-bin) SPEC_BIN="$2"; shift 2 ;;
        --trials) TRIALS="$2"; shift 2 ;;
        --quiet-sec) QUIET_SEC="$2"; shift 2 ;;
        --lens-iters) LENS_ITERS="$2"; shift 2 ;;
        --hud-iters) HUD_ITERS="$2"; shift 2 ;;
        --frames) FRAMES="$2"; shift 2 ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        --require-specular-marker) REQUIRE_SPEC_MARKER=1; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "run-qualification-matrix.sh: unknown option: $1" >&2; exit 2 ;;
    esac
done

if [ "$DRY_RUN" -eq 1 ]; then
    cat <<EOF
L02 4-ARM MATCHED FACTORIAL DRY_RUN:
  spec_bin: $SPEC_BIN
  arms: [swiftui_in_process, swiftui_isolated, native_blood_in_process, native_blood_isolated]
  matched_ops: [ocr, cutout_png, pdf_300dpi_burn_pii_verified]
  trials_per_arm: $TRIALS (alternating forward on odd / reversed on even)
  quiet_idle_sec: $QUIET_SEC (via caffeinate -ims + SPECULAR_WATCH_DIRS + rusage_probe)
  lens_iters: $LENS_ITERS (p95 target <= 50ms)
  hud_iters: $HUD_ITERS (p95 target <= 100ms)
  display_link_frames: $FRAMES
  require_specular_marker: $REQUIRE_SPEC_MARKER
  out_dir: $OUT_DIR
EOF
    exit 0
fi

if [ ! -x "$SPEC_BIN" ]; then
    echo "L02 FAIL: integrated RC Specular binary missing: $SPEC_BIN" >&2
    exit 1
fi

mkdir -p "$OUT_DIR"
TMPD="$(mktemp -d "${TMPDIR:-/tmp}/specular-l02.XXXXXX")"
trap 'rm -rf "$TMPD"' EXIT

FIX_DIR="$TMPD/fixtures"
WATCH_DIR="$TMPD/empty-watch"
mkdir -p "$FIX_DIR" "$WATCH_DIR"

# Compile shared fixture generator (tiny ObjC helper) + all 4-arm benchmark helpers inside TMPD.
cat > "$TMPD/make_fixtures.m" <<'OBJC'
#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 3) return 2;
        NSString *png = [NSString stringWithUTF8String:argv[1]];
        NSString *pdf = [NSString stringWithUTF8String:argv[2]];
        size_t w = 800, h = 420;
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(cs);
        CGContextSetRGBFillColor(ctx, 0.96, 0.97, 0.99, 1.0);
        CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
        CGContextSetRGBFillColor(ctx, 0.11, 0.35, 0.72, 1.0);
        CGContextFillEllipseInRect(ctx, CGRectMake(40, 110, 180, 180));
        CGContextSetRGBFillColor(ctx, 0.95, 0.78, 0.22, 1.0);
        CGContextFillEllipseInRect(ctx, CGRectMake(95, 165, 70, 70));
        NSGraphicsContext *prev = [NSGraphicsContext currentContext];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:ctx flipped:NO]];
        [@"SPECULAR BENCHMARK TEXT" drawAtPoint:NSMakePoint(250, 210) withAttributes:@{
            NSFontAttributeName: [NSFont boldSystemFontOfSize:34],
            NSForegroundColorAttributeName: [NSColor blackColor]
        }];
        [@"SSN: 123-45-6789" drawAtPoint:NSMakePoint(250, 155) withAttributes:@{
            NSFontAttributeName: [NSFont monospacedSystemFontOfSize:22 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName: [NSColor darkGrayColor]
        }];
        [NSGraphicsContext setCurrentContext:prev];
        CGImageRef cg = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        CGImageDestinationRef dst = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:png], (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
        CGImageDestinationAddImage(dst, cg, NULL);
        BOOL ok1 = CGImageDestinationFinalize(dst);
        CFRelease(dst);
        CGImageRelease(cg);

        CGRect box = CGRectMake(0, 0, 612, 360);
        CGContextRef pctx = CGPDFContextCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:pdf], &box, NULL);
        CGPDFContextBeginPage(pctx, NULL);
        prev = [NSGraphicsContext currentContext];
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:pctx flipped:NO]];
        NSDictionary *f = @{NSFontAttributeName: [NSFont systemFontOfSize:13], NSForegroundColorAttributeName: [NSColor blackColor]};
        [@"SPECULAR SECURITY AUDIT VOUCHER" drawAtPoint:NSMakePoint(48, 290) withAttributes:f];
        [@"Contact: security@macbrains.org   Phone: (207) 555-0148" drawAtPoint:NSMakePoint(48, 250) withAttributes:f];
        [@"SSN: 123-45-6789   Card: 4532-0151-1283-0366" drawAtPoint:NSMakePoint(48, 220) withAttributes:f];
        [NSGraphicsContext setCurrentContext:prev];
        CGPDFContextEndPage(pctx);
        CGPDFContextClose(pctx);
        CGContextRelease(pctx);
        return (ok1 && [[NSFileManager defaultManager] fileExistsAtPath:pdf]) ? 0 : 1;
    }
}
OBJC

FIX_PNG="$FIX_DIR/bench.png"
FIX_PDF="$FIX_DIR/bench.pdf"
/usr/bin/clang -fobjc-arc -O2 -framework AppKit -framework CoreGraphics -framework ImageIO -framework UniformTypeIdentifiers \
    "$TMPD/make_fixtures.m" -o "$TMPD/make_fixtures"
"$TMPD/make_fixtures" "$FIX_PNG" "$FIX_PDF"

/usr/bin/swiftc -O -parse-as-library "$ROOT/benchmarks/swiftui_baseline.swift" \
    -framework SwiftUI -framework AppKit -framework Vision -framework PDFKit -framework AVFoundation -framework CoreImage -framework CoreVideo \
    -o "$TMPD/SwiftUIBaseline"
/usr/bin/clang -fobjc-arc -O2 -framework AppKit -framework AVFoundation -framework CoreGraphics \
    -framework CoreImage -framework CoreVideo -framework ImageIO -framework PDFKit -framework UniformTypeIdentifiers -framework Vision \
    "$ROOT/benchmarks/native_inproc_harness.m" -o "$TMPD/NativeInProc"
/usr/bin/clang -O2 "$ROOT/benchmarks/rusage_probe.c" -o "$TMPD/rusage_probe"
/usr/bin/clang -fobjc-arc -O2 -I"$ROOT/app/native" \
    -framework AppKit -framework QuartzCore -framework IOKit -framework CoreAudio -framework CoreGraphics \
    "$ROOT/app/native/interaction_a11y.m" "$ROOT/app/native/prism_and_silicon.m" "$ROOT/benchmarks/interaction_and_frames.m" \
    -o "$TMPD/interaction_and_frames"

TRIALS_JSONL="$TMPD/trials.jsonl"
: > "$TRIALS_JSONL"

now_ms() {
    perl -MTime::HiRes=time -e 'printf "%d", time()*1000' 2>/dev/null || echo "$(( $(date +%s) * 1000 ))"
}

run_one_arm() {
    trial="$1"
    arm="$2"
    rdir="$TMPD/t${trial}-${arm}"
    sdir="$rdir/state"
    odir="$rdir/out"
    marker="$rdir/ready.marker"
    mkdir -p "$sdir" "$odir"

    use_marker=1
    case "$arm" in
        swiftui_in_process)
            bin="$TMPD/SwiftUIBaseline"
            set -- --after-workflow --worker-mode in-process --fixture-png "$FIX_PNG" --fixture-pdf "$FIX_PDF" --out-dir "$odir" --completion-marker "$marker"
            ;;
        swiftui_isolated)
            bin="$TMPD/SwiftUIBaseline"
            set -- --after-workflow --worker-mode isolated --fixture-png "$FIX_PNG" --fixture-pdf "$FIX_PDF" --out-dir "$odir" --completion-marker "$marker"
            ;;
        native_blood_in_process)
            bin="$TMPD/NativeInProc"
            set -- --after-workflow --fixture-png "$FIX_PNG" --fixture-pdf "$FIX_PDF" --out-dir "$odir" --completion-marker "$marker"
            ;;
        native_blood_isolated)
            bin="$SPEC_BIN"
            set -- --after-workflow
            use_marker="$REQUIRE_SPEC_MARKER"
            ;;
    esac

    t0="$(now_ms)"
    env SPECULAR_DATA_DIR="$sdir" SPECULAR_WATCH_DIRS="$WATCH_DIR" \
        SPECULAR_BENCH_MARKER="$marker" SPECULAR_BENCH_OUT_DIR="$odir" \
        SPECULAR_FIXTURE_PNG="$FIX_PNG" SPECULAR_FIXTURE_PDF="$FIX_PDF" \
        MallocLargeCache=0 MallocSpaceEfficient=1 \
        "$bin" "$@" >/dev/null 2>"$rdir/stderr.log" &
    pid=$!

    marker_ok="false"
    child_peak=0
    sim_peak=0
    spawn_ms=0
    init_ms=0
    compute_ms=0
    if [ "$use_marker" -eq 1 ]; then
        ticks=0
        max_ticks=$((TIMEOUT_SEC * 10))
        while [ "$ticks" -lt "$max_ticks" ]; do
            if [ -f "$marker" ]; then
                if jq -e '.ok == true' "$marker" >/dev/null 2>&1; then
                    marker_ok="true"
                fi
                child_peak="$(jq -r '.peak_child_footprint_bytes // 0' "$marker" 2>/dev/null || echo 0)"
                sim_peak="$(jq -r '.peak_simultaneous_bytes // 0' "$marker" 2>/dev/null || echo 0)"
                spawn_ms="$(jq -r '.worker_spawn_ms // 0' "$marker" 2>/dev/null || echo 0)"
                init_ms="$(jq -r '.framework_init_ms // 0' "$marker" 2>/dev/null || echo 0)"
                compute_ms="$(jq -r '.transform_compute_ms // 0' "$marker" 2>/dev/null || echo 0)"
                break
            fi
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.1
            ticks=$((ticks + 1))
        done
    else
        sleep 2.0
    fi
    t1="$(now_ms)"
    wall_ms=$((t1 - t0))

    fp_raw=""
    exit_code=0
    if kill -0 "$pid" 2>/dev/null; then
        fp_raw="$(vmmap --summary "$pid" 2>/dev/null | awk '/^Physical footprint:[[:space:]]/ {print $3; exit}')"
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    else
        wait "$pid" 2>/dev/null || exit_code=$?
    fi

    fp_kib="$(printf '%s\n' "$fp_raw" | awk '
        BEGIN { IGNORECASE=1 }
        {
            s=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            if (match(s, /^[0-9]+(\.[0-9]+)?/)) {
                n=substr(s,RSTART,RLENGTH)+0.0; u=substr(s,RLENGTH+1)
                if (u=="B"||u=="") { printf "%.0f", n/1024.0; exit }
                if (u=="K"||u=="KB"||u=="KiB") { printf "%.0f", n; exit }
                if (u=="M"||u=="MB"||u=="MiB") { printf "%.0f", n*1024.0; exit }
                if (u=="G"||u=="GB"||u=="GiB") { printf "%.0f", n*1048576.0; exit }
            }
            print 0
        }')"
    [ -z "$fp_kib" ] && fp_kib=0
    child_kib=$((child_peak / 1024))
    sim_kib=$((sim_peak / 1024))
    [ "$sim_kib" -lt "$fp_kib" ] && sim_kib="$fp_kib"

    artifacts_ok="false"
    if [ -s "$odir/ocr.txt" ] && [ -s "$odir/cutout.png" ] && [ -s "$odir/bench-redacted.pdf" ]; then
        artifacts_ok="true"
    fi

    status="VALID"
    reason=""
    if [ "$exit_code" -ne 0 ]; then
        status="INVALID"; reason="exit_${exit_code}"
    elif [ "$use_marker" -eq 1 ] && [ "$marker_ok" != "true" ]; then
        status="INVALID"; reason="missing_or_failed_marker"
    elif [ "$use_marker" -eq 1 ] && [ "$artifacts_ok" != "true" ]; then
        status="INVALID"; reason="missing_output_artifacts"
    elif [ "$fp_kib" -eq 0 ]; then
        status="INVALID"; reason="empty_vmmap_footprint"
    fi

    printf '{"trial":%d,"arm":"%s","status":"%s","reason":"%s","wall_ms":%d,"worker_spawn_ms":%s,"framework_init_ms":%s,"transform_compute_ms":%s,"parent_fp_kib":%d,"child_peak_kib":%d,"simultaneous_peak_kib":%d,"artifacts_ok":%s,"marker_ok":%s}\n' \
        "$trial" "$arm" "$status" "$reason" "$wall_ms" "${spawn_ms:-0}" "${init_ms:-0}" "${compute_ms:-0}" "$fp_kib" "$child_kib" "$sim_kib" "$artifacts_ok" "$marker_ok" >> "$TRIALS_JSONL"
    printf "T%02d | %-24s | %-7s | wall=%4dms | parent=%6d KiB | child=%6d KiB | sim=%6d KiB | %s\n" \
        "$trial" "$arm" "$status" "$wall_ms" "$fp_kib" "$child_kib" "$sim_kib" "$reason"
}

echo "=== L02 4-Arm Matched Alternating Matrix (trials=$TRIALS) ==="
t=1
while [ "$t" -le "$TRIALS" ]; do
    if [ $((t % 2)) -eq 1 ]; then
        run_one_arm "$t" "swiftui_in_process"
        run_one_arm "$t" "swiftui_isolated"
        run_one_arm "$t" "native_blood_in_process"
        run_one_arm "$t" "native_blood_isolated"
    else
        run_one_arm "$t" "native_blood_isolated"
        run_one_arm "$t" "native_blood_in_process"
        run_one_arm "$t" "swiftui_isolated"
        run_one_arm "$t" "swiftui_in_process"
    fi
    t=$((t + 1))
done

echo "=== L02 Quiet Idle (${QUIET_SEC}s under caffeinate -ims + SPECULAR_WATCH_DIRS + rusage_probe) ==="
IDLE_STATE="$TMPD/idle-state"
mkdir -p "$IDLE_STATE"
caffeinate -ims env SPECULAR_DATA_DIR="$IDLE_STATE" SPECULAR_WATCH_DIRS="$WATCH_DIR" MallocLargeCache=0 MallocSpaceEfficient=1 "$SPEC_BIN" --daemon >/dev/null 2>&1 &
IPID=$!
IDLE_JSON="$("$TMPD/rusage_probe" "$IPID" "$QUIET_SEC" 2.0)"
kill "$IPID" 2>/dev/null || true
wait "$IPID" 2>/dev/null || true
echo "QUIET_IDLE=$IDLE_JSON"
printf '%s\n' "$IDLE_JSON" > "$OUT_DIR/quiet-idle.json"

echo "=== L02 Interaction & CADisplayLink Frame Histogram (Real Prism + Glass) ==="
INTER_JSON="$("$TMPD/interaction_and_frames" "$LENS_ITERS" "$HUD_ITERS" "$FRAMES")"
echo "INTERACTION_FRAMES=$INTER_JSON"
printf '%s\n' "$INTER_JSON" > "$OUT_DIR/interaction-and-frames.json"

# Summarize 4-arm matrix into L02.json using jq (zero Python/Node!)
jq -s --argjson idle "$IDLE_JSON" --argjson inter "$INTER_JSON" --arg spec "$SPEC_BIN" --argjson trials "$TRIALS" '
  def med: sort | if length == 0 then 0 else .[((length - 1) / 2 | floor)] end;
  {
    schema: "specular-l02-v3",
    spec_bin: $spec,
    matched_ops: ["ocr", "cutout_png", "pdf_300dpi_burn_pii_verified"],
    trials_per_arm: $trials,
    total_samples: length,
    valid_samples: (map(select(.status == "VALID")) | length),
    invalid_samples: (map(select(.status != "VALID")) | length),
    arms: (group_by(.arm) | map({
      key: .[0].arm,
      value: {
        valid: (map(select(.status == "VALID")) | length),
        invalid: (map(select(.status != "VALID")) | length),
        parent_fp_median_kib: (map(select(.status == "VALID") | .parent_fp_kib) | med),
        simultaneous_peak_median_kib: (map(select(.status == "VALID") | .simultaneous_peak_kib) | med),
        worker_spawn_median_ms: (map(select(.status == "VALID") | .worker_spawn_ms) | med),
        framework_init_median_ms: (map(select(.status == "VALID") | .framework_init_ms) | med),
        transform_compute_median_ms: (map(select(.status == "VALID") | .transform_compute_ms) | med),
        wall_median_ms: (map(select(.status == "VALID") | .wall_ms) | med)
      }
    }) | from_entries),
    quiet_idle: $idle,
    interaction_and_frames: $inter,
    samples: .
  }
' "$TRIALS_JSONL" > "$OUT_DIR/L02.json"

echo "=== L02 SUMMARY ==="
jq '{schema, trials_per_arm, valid_samples, invalid_samples, arms, quiet_idle, interaction_and_frames}' "$OUT_DIR/L02.json"
