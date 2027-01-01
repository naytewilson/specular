#!/bin/sh
set -eu

export PATH="$HOME/.local/bin:$HOME/.blood/bin:$HOME/bin:/usr/bin:/bin:/usr/sbin:/sbin"

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$ROOT"

# Pinned build environment assertions (fail closed on missing toolchain)
EXPECTED_BLOOD_PREFIX="blood 0.0.28"
BLOOD_VER=$(blood --version 2>&1 | head -n 1)
CLANG_VER=$(/usr/bin/clang --version 2>&1 | head -n 1)
OS_VER=$(sw_vers -productVersion)
SDK_PATH=$(xcrun --show-sdk-path)
BUILD_FLAGS="--release --opt z --lto full"

if [ -z "$BLOOD_VER" ] || [ -z "$CLANG_VER" ] || [ -z "$OS_VER" ] || [ ! -d "$SDK_PATH" ]; then
    echo "ci-check: FAIL missing required toolchain component" >&2
    exit 1
fi

case "$BLOOD_VER" in
    "$EXPECTED_BLOOD_PREFIX"*) ;;
    *)
        echo "ci-check: WARN blood version drift: got '$BLOOD_VER', expected prefix '$EXPECTED_BLOOD_PREFIX'" >&2
        ;;
esac

echo "ci-check: blood='$BLOOD_VER'"
echo "ci-check: clang='$CLANG_VER'"
echo "ci-check: macos='$OS_VER'"
echo "ci-check: sdk='$SDK_PATH'"
echo "ci-check: flags='$BUILD_FLAGS'"

blood check
BLOOD_NO_VERDICT_CACHE=1 blood test --release --engine native
blood lint
bandage
bandage complexity
echo "ci-check: OK"
