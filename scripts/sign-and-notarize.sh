#!/bin/sh
set -eu

# S5-01: Inside-out code signing and notarization helper for Specular.app.
# Usage:
#   scripts/sign-and-notarize.sh --app <path/to/Specular.app> [--mode auto|adhoc|apple-dev|developer-id] [--dmg <path/to/Specular.dmg>]
#
# Invariants:
#   - Signs nested XPCServices/*.xpc and PlugIns/*.appex before Specular.app (inside-out).
#   - NEVER attaches com.apple.security.app-sandbox on ad-hoc ("-") signatures.
#   - Runs notarytool + stapler only when Developer ID Application + SPECULAR_NOTARY_PROFILE exist.
#   - Fails closed with JSON {"ok":false,"error":"blocked_missing_developer_id_cert"} if
#     --mode developer-id is requested without a Developer ID Application identity.

APP_PATH=""
DMG_PATH=""
MODE="auto"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_ENT="$REPO_ROOT/packaging/entitlements/Specular.entitlements"
WORKER_ENT="$REPO_ROOT/packaging/entitlements/SpecularWorker.entitlements"

while [ "$#" -gt 0 ]; do
    case "$1" in
        --app)
            APP_PATH="${2:-}"
            shift 2
            ;;
        --dmg)
            DMG_PATH="${2:-}"
            shift 2
            ;;
        --mode)
            MODE="${2:-auto}"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 --app <Specular.app> [--mode auto|adhoc|apple-dev|developer-id] [--dmg <Specular.dmg>]"
            exit 0
            ;;
        *)
            echo "{\"ok\":false,\"error\":\"unknown_arg\",\"arg\":\"$1\"}"
            exit 2
            ;;
    esac
done

case "$MODE" in
    auto|adhoc|apple-dev|developer-id) ;;
    *)
        echo "{\"ok\":false,\"error\":\"invalid_mode\",\"mode\":\"$MODE\"}"
        exit 2
        ;;
esac

detect_identity() {
    pattern="$1"
    security find-identity -v -p codesigning 2>/dev/null | grep -F "$pattern" | head -n 1 | sed -n 's/.*"\(.*\)".*/\1/p' || true
}

DEV_ID_IDENT="$(detect_identity "Developer ID Application:")"
APPLE_DEV_IDENT="$(detect_identity "Apple Development:")"

SELECTED_MODE="$MODE"
SIGN_IDENT="-"
HARDENED=0
USE_ENTITLEMENTS=0

if [ "$MODE" = "developer-id" ]; then
    if [ -z "$DEV_ID_IDENT" ]; then
        echo '{"ok":false,"error":"blocked_missing_developer_id_cert"}'
        exit 1
    fi
    SIGN_IDENT="$DEV_ID_IDENT"
    HARDENED=1
    USE_ENTITLEMENTS=1
elif [ "$MODE" = "apple-dev" ]; then
    if [ -z "$APPLE_DEV_IDENT" ]; then
        echo '{"ok":false,"error":"blocked_missing_apple_dev_cert"}'
        exit 1
    fi
    SIGN_IDENT="$APPLE_DEV_IDENT"
    USE_ENTITLEMENTS=1
elif [ "$MODE" = "adhoc" ]; then
    SIGN_IDENT="-"
    HARDENED=0
    USE_ENTITLEMENTS=0
elif [ "$MODE" = "auto" ]; then
    if [ -n "$DEV_ID_IDENT" ]; then
        SELECTED_MODE="developer-id"
        SIGN_IDENT="$DEV_ID_IDENT"
        HARDENED=1
        USE_ENTITLEMENTS=1
    else
        # Public portable fallback: ad-hoc ("-"), never embed personal Apple Development email certs.
        SELECTED_MODE="adhoc"
        SIGN_IDENT="-"
        HARDENED=0
        USE_ENTITLEMENTS=0
    fi
fi

if [ -z "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
    echo '{"ok":false,"error":"missing_app_bundle"}'
    exit 2
fi

sign_bundle() {
    target="$1"
    ent="$2"
    if [ "$HARDENED" -eq 1 ]; then
        if [ "$USE_ENTITLEMENTS" -eq 1 ] && [ -f "$ent" ]; then
            codesign --force --timestamp --options runtime --entitlements "$ent" --sign "$SIGN_IDENT" "$target"
        else
            codesign --force --timestamp --options runtime --sign "$SIGN_IDENT" "$target"
        fi
    else
        # Ad-hoc ("-") signatures MUST NOT attach app-sandbox entitlements.
        if [ "$SIGN_IDENT" != "-" ] && [ "$USE_ENTITLEMENTS" -eq 1 ] && [ -f "$ent" ]; then
            codesign --force --entitlements "$ent" --sign "$SIGN_IDENT" "$target"
        else
            codesign --force --sign "$SIGN_IDENT" "$target"
        fi
    fi
}

# Inside-out signing: XPCServices first, then PlugIns, then outer app bundle.
# Under local apple-dev builds, omit app-sandbox on XPCServices so direct
# posix_spawn --stdio-pool-daemon CLI invocations can read user files outside
# a launchd XPC container; developer-id builds always apply full WORKER_ENT.
if [ -d "$APP_PATH/Contents/XPCServices" ]; then
    for xpc in "$APP_PATH/Contents/XPCServices"/*.xpc; do
        [ -d "$xpc" ] || continue
        if [ "$SELECTED_MODE" = "developer-id" ]; then
            sign_bundle "$xpc" "$WORKER_ENT"
        else
            codesign --force --sign "$SIGN_IDENT" "$xpc"
        fi
    done
fi

if [ -d "$APP_PATH/Contents/PlugIns" ]; then
    for appex in "$APP_PATH/Contents/PlugIns"/*.appex; do
        [ -d "$appex" ] || continue
        sign_bundle "$appex" "$WORKER_ENT"
    done
fi

sign_bundle "$APP_PATH" "$APP_ENT"
codesign --verify --deep --strict "$APP_PATH"

NOTARIZED=false
if [ "$SELECTED_MODE" = "developer-id" ] && [ -n "${SPECULAR_NOTARY_PROFILE:-}" ]; then
    if [ -n "$DMG_PATH" ] && [ -f "$DMG_PATH" ]; then
        codesign --force --timestamp --sign "$SIGN_IDENT" "$DMG_PATH"
        xcrun notarytool submit "$DMG_PATH" --keychain-profile "$SPECULAR_NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG_PATH"
        NOTARIZED=true
    else
        ZIP_TMP="${TMPDIR:-/tmp}/specular-notarize-$$.zip"
        trap 'rm -f "$ZIP_TMP"' EXIT
        ditto -c -k --keepParent "$APP_PATH" "$ZIP_TMP"
        xcrun notarytool submit "$ZIP_TMP" --keychain-profile "$SPECULAR_NOTARY_PROFILE" --wait
        xcrun stapler staple "$APP_PATH"
        rm -f "$ZIP_TMP"
        NOTARIZED=true
    fi
fi

echo "{\"ok\":true,\"mode\":\"$SELECTED_MODE\",\"notarized\":$NOTARIZED,\"app\":\"$APP_PATH\"}"
