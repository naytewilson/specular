#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
MATRIX="${1:-$ROOT/docs/coverage-matrix.json}"
HUD="$ROOT/app/native/hud_and_bar.m"
FORGE="$ROOT/core/forge.blood"
MAIN="$ROOT/app/main.blood"
CBS="$ROOT/app/callbacks.blood"

if [ ! -f "$MATRIX" ]; then
    echo "FAIL: missing coverage matrix: $MATRIX" >&2
    exit 1
fi

fail=0
check_present() {
    kind="$1"
    id="$2"
    if ! grep -Fq "\"$id\"" "$MATRIX"; then
        echo "FAIL: unmapped $kind id: $id" >&2
        fail=$((fail + 1))
    fi
}

# 1. HUD ops from forgeOpsForPath: (lines 1543-1591)
hud_ids=$(awk '/forgeOpsForPath:/{flag=1; next} flag && /openForgePicker:/{flag=0} flag' "$HUD" \
    | grep -Eo '@"op"[[:space:]]*:[[:space:]]*@"[^"]+"' \
    | sed -E 's/.*"([^"]+)"$/\1/' | sort -u)
hud_count=0
for id in $hud_ids; do
    hud_count=$((hud_count + 1))
    check_present "hud_op" "$id"
done

# 2. Core forge ops from core/forge.blood
core_ids=$(grep -Eo 'ForgeOperation \{ id: "[^"]+"' "$FORGE" \
    | sed -E 's/.*"([^"]+)"$/\1/' | sort -u)
core_count=0
for id in $core_ids; do
    core_count=$((core_count + 1))
    check_present "core_forge_op" "$id"
done

# 3. --state subcommands from app/main.blood
state_ids=$(grep -Eo 'if \(cmd == "[^"]+"' "$MAIN" \
    | sed -E 's/.*"([^"]+)"$/\1/' | sort -u)
state_count=0
for id in $state_ids; do
    state_count=$((state_count + 1))
    check_present "state_subcommand" "$id"
done

# 4. @export("specular_cb_*") from app/callbacks.blood
cb_ids=$(grep -Eo '@export\("specular_cb_[^"]+"\)' "$CBS" \
    | sed -E 's/.*"([^"]+)"\)$/\1/' | sort -u)
cb_count=0
for id in $cb_ids; do
    cb_count=$((cb_count + 1))
    check_present "cb_export" "$id"
done

if [ "$fail" -ne 0 ]; then
    echo "coverage-diff: FAIL ($fail unmapped entries)" >&2
    exit 1
fi

echo "coverage-diff: OK (hud_ops=$hud_count core_ops=$core_count state_cmds=$state_count cb_exports=$cb_count)"
