using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

[assembly: AssemblyTitle("KVMobile Helper")]
[assembly: AssemblyDescription("HID text input and audio device helper for KVMobile")]
[assembly: AssemblyCompany("KVMobile")]
[assembly: AssemblyProduct("KVMobile")]
[assembly: AssemblyCopyright("KVMobile")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

namespace KVMobileHelper
{
    // MARK: - Protocol Decoder (matches KVMCore/Input/HIDTextTunnel.swift)
    internal static class TunnelDecoder
    {
        private const byte VersionMask = 0xF0;
        private const byte Version = 0x10;
        private const byte CommandVersion = 0x20;
        private const byte PressReturnFlag = 0x01;

        internal struct DecodedPayload
        {
            public string Text;
            public bool PressesReturn;
            public bool IsCommand;
        }

        public static bool TryDecode(string encoded, out DecodedPayload result)
        {
            result = default(DecodedPayload);
            byte[] packet;
            if (!TryBase32Decode(encoded, out packet) || packet.Length < 3)
            {
                return false;
            }

            byte header = packet[0];
            byte versionBits = (byte)(header & VersionMask);
            if (versionBits != Version && versionBits != CommandVersion)
            {
                return false;
            }

            int bodyLength = packet.Length - 2;
            ushort expectedCrc = (ushort)((packet[bodyLength] << 8) | packet[bodyLength + 1]);
            if (Crc16(packet, 0, bodyLength) != expectedCrc)
            {
                return false;
            }

            try
            {
                var utf8 = new UTF8Encoding(false, true);
                string text = utf8.GetString(packet, 1, bodyLength - 1);
                result = new DecodedPayload
                {
                    Text = text,
                    PressesReturn = versionBits == Version && (header & PressReturnFlag) != 0,
                    IsCommand = versionBits == CommandVersion
                };
                return true;
            }
            catch
            {
                return false;
            }
        }

        public static ushort Crc16(byte[] data, int offset, int length)
        {
            ushort crc = 0xFFFF;
            for (int i = offset; i < offset + length; i++)
            {
                crc ^= (ushort)(data[i] << 8);
                for (int bit = 0; bit < 8; bit++)
                {
                    if ((crc & 0x8000) != 0)
                        crc = (ushort)((crc << 1) ^ 0x1021);
                    else
                        crc <<= 1;
                }
            }
            return (ushort)(crc ^ 0xFFFF);
        }

        private static bool TryBase32Decode(string input, out byte[] bytes)
        {
            bytes = null;
            if (string.IsNullOrEmpty(input))
            {
                return false;
            }

            var output = new List<byte>((input.Length * 5) / 8);
            int buffer = 0;
            int bitsLeft = 0;

            for (int i = 0; i < input.Length; i++)
            {
                char c = char.ToLowerInvariant(input[i]);
                int value;
                if (c >= 'a' && c <= 'z')
                    value = c - 'a';
                else if (c >= '2' && c <= '7')
                    value = (c - '2') + 26;
                else
                    return false;

                buffer = (buffer << 5) | value;
                bitsLeft += 5;
                if (bitsLeft >= 8)
                {
                    bitsLeft -= 8;
                    output.Add((byte)((buffer >> bitsLeft) & 0xFF));
                }
            }

            if (bitsLeft >= 5)
            {
                return false;
            }
            if (bitsLeft > 0 && (buffer & ((1 << bitsLeft) - 1)) != 0)
            {
                return false;
            }

            bytes = output.ToArray();
            return true;
        }
    }

    // MARK: - Win32 Interop
    internal static class NativeMethods
    {
        public const int WH_KEYBOARD_LL = 13;
        public const int WM_KEYDOWN = 0x0100;
        public const int WM_KEYUP = 0x0101;
        public const int WM_SYSKEYDOWN = 0x0104;
        public const int WM_SYSKEYUP = 0x0105;

        public const uint INPUT_KEYBOARD = 1;
        public const uint KEYEVENTF_KEYUP = 0x0002;

        public const ushort VK_RETURN = 0x0D;
        public const ushort VK_SHIFT = 0x10;
        public const ushort VK_CONTROL = 0x11;
        public const ushort VK_MENU = 0x12;     // Alt
        public const ushort VK_ESCAPE = 0x1B;
        public const ushort VK_V = 0x56;
        public const ushort VK_LWIN = 0x5B;
        public const ushort VK_RWIN = 0x5C;
        public const ushort VK_OEM_4 = 0xDB;    // [
        public const ushort VK_OEM_6 = 0xDD;    // ]
        public const ushort VK_NONAME = 0xFC;   // Suppresses bare Win/Office chord activation

        public static readonly IntPtr SyntheticTag = new IntPtr(0x4B564D50); // "KVMP"

        public delegate IntPtr LowLevelKeyboardProc(int nCode, IntPtr wParam, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        public struct KBDLLHOOKSTRUCT
        {
            public uint vkCode;
            public uint scanCode;
            public uint flags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct INPUT
        {
            public uint type;
            public InputUnion U;
        }

        [StructLayout(LayoutKind.Explicit)]
        public struct InputUnion
        {
            [FieldOffset(0)] public MOUSEINPUT mi;
            [FieldOffset(0)] public KEYBDINPUT ki;
            [FieldOffset(0)] public HARDWAREINPUT hi;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct MOUSEINPUT
        {
            public int dx;
            public int dy;
            public uint mouseData;
            public uint dwFlags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct KEYBDINPUT
        {
            public ushort wVk;
            public ushort wScan;
            public uint dwFlags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct HARDWAREINPUT
        {
            public uint uMsg;
            public ushort wParamL;
            public ushort wParamH;
        }

        [DllImport("user32.dll", SetLastError = true)]
        public static extern IntPtr SetWindowsHookEx(int idHook, LowLevelKeyboardProc lpfn, IntPtr hMod, uint dwThreadId);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool UnhookWindowsHookEx(IntPtr hhk);

        [DllImport("user32.dll")]
        public static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern short GetAsyncKeyState(int vKey);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

        [DllImport("user32.dll")]
        public static extern uint GetClipboardSequenceNumber();

        [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
        public static extern IntPtr GetModuleHandle(string lpModuleName);

        public static bool IsKeyDown(int vk)
        {
            return (GetAsyncKeyState(vk) & 0x8000) != 0;
        }

        public static bool IsHyperDown()
        {
            return IsKeyDown(VK_CONTROL)
                && IsKeyDown(VK_SHIFT)
                && IsKeyDown(VK_MENU)
                && (IsKeyDown(VK_LWIN) || IsKeyDown(VK_RWIN));
        }

        public static bool HasAnyModifierDown()
        {
            return IsKeyDown(VK_CONTROL)
                || IsKeyDown(VK_SHIFT)
                || IsKeyDown(VK_MENU)
                || IsKeyDown(VK_LWIN)
                || IsKeyDown(VK_RWIN);
        }

        public static void SuppressShellChordActivation()
        {
            var inputs = new[]
            {
                MakeKey(VK_NONAME, false),
                MakeKey(VK_NONAME, true)
            };
            SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(INPUT)));
        }

        public static void SendCtrlV()
        {
            var inputs = new[]
            {
                MakeKey(VK_CONTROL, false),
                MakeKey(VK_V, false),
                MakeKey(VK_V, true),
                MakeKey(VK_CONTROL, true)
            };
            SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(INPUT)));
        }

        public static void SendReturn()
        {
            var inputs = new[]
            {
                MakeKey(VK_RETURN, false),
                MakeKey(VK_RETURN, true)
            };
            SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(INPUT)));
        }

        private static INPUT MakeKey(ushort vk, bool keyUp)
        {
            return new INPUT
            {
                type = INPUT_KEYBOARD,
                U = new InputUnion
                {
                    ki = new KEYBDINPUT
                    {
                        wVk = vk,
                        wScan = 0,
                        dwFlags = keyUp ? KEYEVENTF_KEYUP : 0,
                        time = 0,
                        dwExtraInfo = SyntheticTag
                    }
                }
            };
        }
    }

    // MARK: - Clipboard Injection (STA UI Thread)
    internal static class PasteInjector
    {
        public static void Paste(string text, bool pressReturn, Control invoker)
        {
            string savedText = null;
            bool hadText = false;
            try
            {
                if (Clipboard.ContainsText())
                {
                    savedText = Clipboard.GetText();
                    hadText = true;
                }
                Clipboard.SetText(text, TextDataFormat.UnicodeText);
            }
            catch
            {
                return;
            }

            uint pasteSeq = NativeMethods.GetClipboardSequenceNumber();

            // Wait briefly so Hyper+] modifiers have settled before Ctrl+V.
            Schedule(invoker, 40, () =>
            {
                NativeMethods.SendCtrlV();

                if (pressReturn)
                {
                    Schedule(invoker, 60, () => NativeMethods.SendReturn());
                }

                Schedule(invoker, 450, () =>
                {
                    if (NativeMethods.GetClipboardSequenceNumber() == pasteSeq)
                    {
                        try
                        {
                            if (hadText && savedText != null)
                                Clipboard.SetText(savedText, TextDataFormat.UnicodeText);
                            else
                                Clipboard.Clear();
                        }
                        catch { }
                    }
                });
            });
        }

        private static void Schedule(Control invoker, int delayMs, Action action)
        {
            var timer = new Timer { Interval = delayMs };
            timer.Tick += (s, e) =>
            {
                timer.Stop();
                timer.Dispose();
                if (!invoker.IsDisposed)
                {
                    action();
                }
            };
            timer.Start();
        }
    }

    // MARK: - Tray Application + Low-Level Keyboard Hook
    internal sealed class TrayContext : ApplicationContext
    {
        private const double TimeoutSeconds = 10.0;
        private const int WM_INPUT = 0x00FF;
        private const int WM_INPUT_DEVICE_CHANGE = 0x00FE;
        private const uint RIDEV_INPUTSINK = 0x00000100;
        private const uint RIDEV_DEVNOTIFY = 0x00002000;
        private const uint RID_INPUT = 0x10000003;
        private const uint RIDI_DEVICENAME = 0x20000007;
        private const uint RIM_TYPEMOUSE = 0;
        private const uint RIM_TYPEKEYBOARD = 1;

        [StructLayout(LayoutKind.Sequential)]
        private struct RAWINPUTDEVICE
        {
            public ushort usUsagePage;
            public ushort usUsage;
            public uint dwFlags;
            public IntPtr hwndTarget;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct RAWINPUTHEADER
        {
            public uint dwType;
            public uint dwSize;
            public IntPtr hDevice;
            public IntPtr wParam;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct RAWMOUSE
        {
            public ushort usFlags;
            public uint ulButtons;
            public uint ulRawButtons;
            public int lLastX;
            public int lLastY;
            public uint ulExtraInformation;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct RAWKEYBOARD
        {
            public ushort MakeCode;
            public ushort Flags;
            public ushort Reserved;
            public ushort VKey;
            public uint Message;
            public uint ExtraInformation;
        }

        private const ushort RI_KEY_BREAK = 0x0001;

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool RegisterRawInputDevices(RAWINPUTDEVICE[] pRawInputDevices, uint uiNumDevices, uint cbSize);

        [DllImport("user32.dll")]
        private static extern uint GetRawInputData(IntPtr hRawInput, uint uiCommand, IntPtr pData, ref uint pcbSize, uint cbSizeHeader);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern uint GetRawInputDeviceInfo(IntPtr hDevice, uint uiCommand, StringBuilder pData, ref uint pcbSize);

        private sealed class MessageWindow : Form
        {
            private readonly Action<IntPtr> _onRawInput;
            private readonly Action _onDeviceChange;

            public MessageWindow(Action<IntPtr> onRawInput, Action onDeviceChange)
            {
                _onRawInput = onRawInput;
                _onDeviceChange = onDeviceChange;
                ShowInTaskbar = false;
                WindowState = FormWindowState.Minimized;
            }

            protected override void WndProc(ref Message m)
            {
                if (m.Msg == WM_INPUT)
                {
                    _onRawInput(m.LParam);
                }
                else if (m.Msg == WM_INPUT_DEVICE_CHANGE)
                {
                    _onDeviceChange();
                }
                base.WndProc(ref m);
            }
        }

        private readonly MessageWindow _invoker;
        private readonly NotifyIcon _trayIcon;
        private readonly ToolStripMenuItem _enabledItem;
        private readonly ToolStripMenuItem _clipboardItem;
        private readonly ToolStripMenuItem _audioItem;
        private readonly ToolStripMenuItem _restoreAudioItem;
        private readonly ToolStripMenuItem _displayItem;
        private readonly ToolStripMenuItem _restoreDisplayItem;
        private readonly ToolStripMenuItem _launchAtLoginItem;
        private readonly NativeMethods.LowLevelKeyboardProc _hookProc;
        private IntPtr _hookHandle = IntPtr.Zero;

        private readonly bool _isZh;
        private bool _isPaused;
        private bool _clipboardEnabled = true;
        private bool _audioSwitchingEnabled = true;
        private bool _displayOptimizationEnabled = true;
        private const string RegistryPath = @"Software\KVMobile\Helper";
        private const string RunRegistryPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string RunValueName = "KVMobileHelper";
        private bool _isReceiving;
        private readonly StringBuilder _buffer = new StringBuilder();
        private DateTime _lastEventUtc = DateTime.MinValue;
        private bool _swallowStartKeyUp;
        private bool _swallowEndKeyUp;
        private readonly Dictionary<IntPtr, string> _deviceNameCache = new Dictionary<IntPtr, string>();
        private string _kvmHidVidPid;

        public TrayContext()
        {
            _invoker = new MessageWindow(OnRawInput, OnRawInputDeviceChange);
            // Ensure handle is created for marshaling callbacks onto the STA UI thread and receiving WM_INPUT.
            var _ = _invoker.Handle;
            RegisterRawInput();

            _isZh = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName.Equals("zh", StringComparison.OrdinalIgnoreCase);
            _clipboardEnabled = LoadBoolSetting("ClipboardEnabled", true);
            _audioSwitchingEnabled = LoadBoolSetting("AudioSwitchingEnabled", true);
            _displayOptimizationEnabled = LoadBoolSetting("DisplayOptimizationEnabled", true);
            var menu = new ContextMenuStrip();
            _enabledItem = new ToolStripMenuItem(_isZh ? "启用助手" : "Enable Helper", null, OnToggleEnabled) { Checked = true };
            _clipboardItem = new ToolStripMenuItem(_isZh ? "剪贴板输入" : "Clipboard Input", null, OnToggleClipboard) { Checked = _clipboardEnabled };
            _audioItem = new ToolStripMenuItem(_isZh ? "自动切换音频设备" : "Switch Audio Devices Automatically", null, OnToggleAudio) { Checked = _audioSwitchingEnabled };
            _restoreAudioItem = new ToolStripMenuItem(_isZh ? "还原音频设备" : "Restore Audio Devices", null, OnRestoreAudio) { Visible = false };
            _displayItem = new ToolStripMenuItem(_isZh ? "自动优化 KVM 显示" : "Optimize Display for KVM", null, OnToggleDisplay) { Checked = _displayOptimizationEnabled };
            _restoreDisplayItem = new ToolStripMenuItem(_isZh ? "还原主显示器" : "Restore Main Display", null, OnRestoreDisplay) { Visible = false };
            _launchAtLoginItem = new ToolStripMenuItem(_isZh ? "开机自启" : "Launch at Login", null, OnToggleLaunchAtLogin) { Checked = IsLaunchAtLoginEnabled() };
            var exitItem = new ToolStripMenuItem(_isZh ? "退出" : "Exit", null, OnExit);

            menu.Items.Add(_enabledItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(_clipboardItem);
            menu.Items.Add(_audioItem);
            menu.Items.Add(_restoreAudioItem);
            menu.Items.Add(_displayItem);
            menu.Items.Add(_restoreDisplayItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(_launchAtLoginItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(exitItem);

            Icon appIcon = null;
            try
            {
                appIcon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            }
            catch
            {
            }

            _trayIcon = new NotifyIcon
            {
                Icon = appIcon ?? SystemIcons.Application,
                Text = "KVMobile Helper",
                ContextMenuStrip = menu,
                Visible = true
            };

            _hookProc = HookCallback;
            using (var process = Process.GetCurrentProcess())
            using (var module = process.MainModule)
            {
                _hookHandle = NativeMethods.SetWindowsHookEx(
                    NativeMethods.WH_KEYBOARD_LL,
                    _hookProc,
                    NativeMethods.GetModuleHandle(module.ModuleName),
                    0);
            }

            if (_hookHandle == IntPtr.Zero)
            {
                _enabledItem.Checked = false;
                _enabledItem.Text = _isZh ? "无法监听键盘输入" : "Unable to monitor keyboard input";
                _trayIcon.Text = _isZh ? "KVMobile Helper（无法监听键盘输入）" : "KVMobile Helper (Keyboard input unavailable)";
            }
        }

        private IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode < 0 || _isPaused)
            {
                return NativeMethods.CallNextHookEx(_hookHandle, nCode, wParam, lParam);
            }

            var info = (NativeMethods.KBDLLHOOKSTRUCT)Marshal.PtrToStructure(lParam, typeof(NativeMethods.KBDLLHOOKSTRUCT));
            if (info.dwExtraInfo == NativeMethods.SyntheticTag)
            {
                return NativeMethods.CallNextHookEx(_hookHandle, nCode, wParam, lParam);
            }

            int msg = wParam.ToInt32();
            bool isKeyDown = (msg == NativeMethods.WM_KEYDOWN || msg == NativeMethods.WM_SYSKEYDOWN);
            bool isKeyUp = (msg == NativeMethods.WM_KEYUP || msg == NativeMethods.WM_SYSKEYUP);
            ushort vk = (ushort)info.vkCode;

            if (_isReceiving && (DateTime.UtcNow - _lastEventUtc).TotalSeconds > TimeoutSeconds)
            {
                ResetState();
            }

            if (isKeyDown)
            {
                if (vk == NativeMethods.VK_OEM_4 && NativeMethods.IsHyperDown())
                {
                    _isReceiving = true;
                    _buffer.Clear();
                    _lastEventUtc = DateTime.UtcNow;
                    _swallowStartKeyUp = true;
                    NativeMethods.SuppressShellChordActivation();
                    return new IntPtr(1);
                }

                if (_isReceiving)
                {
                    if (vk == NativeMethods.VK_OEM_6 && NativeMethods.IsHyperDown())
                    {
                        string payload = _buffer.ToString();
                        ResetState();
                        _swallowEndKeyUp = true;
                        NativeMethods.SuppressShellChordActivation();
                        _invoker.BeginInvoke((Action)(() => Deliver(payload)));
                        return new IntPtr(1);
                    }

                    if (vk == NativeMethods.VK_ESCAPE && !NativeMethods.HasAnyModifierDown())
                    {
                        ResetState();
                        return new IntPtr(1);
                    }

                    char base32Char;
                    if (!NativeMethods.HasAnyModifierDown() && TryMapBase32Key(vk, out base32Char))
                    {
                        _buffer.Append(base32Char);
                        _lastEventUtc = DateTime.UtcNow;
                        return new IntPtr(1);
                    }
                }
            }
            else if (isKeyUp)
            {
                if (vk == NativeMethods.VK_OEM_4 && _swallowStartKeyUp)
                {
                    _swallowStartKeyUp = false;
                    return new IntPtr(1);
                }
                if (vk == NativeMethods.VK_OEM_6 && _swallowEndKeyUp)
                {
                    _swallowEndKeyUp = false;
                    return new IntPtr(1);
                }
                char ignored;
                if (_isReceiving && TryMapBase32Key(vk, out ignored))
                {
                    return new IntPtr(1);
                }
            }

            return NativeMethods.CallNextHookEx(_hookHandle, nCode, wParam, lParam);
        }

        private static bool TryMapBase32Key(ushort vk, out char ch)
        {
            if (vk >= 0x41 && vk <= 0x5A) // A-Z
            {
                ch = (char)('a' + (vk - 0x41));
                return true;
            }
            if (vk >= 0x32 && vk <= 0x37) // 2-7
            {
                ch = (char)('2' + (vk - 0x32));
                return true;
            }
            ch = '\0';
            return false;
        }

        private void ResetState()
        {
            _isReceiving = false;
            _buffer.Clear();
            _lastEventUtc = DateTime.MinValue;
        }

        private void Deliver(string payload)
        {
            TunnelDecoder.DecodedPayload decoded;
            if (!TunnelDecoder.TryDecode(payload, out decoded))
            {
                return;
            }
            if (decoded.IsCommand)
            {
                if (decoded.Text.StartsWith("disp:", StringComparison.Ordinal))
                {
                    if (_displayOptimizationEnabled)
                    {
                        DisplayOptimizer.Handle(decoded.Text);
                        RefreshMenuState();
                    }
                    return;
                }
                if (_audioSwitchingEnabled)
                {
                    AudioDeviceSwitcher.Handle(decoded.Text);
                    RefreshMenuState();
                }
                return;
            }
            if (_clipboardEnabled)
            {
                PasteInjector.Paste(decoded.Text, decoded.PressesReturn, _invoker);
            }
        }

        private void RegisterRawInput()
        {
            try
            {
                var devices = new RAWINPUTDEVICE[2];
                devices[0] = new RAWINPUTDEVICE
                {
                    usUsagePage = 0x01,
                    usUsage = 0x02, // Mouse
                    dwFlags = RIDEV_INPUTSINK | RIDEV_DEVNOTIFY,
                    hwndTarget = _invoker.Handle
                };
                devices[1] = new RAWINPUTDEVICE
                {
                    usUsagePage = 0x01,
                    usUsage = 0x06, // Keyboard
                    dwFlags = RIDEV_INPUTSINK | RIDEV_DEVNOTIFY,
                    hwndTarget = _invoker.Handle
                };
                RegisterRawInputDevices(devices, (uint)devices.Length, (uint)Marshal.SizeOf(typeof(RAWINPUTDEVICE)));
            }
            catch
            {
            }
        }

        private void OnRawInputDeviceChange()
        {
            _deviceNameCache.Clear();
        }

        private void OnRawInput(IntPtr hRawInput)
        {
            try
            {
                uint headerSize = (uint)Marshal.SizeOf(typeof(RAWINPUTHEADER));
                uint size = 0;
                if (GetRawInputData(hRawInput, RID_INPUT, IntPtr.Zero, ref size, headerSize) != 0 || size < headerSize)
                {
                    return;
                }

                IntPtr buffer = Marshal.AllocHGlobal((int)size);
                try
                {
                    if (GetRawInputData(hRawInput, RID_INPUT, buffer, ref size, headerSize) != size)
                    {
                        return;
                    }
                    var header = (RAWINPUTHEADER)Marshal.PtrToStructure(buffer, typeof(RAWINPUTHEADER));
                    if (header.hDevice == IntPtr.Zero)
                    {
                        return;
                    }

                    string deviceName = GetRawInputDeviceName(header.hDevice);
                    if (string.IsNullOrEmpty(deviceName))
                    {
                        return;
                    }

                    // Learn the KVM's VID/PID exclusively from Hyper+[ / Hyper+] tunnel delimiter key-downs.
                    if (header.dwType == RIM_TYPEKEYBOARD)
                    {
                        if (size < headerSize + (uint)Marshal.SizeOf(typeof(RAWKEYBOARD)))
                        {
                            return;
                        }
                        IntPtr kbdPtr = new IntPtr(buffer.ToInt64() + headerSize);
                        var kbd = (RAWKEYBOARD)Marshal.PtrToStructure(kbdPtr, typeof(RAWKEYBOARD));
                        bool isDelimiter = (kbd.VKey == NativeMethods.VK_OEM_4 || kbd.VKey == NativeMethods.VK_OEM_6)
                            && NativeMethods.IsHyperDown();
                        if (isDelimiter && (kbd.Flags & RI_KEY_BREAK) == 0)
                        {
                            string vidPid = ExtractVidPid(deviceName);
                            if (!string.IsNullOrEmpty(vidPid))
                            {
                                _kvmHidVidPid = vidPid;
                            }
                            return;
                        }
                        if (isDelimiter || _isReceiving)
                        {
                            return;
                        }
                    }

                    if (!DisplayOptimizer.IsDisplayOptimized)
                    {
                        return;
                    }
                    if ((DateTime.UtcNow - DisplayOptimizer.LastOptimizedUtc).TotalSeconds < 0.5)
                    {
                        return;
                    }

                    if (header.dwType == RIM_TYPEMOUSE)
                    {
                        if (size < headerSize + (uint)Marshal.SizeOf(typeof(RAWMOUSE)))
                        {
                            return;
                        }
                        IntPtr mousePtr = new IntPtr(buffer.ToInt64() + headerSize);
                        var mouse = (RAWMOUSE)Marshal.PtrToStructure(mousePtr, typeof(RAWMOUSE));
                        if (mouse.lLastX == 0 && mouse.lLastY == 0 && (mouse.ulButtons & 0xFFFF) == 0)
                        {
                            return;
                        }
                    }
                    else if (header.dwType != RIM_TYPEKEYBOARD)
                    {
                        return;
                    }

                    // Do not risk a false revert if we have not yet learned the KVM's USB VID/PID.
                    if (string.IsNullOrEmpty(_kvmHidVidPid))
                    {
                        return;
                    }

                    string lower = deviceName.ToLowerInvariant();
                    if (lower.Contains(_kvmHidVidPid.ToLowerInvariant())
                        || lower.Contains("kvm")
                        || lower.Contains("sipeed")
                        || lower.Contains("glkvm")
                        || lower.Contains("nanokvm")
                        || lower.Contains("jetkvm")
                        || lower.Contains("pikvm"))
                    {
                        return;
                    }

                    DisplayOptimizer.Restore();
                    RefreshMenuState();
                }
                finally
                {
                    Marshal.FreeHGlobal(buffer);
                }
            }
            catch
            {
            }
        }

        private string GetRawInputDeviceName(IntPtr hDevice)
        {
            string cached;
            if (_deviceNameCache.TryGetValue(hDevice, out cached))
            {
                return cached;
            }
            uint charCount = 0;
            GetRawInputDeviceInfo(hDevice, RIDI_DEVICENAME, null, ref charCount);
            if (charCount == 0 || charCount > 1024)
            {
                return null;
            }
            var sb = new StringBuilder((int)charCount);
            if (GetRawInputDeviceInfo(hDevice, RIDI_DEVICENAME, sb, ref charCount) == uint.MaxValue)
            {
                return null;
            }
            string name = sb.ToString();
            if (_deviceNameCache.Count >= 64)
            {
                _deviceNameCache.Clear();
            }
            _deviceNameCache[hDevice] = name;
            return name;
        }

        private static string ExtractVidPid(string devicePath)
        {
            if (string.IsNullOrEmpty(devicePath)) return null;
            string upper = devicePath.ToUpperInvariant();
            int vidIdx = upper.IndexOf("VID_", StringComparison.Ordinal);
            if (vidIdx < 0 || vidIdx + 8 > upper.Length) return null;
            int pidIdx = upper.IndexOf("PID_", vidIdx, StringComparison.Ordinal);
            if (pidIdx < 0 || pidIdx + 8 > upper.Length) return null;
            return upper.Substring(vidIdx, 8) + "&" + upper.Substring(pidIdx, 8);
        }

        private void OnRestoreAudio(object sender, EventArgs e)
        {
            AudioDeviceSwitcher.ResetAll();
            RefreshMenuState();
        }

        private void OnRestoreDisplay(object sender, EventArgs e)
        {
            DisplayOptimizer.Restore();
            RefreshMenuState();
        }

        private void OnToggleEnabled(object sender, EventArgs e)
        {
            _isPaused = !_isPaused;
            if (_isPaused)
            {
                ResetState();
                AudioDeviceSwitcher.ResetAll();
                DisplayOptimizer.Restore();
            }
            RefreshMenuState();
        }

        private void OnToggleClipboard(object sender, EventArgs e)
        {
            _clipboardEnabled = !_clipboardEnabled;
            SaveBoolSetting("ClipboardEnabled", _clipboardEnabled);
            RefreshMenuState();
        }

        private void OnToggleAudio(object sender, EventArgs e)
        {
            _audioSwitchingEnabled = !_audioSwitchingEnabled;
            SaveBoolSetting("AudioSwitchingEnabled", _audioSwitchingEnabled);
            if (!_audioSwitchingEnabled)
            {
                AudioDeviceSwitcher.ResetAll();
            }
            RefreshMenuState();
        }

        private void OnToggleDisplay(object sender, EventArgs e)
        {
            _displayOptimizationEnabled = !_displayOptimizationEnabled;
            SaveBoolSetting("DisplayOptimizationEnabled", _displayOptimizationEnabled);
            if (!_displayOptimizationEnabled)
            {
                DisplayOptimizer.Restore();
            }
            RefreshMenuState();
        }

        private void OnToggleLaunchAtLogin(object sender, EventArgs e)
        {
            bool enable = !IsLaunchAtLoginEnabled();
            SetLaunchAtLogin(enable);
            _launchAtLoginItem.Checked = IsLaunchAtLoginEnabled();
        }

        private static bool IsLaunchAtLoginEnabled()
        {
            try
            {
                using (var key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(RunRegistryPath, false))
                {
                    if (key != null && key.GetValue(RunValueName) != null)
                    {
                        return true;
                    }
                }
                string startupLink = System.IO.Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.Startup),
                    "KVMobile Helper.lnk");
                return System.IO.File.Exists(startupLink);
            }
            catch
            {
                return false;
            }
        }

        private static void SetLaunchAtLogin(bool enable)
        {
            try
            {
                using (var key = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(RunRegistryPath))
                {
                    if (key != null)
                    {
                        if (enable)
                        {
                            key.SetValue(RunValueName, "\"" + Application.ExecutablePath + "\"");
                        }
                        else
                        {
                            key.DeleteValue(RunValueName, false);
                        }
                    }
                }
                if (!enable)
                {
                    string startupLink = System.IO.Path.Combine(
                        Environment.GetFolderPath(Environment.SpecialFolder.Startup),
                        "KVMobile Helper.lnk");
                    if (System.IO.File.Exists(startupLink))
                    {
                        System.IO.File.Delete(startupLink);
                    }
                }
            }
            catch
            {
            }
        }

        private static bool LoadBoolSetting(string name, bool defaultValue)
        {
            try
            {
                using (var key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(RegistryPath, false))
                {
                    if (key == null) return defaultValue;
                    object value = key.GetValue(name);
                    if (value is int) return ((int)value) != 0;
                    return defaultValue;
                }
            }
            catch
            {
                return defaultValue;
            }
        }

        private static void SaveBoolSetting(string name, bool value)
        {
            try
            {
                using (var key = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(RegistryPath))
                {
                    if (key != null) key.SetValue(name, value ? 1 : 0, Microsoft.Win32.RegistryValueKind.DWord);
                }
            }
            catch
            {
            }
        }

        private void RefreshMenuState()
        {
            bool isActive = !_isPaused;
            _enabledItem.Checked = isActive;
            _clipboardItem.Checked = _clipboardEnabled;
            _clipboardItem.Enabled = isActive;
            _audioItem.Checked = _audioSwitchingEnabled;
            _audioItem.Enabled = isActive;
            _restoreAudioItem.Visible = AudioDeviceSwitcher.IsAudioRouted;
            _displayItem.Checked = _displayOptimizationEnabled;
            _displayItem.Enabled = isActive;
            _restoreDisplayItem.Visible = DisplayOptimizer.IsDisplayOptimized;
        }

        private void OnExit(object sender, EventArgs e)
        {
            ExitThread();
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                AudioDeviceSwitcher.ResetAll();
                DisplayOptimizer.Restore();
                if (_hookHandle != IntPtr.Zero)
                {
                    NativeMethods.UnhookWindowsHookEx(_hookHandle);
                    _hookHandle = IntPtr.Zero;
                }
                _trayIcon.Visible = false;
                _trayIcon.Dispose();
                _invoker.Dispose();
            }
            base.Dispose(disposing);
        }
    }

    // MARK: - Windows Core Audio Device Switching (for KVMobile WebRTC Audio)

    internal static class AudioDeviceSwitcher
    {
        private static string _previousInputId;
        private static string _previousOutputId;
        public static bool IsAudioRouted
        {
            get { return !string.IsNullOrEmpty(_previousInputId) || !string.IsNullOrEmpty(_previousOutputId); }
        }

        private enum EDataFlow { eRender = 0, eCapture = 1, eAll = 2 }
        private enum ERole { eConsole = 0, eMultimedia = 1, eCommunications = 2 }
        private const uint DEVICE_STATE_ACTIVE = 0x00000001;
        private const uint STGM_READ = 0x00000000;

        [StructLayout(LayoutKind.Sequential)]
        private struct PROPERTYKEY
        {
            public Guid fmtid;
            public uint pid;
        }

        [StructLayout(LayoutKind.Explicit)]
        private struct PROPVARIANT
        {
            [FieldOffset(0)] public ushort vt;
            [FieldOffset(8)] public IntPtr ptr;
        }

        private static readonly PROPERTYKEY PKEY_Device_FriendlyName = new PROPERTYKEY
        {
            fmtid = new Guid("a45c254e-df1c-4efd-8020-67d146a850e0"),
            pid = 14
        };

        [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
        private class MMDeviceEnumeratorComObject { }

        [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IMMDeviceEnumerator
        {
            int EnumAudioEndpoints(EDataFlow dataFlow, uint dwStateMask, out IMMDeviceCollection ppDevices);
            int GetDefaultAudioEndpoint(EDataFlow dataFlow, ERole role, out IMMDevice ppEndpoint);
        }

        [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IMMDeviceCollection
        {
            int GetCount(out uint pcDevices);
            int Item(uint nDevice, out IMMDevice ppDevice);
        }

        [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IMMDevice
        {
            int Activate(ref Guid iid, uint dwClsCtx, IntPtr pActivationParams, out IntPtr ppInterface);
            int OpenPropertyStore(uint stgmAccess, out IPropertyStore ppProperties);
            int GetId([MarshalAs(UnmanagedType.LPWStr)] out string ppstrId);
        }

        [ComImport, Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IPropertyStore
        {
            int GetCount(out uint cProps);
            int GetAt(uint iProp, out PROPERTYKEY pkey);
            int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
        }

        [ComImport, Guid("870af99c-171d-4f9e-af0d-e63df40c2bc9")]
        private class PolicyConfigClientComObject { }

        [ComImport, Guid("f8679f50-850a-41cf-9c72-430f290290c8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IPolicyConfig
        {
            int GetMixFormat(string pszDeviceName, IntPtr ppFormat);
            int GetDeviceFormat(string pszDeviceName, int bDefault, IntPtr ppFormat);
            int ResetDeviceFormat(string pszDeviceName);
            int SetDeviceFormat(string pszDeviceName, IntPtr pEndpointFormat, IntPtr mixFormat);
            int GetProcessingPeriod(string pszDeviceName, int bDefault, IntPtr pmftDefaultPeriod, IntPtr pmftMinimumPeriod);
            int SetProcessingPeriod(string pszDeviceName, IntPtr pmftPeriod);
            int GetShareMode(string pszDeviceName, IntPtr pMode);
            int SetShareMode(string pszDeviceName, IntPtr mode);
            int GetPropertyValue(string pszDeviceName, ref PROPERTYKEY key, IntPtr pv);
            int SetPropertyValue(string pszDeviceName, ref PROPERTYKEY key, IntPtr pv);
            int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string wszDeviceId, ERole role);
            int SetEndpointVisibility([MarshalAs(UnmanagedType.LPWStr)] string wszDeviceId, int bVisible);
        }

        [DllImport("ole32.dll")]
        private static extern int PropVariantClear(ref PROPVARIANT pvar);

        public static void Handle(string command)
        {
            if (string.IsNullOrEmpty(command)) return;
            string[] parts = command.Split(':');
            if (parts.Length == 3 && parts[0] == "mic" && parts[1] == "on")
            {
                SwitchEndpoint(EDataFlow.eCapture, parts[2], ref _previousInputId);
            }
            else if (parts.Length == 2 && parts[0] == "mic" && parts[1] == "off")
            {
                RestoreEndpoint(EDataFlow.eCapture, ref _previousInputId);
            }
            else if (parts.Length == 3 && parts[0] == "spk" && parts[1] == "on")
            {
                SwitchEndpoint(EDataFlow.eRender, parts[2], ref _previousOutputId);
            }
            else if (parts.Length == 2 && parts[0] == "spk" && parts[1] == "off")
            {
                RestoreEndpoint(EDataFlow.eRender, ref _previousOutputId);
            }
            else if (command == "audio:reset")
            {
                ResetAll();
            }
        }

        public static void ResetAll()
        {
            RestoreEndpoint(EDataFlow.eCapture, ref _previousInputId);
            RestoreEndpoint(EDataFlow.eRender, ref _previousOutputId);
        }

        private static void SwitchEndpoint(EDataFlow flow, string kvm, ref string previousId)
        {
            try
            {
                var devices = ListEndpoints(flow);
                string targetId = FindTargetEndpoint(devices, kvm, flow == EDataFlow.eCapture);
                if (string.IsNullOrEmpty(targetId)) return;

                string currentId = GetDefaultEndpointId(flow);
                if (string.Equals(currentId, targetId, StringComparison.OrdinalIgnoreCase)) return;

                if (string.IsNullOrEmpty(previousId) && !string.IsNullOrEmpty(currentId))
                {
                    previousId = currentId;
                }
                SetDefaultEndpoint(targetId);
            }
            catch
            {
                // Ignore COM errors so the keyboard hook is never disrupted.
            }
        }

        private static void RestoreEndpoint(EDataFlow flow, ref string previousId)
        {
            string saved = previousId;
            if (string.IsNullOrEmpty(saved)) return;
            previousId = null;
            try
            {
                var devices = ListEndpoints(flow);
                for (int i = 0; i < devices.Count; i++)
                {
                    if (string.Equals(devices[i].Key, saved, StringComparison.OrdinalIgnoreCase))
                    {
                        SetDefaultEndpoint(saved);
                        return;
                    }
                }
            }
            catch
            {
            }
        }

        private static string FindTargetEndpoint(List<KeyValuePair<string, string>> devices, string kvm, bool isInput)
        {
            string lower = (kvm ?? "").ToLowerInvariant();
            string[] keywords;
            if (lower == "nanokvm")
                keywords = new[] { "nanokvm", "sipeed", "uac", "kvm", "capture inactive" };
            else if (lower == "comet")
                keywords = new[] { "comet", "glkvm", "gl.inet", "gl-rm", "uac", "kvm" };
            else if (lower.Length > 0)
                keywords = new[] { lower, "uac", "kvm", "capture inactive" };
            else
                keywords = new[] { "uac", "kvm", "capture inactive" };

            for (int k = 0; k < keywords.Length; k++)
            {
                for (int i = 0; i < devices.Count; i++)
                {
                    if (devices[i].Value.ToLowerInvariant().Contains(keywords[k]))
                    {
                        return devices[i].Key;
                    }
                }
            }

            if (!isInput)
            {
                string[] hdmiKeywords = new[] { "hdmi", "nvidia high definition", "amd high definition", "display audio" };
                for (int k = 0; k < hdmiKeywords.Length; k++)
                {
                    for (int i = 0; i < devices.Count; i++)
                    {
                        if (devices[i].Value.ToLowerInvariant().Contains(hdmiKeywords[k]))
                        {
                            return devices[i].Key;
                        }
                    }
                }
            }

            return null;
        }

        private static List<KeyValuePair<string, string>> ListEndpoints(EDataFlow flow)
        {
            var result = new List<KeyValuePair<string, string>>();
            var enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
            try
            {
                IMMDeviceCollection collection;
                if (enumerator.EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, out collection) != 0 || collection == null)
                    return result;
                try
                {
                    uint count;
                    collection.GetCount(out count);
                    for (uint i = 0; i < count; i++)
                    {
                        IMMDevice device;
                        if (collection.Item(i, out device) != 0 || device == null) continue;
                        try
                        {
                            string id;
                            if (device.GetId(out id) != 0 || string.IsNullOrEmpty(id)) continue;
                            string name = GetFriendlyName(device);
                            if (!string.IsNullOrEmpty(name))
                            {
                                result.Add(new KeyValuePair<string, string>(id, name));
                            }
                        }
                        finally
                        {
                            Marshal.ReleaseComObject(device);
                        }
                    }
                }
                finally
                {
                    Marshal.ReleaseComObject(collection);
                }
            }
            finally
            {
                Marshal.ReleaseComObject(enumerator);
            }
            return result;
        }

        private static string GetDefaultEndpointId(EDataFlow flow)
        {
            var enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
            try
            {
                IMMDevice device;
                if (enumerator.GetDefaultAudioEndpoint(flow, ERole.eConsole, out device) != 0 || device == null)
                    return null;
                try
                {
                    string id;
                    return device.GetId(out id) == 0 ? id : null;
                }
                finally
                {
                    Marshal.ReleaseComObject(device);
                }
            }
            finally
            {
                Marshal.ReleaseComObject(enumerator);
            }
        }

        private static string GetFriendlyName(IMMDevice device)
        {
            IPropertyStore store;
            if (device.OpenPropertyStore(STGM_READ, out store) != 0 || store == null) return null;
            try
            {
                PROPERTYKEY key = PKEY_Device_FriendlyName;
                PROPVARIANT value;
                if (store.GetValue(ref key, out value) != 0) return null;
                try
                {
                    // VT_LPWSTR == 31
                    return value.vt == 31 && value.ptr != IntPtr.Zero ? Marshal.PtrToStringUni(value.ptr) : null;
                }
                finally
                {
                    PropVariantClear(ref value);
                }
            }
            finally
            {
                Marshal.ReleaseComObject(store);
            }
        }

        private static void SetDefaultEndpoint(string deviceId)
        {
            var policy = (IPolicyConfig)new PolicyConfigClientComObject();
            try
            {
                policy.SetDefaultEndpoint(deviceId, ERole.eConsole);
                policy.SetDefaultEndpoint(deviceId, ERole.eMultimedia);
                policy.SetDefaultEndpoint(deviceId, ERole.eCommunications);
            }
            finally
            {
                Marshal.ReleaseComObject(policy);
            }
        }
    }

    // MARK: - Windows CCD Display Optimization (Safe Duplicate-Only Mode)

    internal static class DisplayOptimizer
    {
        private const uint QDC_ONLY_ACTIVE_PATHS = 0x00000002;
        private const uint DISPLAYCONFIG_PATH_ACTIVE = 0x00000001;
        private const uint DISPLAYCONFIG_MODE_INFO_TYPE_SOURCE = 1;
        private const uint DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME = 2;
        private const uint DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_PREFERRED_MODE = 3;
        private const uint SDC_APPLY = 0x00000080;
        private const uint SDC_USE_SUPPLIED_DISPLAY_CONFIG = 0x00000020;
        private const uint SDC_ALLOW_CHANGES = 0x00000400;

        [StructLayout(LayoutKind.Sequential)]
        internal struct LUID
        {
            public uint LowPart;
            public int HighPart;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_RATIONAL
        {
            public uint Numerator;
            public uint Denominator;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_2DREGION
        {
            public uint cx;
            public uint cy;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct POINTL
        {
            public int x;
            public int y;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_PATH_SOURCE_INFO
        {
            public LUID adapterId;
            public uint id;
            public uint modeInfoIdx;
            public uint statusFlags;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_PATH_TARGET_INFO
        {
            public LUID adapterId;
            public uint id;
            public uint modeInfoIdx;
            public uint outputTechnology;
            public uint rotation;
            public uint scaling;
            public DISPLAYCONFIG_RATIONAL refreshRate;
            public uint scanLineOrdering;
            public int targetAvailable;
            public uint statusFlags;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_PATH_INFO
        {
            public DISPLAYCONFIG_PATH_SOURCE_INFO sourceInfo;
            public DISPLAYCONFIG_PATH_TARGET_INFO targetInfo;
            public uint flags;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_VIDEO_SIGNAL_INFO
        {
            public ulong pixelRate;
            public DISPLAYCONFIG_RATIONAL hSyncFreq;
            public DISPLAYCONFIG_RATIONAL vSyncFreq;
            public DISPLAYCONFIG_2DREGION activeSize;
            public DISPLAYCONFIG_2DREGION totalSize;
            public uint videoStandard;
            public uint scanLineOrdering;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_TARGET_MODE
        {
            public DISPLAYCONFIG_VIDEO_SIGNAL_INFO targetVideoSignalInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_SOURCE_MODE
        {
            public uint width;
            public uint height;
            public uint pixelFormat;
            public POINTL position;
        }

        [StructLayout(LayoutKind.Explicit, Size = 64)]
        internal struct DISPLAYCONFIG_MODE_INFO
        {
            [FieldOffset(0)] public uint infoType;
            [FieldOffset(4)] public uint id;
            [FieldOffset(8)] public LUID adapterId;
            [FieldOffset(16)] public DISPLAYCONFIG_TARGET_MODE targetMode;
            [FieldOffset(16)] public DISPLAYCONFIG_SOURCE_MODE sourceMode;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_DEVICE_INFO_HEADER
        {
            public uint type;
            public uint size;
            public LUID adapterId;
            public uint id;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        internal struct DISPLAYCONFIG_TARGET_DEVICE_NAME
        {
            public DISPLAYCONFIG_DEVICE_INFO_HEADER header;
            public uint flags;
            public uint outputTechnology;
            public ushort edidManufactureId;
            public ushort edidProductCodeId;
            public uint connectorInstance;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
            public string monitorFriendlyDeviceName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string monitorDevicePath;
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct DISPLAYCONFIG_TARGET_PREFERRED_MODE
        {
            public DISPLAYCONFIG_DEVICE_INFO_HEADER header;
            public uint width;
            public uint height;
            public DISPLAYCONFIG_TARGET_MODE targetMode;
        }

        [DllImport("user32.dll")]
        private static extern int GetDisplayConfigBufferSizes(uint flags, out uint numPathArrayElements, out uint numModeInfoArrayElements);

        [DllImport("user32.dll")]
        private static extern int QueryDisplayConfig(
            uint flags,
            ref uint numPathArrayElements,
            [Out] DISPLAYCONFIG_PATH_INFO[] pathArray,
            ref uint numModeInfoArrayElements,
            [Out] DISPLAYCONFIG_MODE_INFO[] modeInfoArray,
            IntPtr currentTopologyId);

        [DllImport("user32.dll")]
        private static extern int SetDisplayConfig(
            uint numPathArrayElements,
            [In] DISPLAYCONFIG_PATH_INFO[] pathArray,
            uint numModeInfoArrayElements,
            [In] DISPLAYCONFIG_MODE_INFO[] modeInfoArray,
            uint flags);

        [DllImport("user32.dll")]
        private static extern int DisplayConfigGetDeviceInfo(ref DISPLAYCONFIG_TARGET_DEVICE_NAME requestPacket);

        [DllImport("user32.dll")]
        private static extern int DisplayConfigGetDeviceInfo(ref DISPLAYCONFIG_TARGET_PREFERRED_MODE requestPacket);

        private static bool _isOptimized;
        private static uint _savedWidth;
        private static uint _savedHeight;
        private static LUID _savedAdapterId;
        private static uint _savedSourceId;
        private static LUID _savedTargetAdapterId;
        private static uint _savedTargetId;
        private static DateTime _lastOptimizedUtc = DateTime.MinValue;

        public static bool IsDisplayOptimized
        {
            get { return _isOptimized; }
        }

        public static DateTime LastOptimizedUtc
        {
            get { return _lastOptimizedUtc; }
        }

        public static void Handle(string command)
        {
            if (string.IsNullOrEmpty(command)) return;
            string[] parts = command.Split(':');
            if (parts.Length == 3 && parts[0] == "disp" && parts[1] == "on")
            {
                Optimize(parts[2]);
            }
            else if (parts.Length == 2 && parts[0] == "disp" && parts[1] == "off")
            {
                Restore();
            }
        }

        public static void Restore()
        {
            if (!_isOptimized) return;

            uint savedWidth = _savedWidth;
            uint savedHeight = _savedHeight;
            LUID savedAdapterId = _savedAdapterId;
            uint savedSourceId = _savedSourceId;
            LUID savedTargetAdapterId = _savedTargetAdapterId;
            uint savedTargetId = _savedTargetId;

            _isOptimized = false;
            _savedWidth = 0;
            _savedHeight = 0;
            _savedSourceId = 0;
            _savedTargetId = 0;
            _lastOptimizedUtc = DateTime.MinValue;

            try
            {
                if (savedWidth == 0 || savedHeight == 0) return;
                DISPLAYCONFIG_PATH_INFO[] paths;
                DISPLAYCONFIG_MODE_INFO[] modes;
                if (!TryQueryActiveConfig(out paths, out modes)) return;

                // Validate against the live configuration so user layout changes or newly connected monitors are never reverted.
                int sourceModeIdx = FindMatchingCloneSourceModeIndex(paths, modes, savedAdapterId, savedSourceId, savedTargetAdapterId, savedTargetId);
                if (sourceModeIdx < 0) return;

                modes[sourceModeIdx].sourceMode.width = savedWidth;
                modes[sourceModeIdx].sourceMode.height = savedHeight;
                uint flags = SDC_APPLY | SDC_USE_SUPPLIED_DISPLAY_CONFIG | SDC_ALLOW_CHANGES;
                SetDisplayConfig((uint)paths.Length, paths, (uint)modes.Length, modes, flags);
            }
            catch
            {
            }
        }

        private static void Optimize(string kvm)
        {
            try
            {
                DISPLAYCONFIG_PATH_INFO[] paths;
                DISPLAYCONFIG_MODE_INFO[] modes;
                if (!TryQueryActiveConfig(out paths, out modes)) return;

                // Group active paths by source (adapterId + sourceInfo.id). Only act on clone groups (count >= 2).
                var groups = new Dictionary<string, List<DISPLAYCONFIG_PATH_INFO>>();
                for (int i = 0; i < paths.Length; i++)
                {
                    if ((paths[i].flags & DISPLAYCONFIG_PATH_ACTIVE) == 0) continue;
                    string key = SourceKey(paths[i].sourceInfo.adapterId, paths[i].sourceInfo.id);
                    List<DISPLAYCONFIG_PATH_INFO> list;
                    if (!groups.TryGetValue(key, out list))
                    {
                        list = new List<DISPLAYCONFIG_PATH_INFO>();
                        groups[key] = list;
                    }
                    list.Add(paths[i]);
                }

                var cloneTargets = new List<DISPLAYCONFIG_PATH_INFO>();
                foreach (var entry in groups.Values)
                {
                    if (entry.Count >= 2)
                    {
                        cloneTargets.AddRange(entry);
                    }
                }
                if (cloneTargets.Count == 0) return;

                DISPLAYCONFIG_PATH_INFO kvmPath;
                if (!TryFindKvmTarget(cloneTargets, kvm, out kvmPath)) return;

                uint prefWidth;
                uint prefHeight;
                if (!TryGetPreferredResolution(kvmPath.targetInfo.adapterId, kvmPath.targetInfo.id, out prefWidth, out prefHeight))
                {
                    return;
                }
                if (prefWidth == 0 || prefHeight == 0) return;

                uint srcIdx = kvmPath.sourceInfo.modeInfoIdx;
                if (srcIdx >= (uint)modes.Length || modes[srcIdx].infoType != DISPLAYCONFIG_MODE_INFO_TYPE_SOURCE)
                {
                    return;
                }

                uint currentWidth = modes[srcIdx].sourceMode.width;
                uint currentHeight = modes[srcIdx].sourceMode.height;
                if (currentWidth == prefWidth && currentHeight == prefHeight)
                {
                    return;
                }

                bool savedNow = !_isOptimized;
                if (savedNow)
                {
                    _savedWidth = currentWidth;
                    _savedHeight = currentHeight;
                    _savedAdapterId = kvmPath.sourceInfo.adapterId;
                    _savedSourceId = kvmPath.sourceInfo.id;
                    _savedTargetAdapterId = kvmPath.targetInfo.adapterId;
                    _savedTargetId = kvmPath.targetInfo.id;
                }

                var workingModes = (DISPLAYCONFIG_MODE_INFO[])modes.Clone();
                workingModes[srcIdx].sourceMode.width = prefWidth;
                workingModes[srcIdx].sourceMode.height = prefHeight;

                uint flags = SDC_APPLY | SDC_USE_SUPPLIED_DISPLAY_CONFIG | SDC_ALLOW_CHANGES;
                if (SetDisplayConfig((uint)paths.Length, paths, (uint)workingModes.Length, workingModes, flags) == 0)
                {
                    _isOptimized = true;
                    _lastOptimizedUtc = DateTime.UtcNow;
                }
                else if (savedNow)
                {
                    _savedWidth = 0;
                    _savedHeight = 0;
                    _savedSourceId = 0;
                    _savedTargetId = 0;
                }
            }
            catch
            {
            }
        }

        private static bool TryQueryActiveConfig(out DISPLAYCONFIG_PATH_INFO[] paths, out DISPLAYCONFIG_MODE_INFO[] modes)
        {
            paths = null;
            modes = null;
            uint pathCount;
            uint modeCount;
            if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, out pathCount, out modeCount) != 0)
            {
                return false;
            }
            if (pathCount == 0 || modeCount == 0)
            {
                return false;
            }
            paths = new DISPLAYCONFIG_PATH_INFO[pathCount];
            modes = new DISPLAYCONFIG_MODE_INFO[modeCount];
            return QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, ref pathCount, paths, ref modeCount, modes, IntPtr.Zero) == 0;
        }

        private static bool TryFindKvmTarget(List<DISPLAYCONFIG_PATH_INFO> targets, string kvm, out DISPLAYCONFIG_PATH_INFO matched)
        {
            matched = default(DISPLAYCONFIG_PATH_INFO);
            string tag = (kvm ?? "").ToLowerInvariant();
            string[] keywords;
            if (tag == "nanokvm")
                keywords = new[] { "nanokvm", "sipeed", "kvm", "ms2109", "ms2130", "macrosilicon" };
            else if (tag == "comet")
                keywords = new[] { "comet", "glkvm", "gl.inet", "gl-rm", "kvm" };
            else if (tag == "jetkvm")
                keywords = new[] { "jetkvm", "kvm" };
            else if (tag == "pikvm")
                keywords = new[] { "pikvm", "toshiba", "tc358743", "kvm" };
            else if (tag.Length > 0)
                keywords = new[] { tag, "kvm", "glkvm", "nanokvm", "comet", "jetkvm", "pikvm" };
            else
                keywords = new[] { "kvm", "glkvm", "nanokvm", "comet", "jetkvm", "pikvm" };

            var names = new string[targets.Count];
            for (int i = 0; i < targets.Count; i++)
            {
                names[i] = (GetTargetFriendlyName(targets[i].targetInfo.adapterId, targets[i].targetInfo.id) ?? "").ToLowerInvariant();
            }

            for (int k = 0; k < keywords.Length; k++)
            {
                for (int i = 0; i < targets.Count; i++)
                {
                    if (names[i].Contains(keywords[k]))
                    {
                        matched = targets[i];
                        return true;
                    }
                }
            }
            return false;
        }

        private static string GetTargetFriendlyName(LUID adapterId, uint targetId)
        {
            var info = new DISPLAYCONFIG_TARGET_DEVICE_NAME();
            info.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME;
            info.header.size = (uint)Marshal.SizeOf(typeof(DISPLAYCONFIG_TARGET_DEVICE_NAME));
            info.header.adapterId = adapterId;
            info.header.id = targetId;
            if (DisplayConfigGetDeviceInfo(ref info) != 0)
            {
                return null;
            }
            return info.monitorFriendlyDeviceName;
        }

        private static bool TryGetPreferredResolution(LUID adapterId, uint targetId, out uint width, out uint height)
        {
            width = 0;
            height = 0;
            var info = new DISPLAYCONFIG_TARGET_PREFERRED_MODE();
            info.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_PREFERRED_MODE;
            info.header.size = (uint)Marshal.SizeOf(typeof(DISPLAYCONFIG_TARGET_PREFERRED_MODE));
            info.header.adapterId = adapterId;
            info.header.id = targetId;
            if (DisplayConfigGetDeviceInfo(ref info) != 0)
            {
                return false;
            }
            width = info.width;
            height = info.height;
            return true;
        }

        private static int FindMatchingCloneSourceModeIndex(
            DISPLAYCONFIG_PATH_INFO[] paths,
            DISPLAYCONFIG_MODE_INFO[] modes,
            LUID savedAdapterId,
            uint savedSourceId,
            LUID savedTargetAdapterId,
            uint savedTargetId)
        {
            var counts = new Dictionary<string, int>();
            string targetKey = SourceKey(savedAdapterId, savedSourceId);
            bool hasMatchingTarget = false;
            int sourceModeIdx = -1;

            for (int i = 0; i < paths.Length; i++)
            {
                if ((paths[i].flags & DISPLAYCONFIG_PATH_ACTIVE) == 0) continue;
                string key = SourceKey(paths[i].sourceInfo.adapterId, paths[i].sourceInfo.id);
                int count;
                counts.TryGetValue(key, out count);
                counts[key] = count + 1;

                if (key == targetKey)
                {
                    if (paths[i].targetInfo.adapterId.HighPart == savedTargetAdapterId.HighPart
                        && paths[i].targetInfo.adapterId.LowPart == savedTargetAdapterId.LowPart
                        && paths[i].targetInfo.id == savedTargetId)
                    {
                        hasMatchingTarget = true;
                    }
                    uint idx = paths[i].sourceInfo.modeInfoIdx;
                    if (sourceModeIdx < 0 && idx < (uint)modes.Length && modes[idx].infoType == DISPLAYCONFIG_MODE_INFO_TYPE_SOURCE)
                    {
                        sourceModeIdx = (int)idx;
                    }
                }
            }

            int groupCount;
            if (!counts.TryGetValue(targetKey, out groupCount) || groupCount < 2 || !hasMatchingTarget)
            {
                return -1;
            }
            return sourceModeIdx;
        }

        private static string SourceKey(LUID adapterId, uint sourceId)
        {
            return adapterId.HighPart.ToString(CultureInfo.InvariantCulture)
                + ":" + adapterId.LowPart.ToString(CultureInfo.InvariantCulture)
                + ":" + sourceId.ToString(CultureInfo.InvariantCulture);
        }
    }

    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            foreach (string arg in args)
            {
                if (string.Equals(arg, "--self-test", StringComparison.OrdinalIgnoreCase))
                {
                    return RunSelfTest();
                }
            }

            bool createdNew;
            using (new System.Threading.Mutex(true, "Local\\KVMobileHelperSingleton", out createdNew))
            {
                if (!createdNew)
                {
                    return 0;
                }

                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new TrayContext());
                return 0;
            }
        }

        private static string EncodePacketForTest(byte[] bytes)
        {
            ushort crc = TunnelDecoder.Crc16(bytes, 0, bytes.Length);
            byte[] packet = new byte[bytes.Length + 2];
            Buffer.BlockCopy(bytes, 0, packet, 0, bytes.Length);
            packet[bytes.Length] = (byte)(crc >> 8);
            packet[bytes.Length + 1] = (byte)(crc & 0xFF);
            const string alphabet = "abcdefghijklmnopqrstuvwxyz234567";
            var sb = new StringBuilder();
            int buffer = 0;
            int bitsLeft = 0;
            for (int i = 0; i < packet.Length; i++)
            {
                buffer = (buffer << 8) | packet[i];
                bitsLeft += 8;
                while (bitsLeft >= 5)
                {
                    bitsLeft -= 5;
                    sb.Append(alphabet[(buffer >> bitsLeft) & 0x1F]);
                }
            }
            if (bitsLeft > 0)
            {
                sb.Append(alphabet[(buffer << (5 - bitsLeft)) & 0x1F]);
            }
            return sb.ToString();
        }

        private static int RunSelfTest()
        {
            // Matches KVMCore HIDTextTunnel.encode("你好世界 🚀", pressesReturn: true)
            const string sample = "chsl3ihfuw66joew46kyyihqt6niaido";
            var cmdBytes = new List<byte> { 0x20 };
            cmdBytes.AddRange(Encoding.UTF8.GetBytes("mic:on:nanokvm"));
            string cmdSample = EncodePacketForTest(cmdBytes.ToArray());

            var dispOnBytes = new List<byte> { 0x20 };
            dispOnBytes.AddRange(Encoding.UTF8.GetBytes("disp:on:comet"));
            string dispOnSample = EncodePacketForTest(dispOnBytes.ToArray());

            var dispOffBytes = new List<byte> { 0x20 };
            dispOffBytes.AddRange(Encoding.UTF8.GetBytes("disp:off"));
            string dispOffSample = EncodePacketForTest(dispOffBytes.ToArray());

            TunnelDecoder.DecodedPayload decoded;
            TunnelDecoder.DecodedPayload cmdDecoded;
            TunnelDecoder.DecodedPayload dispOnDecoded;
            TunnelDecoder.DecodedPayload dispOffDecoded;
            TunnelDecoder.DecodedPayload bad;
            if (!TunnelDecoder.TryDecode(sample, out decoded)
                || decoded.IsCommand
                || decoded.Text != "你好世界 🚀"
                || !decoded.PressesReturn
                || !TunnelDecoder.TryDecode(cmdSample, out cmdDecoded)
                || !cmdDecoded.IsCommand
                || cmdDecoded.Text != "mic:on:nanokvm"
                || !TunnelDecoder.TryDecode(dispOnSample, out dispOnDecoded)
                || !dispOnDecoded.IsCommand
                || dispOnDecoded.Text != "disp:on:comet"
                || !TunnelDecoder.TryDecode(dispOffSample, out dispOffDecoded)
                || !dispOffDecoded.IsCommand
                || dispOffDecoded.Text != "disp:off"
                || TunnelDecoder.TryDecode(sample + "a", out bad))
            {
                Console.Error.WriteLine("Self-test failed.");
                return 1;
            }

            if (Marshal.SizeOf(typeof(DisplayOptimizer.DISPLAYCONFIG_PATH_INFO)) != 72
                || Marshal.SizeOf(typeof(DisplayOptimizer.DISPLAYCONFIG_MODE_INFO)) != 64
                || Marshal.SizeOf(typeof(DisplayOptimizer.DISPLAYCONFIG_TARGET_DEVICE_NAME)) != 420
                || Marshal.SizeOf(typeof(DisplayOptimizer.DISPLAYCONFIG_TARGET_PREFERRED_MODE)) != 80
                || Marshal.SizeOf(typeof(TrayContext.RAWKEYBOARD)) != 16)
            {
                Console.Error.WriteLine("Self-test failed: struct size mismatch.");
                return 1;
            }

            Console.WriteLine("Self-test passed. Text and commands decoded successfully.");
            return 0;
        }
    }
}
