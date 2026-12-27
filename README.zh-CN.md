# KVMobile Helper

[English](README.md) · [下载页面](https://pekdz.github.io/kvmobile-helper/) · [最新发布版本](https://github.com/pekdz/kvmobile-helper/releases/latest)

**KVMobile** 的开源主机端助手，支持 **macOS**、**Windows** 与 **Linux**。

纯 **USB HID** 键盘通道通信（`Hyper+[ ... Hyper+]`，Base32 + CRC-16 校验）——**不开放任何网络端口**，无需配置防火墙，经由 Cloudflare Tunnel 也可正常工作。

## 核心功能

- **免切换输入中文与 Emoji**：无需切换主机输入法，直接将手机听写或编辑好的 UTF-8 文本粘贴到远端电脑。
- **音频设备自动切流**：开启 WebRTC 扬声器或麦克风时自动将主机默认输入/输出切换至 KVM，静音或断开后自动还原。
- **单文件透明可审计**：每个平台仅一个约 40 KB 的源码文件，无第三方依赖。

---

## 安装指南

### macOS（14.0+，Apple Silicon 与 Intel 通用）

1. 前往 [Releases](https://github.com/pekdz/kvmobile-helper/releases/latest) 下载 **`KVMobileHelper-<版本号>-macos.dmg`**。
2. 将 **KVMobile Helper** 拖入「应用程序」并打开。
3. 在 **系统设置 → 隐私与安全性 → 辅助功能** 中勾选 **KVMobile Helper**。
4. 点击菜单栏图标即可开关「登录时启动」。

*（如需本地从源码编译：运行 `./mac/install.sh`）*

### Windows（10 / 11）

- **方式一（直接下载）**：前往 [Releases](https://github.com/pekdz/kvmobile-helper/releases/latest) 下载 **`KVMobileHelper.exe`** 双击运行，右键托盘图标可开关「开机自启」。
- **方式二（一行 PowerShell 命令 — 使用系统自带 `.NET` 本机编译，避开 SmartScreen 拦截）**：
  ```powershell
  irm https://raw.githubusercontent.com/pekdz/kvmobile-helper/main/windows/install.ps1 | iex
  ```

### Linux（同时支持 Wayland 与 X11）

一行命令安装并配置 `systemd --user` 自启服务：

```bash
curl -fsSL https://raw.githubusercontent.com/pekdz/kvmobile-helper/main/linux/install.sh | bash
```

剪贴板需安装 `wl-clipboard`（Wayland）或 `xclip`/`xsel`（X11），并按安装脚本提示配置 `input` 用户组与 `/dev/uinput` 的 udev 规则。

---

## 自动构建与发布（维护者）

推送版本标签（例如 `git tag v1.0.0 && git push origin v1.0.0`）即可触发 `.github/workflows/release.yml`，自动构建、自检并发布三端安装包到 GitHub Releases。

如需在 GitHub Actions 中自动完成 macOS Developer ID 签名与 Apple 公证，请在仓库 Secrets 中配置：

- `MACOS_CERT_P12_BASE64`：Developer ID Application `.p12` 证书的 base64 编码
- `MACOS_CERT_PASSWORD`：导出 `.p12` 时设置的密码
- `APPLE_ID`：Apple Developer 账号邮箱
- `APPLE_TEAM_ID`：10 位 Team ID
- `APPLE_APP_PASSWORD`：在 [appleid.apple.com](https://appleid.apple.com) 生成的 App 专用密码
