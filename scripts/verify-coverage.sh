#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
ACTIONS_FILE="$ROOT/core/actions.blood"
ACTION_MATRIX="$ROOT/docs/action-execution-matrix.json"

if ! command -v jq >/dev/null 2>&1; then
    echo "FAIL: jq is required for strict per-section JSON diff" >&2
    exit 1
fi

verify_action_matrix() {
    if [ ! -f "$ACTION_MATRIX" ]; then
        echo "FAIL: missing action execution matrix: $ACTION_MATRIX" >&2
        return 1
    fi
    if [ ! -f "$ACTIONS_FILE" ]; then
        echo "FAIL: missing actions registry source: $ACTIONS_FILE" >&2
        return 1
    fi

    grep -Eo '(forge_def|state_def|ext_def)\("[^"]+"' "$ACTIONS_FILE" \
        | sed -E 's/.*"([^"]+)"$/\1/' | sort -u > "$TMPD/act_code"
    jq -r '.actions[].action_id' "$ACTION_MATRIX" | sort -u > "$TMPD/act_mat"

    a_fail=0
    c_n=$(wc -l < "$TMPD/act_code" | tr -d ' ')
    m_n=$(wc -l < "$TMPD/act_mat" | tr -d ' ')
    if [ "$c_n" -ne 54 ] || [ "$m_n" -ne 54 ]; then
        echo "FAIL: [action_matrix] expected 54 actions (code=$c_n matrix=$m_n)" >&2
        a_fail=$((a_fail + 1))
    fi
    missing=$(comm -23 "$TMPD/act_code" "$TMPD/act_mat")
    stale=$(comm -13 "$TMPD/act_code" "$TMPD/act_mat")
    if [ -n "$missing" ]; then
        for id in $missing; do
            echo "FAIL: [action_matrix] missing in matrix: $id" >&2
            a_fail=$((a_fail + 1))
        done
    fi
    if [ -n "$stale" ]; then
        for id in $stale; do
            echo "FAIL: [action_matrix] stale in matrix (not in actions.blood): $id" >&2
            a_fail=$((a_fail + 1))
        done
    fi

    # Verify all 10 required columns are present and non-empty for every row
    bad_cols=$(jq -r '
        .required_columns as $req |
        .actions[] |
        . as $row |
        $req[] |
        select(($row[.] // "") | tostring | length == 0) |
        "\($row.action_id): missing/empty \(.)"
    ' "$ACTION_MATRIX")
    if [ -n "$bad_cols" ]; then
        echo "FAIL: [action_matrix] incomplete columns:" >&2
        printf '%s\n' "$bad_cols" >&2
        a_fail=$((a_fail + 1))
    fi

    # Verify execution_mode enum values
    bad_modes=$(jq -r '.actions[] | select(.execution_mode != "in_process_light" and .execution_mode != "supervised_ephemeral") | "\(.action_id): invalid execution_mode=\(.execution_mode)"' "$ACTION_MATRIX")
    if [ -n "$bad_modes" ]; then
        echo "FAIL: [action_matrix] invalid execution_mode:" >&2
        printf '%s\n' "$bad_modes" >&2
        a_fail=$((a_fail + 1))
    fi

    if [ "$a_fail" -ne 0 ]; then
        return 1
    fi
    echo "action-matrix: OK (actions=$m_n columns=10)"
    return 0
}

run_exec_actions() {
    BIN="$1"
    if [ ! -x "$BIN" ]; then
        echo "FAIL: --exec-actions binary not executable: $BIN" >&2
        exit 1
    fi

    verify_action_matrix

    DISP_DIR="$TMPD/specular-data"
    FIX_DIR="$TMPD/fixtures"
    DEST_DIR="$TMPD/dest"
    mkdir -p "$DISP_DIR" "$FIX_DIR" "$DEST_DIR"

    JSON_IN="$FIX_DIR/sample.json"
    JSON_OUT="$TMPD/out.json"
    WEIGHTS_IN="$FIX_DIR/sample.safetensors"
    IMG_IN="$FIX_DIR/sample.png"
    IMG_OUT="$TMPD/out.png"
    VID_IN="$FIX_DIR/sample.mp4"
    VID_OUT="$TMPD/out.mp4"
    GIF_OUT="$TMPD/out.gif"
    AUDIO_IN="$FIX_DIR/sample.m4a"
    AUDIO_OUT="$TMPD/out.m4a"
    PDF_IN="$FIX_DIR/sample.pdf"
    PDF_OUT="$TMPD/out.pdf"
    OLD_BIN="$FIX_DIR/old_bin"
    NEW_BIN="$FIX_DIR/new_bin"
    OUT_BIN="$TMPD/patched_bin"
    SDELTA_FILE="$FIX_DIR/patch.sdelta"
    PUB_KEY="$FIX_DIR/ed25519.pub"
    SEC_KEY="$FIX_DIR/ed25519.sec"
    SYNC_DIR="$TMPD/sync-dir"
    SYNC_KEY="$FIX_DIR/sync.key"
    mkdir -p "$SYNC_DIR"
    printf 'SPECULAR_OLD_BIN_V300_PAYLOAD_0001\n' > "$OLD_BIN"
    printf 'SPECULAR_NEW_BIN_V310_PAYLOAD_0002_UPDATED\n' > "$NEW_BIN"
    SPECULAR_DATA_DIR="$DISP_DIR" "$BIN" updater keygen "$PUB_KEY" "$SEC_KEY" >/dev/null 2>&1 || true
    SPECULAR_DATA_DIR="$DISP_DIR" "$BIN" updater delta-create "$OLD_BIN" "$NEW_BIN" "$SDELTA_FILE" 3.0.0 3.1.0 "$SEC_KEY" >/dev/null 2>&1 || true
    SPECULAR_DATA_DIR="$DISP_DIR" "$BIN" sync keygen "$SYNC_KEY" >/dev/null 2>&1 || true

    printf '{"ok":true,"fixture":"q01"}\n' > "$JSON_IN"
    # Valid 1-tensor safetensors fixture: 8-byte LE header length (54 = 0x36 = \066) + JSON + 4 data bytes
    printf '\066\000\000\000\000\000\000\000{"w":{"dtype":"F32","shape":[1],"data_offsets":[0,4]}}\000\000\000\000' > "$WEIGHTS_IN"
    "$BIN" --worker render-icon "$IMG_IN" >/dev/null 2>&1 || true

    # Valid minimal 1-page PDF with text so PDFKit/Quartz/Vision can open & process it
    cat > "$PDF_IN" <<'PDFEOF'
%PDF-1.4
1 0 obj
<< /Type /Catalog /Pages 2 0 R >>
endobj
2 0 obj
<< /Type /Pages /Kids [3 0 R] /Count 1 >>
endobj
3 0 obj
<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>
endobj
4 0 obj
<< /Length 55 >>
stream
BT /F1 18 Tf 40 120 Td (Specular Q01 Test Fixture) Tj ET
endstream
endobj
5 0 obj
<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>
endobj
xref
0 6
0000000000 65535 f 
0000000009 00000 n 
0000000058 00000 n 
0000000115 00000 n 
0000000241 00000 n 
0000000346 00000 n 
trailer
<< /Size 6 /Root 1 0 R >>
startxref
416
%%EOF
PDFEOF

    # Real valid MP4/M4A fixtures via ffmpeg (check standard Homebrew paths too)
    FFMPEG_BIN="$(command -v ffmpeg 2>/dev/null || true)"
    if [ -z "$FFMPEG_BIN" ] && [ -x /opt/homebrew/bin/ffmpeg ]; then
        FFMPEG_BIN="/opt/homebrew/bin/ffmpeg"
    fi
    if [ -z "$FFMPEG_BIN" ] && [ -x /usr/local/bin/ffmpeg ]; then
        FFMPEG_BIN="/usr/local/bin/ffmpeg"
    fi
    if [ -n "$FFMPEG_BIN" ]; then
        "$FFMPEG_BIN" -loglevel error -y -f lavfi -i color=c=0x1e293b:s=320x240:d=0.5 -f lavfi -i anullsrc=r=44100:cl=mono -shortest -c:v libx264 -pix_fmt yuv420p -c:a aac "$VID_IN" >/dev/null 2>&1 || true
        "$FFMPEG_BIN" -loglevel error -y -f lavfi -i anullsrc=r=44100:cl=mono -t 0.5 -c:a aac "$AUDIO_IN" >/dev/null 2>&1 || true
    elif [ -f "$ROOT/build/release-candidate/specular-v3.0.0-motion-reel.mp4" ]; then
        cp "$ROOT/build/release-candidate/specular-v3.0.0-motion-reel.mp4" "$VID_IN"
    fi
    if [ ! -s "$VID_IN" ] || [ ! -s "$AUDIO_IN" ]; then
        echo "FAIL: unable to create valid MP4/M4A fixtures (install ffmpeg or ensure audio fixture exists)" >&2
        exit 1
    fi

    # Dedicated movable file for flux.route-drop so sample.json remains intact for later actions
    DROP_IN="$FIX_DIR/drop-sample.json"
    printf '{"drop":true,"fixture":"q01"}\n' > "$DROP_IN"

    passed=0
    failed=0
    desc_rejected=0

    jq -r '.actions[] | "\(.action_id)\t\(.cli_consumer)"' "$ACTION_MATRIX" > "$TMPD/actions.tsv"
    while IFS="$(printf '\t')" read -r action_id cli_tmpl; do
        in_json="$JSON_IN"
        if [ "$action_id" = "flux.route-drop" ]; then
            in_json="$DROP_IN"
        fi
        cmd_str=$(printf '%s' "$cli_tmpl" \
            | sed \
                -e "s|<json_in>|$in_json|g" \
                -e "s|<json_out>|$JSON_OUT|g" \
                -e "s|<weights_in>|$WEIGHTS_IN|g" \
                -e "s|<img_in>|$IMG_IN|g" \
                -e "s|<img_out>|$IMG_OUT|g" \
                -e "s|<vid_in>|$VID_IN|g" \
                -e "s|<vid_out>|$VID_OUT|g" \
                -e "s|<gif_out>|$GIF_OUT|g" \
                -e "s|<audio_in>|$AUDIO_IN|g" \
                -e "s|<audio_out>|$AUDIO_OUT|g" \
                -e "s|<pdf_in>|$PDF_IN|g" \
                -e "s|<pdf_out>|$PDF_OUT|g" \
                -e "s|<in_pdf>|$PDF_IN|g" \
                -e "s|<out_pdf>|$PDF_OUT|g" \
                -e "s|<old_bin>|$OLD_BIN|g" \
                -e "s|<sdelta>|$SDELTA_FILE|g" \
                -e "s|<out_bin>|$OUT_BIN|g" \
                -e "s|<pub_key>|$PUB_KEY|g" \
                -e "s|<sync_dir>|$SYNC_DIR|g" \
                -e "s|<key_file>|$SYNC_KEY|g" \
                -e "s|<dest_dir>|$DEST_DIR|g" \
                -e "s|<data_dir>|$DISP_DIR|g")

        if [ "$action_id" = "echo.undo-latest" ]; then
            # Ensure a journaled undo record exists for echo.undo-latest to pop
            SPECULAR_DATA_DIR="$DISP_DIR" "$BIN" --state push-undo q01-echo-seed "$JSON_IN" "$JSON_OUT" >/dev/null 2>&1 || true
        fi

        out_file="$TMPD/out_${action_id}.txt"
        err_file="$TMPD/err_${action_id}.txt"
        set +e
        if [ "$action_id" = "encrypt-aes" ]; then
            # shellcheck disable=SC2086
            SPECULAR_DATA_DIR="$DISP_DIR" SPECULAR_VAULT_PASSWORD="q01-disposable-pass" "$BIN" $cmd_str >"$out_file" 2>"$err_file"
        else
            # shellcheck disable=SC2086
            SPECULAR_DATA_DIR="$DISP_DIR" "$BIN" $cmd_str >"$out_file" 2>"$err_file"
        fi
        rc=$?
        set -e

        out_body=$(cat "$out_file" 2>/dev/null || true)
        # Zero Descriptor Masquerade Rule: reject descriptor_only:true or executed:false
        is_desc=0
        if printf '%s' "$out_body" | grep -Eq '"descriptor_only"[[:space:]]*:[[:space:]]*true'; then
            is_desc=1
        fi
        is_unexec=0
        if printf '%s' "$out_body" | grep -Eq '"executed"[[:space:]]*:[[:space:]]*false'; then
            is_unexec=1
        fi

        if [ "$is_desc" -eq 1 ]; then
            echo "FAIL: [exec] $action_id -> descriptor_only:true rejected (Zero Descriptor Masquerade)" >&2
            failed=$((failed + 1))
            desc_rejected=$((desc_rejected + 1))
        elif [ "$is_unexec" -eq 1 ]; then
            echo "FAIL: [exec] $action_id -> executed:false rejected" >&2
            failed=$((failed + 1))
        elif [ "$rc" -ne 0 ]; then
            snippet=$(printf '%s' "$out_body" | tr '\n' ' ' | cut -c1-160)
            echo "FAIL: [exec] $action_id -> exit=$rc out=$snippet" >&2
            failed=$((failed + 1))
        else
            passed=$((passed + 1))
        fi
    done < "$TMPD/actions.tsv"

    echo "exec-actions: passed=$passed failed=$failed descriptor_rejected=$desc_rejected total=$((passed + failed))"
    if [ "$failed" -ne 0 ]; then
        exit 1
    fi
    exit 0
}

TMPD=$(mktemp -d /tmp/specular-cov.XXXXXX)
trap 'rm -rf "$TMPD"' EXIT
: > "$TMPD/fails"

if [ "${1:-}" = "--exec-actions" ]; then
    if [ -z "${2:-}" ]; then
        echo "Usage: $0 --exec-actions <specular-binary>" >&2
        exit 2
    fi
    run_exec_actions "$2"
fi

if [ "${1:-}" = "--action-matrix-only" ]; then
    verify_action_matrix
    exit $?
fi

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

# 7. Bidirectional 54-action execution matrix
if ! verify_action_matrix; then
    echo "1" >> "$TMPD/fails"
fi

fail=$(awk '{s+=$1} END {print s+0}' "$TMPD/fails")
if [ "$fail" -ne 0 ]; then
    echo "coverage-diff: FAIL ($fail discrepancy/ies)" >&2
    exit 1
fi

echo "coverage-diff: OK (hud_ops=$hud_count core_ops=$core_count state_cmds=$state_count cb_exports=$cb_count cli_routes=$cli_count hotkeys=$hk_count action_matrix=54)"
