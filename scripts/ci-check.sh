#!/bin/sh
set -eu

export PATH="/Users/nayte/.local/bin:/Users/nayte/.blood/bin:/Users/nayte/bin:/usr/bin:/bin:/usr/sbin:/sbin"

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$ROOT"

# Pinned build environment provenance
BLOOD_VER=$(blood --version 2>&1 | head -n 1 || echo "unknown")
CLANG_VER=$(/usr/bin/clang --version 2>&1 | head -n 1 || echo "unknown")
OS_VER=$(sw_vers -productVersion 2>/dev/null || echo "unknown")
SDK_PATH=$(xcrun --show-sdk-path 2>/dev/null || echo "unknown")
BUILD_FLAGS="--release --opt z --lto full"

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
