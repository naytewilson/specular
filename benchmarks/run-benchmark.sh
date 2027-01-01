#!/bin/sh
set -eu

# Reproducible paired macOS arm64 resident memory, CPU & binary profile benchmark.
# Emits structured JSON receipts per trial with completion-marker readiness verification,
# SHA-256 fixture pinning, normalized vmmap KiB parsing, separate parent/child PIDs,
# and fail-closed INVALID status on missing fixtures, non-zero exit, or missing markers.

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
WORKLOAD_ID="all"
TRIALS=1
OUT_JSON=""
SPEC_BIN="$ROOT/build/Specular.app/Contents/MacOS/Specular"
BASE_BIN=""
FIXTURE_PNG=""
FIXTURE_PNG_SHA256=""
FIXTURE_PDF=""
FIXTURE_PDF_SHA256=""
TIMEOUT_SEC=15
SKIP_BASELINE=0
REQUIRE_MARKER=0
LEG_POLL_SEC="1.5"

usage() {
    cat <<'EOF'
Usage: run-benchmark.sh [options]
  --workload-id <all|cold-idle|hud-open|post-workflow>
  --trials <N>                   Positive integer trial count (default: 1)
  --out-json <path>              Write structured JSON receipt to <path>
  --spec-bin <path>              Override Specular binary path (never auto-builds)
  --base-bin <path>              Override compiled SwiftUIBaseline binary path
  --fixture-png <path>           Pinned PNG fixture path
  --fixture-png-sha256 <hex>     Expected SHA-256 for PNG fixture
  --fixture-pdf <path>           Pinned PDF fixture path
  --fixture-pdf-sha256 <hex>     Expected SHA-256 for PDF fixture
  --timeout-sec <sec>            Readiness/marker timeout per trial (default: 15)
  --skip-baseline                Measure only Specular arm
  --require-marker               Require completion marker on BOTH arms (fail if missing)
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --workload-id) WORKLOAD_ID="$2"; shift 2 ;;
        --trials) TRIALS="$2"; shift 2 ;;
        --out-json) OUT_JSON="$2"; shift 2 ;;
        --spec-bin) SPEC_BIN="$2"; shift 2 ;;
        --base-bin) BASE_BIN="$2"; shift 2 ;;
        --fixture-png) FIXTURE_PNG="$2"; shift 2 ;;
        --fixture-png-sha256) FIXTURE_PNG_SHA256="$2"; shift 2 ;;
        --fixture-pdf) FIXTURE_PDF="$2"; shift 2 ;;
        --fixture-pdf-sha256) FIXTURE_PDF_SHA256="$2"; shift 2 ;;
        --timeout-sec) TIMEOUT_SEC="$2"; shift 2 ;;
        --skip-baseline) SKIP_BASELINE=1; shift ;;
        --require-marker) REQUIRE_MARKER=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "run-benchmark.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

case "$WORKLOAD_ID" in
    all|cold-idle|hud-open|post-workflow) ;;
    *) echo "run-benchmark.sh: invalid --workload-id: $WORKLOAD_ID" >&2; exit 2 ;;
esac

case "$TRIALS" in
    ''|*[!0-9]*|0) echo "run-benchmark.sh: --trials must be a positive integer" >&2; exit 2 ;;
esac

WORK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/specular-bench.XXXXXX")"
TRIALS_JSONL="$WORK_TMP/trials.jsonl"
: > "$TRIALS_JSONL"
BASE_COMPILED=""

cleanup() {
    rm -rf "$WORK_TMP"
}
trap cleanup EXIT INT TERM

json_escape() {
    printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/	/\\t/g' | tr -d '\r\n'
}

sha256_file() {
    shasum -a 256 "$1" | awk '{print $1}'
}

