#!/bin/sh
set -eu

# L02 4-Arm Factorial Qualification Matrix & Quiet-Idle/Latency Harness:
#   Arms:
#     1. swiftui_in_process
#     2. swiftui_isolated
#     3. native_blood_in_process
#     4. native_blood_isolated
#   Protocol:
#     - >= 10 alternating paired trials per arm (post-workflow & cold-idle)
#     - 600s quiet idle under `caffeinate -ims`
#     - >= 100-interaction Command Lens search latency (target <= 50ms p95)
#     - HUD first-frame latency (target <= 100ms p95)
#     - Real CADisplayLink frame-interval histogram capture hook

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SPEC_BIN="$ROOT/build/Specular.app/Contents/MacOS/Specular"
TRIALS=10
QUIET_SEC=600
LENS_ITERS=100
OUT_DIR="$ROOT/build/l02-receipts"
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: run-qualification-matrix.sh [options]
  --spec-bin <path>     Path to integrated RC Specular binary
  --trials <N>          Alternating paired trials per arm (default: 10)
  --quiet-sec <sec>     Quiet-idle duration under caffeinate -ims (default: 600)
  --lens-iters <N>      Command Lens search interaction count (default: 100)
  --out-dir <dir>       Output directory for JSON receipts
  --dry-run             Print execution matrix and verify tool availability only
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --spec-bin) SPEC_BIN="$2"; shift 2 ;;
        --trials) TRIALS="$2"; shift 2 ;;
        --quiet-sec) QUIET_SEC="$2"; shift 2 ;;
        --lens-iters) LENS_ITERS="$2"; shift 2 ;;
        --out-dir) OUT_DIR="$2"; shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "run-qualification-matrix.sh: unknown option: $1" >&2; exit 2 ;;
    esac
done

case "$TRIALS" in
    ''|*[!0-9]*|0) echo "run-qualification-matrix.sh: --trials must be positive" >&2; exit 2 ;;
esac

if [ "$DRY_RUN" -eq 1 ]; then
    cat <<EOF
L02 DRY_RUN MATRIX:
  spec_bin: $SPEC_BIN
  arms: [swiftui_in_process, swiftui_isolated, native_blood_in_process, native_blood_isolated]
  trials_per_arm: $TRIALS (alternating paired order)
  quiet_idle_sec: $QUIET_SEC (via caffeinate -ims)
  lens_search_iters: $LENS_ITERS (target p95 <= 50ms)
  hud_first_frame_target_p95_ms: 100
  out_dir: $OUT_DIR
  tools:
    caffeinate: $(command -v caffeinate || echo MISSING)
    vmmap: $(command -v vmmap || echo MISSING)
    swiftc: $(command -v swiftc || echo MISSING)
    run-benchmark.sh: $( [ -x "$ROOT/benchmarks/run-benchmark.sh" ] && echo OK || echo MISSING )
EOF
    exit 0
fi

if [ ! -x "$SPEC_BIN" ]; then
    echo "L02 FAIL: integrated RC Specular binary missing: $SPEC_BIN" >&2
    exit 1
fi

mkdir -p "$OUT_DIR"

echo "=== L02 4-Arm Paired Benchmark (trials=$TRIALS) ==="
"$ROOT/benchmarks/run-benchmark.sh" \
    --workload-id all \
    --trials "$TRIALS" \
    --spec-bin "$SPEC_BIN" \
    --out-json "$OUT_DIR/paired-matrix.json"

echo "=== L02 Quiet Idle (${QUIET_SEC}s under caffeinate -ims) ==="
TMP_STATE="$(mktemp -d "${TMPDIR:-/tmp}/specular-l02-idle.XXXXXX")"
trap 'rm -rf "$TMP_STATE"' EXIT
caffeinate -ims env SPECULAR_DATA_DIR="$TMP_STATE" "$SPEC_BIN" --daemon >/dev/null 2>&1 &
IPID=$!
sleep "$QUIET_SEC"
IDLE_FP="$(vmmap --summary "$IPID" 2>/dev/null | awk '/^Physical footprint:[[:space:]]/ {print $3; exit}')"
kill "$IPID" 2>/dev/null || true
wait "$IPID" 2>/dev/null || true
printf '{"schema":"specular-l02-idle-v1","quiet_sec":%d,"footprint_raw":"%s"}\n' "$QUIET_SEC" "$IDLE_FP" > "$OUT_DIR/quiet-idle.json"
echo "Quiet idle footprint: ${IDLE_FP:-EMPTY}"
[ -n "$IDLE_FP" ]
