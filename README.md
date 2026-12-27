# KVMobile Helper

[中文说明](README.zh-CN.md) · [Download Page](https://pekdz.github.io/kvmobile-helper/) · [Releases](https://github.com/pekdz/kvmobile-helper/releases/latest)

Open-source companion helper for **KVMobile** on **macOS**, **Windows**, and **Linux**.

Operates purely over the existing **USB HID** keyboard channel (`Hyper+[ ... Hyper+]`, Base32 + CRC-16) — **no open network ports**, no extra firewall rules, and works over Cloudflare Tunnel.

## Features

- **Direct Unicode & Emoji input**: Paste Chinese, English, punctuation, and Emoji without switching host input sources.
- **Automatic KVM audio routing**: Temporarily switches default mic/speaker to the KVM device during active WebRTC audio sessions and restores your original devices on mute or disconnect.
- **Transparent & auditable**: Single-file source per platform (~40 KB each), zero third-party dependencies.

---

## Install

### macOS (14.0+, Apple Silicon & Intel)

1. Download **`KVMobileHelper-<version>-macos.dmg`** from [Releases](https://github.com/pekdz/kvmobile-helper/releases/latest).
2. Drag **KVMobile Helper** into **Applications** and open it.
3. Grant **Accessibility** permission in **System Settings → Privacy & Security → Accessibility**.
4. Toggle **Launch at Login** directly from the menu bar icon.

*(Or build locally from source: `./mac/install.sh`)*

### Windows (10 / 11)

- **Option 1 (Standalone EXE)**: Download **`KVMobileHelper.exe`** from [Releases](https://github.com/pekdz/kvmobile-helper/releases/latest) and double-click to run. Right-click the tray icon to toggle **Launch at Login**.
- **Option 2 (One-line PowerShell — compiles locally with built-in `.NET`, avoids SmartScreen)**:
  ```powershell
  irm https://raw.githubusercontent.com/pekdz/kvmobile-helper/main/windows/install.ps1 | iex
  ```

### Linux (Wayland & X11)

One-line install (sets up `systemd --user` service):

```bash
curl -fsSL https://raw.githubusercontent.com/pekdz/kvmobile-helper/main/linux/install.sh | bash
```

Requires `wl-clipboard` (Wayland) or `xclip`/`xsel` (X11), plus read/write access to `/dev/input/event*` and `/dev/uinput` (the installer prints the one-time `input` group + `udev` rule commands).

---

## Release Automation (Maintainers)

Push a version tag (e.g. `git tag v1.0.0 && git push origin v1.0.0`) to trigger `.github/workflows/release.yml`, which builds, self-tests, and publishes macOS Universal `.dmg`, Windows `.exe`, and Linux `.tar.gz` to GitHub Releases.

To enable macOS Developer ID signing and Apple Notarization in CI, configure these repository secrets:

- `MACOS_CERT_P12_BASE64` — base64-encoded Developer ID Application `.p12`
- `MACOS_CERT_PASSWORD` — password for the `.p12` export
- `APPLE_ID` — Apple Developer account email
- `APPLE_TEAM_ID` — 10-character Apple Team ID
- `APPLE_APP_PASSWORD` — App-Specific Password from [appleid.apple.com](https://appleid.apple.com)
