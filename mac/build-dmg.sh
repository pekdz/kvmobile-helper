#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUNDLE_ID="dev.pekdz.kvmobile.helper"
OUT_DIR="${OUT_DIR:-$REPO_DIR/dist}"
ICON_SRC="$REPO_DIR/assets/AppIcon.png"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

APP_NAME="KVMobileHelper.app"
APP_PATH="$WORK_DIR/$APP_NAME"
BIN_PATH="$APP_PATH/Contents/MacOS/KVMobileHelper"
RESOURCES_DIR="$APP_PATH/Contents/Resources"
DMG_NAME="KVMobileHelper-${VERSION}-macos.dmg"
DMG_PATH="$OUT_DIR/$DMG_NAME"

mkdir -p "$APP_PATH/Contents/MacOS" "$RESOURCES_DIR" "$OUT_DIR"

echo "1/5 Compiling Universal Binary (arm64 + x86_64)..."
swiftc -O -target arm64-apple-macos14.0 "$SCRIPT_DIR/KVMobileHelper.swift" -o "$WORK_DIR/KVMobileHelper-arm64"
swiftc -O -target x86_64-apple-macos14.0 "$SCRIPT_DIR/KVMobileHelper.swift" -o "$WORK_DIR/KVMobileHelper-x86_64"
lipo -create "$WORK_DIR/KVMobileHelper-arm64" "$WORK_DIR/KVMobileHelper-x86_64" -output "$BIN_PATH"
chmod +x "$BIN_PATH"
lipo -info "$BIN_PATH"

echo "2/5 Running protocol self-test..."
"$BIN_PATH" --self-test

echo "3/5 Building app bundle and icon..."
cat > "$APP_PATH/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>KVMobile Helper</string>
    <key>CFBundleExecutable</key>
    <string>KVMobileHelper</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>KVMobileHelper</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>KVMobile</string>
</dict>
</plist>
EOF

if [[ -f "$ICON_SRC" ]] && command -v sips >/dev/null && command -v iconutil >/dev/null; then
    ICONSET_DIR="$WORK_DIR/AppIcon.iconset"
    mkdir -p "$ICONSET_DIR"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z "$double" "$double" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
fi

echo "4/5 Signing app bundle..."
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_PATH"
else
    echo "SIGN_IDENTITY not set; using ad-hoc signing for local build."
    codesign --force --deep --sign - -i "$BUNDLE_ID" "$APP_PATH"
fi
codesign --verify --deep --strict "$APP_PATH"

echo "5/5 Creating DMG..."
DMG_STAGE="$WORK_DIR/dmg"
mkdir -p "$DMG_STAGE"
cp -R "$APP_PATH" "$DMG_STAGE/"
ln -s /Applications "$DMG_STAGE/Applications"
rm -f "$DMG_PATH"
hdiutil create -volname "KVMobile Helper" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
fi

if [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
    echo "Submitting DMG for Apple notarization..."
    xcrun notarytool submit "$DMG_PATH" \
        --apple-id "$APPLE_ID" \
        --team-id "$APPLE_TEAM_ID" \
        --password "$APPLE_APP_PASSWORD" \
        --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
fi

(cd "$OUT_DIR" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")
echo "Done: $DMG_PATH"
