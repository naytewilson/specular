#!/bin/sh
set -eu

export PATH="/Users/nayte/.local/bin:/Users/nayte/.blood/bin:/Users/nayte/bin:/usr/bin:/bin:/usr/sbin:/sbin"

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$ROOT"

APP_DIR="$ROOT/build/Specular.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"
RES_DIR="$APP_DIR/Contents/Resources"

mkdir -p "$MACOS_DIR" "$RES_DIR"

blood check
BLOOD_NO_VERDICT_CACHE=1 blood test --release --engine native
blood lint
bandage
bandage complexity

blood build specular.main --release --opt z --lto full -o "$MACOS_DIR/Specular"
chmod 0755 "$MACOS_DIR/Specular"

ICON_TMP="$ROOT/build/AppIcon.iconset"
MASTER_PNG="$ROOT/build/icon_1024.png"
rm -rf "$ICON_TMP" "$MASTER_PNG"
mkdir -p "$ICON_TMP"
"$MACOS_DIR/Specular" --worker render-icon "$MASTER_PNG" >/dev/null

for sz in 16 32 128 256 512; do
    sips -z "$sz" "$sz" "$MASTER_PNG" --out "$ICON_TMP/icon_${sz}x${sz}.png" >/dev/null
    sz2=$((sz * 2))
    sips -z "$sz2" "$sz2" "$MASTER_PNG" --out "$ICON_TMP/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICON_TMP" -o "$RES_DIR/AppIcon.icns"
rm -rf "$ICON_TMP" "$MASTER_PNG"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Specular</string>
    <key>CFBundleExecutable</key>
    <string>Specular</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>org.macbrains.specular</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Specular</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0.0</string>
    <key>CFBundleVersion</key>
    <string>200</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Nayte Wilson. MIT License.</string>
    <key>PrototypeOSAware</key>
    <true/>
    <key>LSEnvironment</key>
    <dict>
        <key>MallocLargeCache</key>
        <string>0</string>
        <key>MallocSpaceEfficient</key>
        <string>1</string>
    </dict>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP_DIR/Contents/PkgInfo"
SIGN_ID="${SPECULAR_CODESIGN_IDENTITY:--}"
codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"
echo "Built and signed ($SIGN_ID): $APP_DIR"
