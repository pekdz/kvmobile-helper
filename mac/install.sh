#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_DIR="$HOME/Applications"
APP_NAME="KVMobileHelper.app"
APP_PATH="$APP_DIR/$APP_NAME"
BIN_PATH="$APP_PATH/Contents/MacOS/KVMobileHelper"
RESOURCES_DIR="$APP_PATH/Contents/Resources"
ICON_SRC="$REPO_DIR/assets/AppIcon.png"
BUNDLE_ID="dev.pekdz.kvmobile.helper"
PLIST_DIR="$HOME/Library/LaunchAgents"
PLIST_PATH="$PLIST_DIR/${BUNDLE_ID}.plist"
LOG_PATH="$HOME/Library/Logs/kvmobile-helper.log"
UID_NUM="$(id -u)"

mkdir -p "$APP_PATH/Contents/MacOS" "$RESOURCES_DIR" "$PLIST_DIR" "$HOME/Library/Logs"

# 清理旧版本 KVMobilePaste（如有）
launchctl bootout "gui/${UID_NUM}" "$PLIST_DIR/dev.pekdz.kvmobile.paste.plist" 2>/dev/null || true
rm -rf "$PLIST_DIR/dev.pekdz.kvmobile.paste.plist" "$APP_DIR/KVMobilePaste.app" "$HOME/.local/bin/kvmobile-paste"

echo "1/4 编译 KVMobile Helper…"
swiftc -O "$SCRIPT_DIR/KVMobileHelper.swift" -o "$BIN_PATH"
chmod +x "$BIN_PATH"

echo "2/4 运行协议自检…"
"$BIN_PATH" --self-test

echo "3/4 创建应用包、生成图标并签名…"
cat > "$APP_PATH/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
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
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>KVMobile</string>
</dict>
</plist>
EOF

# 使用 KVMobile 主工程图标生成 .icns，让访达/辅助功能/登录项均显示 KVMobile 图标
if [[ -f "$ICON_SRC" ]] && command -v sips >/dev/null && command -v iconutil >/dev/null; then
    ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$ICONSET_DIR"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z "$double" "$double" "$ICON_SRC" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
    rm -rf "$(dirname "$ICONSET_DIR")"
fi

# 自动选择签名证书：优先 SIGN_IDENTITY 环境变量，其次本机 Developer ID / Apple Development，最后 ad-hoc
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application|Apple Development/ { print $2; exit }' || true)"
fi

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    echo "使用以下证书签名：$SIGN_IDENTITY"
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_PATH"
else
    echo "未找到开发者证书，将使用临时签名（应用标识符：$BUNDLE_ID）"
    codesign --force --deep --sign - -i "$BUNDLE_ID" "$APP_PATH"
fi

echo "4/4 设置 KVMobile Helper 在登录时自动启动…"
cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${BUNDLE_ID}</string>
    <key>AssociatedBundleIdentifiers</key>
    <array>
        <string>${BUNDLE_ID}</string>
    </array>
    <key>ProgramArguments</key>
    <array>
        <string>${BIN_PATH}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>StandardErrorPath</key>
    <string>${LOG_PATH}</string>
    <key>StandardOutPath</key>
    <string>${LOG_PATH}</string>
</dict>
</plist>
EOF

launchctl bootout "gui/${UID_NUM}" "$PLIST_PATH" 2>/dev/null || true
launchctl bootstrap "gui/${UID_NUM}" "$PLIST_PATH"

echo ""
echo "KVMobile Helper 已安装到 $APP_PATH"
echo "点按菜单栏中的键盘图标，即可查看状态、调整设置或退出助手。"
echo "首次启动时，请按提示前往“系统设置”>“隐私与安全性”>“辅助功能”，允许 KVMobile Helper 访问。"
