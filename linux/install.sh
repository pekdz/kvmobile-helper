#!/usr/bin/env bash
set -euo pipefail

RAW_BASE="https://raw.githubusercontent.com/pekdz/kvmobile-helper/main/linux"
BIN_DIR="$HOME/.local/bin"
BIN_PATH="$BIN_DIR/kvmobile-helper"
SERVICE_DIR="$HOME/.config/systemd/user"
SERVICE_PATH="$SERVICE_DIR/kvmobile-helper.service"

mkdir -p "$BIN_DIR" "$SERVICE_DIR"

SCRIPT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

echo "1/3 Installing kvmobile-helper..."
if [[ -n "$SCRIPT_DIR" && -f "$SCRIPT_DIR/kvmobile-helper" ]]; then
    cp "$SCRIPT_DIR/kvmobile-helper" "$BIN_PATH"
else
    curl -fsSL "$RAW_BASE/kvmobile-helper" -o "$BIN_PATH"
fi
chmod +x "$BIN_PATH"

echo "2/3 Running protocol self-test..."
python3 "$BIN_PATH" --self-test

echo "3/3 Configuring systemd user service..."
cat > "$SERVICE_PATH" <<EOF
[Unit]
Description=KVMobile Helper (USB HID text input and audio switching)
After=graphical-session.target

[Service]
ExecStart=/usr/bin/env python3 ${BIN_PATH}
Restart=on-failure
RestartSec=2

[Install]
WantedBy=default.target
EOF

if command -v systemctl >/dev/null 2>&1; then
    systemctl --user daemon-reload || true
    systemctl --user enable --now kvmobile-helper.service || true
fi

echo ""
echo "Installed to: $BIN_PATH"
echo "If you have not already granted input/uinput access, run once and re-login:"
echo "  sudo usermod -aG input \"\$USER\""
echo "  echo 'KERNEL==\"uinput\", GROUP=\"input\", MODE=\"0660\"' | sudo tee /etc/udev/rules.d/99-kvmobile-helper.rules"
echo "  sudo udevadm control --reload-rules && sudo udevadm trigger"
echo "Clipboard tool required: wl-clipboard (Wayland) or xclip / xsel (X11)."
