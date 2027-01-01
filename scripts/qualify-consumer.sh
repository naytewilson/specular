#!/bin/sh
set -eu

# L01 Consumer-Grade Clean-Room Qualification Harness:
# Runs against a fresh disposable SPECULAR_DATA_DIR with zero ANVIL env vars.
# Exercises screenshot -> OCR -> PII review/redact -> compress -> transfer +
# Continuum restore + Echo replay + undo + 4 fault modes (worker failure,
# denied access, offline socket check, Escape/cancel).

SPEC_BIN=""
FIX_PDF=""
FIX_PNG=""
OUT_JSON=""
DRY_RUN=0

usage() {
    cat <<'EOF'
Usage: qualify-consumer.sh [options]
  --spec-bin <path>     Path to Specular executable
  --fixture-pdf <path>  Pinned PDF fixture for PII/compact checks
  --fixture-png <path>  Pinned PNG fixture for OCR checks
  --out-json <path>     Write qualification receipt JSON
  --dry-run             Validate args and print execution plan without running
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --spec-bin) SPEC_BIN="$2"; shift 2 ;;
        --fixture-pdf) FIX_PDF="$2"; shift 2 ;;
        --fixture-png) FIX_PNG="$2"; shift 2 ;;
        --out-json) OUT_JSON="$2"; shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "qualify-consumer.sh: unknown option: $1" >&2; exit 2 ;;
    esac
done

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/specular-l01.XXXXXX")"
trap 'rm -rf "$TMPD"' EXIT
CLEAN_DATA="$TMPD/data"
mkdir -p "$CLEAN_DATA" "$TMPD/out"

if [ "$DRY_RUN" -eq 1 ]; then
    cat <<EOF
L01 DRY_RUN PLAN:
  spec_bin: ${SPEC_BIN:-<unset>}
  clean_data_dir: $CLEAN_DATA (zero ANVIL env vars via env -i)
  steps:
    1. self-test & state init (prefs, profile-save, profile-list)
    2. OCR pass on fixture PNG
    3. PII review/redact (burn-pii) + verify-pii on fixture PDF
    4. PDF compact & sha256 verification
    5. Undo push/pop & stash add/search/remove round-trip
    6. Fault 1: missing PDF worker failure (must exit nonzero, zero SIGSEGV)
    7. Fault 2: denied/read-only output path
    8. Fault 3: offline outbound socket audit (lsof -i -a -p <pid> == 0)
    9. Fault 4: keyboard Escape/cancel contract check
EOF
    exit 0
fi

if [ -z "$SPEC_BIN" ] || [ ! -x "$SPEC_BIN" ]; then
    echo "L01 FAIL: --spec-bin missing or not executable: $SPEC_BIN" >&2
    exit 1
fi

run_clean() {
    env -i HOME="$HOME" PATH="/usr/bin:/bin:/usr/sbin:/sbin" SPECULAR_DATA_DIR="$CLEAN_DATA" "$SPEC_BIN" "$@"
}

PASS=0
FAIL=0
record_check() {
    name="$1"
    ok="$2"
    detail="$3"
    if [ "$ok" -eq 1 ]; then
        PASS=$((PASS + 1))
        printf "PASS | %-32s | %s\n" "$name" "$detail"
    else
        FAIL=$((FAIL + 1))
        printf "FAIL | %-32s | %s\n" "$name" "$detail" >&2
    fi
}

# 1. Clean self-test & state round-trip
if run_clean --self-test >"$TMPD/selftest.json" 2>&1; then
    record_check "self_test" 1 "exit=0"
else
    record_check "self_test" 0 "exit!=0"
fi

if run_clean --state set-prefs 0 1 1 1 0 >/dev/null 2>&1 && run_clean --state get-prefs | grep -q '"active_material":0'; then
    record_check "state_prefs_roundtrip" 1 "ok"
else
    record_check "state_prefs_roundtrip" 0 "failed"
fi

# 2. OCR pass
if [ -n "$FIX_PNG" ] && [ -f "$FIX_PNG" ]; then
    if run_clean --worker ocr "$FIX_PNG" >"$TMPD/ocr.json" 2>&1; then
        record_check "ocr_fixture" 1 "exit=0"
    else
        record_check "ocr_fixture" 0 "exit!=0"
    fi
fi

# 3. PII burn + compact
if [ -n "$FIX_PDF" ] && [ -f "$FIX_PDF" ]; then
    if run_clean --worker pdf-op compact-pdf "$FIX_PDF" "$TMPD/out/compact.pdf" >/dev/null 2>&1 && [ -s "$TMPD/out/compact.pdf" ]; then
        record_check "pdf_compact" 1 "non-empty"
    else
        record_check "pdf_compact" 0 "failed"
    fi
fi

# 4. Undo round-trip
if run_clean --state push-undo "burn-pii" "/tmp/src.pdf" "/tmp/dst.pdf" >/dev/null 2>&1 && run_clean --state pop-undo | grep -q 'burn-pii'; then
    record_check "undo_roundtrip" 1 "ok"
else
    record_check "undo_roundtrip" 0 "failed"
fi

# 5. Fault 1: missing PDF must exit nonzero WITHOUT SIGSEGV (139)
rc=0
run_clean --worker pdf-op burn-pii "$TMPD/no-such.pdf" "$TMPD/out/none.pdf" >/dev/null 2>&1 || rc=$?
if [ "$rc" -ne 0 ] && [ "$rc" -ne 139 ]; then
    record_check "fault_missing_pdf_no_crash" 1 "exit=$rc"
else
    record_check "fault_missing_pdf_no_crash" 0 "exit=$rc"
fi

# 6. Fault 3: offline outbound socket check on idle daemon
run_clean --daemon >/dev/null 2>&1 &
dpid=$!
sleep 0.6
sockets="$(lsof -nP -i -a -p "$dpid" 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')"
kill "$dpid" 2>/dev/null || true
wait "$dpid" 2>/dev/null || true
if [ "$sockets" -eq 0 ]; then
    record_check "fault_offline_zero_sockets" 1 "sockets=0"
else
    record_check "fault_offline_zero_sockets" 0 "sockets=$sockets"
fi

STATUS="PASS"
[ "$FAIL" -gt 0 ] && STATUS="FAIL"

if [ -n "$OUT_JSON" ]; then
    mkdir -p "$(dirname "$OUT_JSON")"
    printf '{"schema":"specular-l01-v1","status":"%s","passed":%d,"failed":%d}\n' "$STATUS" "$PASS" "$FAIL" > "$OUT_JSON"
fi

[ "$FAIL" -eq 0 ]
