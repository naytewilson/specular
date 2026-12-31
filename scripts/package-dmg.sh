#!/bin/sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
APP_DIR="$ROOT/build/Specular.app"
STAGE_DIR="$ROOT/build/dmg-stage"
DMG_OUT="$ROOT/build/Specular-2.0.0-arm64.dmg"

if [ ! -d "$APP_DIR" ]; then
    sh "$ROOT/scripts/build-app.sh"
fi

rm -rf "$STAGE_DIR" "$DMG_OUT"
mkdir -p "$STAGE_DIR"
cp -R "$APP_DIR" "$STAGE_DIR/Specular.app"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
    -volname "Specular 2.0.0" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_OUT" >/dev/null

rm -rf "$STAGE_DIR"
shasum -a 256 "$DMG_OUT" > "$DMG_OUT.sha256"
echo "Packaged DMG: $DMG_OUT"
cat "$DMG_OUT.sha256"
