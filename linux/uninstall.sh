#!/usr/bin/env bash
set -euo pipefail

if command -v systemctl >/dev/null 2>&1; then
    systemctl --user disable --now kvmobile-helper.service 2>/dev/null || true
    rm -f "$HOME/.config/systemd/user/kvmobile-helper.service"
    systemctl --user daemon-reload 2>/dev/null || true
fi

rm -f "$HOME/.local/bin/kvmobile-helper"
echo "KVMobile Helper uninstalled."