normalize_to_kib() {
    raw="$1"
    printf '%s\n' "$raw" | awk '
        BEGIN { IGNORECASE=1 }
        {
            s=$0
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            if (s == "") { exit 1 }
            if (match(s, /^[0-9]+(\.[0-9]+)?/)) {
                num = substr(s, RSTART, RLENGTH) + 0.0
                unit = substr(s, RLENGTH + 1)
                gsub(/[[:space:]]+/, "", unit)
                if (unit == "B" || unit == "") { printf "%.0f", num / 1024.0; exit 0 }
                if (unit == "K" || unit == "KB" || unit == "KiB") { printf "%.0f", num; exit 0 }
                if (unit == "M" || unit == "MB" || unit == "MiB") { printf "%.0f", num * 1024.0; exit 0 }
                if (unit == "G" || unit == "GB" || unit == "GiB") { printf "%.0f", num * 1024.0 * 1024.0; exit 0 }
                if (unit == "T" || unit == "TB" || unit == "TiB") { printf "%.0f", num * 1024.0 * 1024.0 * 1024.0; exit 0 }
            }
            exit 1
        }
    '
}

emit_receipt() {
    status="$1"
    reason="$2"
    valid_count="$3"
    invalid_count="$4"
    spec_sha="${5:-}"
    spec_dylibs="${6:-0}"
    base_sha="${7:-}"
    base_dylibs="${8:-0}"
    png_sha="${9:-}"
    png_verified="${10:-false}"
    pdf_sha="${11:-}"
    pdf_verified="${12:-false}"

    json_body="$(
        printf '{\n'
        printf '  "schema": "specular-bench-v1",\n'
        printf '  "workload_id": "%s",\n' "$(json_escape "$WORKLOAD_ID")"
        printf '  "status": "%s",\n' "$(json_escape "$status")"
        printf '  "invalid_reason": "%s",\n' "$(json_escape "$reason")"
        printf '  "trials_requested": %s,\n' "$TRIALS"
        printf '  "trials_valid": %s,\n' "$valid_count"
        printf '  "trials_invalid": %s,\n' "$invalid_count"
        printf '  "spec_bin": "%s",\n' "$(json_escape "$SPEC_BIN")"
        printf '  "spec_sha256": "%s",\n' "$(json_escape "$spec_sha")"
        printf '  "spec_dylibs": %s,\n' "$spec_dylibs"
        printf '  "base_bin": "%s",\n' "$(json_escape "$BASE_BIN")"
        printf '  "base_sha256": "%s",\n' "$(json_escape "$base_sha")"
        printf '  "base_dylibs": %s,\n' "$base_dylibs"
        printf '  "fixtures": {\n'
        printf '    "png": {"path": "%s", "sha256": "%s", "verified": %s},\n' \
            "$(json_escape "$FIXTURE_PNG")" "$(json_escape "$png_sha")" "$png_verified"
        printf '    "pdf": {"path": "%s", "sha256": "%s", "verified": %s}\n' \
            "$(json_escape "$FIXTURE_PDF")" "$(json_escape "$pdf_sha")" "$pdf_verified"
        printf '  },\n'
        printf '  "trials": [\n'
        first=1
        while IFS= read -r line; do
            [ -z "$line" ] && continue
            if [ "$first" -eq 0 ]; then
                printf ',\n'
            fi
            printf '    %s' "$line"
            first=0
        done < "$TRIALS_JSONL"
        printf '\n  ]\n}\n'
    )"

    if [ -n "$OUT_JSON" ]; then
        out_dir="$(dirname "$OUT_JSON")"
        mkdir -p "$out_dir"
        printf '%s' "$json_body" > "$OUT_JSON"
    fi
}

now_ms() {
    perl -MTime::HiRes=time -e 'printf "%d", time()*1000' 2>/dev/null || echo "$(( $(date +%s) * 1000 ))"
}

verify_fixture() {
    fpath="$1"
    expected="$2"
    label="$3"
    if [ -z "$fpath" ]; then
        echo ":false"
        return 0
    fi
    if [ ! -f "$fpath" ]; then
        echo "MISSING:$label"
        return 1
    fi
    actual="$(sha256_file "$fpath")"
    if [ -n "$expected" ] && [ "$actual" != "$expected" ]; then
        echo "MISMATCH:$label:$actual"
        return 1
    fi
    echo "$actual:true"
    return 0
}

