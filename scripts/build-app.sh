#!/bin/sh
set -eu

export PATH="/Users/nayte/bin:/Users/nayte/.local/bin:/Users/nayte/.blood/bin:/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$ROOT"

APP_DIR="$ROOT/build/Specular.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"
RES_DIR="$APP_DIR/Contents/Resources"
XPC_DIR="$APP_DIR/Contents/XPCServices/org.macbrains.specular.worker.xpc"
XPC_MACOS="$XPC_DIR/Contents/MacOS"
APPEX_DIR="$APP_DIR/Contents/PlugIns/SpecularFinderExtension.appex"
APPEX_MACOS="$APPEX_DIR/Contents/MacOS"
MODELS_DIR="$RES_DIR/Models"

mkdir -p "$MACOS_DIR" "$RES_DIR" "$XPC_MACOS" "$APPEX_MACOS" "$MODELS_DIR"

blood check
BLOOD_NO_VERDICT_CACHE=1 blood test --release --engine native
blood lint
bandage
bandage complexity

blood build specular.main --release --opt z --lto full -o "$MACOS_DIR/Specular"
chmod 0755 "$MACOS_DIR/Specular"

# S5-02: Build embedded NSXPCService worker bundle (zero network frameworks linked)
/usr/bin/clang -fobjc-arc -O2 -Wall -Wextra \
    -o "$XPC_MACOS/org.macbrains.specular.worker" \
    "$ROOT/app/native/xpc_worker_main.m" \
    "$ROOT/app/native/forge_docs_native.m" \
    "$ROOT/app/native/forge_media.m" \
    "$ROOT/app/native/worker_supervisor.m" \
    -framework AppKit -framework Foundation -framework CoreGraphics \
    -framework CoreVideo -framework CoreImage \
    -framework ImageIO -framework UniformTypeIdentifiers -framework AVFoundation \
    -framework CoreMedia -framework PDFKit -framework Vision
chmod 0755 "$XPC_MACOS/org.macbrains.specular.worker"
cat > "$XPC_DIR/Contents/Info.plist" <<'XPCPLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>org.macbrains.specular.worker</string>
    <key>CFBundleExecutable</key>
    <string>org.macbrains.specular.worker</string>
    <key>CFBundleName</key>
    <string>SpecularWorker</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleShortVersionString</key>
    <string>3.1.0</string>
    <key>CFBundleVersion</key>
    <string>310</string>
    <key>XPCService</key>
    <dict>
        <key>ServiceType</key>
        <string>Application</string>
    </dict>
</dict>
</plist>
XPCPLIST

# S5-06: Build embedded Finder Sync Extension (.appex)
/usr/bin/clang -fobjc-arc -O2 -Wall -Wextra \
    -o "$APPEX_MACOS/SpecularFinderExtension" \
    "$ROOT/app/native/finder_ext_main.m" \
    -framework Cocoa -framework FinderSync -e _NSExtensionMain
chmod 0755 "$APPEX_MACOS/SpecularFinderExtension"
cat > "$APPEX_DIR/Contents/Info.plist" <<'EXTPLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>org.macbrains.specular.finder-ext</string>
    <key>CFBundleDisplayName</key>
    <string>Specular Finder Actions</string>
    <key>CFBundleExecutable</key>
    <string>SpecularFinderExtension</string>
    <key>CFBundleName</key>
    <string>SpecularFinderExtension</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleShortVersionString</key>
    <string>3.1.0</string>
    <key>CFBundleVersion</key>
    <string>310</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.FinderSync</string>
        <key>NSExtensionPrincipalClass</key>
        <string>SpecularFinderSync</string>
    </dict>
</dict>
</plist>
EXTPLIST

# S5-06: Compile-verify Swift AppIntents definition (arm64 macOS 15+)
/usr/bin/xcrun swiftc -parse-as-library -target arm64-apple-macos15.0 -O -c \
    "$ROOT/app/native/SpecularAppIntents.swift" -o "$ROOT/build/SpecularAppIntents.o"
rm -f "$ROOT/build/SpecularAppIntents.o"

# S5-05: Build & compile pure-Swift LUT4 ANE intent router (< 2 MiB, 100% MLComputePlan ANE)
if [ "${SPECULAR_SKIP_ANE_MODEL:-0}" != "1" ]; then
    ANE_TMP="$ROOT/build/ane-intent-stage"
    rm -rf "$ANE_TMP" "$MODELS_DIR/specular-intent-lut4.mlmodelc"
    mkdir -p "$ANE_TMP"
    /usr/bin/xcrun swiftc -O "$ROOT/scripts/build-ane-intent-lut4.swift" -o "$ANE_TMP/build-ane-intent-lut4"
    "$ANE_TMP/build-ane-intent-lut4" --out "$ANE_TMP/pkg"
    if [ -d "$ANE_TMP/pkg/specular-intent-lut4.mlmodelc" ]; then
        cp -R "$ANE_TMP/pkg/specular-intent-lut4.mlmodelc" "$MODELS_DIR/specular-intent-lut4.mlmodelc"
    elif [ -d "$ANE_TMP/pkg/specular-intent-lut4.mlpackage" ]; then
        /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/coremlcompiler compile \
            "$ANE_TMP/pkg/specular-intent-lut4.mlpackage" "$MODELS_DIR" >/dev/null
    fi
    for meta in intent_labels.json eval_metrics.json; do
        if [ -f "$ANE_TMP/pkg/$meta" ]; then
            cp -f "$ANE_TMP/pkg/$meta" "$MODELS_DIR/$meta"
        fi
    done
    rm -rf "$ANE_TMP"
fi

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
    <string>3.1.0</string>
    <key>CFBundleVersion</key>
    <string>310</string>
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
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>org.macbrains.specular.intent</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>specular</string>
            </array>
        </dict>
    </array>
    <key>NSServices</key>
    <array>
        <dict>
            <key>NSMenuItem</key><dict><key>default</key><string>Specular: Strip Metadata</string></dict>
            <key>NSMessage</key><string>stripMetadataService</string>
            <key>NSPortName</key><string>Specular</string>
            <key>NSSendFileTypes</key><array><string>public.image</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key><dict><key>default</key><string>Specular: OCR Extract Text</string></dict>
            <key>NSMessage</key><string>ocrExtractService</string>
            <key>NSPortName</key><string>Specular</string>
            <key>NSSendFileTypes</key><array><string>public.image</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key><dict><key>default</key><string>Specular: Redact PDF PII</string></dict>
            <key>NSMessage</key><string>redactPDFService</string>
            <key>NSPortName</key><string>Specular</string>
            <key>NSSendFileTypes</key><array><string>com.adobe.pdf</string></array>
        </dict>
        <dict>
            <key>NSMenuItem</key><dict><key>default</key><string>Specular: Send to Spatial Shelf</string></dict>
            <key>NSMessage</key><string>sendToShelfService</string>
            <key>NSPortName</key><string>Specular</string>
            <key>NSSendFileTypes</key><array><string>public.item</string></array>
        </dict>
    </array>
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

# S5-01: Inside-out signing (never attaches app-sandbox on ad-hoc `-`)
SIGN_MODE="${SPECULAR_SIGN_MODE:-auto}"
sh "$ROOT/scripts/sign-and-notarize.sh" --app "$APP_DIR" --mode "$SIGN_MODE"
echo "Built and signed ($SIGN_MODE): $APP_DIR"
