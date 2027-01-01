#!/bin/sh
set -eu

# L02 4-Arm Factorial Qualification Matrix, Quiet-Idle Rusage & Latency/CADisplayLink Harness:
#   Arms:
#     1. swiftui_in_process
#     2. swiftui_isolated
#     3. native_blood_in_process  (external standalone harness outside shipping Specular)
#     4. native_blood_isolated    (shipping Specular binary)
#   Trial Order:
#     - Odd  trial t: forward  (1 -> 2 -> 3 -> 4)
#     - Even trial t: reversed (4 -> 3 -> 2 -> 1)
#   Probes:
#     - rusage_probe.c (proc_pid_rusage RUSAGE_INFO_V4 CPU %, interrupt wakeups/s, footprint)
#     - interaction_and_frames.m (>=100 Lens searches, >=100 HUD presents, >=120 CADisplayLink frames)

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
  --lens-iters <N>            Command Lens search interaction count (default: 100)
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
L02 4-ARM FACTORIAL DRY_RUN:
  spec_bin: $SPEC_BIN
  arms: [swiftui_in_process, swiftui_isolated, native_blood_in_process, native_blood_isolated]
  trials_per_arm: $TRIALS (alternating forward on odd / reversed on even)
  quiet_idle_sec: $QUIET_SEC (via caffeinate -ims + rusage_probe)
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

# Compile all 4-arm benchmark helpers cleanly inside TMPD.
/usr/bin/swiftc -O -parse-as-library "$ROOT/benchmarks/swiftui_baseline.swift" \
    -framework SwiftUI -framework AppKit -framework Vision -framework PDFKit -framework AVFoundation \
    -o "$TMPD/SwiftUIBaseline"
/usr/bin/clang -fobjc-arc -O2 -framework AppKit -framework AVFoundation -framework CoreGraphics \
    -framework ImageIO -framework PDFKit -framework UniformTypeIdentifiers -framework Vision \
    "$ROOT/benchmarks/native_inproc_harness.m" -o "$TMPD/NativeInProc"
/usr/bin/clang -O2 "$ROOT/benchmarks/rusage_probe.c" -o "$TMPD/rusage_probe"
/usr/bin/clang -fobjc-arc -O2 -framework AppKit -framework QuartzCore \
    "$ROOT/benchmarks/interaction_and_frames.m" -o "$TMPD/interaction_and_frames"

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
            set -- --after-workflow --worker-mode in-process --out-dir "$odir" --completion-marker "$marker"
            ;;
        swiftui_isolated)
            bin="$TMPD/SwiftUIBaseline"
            set -- --after-workflow --worker-mode isolated --out-dir "$odir" --completion-marker "$marker"
            ;;
        native_blood_in_process)
            bin="$TMPD/NativeInProc"
            set -- --after-workflow --out-dir "$odir" --completion-marker "$marker"
            ;;
        native_blood_isolated)
            bin="$SPEC_BIN"
            set -- --after-workflow
            use_marker="$REQUIRE_SPEC_MARKER"
            ;;
    esac

    t0="$(now_ms)"
    env SPECULAR_DATA_DIR="$sdir" SPECULAR_BENCH_MARKER="$marker" \
        MallocLargeCache=0 MallocSpaceEfficient=1 \
        "$bin" "$@" >/dev/null 2>"$rdir/stderr.log" &
    pid=$!

    marker_ok="false"
    child_peak=0
    if [ "$use_marker" -eq 1 ]; then
        ticks=0
        max_ticks=$((TIMEOUT_SEC * 10))
        while [ "$ticks" -lt "$max_ticks" ]; do
            if [ -f "$marker" ]; then
                if head -c 1 "$marker" 2>/dev/null | grep -q '{'; then
                    if jq -e '.ok == true' "$marker" >/dev/null 2>&1; then
                        marker_ok="true"
                    fi
                    child_peak="$(jq -r '.peak_child_footprint_bytes // 0' "$marker" 2>/dev/null || echo 0)"
                else
                    if grep -q '^ok=true' "$marker" 2>/dev/null; then
                        marker_ok="true"
                    fi
                    child_peak="$(awk -F= '/^peak_child_footprint_bytes=/ {print $2; exit}' "$marker" 2>/dev/null || echo 0)"
                fi
                [ -z "$child_peak" ] && child_peak=0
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

    status="VALID"
    reason=""
    if [ "$exit_code" -ne 0 ]; then
        status="INVALID"; reason="exit_${exit_code}"
    elif [ "$use_marker" -eq 1 ] && [ "$marker_ok" != "true" ]; then
        status="INVALID"; reason="missing_or_failed_marker"
    elif [ "$fp_kib" -eq 0 ]; then
        status="INVALID"; reason="empty_vmmap_footprint"
    fi

    printf '{"trial":%d,"arm":"%s","status":"%s","reason":"%s","wall_ms":%d,"parent_fp_kib":%d,"child_peak_kib":%d,"combined_kib":%d,"marker_ok":%s}\n' \
        "$trial" "$arm" "$status" "$reason" "$wall_ms" "$fp_kib" "$child_kib" "$((fp_kib + child_kib))" "$marker_ok" >> "$TRIALS_JSONL"
    printf "T%02d | %-24s | %-7s | wall=%4dms | parent=%6d KiB | child=%6d KiB | %s\n" \
        "$trial" "$arm" "$status" "$wall_ms" "$fp_kib" "$child_kib" "$reason"
}