# Pre-flight validation: fixtures & binaries (fail closed with INVALID receipt).
PNG_SHA=""
PNG_VERIFIED="false"
if res="$(verify_fixture "$FIXTURE_PNG" "$FIXTURE_PNG_SHA256" "png")"; then
    PNG_SHA="${res%:*}"
    PNG_VERIFIED="${res#*:}"
else
    reason="missing_or_bad_fixture_${res}"
    emit_receipt "INVALID" "$reason" 0 1 "" 0 "" 0 "" false "" false
    echo "INVALID: $reason" >&2
    exit 1
fi

PDF_SHA=""
PDF_VERIFIED="false"
if res="$(verify_fixture "$FIXTURE_PDF" "$FIXTURE_PDF_SHA256" "pdf")"; then
    PDF_SHA="${res%:*}"
    PDF_VERIFIED="${res#*:}"
else
    reason="missing_or_bad_fixture_${res}"
    emit_receipt "INVALID" "$reason" 0 1 "" 0 "" 0 "$PNG_SHA" "$PNG_VERIFIED" "" false
    echo "INVALID: $reason" >&2
    exit 1
fi

if [ ! -x "$SPEC_BIN" ]; then
    emit_receipt "INVALID" "missing_spec_bin" 0 1 "" 0 "" 0 "$PNG_SHA" "$PNG_VERIFIED" "$PDF_SHA" "$PDF_VERIFIED"
    echo "INVALID: Specular binary missing or not executable: $SPEC_BIN (will not auto-build)" >&2
    exit 1
fi

SPEC_SHA="$(sha256_file "$SPEC_BIN")"
SPEC_DYLIBS="$(otool -L "$SPEC_BIN" 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')"
BASE_SHA=""
BASE_DYLIBS=0

if [ "$SKIP_BASELINE" -eq 0 ]; then
    if [ -z "$BASE_BIN" ]; then
        BASE_COMPILED="$WORK_TMP/SwiftUIBaseline"
        /usr/bin/swiftc -O -parse-as-library "$ROOT/benchmarks/swiftui_baseline.swift" \
            -framework SwiftUI -framework AppKit -framework Vision -framework PDFKit -framework AVFoundation \
            -o "$BASE_COMPILED"
        BASE_BIN="$BASE_COMPILED"
    fi
    if [ ! -x "$BASE_BIN" ]; then
        emit_receipt "INVALID" "missing_base_bin" 0 1 "$SPEC_SHA" "$SPEC_DYLIBS" "" 0 "$PNG_SHA" "$PNG_VERIFIED" "$PDF_SHA" "$PDF_VERIFIED"
        echo "INVALID: Baseline binary missing or not executable: $BASE_BIN" >&2
        exit 1
    fi
    BASE_SHA="$(sha256_file "$BASE_BIN")"
    BASE_DYLIBS="$(otool -L "$BASE_BIN" 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')"
fi

VALID_COUNT=0
INVALID_COUNT=0

append_trial() {
    trial_num="$1"
    arm="$2"
    label="$3"
    t_status="$4"
    t_reason="$5"
    pid="$6"
    child_pids="$7"
    exit_code="$8"
    marker_ok="$9"
    wall_ms="${10}"
    cpu_time="${11}"
    fp_raw="${12}"
    fp_kib="${13}"
    peak_raw="${14}"
    peak_kib="${15}"
    readiness="${16}"

    if [ "$t_status" = "VALID" ]; then
        VALID_COUNT=$((VALID_COUNT + 1))
    else
        INVALID_COUNT=$((INVALID_COUNT + 1))
    fi

    printf '{"trial":%s,"arm":"%s","label":"%s","status":"%s","invalid_reason":"%s","readiness_mode":"%s","pid":%s,"child_pids":"%s","exit_code":%s,"marker_present":%s,"wall_ms":%s,"cpu_time":"%s","footprint_raw":"%s","footprint_kib":%s,"peak_footprint_raw":"%s","peak_footprint_kib":%s}\n' \
        "$trial_num" "$(json_escape "$arm")" "$(json_escape "$label")" \
        "$(json_escape "$t_status")" "$(json_escape "$t_reason")" "$(json_escape "$readiness")" \
        "$pid" "$(json_escape "$child_pids")" "$exit_code" "$marker_ok" \
        "$wall_ms" "$(json_escape "$cpu_time")" \
        "$(json_escape "$fp_raw")" "$fp_kib" "$(json_escape "$peak_raw")" "$peak_kib" >> "$TRIALS_JSONL"

    printf "%-48s | %-7s | footprint=%-9s (%s KiB) | peak=%-9s | %s\n" \
        "$label" "$t_status" "${fp_raw:-none}" "$fp_kib" "${peak_raw:-none}" "$t_reason"
}

