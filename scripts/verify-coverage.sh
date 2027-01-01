#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
MATRIX="${1:-$ROOT/docs/coverage-matrix.json}"
HUD="$ROOT/app/native/hud_and_bar.m"
FORGE="$ROOT/core/forge.blood"
MAIN="$ROOT/app/main.blood"
CBS="$ROOT/app/callbacks.blood"
HG="$ROOT/core/hotkey_guard.blood"

if [ ! -f "$MATRIX" ]; then
    echo "FAIL: missing coverage matrix: $MATRIX" >&2
    exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
    echo "FAIL: jq is required for strict per-section JSON diff" >&2
    exit 1
fi

fail=0

diff_sets() {
    section="$1"
    code_tmp="$2"
    mat_tmp="$3"
    local_fail=0
    c_n=$(wc -l < "$code_tmp" | tr -d ' ')
    m_n=$(wc -l < "$mat_tmp" | tr -d ' ')
    if [ "$c_n" -eq 0 ]; then
        echo "FAIL: [$section] extracted 0 entries from code" >&2
        local_fail=$((local_fail + 1))
    fi
    if [ "$m_n" -eq 0 ]; then
        echo "FAIL: [$section] matrix has 0 entries" >&2
        local_fail=$((local_fail + 1))
    fi
    missing_in_mat=$(comm -23 "$code_tmp" "$mat_tmp")
    stale_in_mat=$(comm -13 "$code_tmp" "$mat_tmp")
    if [ -n "$missing_in_mat" ]; then
        for id in $missing_in_mat; do
            echo "FAIL: [$section] missing in matrix: $id" >&2
            local_fail=$((local_fail + 1))
        done
    fi
    if [ -n "$stale_in_mat" ]; then
        for id in $stale_in_mat; do
            echo "FAIL: [$section] stale in matrix (not in code): $id" >&2
            local_fail=$((local_fail + 1))
        done
    fi
    if [ "$local_fail" -ne 0 ]; then
        echo "$local_fail" >> "$TMPD/fails"
    fi
    echo "$c_n"
}

TMPD=$(mktemp -d /tmp/specular-cov.XXXXXX)
trap 'rm -rf "$TMPD"' EXIT
: > "$TMPD/fails"

# 1. HUD ops: forgeOpsForPath: <-> .hud_ops[].id
awk '/forgeOpsForPath:/{flag=1; next} flag && /openForgePicker:/{flag=0} flag' "$HUD" \
    | grep -Eo '@"op"[[:space:]]*:[[:space:]]*@"[^"]+"' \
    | sed -E 's/.*"([^"]+)"$/\1/' | sort -u > "$TMPD/hud_code"
jq -r '.hud_ops[].id' "$MATRIX" | sort -u > "$TMPD/hud_mat"
hud_count=$(diff_sets "hud_ops" "$TMPD/hud_code" "$TMPD/hud_mat")

# 2. Core forge ops: core/forge.blood <-> (.hud_ops[].id + .core_only_ops[].id)
grep -Eo 'ForgeOperation \{ id: "[^"]+"' "$FORGE" \
    | sed -E 's/.*"([^"]+)"$/\1/' | sort -u > "$TMPD/core_code"
jq -r '[.hud_ops[].id, .core_only_ops[].id] | unique | .[]' "$MATRIX" | sort -u > "$TMPD/core_mat"
core_count=$(diff_sets "core_ops" "$TMPD/core_code" "$TMPD/core_mat")

# 3. --state subcommands: app/main.blood <-> .state_subcommands[]
grep -Eo 'if \(cmd == "[^"]+"' "$MAIN" \
    | sed -E 's/.*"([^"]+)"$/\1/' | sort -u > "$TMPD/state_code"
jq -r '.state_subcommands[]' "$MATRIX" | sort -u > "$TMPD/state_mat"
state_count=$(diff_sets "state_subcommands" "$TMPD/state_code" "$TMPD/state_mat")

# 4. @export("specular_cb_*"): app/callbacks.blood <-> .cb_exports[]
grep -Eo '@export\("specular_cb_[^"]+"\)' "$CBS" \
    | sed -E 's/.*"([^"]+)"\)$/\1/' | sort -u > "$TMPD/cb_code"
jq -r '.cb_exports[]' "$MATRIX" | sort -u > "$TMPD/cb_mat"
cb_count=$(diff_sets "cb_exports" "$TMPD/cb_code" "$TMPD/cb_mat")

# 5. CLI routes: Usage line in app/main.blood <-> .cli_routes[]
grep -Eo 'Usage: Specular \[[^]]+\]' "$MAIN" \
    | grep -Eo '\-\-[a-z-]+' | sort -u > "$TMPD/cli_code"
printf '%s\n' "--help" >> "$TMPD/cli_code"
sort -u -o "$TMPD/cli_code" "$TMPD/cli_code"
jq -r '.cli_routes[]' "$MATRIX" | sort -u > "$TMPD/cli_mat"
cli_count=$(diff_sets "cli_routes" "$TMPD/cli_code" "$TMPD/cli_mat")

# 6. Hotkey gestures: core/hotkey_guard.blood MODIFIER_* <-> .hotkey_gestures[]
grep -Eo 'pub const MODIFIER_[A-Z]+' "$HG" \
    | sed -E 's/.*MODIFIER_([A-Z]+)$/double-tap-\1/' \
    | tr '[:upper:]' '[:lower:]' | sort -u > "$TMPD/hk_code"
jq -r '.hotkey_gestures[]' "$MATRIX" | sort -u > "$TMPD/hk_mat"
hk_count=$(diff_sets "hotkey_gestures" "$TMPD/hk_code" "$TMPD/hk_mat")

fail=$(awk '{s+=$1} END {print s+0}' "$TMPD/fails")
if [ "$fail" -ne 0 ]; then
    echo "coverage-diff: FAIL ($fail discrepancy/ies)" >&2
    exit 1
fi

echo "coverage-diff: OK (hud_ops=$hud_count core_ops=$core_count state_cmds=$state_count cb_exports=$cb_count cli_routes=$cli_count hotkeys=$hk_count)"
