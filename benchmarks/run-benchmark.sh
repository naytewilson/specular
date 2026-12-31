#!/bin/sh
set -eu

# Reproducible apples-to-apples arm64 resident memory, binary size & dylib benchmark:
# Compares Specular (Blood 0.0.28 + direct NSGlassEffectView + ephemeral --worker isolation)
# against a self-contained monolithic SwiftUI MenuBarExtra + Vision/PDFKit/AVFoundation baseline
# across three operating states:
#   1. Cold Menu-Bar Idle
#   2. Active Command HUD Open
#   3. Steady-State Menu-Bar Idle After Running 1 OCR + 300-DPI PDF Redaction Workflow

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
SPEC_BIN="$ROOT/build/Specular.app/Contents/MacOS/Specular"
BASE_BIN="$ROOT/build/SwiftUIBaseline"

if [ ! -x "$SPEC_BIN" ]; then
    sh "$ROOT/scripts/build-app.sh"
fi

/usr/bin/swiftc -O -parse-as-library "$ROOT/benchmarks/swiftui_baseline.swift" \
    -framework SwiftUI -framework AppKit -framework Vision -framework PDFKit -framework AVFoundation \
    -o "$BASE_BIN"

spec_bytes=$(stat -f '%z' "$SPEC_BIN")
base_bytes=$(stat -f '%z' "$BASE_BIN")
spec_dylibs=$(otool -L "$SPEC_BIN" | tail -n +2 | wc -l | tr -d ' ')
base_dylibs=$(otool -L "$BASE_BIN" | tail -n +2 | wc -l | tr -d ' ')

measure_arm() {
    label="$1"
    bin="$2"
    flag="$3"
    wait_sec="$4"
    tmp_state="/tmp/specular-bench-state-$$"
    rm -rf "$tmp_state"
    mkdir -p "$tmp_state"
    if [ -n "$flag" ]; then
        env SPECULAR_DATA_DIR="$tmp_state" MallocLargeCache=0 MallocSpaceEfficient=1 "$bin" "$flag" >/dev/null 2>&1 &
    else
        env SPECULAR_DATA_DIR="$tmp_state" MallocLargeCache=0 MallocSpaceEfficient=1 "$bin" >/dev/null 2>&1 &
    fi
    pid=$!
    sleep "$wait_sec"
    fp=$(vmmap --summary "$pid" 2>/dev/null | awk '/^Physical footprint:/ {print $3; exit}')
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    rm -rf "$tmp_state"
    printf "%-48s | footprint=%-10s\n" "$label" "$fp"
}

echo "=== Paired macOS arm64 Resident Memory Benchmark (vmmap Physical footprint) ==="
printf "Binary & Link Profile:\n"
printf "  SwiftUI Monolithic Baseline : %s bytes | %s linked dylibs\n" "$base_bytes" "$base_dylibs"
printf "  Specular (Blood 0.0.28)     : %s bytes | %s linked dylibs\n\n" "$spec_bytes" "$spec_dylibs"

measure_arm "1a. SwiftUI Monolithic Baseline (Cold Idle)" "$BASE_BIN" "" "1.5"
measure_arm "1b. Specular Blood 0.0.28 (Cold Idle)" "$SPEC_BIN" "" "1.5"
measure_arm "2a. SwiftUI Monolithic Baseline (HUD Open)" "$BASE_BIN" "--open-hud" "1.5"
measure_arm "2b. Specular Blood 0.0.28 (HUD Open)" "$SPEC_BIN" "--open-hud" "1.5"
measure_arm "3a. SwiftUI Monolithic Baseline (Post-Workflow)" "$BASE_BIN" "--after-workflow" "4.5"
measure_arm "3b. Specular Blood 0.0.28 (Post-Workflow)" "$SPEC_BIN" "--after-workflow" "4.5"
rm -f "$BASE_BIN"
