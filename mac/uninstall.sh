#!/usr/bin/env bash
set -euo pipefail

BUNDLE_ID="dev.pekdz.kvmobile.helper"
APP_PATH="$HOME/Applications/KVMobileHelper.app"
PLIST_PATH="$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist"
UID_NUM="$(id -u)"

launchctl bootout "gui/${UID_NUM}" "$PLIST_PATH" 2>/dev/null || true
launchctl bootout "gui/${UID_NUM}" "$HOME/Library/LaunchAgents/dev.pekdz.kvmobile.paste.plist" 2>/dev/null || true
rm -rf "$PLIST_PATH" "$APP_PATH" \
    "$HOME/Library/LaunchAgents/dev.pekdz.kvmobile.paste.plist" \
    "$HOME/Applications/KVMobilePaste.app" \
    "$HOME/.local/bin/kvmobile-paste"

echo "已卸载 KVMobile Helper。"