measure_arm() {
    trial_num="$1"
    arm="$2"
    label="$3"
    bin="$4"
    flag="$5"
    use_marker="$6"
    readiness_mode="$7"

    run_dir="$WORK_TMP/run-${trial_num}-${arm}-$$"
    state_dir="$run_dir/state"
    out_dir="$run_dir/out"
    marker="$run_dir/ready.marker"
    stderr_log="$run_dir/stderr.log"
    mkdir -p "$state_dir" "$out_dir"

    start_ms="$(now_ms)"
    child_pids=""
    marker_ok="false"
    t_status="VALID"
    t_reason=""
    exit_code=0
    fp_raw=""
    fp_kib=0
    peak_raw=""
    peak_kib=0
    cpu_time="0:00.00"

    set --
    [ -n "$flag" ] && set -- "$@" "$flag"
    if [ "$arm" = "baseline" ]; then
        [ "$use_marker" -eq 1 ] && set -- "$@" --completion-marker "$marker"
        set -- "$@" --out-dir "$out_dir"
        [ -n "$FIXTURE_PNG" ] && set -- "$@" --fixture-png "$FIXTURE_PNG"
        [ -n "$FIXTURE_PDF" ] && set -- "$@" --fixture-pdf "$FIXTURE_PDF"
    fi

    env SPECULAR_DATA_DIR="$state_dir" SPECULAR_BENCH_MARKER="$marker" \
        MallocLargeCache=0 MallocSpaceEfficient=1 \
        "$bin" "$@" >/dev/null 2>"$stderr_log" &
    pid=$!

    if [ "$use_marker" -eq 1 ]; then
        elapsed=0
        max_ticks=$((TIMEOUT_SEC * 10))
        while [ "$elapsed" -lt "$max_ticks" ]; do
            if [ -f "$marker" ] && grep -q '^ok=true' "$marker" 2>/dev/null; then
                marker_ok="true"
                break
            fi
            if ! kill -0 "$pid" 2>/dev/null; then
                break
            fi
            cpids="$(pgrep -P "$pid" 2>/dev/null | tr '\n' ',' | sed 's/,$//')"
            [ -n "$cpids" ] && child_pids="$cpids"
            sleep 0.1
            elapsed=$((elapsed + 1))
        done
    else
        # Legacy readiness mode for binaries that do not emit SPECULAR_BENCH_MARKER yet.
        sleep "$LEG_POLL_SEC"
    fi

    end_ms="$(now_ms)"
    wall_ms=$((end_ms - start_ms))
    if [ "$wall_ms" -lt 0 ]; then
        wall_ms=0
    fi

    if kill -0 "$pid" 2>/dev/null; then
        cpids="$(pgrep -P "$pid" 2>/dev/null | tr '\n' ',' | sed 's/,$//')"
        [ -n "$cpids" ] && child_pids="$cpids"
        cpu_time="$(ps -o time= -p "$pid" 2>/dev/null | tr -d ' ' || echo '0:00.00')"
        vm_out="$(vmmap --summary "$pid" 2>/dev/null || true)"
        fp_raw="$(printf '%s\n' "$vm_out" | awk '/^Physical footprint:[[:space:]]/ {print $3; exit}')"
        peak_raw="$(printf '%s\n' "$vm_out" | awk '/^Physical footprint \(peak\):[[:space:]]/ {print $4; exit}')"
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    else
        exit_code=0
        wait "$pid" 2>/dev/null || exit_code=$?
    fi

    if [ -n "$fp_raw" ]; then
        if norm_fp="$(normalize_to_kib "$fp_raw")"; then
            fp_kib="$norm_fp"
        fi
    fi
    if [ -n "$peak_raw" ]; then
        if norm_peak="$(normalize_to_kib "$peak_raw")"; then
            peak_kib="$norm_peak"
        fi
    fi

    if [ "$exit_code" -ne 0 ]; then
        t_status="INVALID"
        t_reason="nonzero_exit_code_${exit_code}"
    elif [ "$use_marker" -eq 1 ] && [ "$marker_ok" != "true" ]; then
        t_status="INVALID"
        t_reason="missing_completion_marker"
    elif [ -z "$fp_raw" ]; then
        t_status="INVALID"
        t_reason="empty_vmmap_footprint"
    elif [ "$fp_kib" -eq 0 ]; then
        t_status="INVALID"
        t_reason="unparseable_footprint_${fp_raw}"
    fi

    append_trial "$trial_num" "$arm" "$label" "$t_status" "$t_reason" \
        "$pid" "$child_pids" "$exit_code" "$marker_ok" "$wall_ms" "$cpu_time" \
        "$fp_raw" "$fp_kib" "$peak_raw" "$peak_kib" "$readiness_mode"
}