echo "=== L02 4-Arm Alternating Matrix (trials=$TRIALS) ==="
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

echo "=== L02 Quiet Idle (${QUIET_SEC}s under caffeinate -ims + rusage_probe) ==="
IDLE_STATE="$TMPD/idle-state"
mkdir -p "$IDLE_STATE"
caffeinate -ims env SPECULAR_DATA_DIR="$IDLE_STATE" MallocLargeCache=0 MallocSpaceEfficient=1 "$SPEC_BIN" --daemon >/dev/null 2>&1 &
IPID=$!
IDLE_JSON="$("$TMPD/rusage_probe" "$IPID" "$QUIET_SEC" 2.0)"
kill "$IPID" 2>/dev/null || true
wait "$IPID" 2>/dev/null || true
echo "QUIET_IDLE=$IDLE_JSON"
printf '%s\n' "$IDLE_JSON" > "$OUT_DIR/quiet-idle.json"

echo "=== L02 Interaction & CADisplayLink Frame Histogram ==="
INTER_JSON="$("$TMPD/interaction_and_frames" "$LENS_ITERS" "$HUD_ITERS" "$FRAMES")"
echo "INTERACTION_FRAMES=$INTER_JSON"
printf '%s\n' "$INTER_JSON" > "$OUT_DIR/interaction-and-frames.json"

# Summarize 4-arm matrix into L02.json using jq (zero Python/Node!)
jq -s --argjson idle "$IDLE_JSON" --argjson inter "$INTER_JSON" --arg spec "$SPEC_BIN" --argjson trials "$TRIALS" '
  def med: sort | if length == 0 then 0 else .[((length - 1) / 2 | floor)] end;
  {
    schema: "specular-l02-v2",
    spec_bin: $spec,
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
        parent_fp_min_kib: (map(select(.status == "VALID") | .parent_fp_kib) | if length>0 then min else 0 end),
        parent_fp_max_kib: (map(select(.status == "VALID") | .parent_fp_kib) | if length>0 then max else 0 end),
        combined_median_kib: (map(select(.status == "VALID") | .combined_kib) | med),
        wall_median_ms: (map(select(.status == "VALID") | .wall_ms) | med)
      }
    }) | from_entries),
    quiet_idle: $idle,
    interaction_and_frames: $inter,
    samples: .
  }
' "$TRIALS_JSONL" > "$OUT_DIR/L02.json"

echo "=== L02 SUMMARY ==="
jq '{trials_per_arm, valid_samples, invalid_samples, arms, quiet_idle, interaction_and_frames}' "$OUT_DIR/L02.json"