echo "=== Paired macOS arm64 Resident Memory Benchmark (specular-bench-v1) ==="
printf "Workload: %s | Trials: %s | Require marker: %s\n" "$WORKLOAD_ID" "$TRIALS" "$REQUIRE_MARKER"
printf "Specular: %s (%s dylibs, sha256=%.12s)\n" "$SPEC_BIN" "$SPEC_DYLIBS" "$SPEC_SHA"
if [ "$SKIP_BASELINE" -eq 0 ]; then
    printf "Baseline: %s (%s dylibs, sha256=%.12s)\n\n" "$BASE_BIN" "$BASE_DYLIBS" "$BASE_SHA"
fi

run_state() {
    trial_num="$1"
    state_name="$2"
    flag="$3"
    legacy_wait="$4"

    LEG_POLL_SEC="$legacy_wait"
    if [ "$SKIP_BASELINE" -eq 0 ]; then
        measure_arm "$trial_num" "baseline" "T${trial_num} SwiftUI Baseline (${state_name})" "$BASE_BIN" "$flag" 1 "completion_marker"
    fi
    if [ "$REQUIRE_MARKER" -eq 1 ]; then
        measure_arm "$trial_num" "specular" "T${trial_num} Specular (${state_name})" "$SPEC_BIN" "$flag" 1 "completion_marker"
    else
        measure_arm "$trial_num" "specular" "T${trial_num} Specular (${state_name})" "$SPEC_BIN" "$flag" 0 "legacy_poll"
    fi
}

t=1
while [ "$t" -le "$TRIALS" ]; do
    case "$WORKLOAD_ID" in
        all)
            run_state "$t" "Cold Idle" "" "1.5"
            run_state "$t" "HUD Open" "--open-hud" "1.5"
            run_state "$t" "Post-Workflow" "--after-workflow" "4.5"
            ;;
        cold-idle)
            run_state "$t" "Cold Idle" "" "1.5"
            ;;
        hud-open)
            run_state "$t" "HUD Open" "--open-hud" "1.5"
            ;;
        post-workflow)
            run_state "$t" "Post-Workflow" "--after-workflow" "4.5"
            ;;
    esac
    t=$((t + 1))
done

OVERALL_STATUS="VALID"
OVERALL_REASON=""
if [ "$INVALID_COUNT" -gt 0 ]; then
    OVERALL_STATUS="INVALID"
    OVERALL_REASON="one_or_more_invalid_trials"
fi

emit_receipt "$OVERALL_STATUS" "$OVERALL_REASON" "$VALID_COUNT" "$INVALID_COUNT" \
    "$SPEC_SHA" "$SPEC_DYLIBS" "$BASE_SHA" "$BASE_DYLIBS" \
    "$PNG_SHA" "$PNG_VERIFIED" "$PDF_SHA" "$PDF_VERIFIED"

if [ "$OVERALL_STATUS" != "VALID" ]; then
    echo "BENCHMARK INVALID ($INVALID_COUNT invalid trial(s))" >&2
    exit 1
fi
exit 0
