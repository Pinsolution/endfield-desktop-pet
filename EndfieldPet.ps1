<#
.SYNOPSIS
    Endfield Desktop Pet v1.1.0 (明日方舟：终末地 无损竖屏桌宠 · 终末地工业机能风)
.DESCRIPTION
    纯 Windows 原生零依赖工具：不注入进程、不修改游戏文件、不强改游戏渲染分辨率（零黑屏）。
    通过 Win32 SetWindowRgn 透明裁剪无边框窗口，支持拖动位置记忆、透明度、鼠标穿透、多套配置、中英双语与手动检查更新。
.NOTES
    GitHub: https://github.com/Pinsolution/endfield-desktop-pet
    License: MIT
#>

param(
    [switch]$NoElevate
)

$AppVersion = "1.2.1"
$RepoSlug   = "Pinsolution/endfield-desktop-pet"

# 检测是否以 ps2exe 编译的单文件 exe 运行
$procPath   = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$procName   = [System.IO.Path]::GetFileName($procPath).ToLowerInvariant()
$script:IsExe = ($procName -ne "powershell.exe" -and $procName -ne "pwsh.exe")
if ($script:IsExe) { $ErrorActionPreference = 'SilentlyContinue' }

$AppDir = if ($script:IsExe) { [System.IO.Path]::GetDirectoryName($procPath) } else { $PSScriptRoot }

# 0. 单实例检测：重复启动时直接唤醒已运行的面板并退出（提权前检测，避免重复弹 UAC）
$MutexName     = "Local\EndfieldDesktopPet_SingleInstance"
$WakeEventName = "Local\EndfieldDesktopPet_WakeEvent"
$script:AppMutex  = $null
$script:WakeEvent = $null

$everyone = New-Object System.Security.Principal.SecurityIdentifier([System.Security.Principal.WellKnownSidType]::WorldSid, $null)
$mutexSec = New-Object System.Security.AccessControl.MutexSecurity
$mutexSec.AddAccessRule((New-Object System.Security.AccessControl.MutexAccessRule($everyone, [System.Security.AccessControl.MutexRights]::FullControl, [System.Security.AccessControl.AccessControlType]::Allow)))
$eventSec = New-Object System.Security.AccessControl.EventWaitHandleSecurity
$eventSec.AddAccessRule((New-Object System.Security.AccessControl.EventWaitHandleAccessRule($everyone, [System.Security.AccessControl.EventWaitHandleRights]::FullControl, [System.Security.AccessControl.AccessControlType]::Allow)))

$alreadyRunning = $false
try {
    $createdNew = $false
    $script:AppMutex = New-Object System.Threading.Mutex($true, $MutexName, [ref]$createdNew, $mutexSec)
    if (-not $createdNew) { $alreadyRunning = $true }
} catch [System.UnauthorizedAccessException] {
    $alreadyRunning = $true
}

if ($alreadyRunning) {
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting($WakeEventName)
        $ev.Set() | Out-Null
        $ev.Dispose()
    } catch {}
    if ($script:AppMutex) { $script:AppMutex.Dispose() }
    exit 0
}

# 1. 自动请求管理员权限（脚本模式下无黑窗提权；exe 模式已通过 manifest 提权）
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
$isAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin -and -not $NoElevate -and -not $script:IsExe) {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName        = "powershell.exe"
        $psi.Arguments       = "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
        $psi.Verb            = "runas"
        $psi.UseShellExecute = $true
        $psi.WindowStyle     = [System.Diagnostics.ProcessWindowStyle]::Hidden
        $script:AppMutex.ReleaseMutex()
        $script:AppMutex.Dispose()
        $script:AppMutex = $null
        [System.Diagnostics.Process]::Start($psi) | Out-Null
        exit
    } catch {}
}

$createdEv = $false
$script:WakeEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, $WakeEventName, [ref]$createdEv, $eventSec)

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Threading;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class EndfieldWinApi {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW", SetLastError = true)] public static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW", SetLastError = true)] public static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool GetClientRect(IntPtr hWnd, out RECT lpRect);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool AdjustWindowRectEx(ref RECT lpRect, uint dwStyle, bool bMenu, uint dwExStyle);
    [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, out RECT pvParam, uint fWinIni);
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("gdi32.dll")]  public static extern IntPtr CreateRoundRectRgn(int nLeftRect, int nTopRect, int nRightRect, int nBottomRect, int nWidthEllipse, int nHeightEllipse);
    [DllImport("user32.dll", SetLastError = true)] public static extern int SetWindowRgn(IntPtr hWnd, IntPtr hRgn, bool bRedraw);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SetLayeredWindowAttributes(IntPtr hwnd, uint crKey, byte bAlpha, uint dwFlags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, int dx, int dy, int dwData, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT lpPoint);

    [StructLayout(LayoutKind.Sequential)] public struct RECT  { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }

    public const int  GWL_STYLE      = -16;
    public const int  GWL_EXSTYLE    = -20;
    public const long WS_CAPTION     = 0x00C00000L;
    public const long WS_THICKFRAME  = 0x00040000L;
    public const long WS_MINIMIZEBOX = 0x00020000L;
    public const long WS_MAXIMIZEBOX = 0x00010000L;
    public const long WS_SYSMENU     = 0x00080000L;
    public const long WS_BORDER      = 0x00800000L;

    public const long WS_EX_TRANSPARENT = 0x00000020L;
    public const long WS_EX_LAYERED     = 0x00080000L;
    public const uint LWA_ALPHA         = 0x00000002;
    public const uint MOUSEEVENTF_WHEEL = 0x0800;

    public static uint GetIdleSeconds() {
        LASTINPUTINFO info = new LASTINPUTINFO();
        info.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
        if (!GetLastInputInfo(ref info)) return 0;
        uint elapsedMs = unchecked((uint)Environment.TickCount - info.dwTime);
        return elapsedMs / 1000;
    }

    // Beta：MaaEnd 同源 Seize 瞬闪滚轮保活（瞬移到桌宠可见中心上下轻滚 1 格并 0.18s 内还原鼠标与前台焦点）
    public static void SendKeepAlivePulse(IntPtr hwnd, int visCenterOffsetX, int visCenterOffsetY) {
        if (hwnd == IntPtr.Zero || !IsWindowVisible(hwnd)) return;
        RECT r;
        if (!GetWindowRect(hwnd, out r)) return;
        int tx = r.Left + visCenterOffsetX;
        int ty = r.Top  + visCenterOffsetY;

        ThreadPool.QueueUserWorkItem(_ => {
            try {
                IntPtr prevFg = GetForegroundWindow();
                POINT prevPt;
                bool hasPt = GetCursorPos(out prevPt);

                // 若当前开启了鼠标穿透，先临时关闭 0.18s 以接收真实滚轮事件
                long ex = GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64();
                bool wasPass = (ex & WS_EX_TRANSPARENT) != 0;
                if (wasPass) {
                    SetWindowLongPtr(hwnd, GWL_EXSTYLE, (IntPtr)(ex & ~WS_EX_TRANSPARENT));
                }

                SetCursorPos(tx, ty);
                SetForegroundWindow(hwnd);
                Thread.Sleep(40);
                mouse_event(MOUSEEVENTF_WHEEL, 0, 0, 120, UIntPtr.Zero);
                Thread.Sleep(110);
                mouse_event(MOUSEEVENTF_WHEEL, 0, 0, -120, UIntPtr.Zero);
                Thread.Sleep(30);

                if (wasPass) {
                    SetWindowLongPtr(hwnd, GWL_EXSTYLE, (IntPtr)ex);
                }
                if (hasPt) SetCursorPos(prevPt.X, prevPt.Y);
                if (prevFg != IntPtr.Zero && prevFg != hwnd) SetForegroundWindow(prevFg);
            } catch {}
        });
    }

    public static readonly IntPtr HWND_TOPMOST   = new IntPtr(-1);
    public static readonly IntPtr HWND_NOTOPMOST = new IntPtr(-2);

    public const uint SWP_NOSIZE       = 0x0001;
    public const uint SWP_NOMOVE       = 0x0002;
    public const uint SWP_NOZORDER     = 0x0004;
    public const uint SWP_NOACTIVATE   = 0x0010;
    public const uint SWP_FRAMECHANGED = 0x0020;
    public const uint SWP_SHOWWINDOW   = 0x0040;
    public const uint SPI_GETWORKAREA  = 0x0030;
    public const int  SW_RESTORE       = 9;
    public const int  VK_LBUTTON       = 0x01;
    public const int  VK_MENU          = 0x12;

    private static volatile bool _dragRunning = false;
    private static IntPtr _dragHwnd = IntPtr.Zero;
    private static Thread _dragThread = null;
    private static volatile bool _dragEnded = false;
    private static int _lastX = 0;
    private static int _lastY = 0;

    public static bool ConsumeDragEnd(out int x, out int y) {
        if (_dragEnded) {
            _dragEnded = false;
            x = _lastX;
            y = _lastY;
            return true;
        }
        x = 0; y = 0;
        return false;
    }

    public static void StartAltDrag(IntPtr hwnd) {
        _dragHwnd = hwnd;
        if (_dragRunning) return;
        _dragRunning = true;
        _dragThread = new Thread(() => {
            bool dragging = false;
            int offsetX = 0, offsetY = 0;
            while (_dragRunning) {
                IntPtr h = _dragHwnd;
                if (h != IntPtr.Zero && IsWindowVisible(h)) {
                    bool altDown = (GetAsyncKeyState(VK_MENU) & 0x8000) != 0;
                    bool lmbDown = (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0;
                    if (altDown && lmbDown) {
                        POINT pt;
                        if (GetCursorPos(out pt)) {
                            if (!dragging) {
                                RECT r;
                                if (GetWindowRect(h, out r) && pt.X >= r.Left && pt.X <= r.Right && pt.Y >= r.Top && pt.Y <= r.Bottom) {
                                    dragging = true;
                                    offsetX = pt.X - r.Left;
                                    offsetY = pt.Y - r.Top;
                                }
                            } else {
                                SetWindowPos(h, IntPtr.Zero, pt.X - offsetX, pt.Y - offsetY, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
                            }
                        }
                    } else if (dragging) {
                        dragging = false;
                        RECT rEnd;
                        if (GetWindowRect(h, out rEnd)) {
                            _lastX = rEnd.Left;
                            _lastY = rEnd.Top;
                            _dragEnded = true;
                        }
                    }
                } else {
                    dragging = false;
                }
                Thread.Sleep(dragging ? 8 : 25);
            }
        });
        _dragThread.IsBackground = true;
        _dragThread.Start();
    }

    public static void StopAltDrag() {
        _dragRunning = false;
        _dragHwnd = IntPtr.Zero;
    }

    public static uint GetWindowPid(IntPtr hwnd) {
        if (hwnd == IntPtr.Zero) return 0;
        uint pid = 0;
        GetWindowThreadProcessId(hwnd, out pid);
        return pid;
    }

    public static List<IntPtr> FindEndfieldWindows() {
        var result = new List<IntPtr>();
        EnumWindows((hWnd, lParam) => {
            if (!IsWindowVisible(hWnd)) return true;
            var sb = new StringBuilder(256);
            GetWindowText(hWnd, sb, sb.Capacity);
            string title = sb.ToString().Trim();
            if (string.IsNullOrEmpty(title)) return true;

            bool matchTitle = title.Equals("Endfield", StringComparison.OrdinalIgnoreCase) ||
                              title.Equals("Arknights: Endfield", StringComparison.OrdinalIgnoreCase) ||
                              title.Equals("明日方舟：终末地", StringComparison.OrdinalIgnoreCase);

            bool matchProc = false;
            try {
                uint pid;
                GetWindowThreadProcessId(hWnd, out pid);
                var proc = System.Diagnostics.Process.GetProcessById((int)pid);
                if (proc.ProcessName.Equals("Endfield", StringComparison.OrdinalIgnoreCase)) {
                    matchProc = true;
                }
            } catch {}

            if (matchProc || matchTitle) {
                RECT r;
                if (GetWindowRect(hWnd, out r) && (r.Right - r.Left) > 100 && (r.Bottom - r.Top) > 100) {
                    result.Add(hWnd);
                }
            }
            return true;
        }, IntPtr.Zero);
        return result;
    }
}

[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
internal class EfMMDeviceEnumerator {}

[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IEfMMDeviceEnumerator {
    int NotImpl1();
    [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IEfMMDevice ppDevice);
}

[Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IEfMMDevice {
    [PreserveSig] int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
}

[Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IEfAudioSessionManager2 {
    int NotImpl1(); int NotImpl2();
    [PreserveSig] int GetSessionEnumerator(out IEfAudioSessionEnumerator SessionEnum);
}

[Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IEfAudioSessionEnumerator {
    [PreserveSig] int GetCount(out int SessionCount);
    [PreserveSig] int GetSession(int SessionCount, out IEfAudioSessionControl2 Session);
}

[Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IEfAudioSessionControl2 {
    int NotImpl0(); int NotImpl1(); int NotImpl2(); int NotImpl3(); int NotImpl4();
    int NotImpl5(); int NotImpl6(); int NotImpl7(); int NotImpl8();
    int NotImpl9(); int NotImpl10();
    [PreserveSig] int GetProcessId(out uint pRetVal);
}

[Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IEfSimpleAudioVolume {
    [PreserveSig] int SetMasterVolume(float fLevel, ref Guid EventContext);
    [PreserveSig] int GetMasterVolume(out float pfLevel);
    [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, ref Guid EventContext);
    [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool pbMute);
}

public static class EndfieldAudio {
    public static bool SetProcessMute(uint targetPid, bool mute) {
        if (targetPid == 0) return false;
        bool touched = false;
        try {
            var en = (IEfMMDeviceEnumerator)(new EfMMDeviceEnumerator());
            IEfMMDevice dev;
            if (en.GetDefaultAudioEndpoint(0, 1, out dev) != 0 || dev == null) return false;
            Guid iid = typeof(IEfAudioSessionManager2).GUID;
            object o;
            if (dev.Activate(ref iid, 23, IntPtr.Zero, out o) != 0 || o == null) return false;
            var mgr = (IEfAudioSessionManager2)o;
            IEfAudioSessionEnumerator se;
            if (mgr.GetSessionEnumerator(out se) != 0 || se == null) return false;
            int cnt = 0;
            se.GetCount(out cnt);
            Guid ctx = Guid.Empty;
            for (int i = 0; i < cnt; i++) {
                IEfAudioSessionControl2 sc;
                if (se.GetSession(i, out sc) == 0 && sc != null) {
                    uint pid = 0;
                    sc.GetProcessId(out pid);
                    if (pid == targetPid) {
                        var vol = sc as IEfSimpleAudioVolume;
                        if (vol != null) {
                            vol.SetMute(mute, ref ctx);
                            touched = true;
                        }
                    }
                }
            }
        } catch {}
        return touched;
    }

    public static bool GetProcessMute(uint targetPid) {
        if (targetPid == 0) return false;
        try {
            var en = (IEfMMDeviceEnumerator)(new EfMMDeviceEnumerator());
            IEfMMDevice dev;
            if (en.GetDefaultAudioEndpoint(0, 1, out dev) != 0 || dev == null) return false;
            Guid iid = typeof(IEfAudioSessionManager2).GUID;
            object o;
            if (dev.Activate(ref iid, 23, IntPtr.Zero, out o) != 0 || o == null) return false;
            var mgr = (IEfAudioSessionManager2)o;
            IEfAudioSessionEnumerator se;
            if (mgr.GetSessionEnumerator(out se) != 0 || se == null) return false;
            int cnt = 0;
            se.GetCount(out cnt);
            for (int i = 0; i < cnt; i++) {
                IEfAudioSessionControl2 sc;
                if (se.GetSession(i, out sc) == 0 && sc != null) {
                    uint pid = 0;
                    sc.GetProcessId(out pid);
                    if (pid == targetPid) {
                        var vol = sc as IEfSimpleAudioVolume;
                        if (vol != null) {
                            bool m = false;
                            vol.GetMute(out m);
                            return m;
                        }
                    }
                }
            }
        } catch {}
        return false;
    }
}
"@

# 开启 Per-Monitor V2 DPI 感知
[EndfieldWinApi]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null

$stateFile = Join-Path $env:TEMP "endfield_pet_state.json"
$cfgDir    = Join-Path $env:LOCALAPPDATA "EndfieldDesktopPet"
$cfgFile   = Join-Path $cfgDir "config.json"

# 默认配置（Dock: -1=记忆自定义位置, 0=右下, 1=右上, 2=左上, 3=左下）
$script:cfg = [ordered]@{
    Lang         = "zh"
    LeftPct      = 25
    RightPct     = 21
    Corner       = 24
    Opacity      = 100
    TopMost      = $true
    ClickThrough = $false
    KeepAlive    = $false
    Dock         = 0
    CustomX      = $null
    CustomY      = $null
    Profiles     = @()
}

if (Test-Path $cfgFile) {
    try {
        $loaded = Get-Content -Path $cfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($loaded.Lang -in @("zh", "en")) { $script:cfg.Lang = $loaded.Lang }
        if ($null -ne $loaded.LeftPct)      { $script:cfg.LeftPct      = [int]$loaded.LeftPct }
        if ($null -ne $loaded.RightPct)     { $script:cfg.RightPct     = [int]$loaded.RightPct }
        if ($null -ne $loaded.Corner)       { $script:cfg.Corner       = [int]$loaded.Corner }
        if ($null -ne $loaded.Opacity)      { $script:cfg.Opacity      = [int]$loaded.Opacity }
        if ($null -ne $loaded.TopMost)      { $script:cfg.TopMost      = [bool]$loaded.TopMost }
        if ($null -ne $loaded.ClickThrough) { $script:cfg.ClickThrough = [bool]$loaded.ClickThrough }
        if ($null -ne $loaded.KeepAlive)    { $script:cfg.KeepAlive    = [bool]$loaded.KeepAlive }
        if ($null -ne $loaded.Dock)         { $script:cfg.Dock         = [int]$loaded.Dock }
        if ($null -ne $loaded.CustomX)      { $script:cfg.CustomX      = [int]$loaded.CustomX }
        if ($null -ne $loaded.CustomY)      { $script:cfg.CustomY      = [int]$loaded.CustomY }
        if ($null -ne $loaded.Profiles)     { $script:cfg.Profiles     = @($loaded.Profiles) }
    } catch {}
}

$script:lastCropLeft = 0
$script:lastCropTop  = 0
$script:lastVisCenterX = 200
$script:lastVisCenterY = 200
$script:latestReleaseUrl = $null

function Save-Config {
    try {
        if (-not (Test-Path $cfgDir)) { New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null }
        $script:cfg | ConvertTo-Json -Depth 5 | Set-Content -Path $cfgFile -Encoding UTF8
    } catch {}
}

# ==================== 中英文双语表 ====================
$script:I18N = @{
    zh = @{
        LangBtn        = "EN"
        SubTitle       = "ENDFIELD INDUSTRIES · VIEWPORT CONTROLLER"
        TipRefresh     = "重新检测游戏窗口"
        TipMin         = "最小化到任务栏"
        TipClose       = "退出工具（桌宠裁剪效果会保留，仅失去 Alt 拖动）"
        Sec1Right      = "零黑屏 · 点击即生效"
        BtnGolden      = "▶  黄金竖屏桌宠  [ 左25% / 右21% ]"
        BtnSym         = "对称竖屏 [ 22% / 22% ]"
        BtnFull        = "完整无边框 [ 0% ]"
        Sec2Right      = "实时无损裁剪"
        LblLeft        = "左裁剪"
        LblRight       = "右裁剪"
        LblCorner      = "圆角"
        LblOpacity     = "透明度*"
        TipOpacity     = "实验性：部分 DX 窗口低于 100% 时可能黑屏，调回 100% 即恢复"
        ChkTop         = "始终置顶"
        ChkPass        = "鼠标穿透"
        TipPass        = "开启后鼠标直接穿透桌宠防误点；可从右下角托盘关闭，Alt+左键仍可拖动"
        ChkKeepAlive   = "防AFK(Beta)"
        TipKeepAlive   = "Beta：仅当你超过 30 秒没碰键鼠且距上次满 45 分钟时，瞬闪滚轮微调 1 格并原样还回鼠标和焦点（实测游戏 AFK 上限约 2 小时）"
        ChkMute        = "静音游戏"
        TipMute        = "通过 Windows 音量合成器单独静音/恢复 Endfield 进程，不影响其他软件声音"
        Sec3Right      = "左键套用 · 右键删除"
        ProfileEmpty   = "暂无已保存配置，调整好参数后在下方保存"
        ProfilePh      = "输入配置名称（如：洛茜 / 拍照）"
        BtnSaveProf    = "保存当前"
        Sec4Right      = "按住 Alt+左键 自由拖动并自动记忆位置"
        BtnTL          = "↖ 左上"
        BtnTR          = "↗ 右上"
        BtnBL          = "↙ 左下"
        BtnBR          = "↘ 右下"
        BtnRestore     = "RESET // 一键还原游戏窗口"
        BtnHideTray    = "缩到托盘"
        Sec5Right      = "需先关游戏 · 全量备份 video/分辨率键"
        BtnSavePlay    = "存为[游玩画质]"
        BtnSavePet     = "存为[桌宠画质]"
        BtnLoadPlay    = "⚡ 切回游玩画质"
        BtnLoadPet     = "⚡ 切到桌宠画质"
        GfxNotSaved    = "未存"
        GfxNeedClose   = "请先关闭 Endfield 游戏，再切换/保存画质快照（否则会被覆盖）"
        GfxNoReg       = "未找到终末地注册表画质项"
        GfxSaved       = "已保存「{0}」快照（共 {1} 项 · {2}）"
        GfxLoaded      = "已切换为「{0}」（写入 {1} 项 · {2}），现在可开游戏！"
        GfxNoSnap      = "尚未保存「{0}」快照，请先在游戏调好画质、关闭游戏后再点保存"
        GfxPlayName    = "游玩画质"
        GfxPetName     = "桌宠画质"
        BtnCheckUpd    = "检查更新"
        CheckingUpd    = "检查中..."
        UpdLatest      = "已是最新版本 (v$AppVersion)"
        UpdFail        = "检查更新失败（请检查网络/代理）"
        UpdFound       = "发现新版本 v{0}，点击右侧按钮下载"
        BtnDownload    = "下载 v{0}"
        TrayShow       = "显示终末地终端面板"
        TrayGolden     = "黄金竖屏 (左25% / 右21%)"
        TrayPass       = "鼠标穿透（防误点）"
        TrayKeepAlive  = "防 AFK 保活 (Beta · 闲置触发)"
        TrayMute       = "静音游戏（音量合成器）"
        TrayRestore    = "一键还原游戏窗口"
        TrayExit       = "彻底退出工具"
        TrayTip        = "已最小化到右下角托盘，Alt+左键仍可自由拖动桌宠"
        StOffline      = "OFFLINE // 未检测到 Endfield 窗口，请先启动游戏"
        StWait         = "WAIT // 请通过启动器打开游戏并切换至窗口模式"
        StLinked       = "LINKED // 已连接 Endfield 窗口"
        StActive       = "ACTIVE // 桌宠视口已锁定 · Alt+左键可自由拖动"
        StDragSaved    = "SAVED // 已记住新的拖动位置"
        StKeepAliveOn  = "BETA // 已开启防 AFK（已瞬闪测试一次，之后仅在闲置时触发）"
        StKeepAliveOff = "ALIVE // 已关闭防 AFK 保活"
        StMuteOn       = "AUDIO // 已单独静音 Endfield 游戏进程"
        StMuteOff      = "AUDIO // 已恢复 Endfield 游戏声音"
        StMuteNoAudio  = "AUDIO // 未找到游戏音频会话（游戏尚未出声或未运行）"
        StReset        = "RESET // 游戏窗口已完整还原"
        StDenied       = "DENIED // 权限不足，请以管理员身份运行本工具"
        StCropErr      = "ERR // 左右裁剪比例之和不能超过 80%"
        ProfSaved      = "已保存配置「{0}」"
        ProfApplied    = "已套用配置「{0}」"
        ProfDelTitle   = "删除配置"
        ProfDelMsg     = "确定要删除配置「{0}」吗？"
        ProfDefault    = "配置"
    }
    en = @{
        LangBtn        = "中"
        SubTitle       = "ENDFIELD INDUSTRIES · VIEWPORT CONTROLLER"
        TipRefresh     = "Rescan game window"
        TipMin         = "Minimize to taskbar"
        TipClose       = "Exit tool (crop stays active, Alt+Drag stops)"
        Sec1Right      = "Zero Black Screen · Instant"
        BtnGolden      = "▶  GOLDEN PORTRAIT  [ L:25% / R:21% ]"
        BtnSym         = "SYMMETRIC [ 22% / 22% ]"
        BtnFull        = "BORDERLESS [ 0% ]"
        Sec2Right      = "Lossless Real-time Crop"
        LblLeft        = "Left"
        LblRight       = "Right"
        LblCorner      = "Radius"
        LblOpacity     = "Alpha*"
        TipOpacity     = "Experimental: some DirectX windows may go black below 100%; reset to 100% to recover"
        ChkTop         = "Always Top"
        ChkPass        = "Click-Through"
        TipPass        = "Ignore mouse clicks on the pet; toggle off via system tray. Alt+Drag still works"
        ChkKeepAlive   = "AFK (Beta)"
        TipKeepAlive   = "Beta: only when idle >30s and every 45m, briefly nudges wheel 1 notch then restores cursor & focus (game AFK timeout ~2h)"
        ChkMute        = "Mute Game"
        TipMute        = "Mute/unmute only the Endfield process via Windows Volume Mixer without affecting other apps"
        Sec3Right      = "L-Click Apply · R-Click Delete"
        ProfileEmpty   = "No saved profiles yet. Tune parameters and save below."
        ProfilePh      = "Profile name (e.g. Rossi / Photo)"
        BtnSaveProf    = "Save"
        Sec4Right      = "Hold Alt+LMB to drag (auto-remembers position)"
        BtnTL          = "↖ TL"
        BtnTR          = "↗ TR"
        BtnBL          = "↙ BL"
        BtnBR          = "↘ BR"
        BtnRestore     = "RESET // Restore Game Window"
        BtnHideTray    = "To Tray"
        Sec5Right      = "Close game first · Full video/res snapshot"
        BtnSavePlay    = "Save [Play GFX]"
        BtnSavePet     = "Save [Pet GFX]"
        BtnLoadPlay    = "⚡ Load Play GFX"
        BtnLoadPet     = "⚡ Load Pet GFX"
        GfxNotSaved    = "Empty"
        GfxNeedClose   = "Close Endfield first before saving/switching graphics snapshot"
        GfxNoReg       = "Endfield graphics registry key not found"
        GfxSaved       = "Saved '{0}' snapshot ({1} keys · {2})"
        GfxLoaded      = "Switched to '{0}' ({1} keys · {2}) — launch game now!"
        GfxNoSnap      = "No '{0}' snapshot yet. Set it in-game, close game, then Save."
        GfxPlayName    = "Play GFX"
        GfxPetName     = "Pet GFX"
        BtnCheckUpd    = "Check Update"
        CheckingUpd    = "Checking..."
        UpdLatest      = "Up to date (v$AppVersion)"
        UpdFail        = "Update check failed (network error)"
        UpdFound       = "New release v{0} available — click to download"
        BtnDownload    = "Get v{0}"
        TrayShow       = "Show Terminal Panel"
        TrayGolden     = "Golden Portrait (25% / 21%)"
        TrayPass       = "Click-Through Mode"
        TrayKeepAlive  = "Anti-AFK (Beta · Idle Only)"
        TrayMute       = "Mute Game (Volume Mixer)"
        TrayRestore    = "Restore Game Window"
        TrayExit       = "Exit Tool"
        TrayTip        = "Minimized to tray. Alt+LMB drag stays active."
        StOffline      = "OFFLINE // Endfield window not found"
        StWait         = "WAIT // Launch Endfield in Windowed mode"
        StLinked       = "LINKED // Connected to Endfield window"
        StActive       = "ACTIVE // Pet viewport locked · Alt+LMB to drag"
        StDragSaved    = "SAVED // Custom drag position remembered"
        StKeepAliveOn  = "BETA // Anti-AFK on (test pulse sent; auto-runs only when idle)"
        StKeepAliveOff = "ALIVE // Anti-AFK disabled"
        StMuteOn       = "AUDIO // Endfield process muted"
        StMuteOff      = "AUDIO // Endfield audio restored"
        StMuteNoAudio  = "AUDIO // Game audio session not found yet"
        StReset        = "RESET // Game window restored"
        StDenied       = "DENIED // Run as Administrator to control game window"
        StCropErr      = "ERR // Left + Right crop cannot exceed 80%"
        ProfSaved      = "Profile '{0}' saved"
        ProfApplied    = "Profile '{0}' applied"
        ProfDelTitle   = "Delete Profile"
        ProfDelMsg     = "Delete saved profile '{0}'?"
        ProfDefault    = "Profile"
    }
}

function T([string]$key) {
    $lang = if ($script:I18N.ContainsKey($script:cfg.Lang)) { $script:cfg.Lang } else { "zh" }
    return $script:I18N[$lang][$key]
}

function Get-TargetWindow {
    $wins = [EndfieldWinApi]::FindEndfieldWindows()
    if ($wins.Count -eq 0) { return [IntPtr]::Zero }
    return $wins[0]
}

function Save-OriginalState([IntPtr]$hwnd) {
    if (Test-Path $stateFile) {
        try {
            $old = Get-Content -Path $stateFile -Raw | ConvertFrom-Json
            if ($old.Hwnd -eq $hwnd.ToInt64()) { return }
        } catch {}
    }
    $style   = [EndfieldWinApi]::GetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE).ToInt64()
    $exStyle = [EndfieldWinApi]::GetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_EXSTYLE).ToInt64()
    $rect    = New-Object EndfieldWinApi+RECT
    [EndfieldWinApi]::GetWindowRect($hwnd, [ref]$rect) | Out-Null
    $crect   = New-Object EndfieldWinApi+RECT
    [EndfieldWinApi]::GetClientRect($hwnd, [ref]$crect) | Out-Null

    $state = [PSCustomObject]@{
        Hwnd         = $hwnd.ToInt64()
        Style        = $style
        ExStyle      = $exStyle
        Left         = $rect.Left
        Top          = $rect.Top
        Width        = $rect.Right - $rect.Left
        Height       = $rect.Bottom - $rect.Top
        ClientWidth  = $crect.Right - $crect.Left
        ClientHeight = $crect.Bottom - $crect.Top
    }
    $state | ConvertTo-Json | Set-Content -Path $stateFile -Encoding UTF8
}

function Get-RenderSize([IntPtr]$hwnd, [int]$winW, [int]$winH) {
    if (Test-Path $stateFile) {
        try {
            $st = Get-Content -Path $stateFile -Raw | ConvertFrom-Json
            if ($st.Hwnd -eq $hwnd.ToInt64()) {
                if ($st.PSObject.Properties['ClientWidth'] -and $st.ClientWidth -gt 0 -and $st.ClientHeight -gt 0) {
                    return @{ W = [int]$st.ClientWidth; H = [int]$st.ClientHeight }
                }
                $adj = New-Object EndfieldWinApi+RECT
                $adj.Left = 0; $adj.Top = 0; $adj.Right = 0; $adj.Bottom = 0
                if ([EndfieldWinApi]::AdjustWindowRectEx([ref]$adj, [uint32]([int64]$st.Style -band 0xFFFFFFFFL), $false, [uint32]([int64]$st.ExStyle -band 0xFFFFFFFFL))) {
                    $cw = [int]$st.Width - ($adj.Right - $adj.Left)
                    $ch = [int]$st.Height - ($adj.Bottom - $adj.Top)
                    if ($cw -gt 100 -and $ch -gt 100) { return @{ W = $cw; H = $ch } }
                }
            }
        } catch {}
    }
    $crect = New-Object EndfieldWinApi+RECT
    [EndfieldWinApi]::GetClientRect($hwnd, [ref]$crect) | Out-Null
    $cw = $crect.Right - $crect.Left
    $ch = $crect.Bottom - $crect.Top
    if ($cw -gt 100 -and $ch -gt 100) { return @{ W = $cw; H = $ch } }
    return @{ W = $winW; H = $winH }
}

# ==================== 终末地工业机能风 WPF XAML ====================
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ENDFIELD // DESKTOP PET"
        Width="436" SizeToContent="Height"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" FontFamily="Microsoft YaHei UI">

    <Window.Resources>
        <DrawingBrush x:Key="GridBg" TileMode="Tile" Viewport="0,0,18,18" ViewportUnits="Absolute">
            <DrawingBrush.Drawing>
                <DrawingGroup>
                    <GeometryDrawing Brush="#0E1014">
                        <GeometryDrawing.Geometry><RectangleGeometry Rect="0,0,18,18"/></GeometryDrawing.Geometry>
                    </GeometryDrawing>
                    <GeometryDrawing Brush="#1C2028">
                        <GeometryDrawing.Geometry><RectangleGeometry Rect="0,0,1.2,1.2"/></GeometryDrawing.Geometry>
                    </GeometryDrawing>
                </DrawingGroup>
            </DrawingBrush.Drawing>
        </DrawingBrush>

        <DrawingBrush x:Key="HazardStripe" TileMode="Tile" Viewport="0,0,12,12" ViewportUnits="Absolute">
            <DrawingBrush.Drawing>
                <DrawingGroup>
                    <GeometryDrawing Brush="#181A20">
                        <GeometryDrawing.Geometry><RectangleGeometry Rect="0,0,12,12"/></GeometryDrawing.Geometry>
                    </GeometryDrawing>
                    <GeometryDrawing Brush="#FFE600">
                        <GeometryDrawing.Geometry><PathGeometry Figures="M0,12 L6,0 L10,0 L4,12 Z"/></GeometryDrawing.Geometry>
                    </GeometryDrawing>
                </DrawingGroup>
            </DrawingBrush.Drawing>
        </DrawingBrush>

        <Style x:Key="EfPrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="#FFE600"/>
            <Setter Property="Foreground" Value="#0E1014"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#FFE600" BorderThickness="1" Padding="14,9">
                            <Grid>
                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                <Polygon Points="10,0 10,10 0,10" Fill="#0E1014" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,-14,-9"/>
                            </Grid>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#FFFFFF"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#FFFFFF"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#D4BF00"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="EfSubBtn" TargetType="Button">
            <Setter Property="Background" Value="#171A21"/>
            <Setter Property="Foreground" Value="#E5E7EB"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Grid>
                            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#2C313D" BorderThickness="1" Padding="9,7">
                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Border>
                            <Border x:Name="bar" Width="3" Background="#FFE600" HorizontalAlignment="Left" Visibility="Collapsed"/>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#222630"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#FFE600"/>
                                <Setter TargetName="bar" Property="Visibility" Value="Visible"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#12141A"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="EfTagBtn" TargetType="Button">
            <Setter Property="Background" Value="#1B1F29"/>
            <Setter Property="Foreground" Value="#E5E7EB"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="Margin" Value="0,0,6,6"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Grid>
                            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#313746" BorderThickness="1" Padding="9,4">
                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Border>
                            <Border Width="2" Background="#FFE600" HorizontalAlignment="Left"/>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#272C3A"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#FFE600"/>
                                <Setter Property="Foreground" Value="#FFE600"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="EfDangerBtn" TargetType="Button">
            <Setter Property="Background" Value="#1B1316"/>
            <Setter Property="Foreground" Value="#F87171"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Grid>
                            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#5B262E" BorderThickness="1" Padding="10,7">
                                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            </Border>
                            <Border Width="3" Background="#EF4444" HorizontalAlignment="Left"/>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#321A1F"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#EF4444"/>
                                <Setter Property="Foreground" Value="#FFFFFF"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="EfIconBtn" TargetType="Button">
            <Setter Property="Background" Value="#171A21"/>
            <Setter Property="Foreground" Value="#9CA3AF"/>
            <Setter Property="FontFamily" Value="Consolas"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="MinWidth" Value="26"/>
            <Setter Property="Height" Value="24"/>
            <Setter Property="Padding" Value="5,0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#2A2E39" BorderThickness="1" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#FFE600"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#FFE600"/>
                                <Setter Property="Foreground" Value="#0E1014"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="EfSlider" TargetType="Slider">
            <Setter Property="IsMoveToPointEnabled" Value="True"/>
            <Setter Property="Height" Value="19"/>
            <Setter Property="VerticalAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Slider">
                        <Grid VerticalAlignment="Center">
                            <Border Height="4" Background="#252934" VerticalAlignment="Center"/>
                            <Track x:Name="PART_Track">
                                <Track.DecreaseRepeatButton>
                                    <RepeatButton Command="Slider.DecreaseLarge" Focusable="False">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Height="4" Background="#FFE600"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.DecreaseRepeatButton>
                                <Track.IncreaseRepeatButton>
                                    <RepeatButton Command="Slider.IncreaseLarge" Focusable="False">
                                        <RepeatButton.Template>
                                            <ControlTemplate TargetType="RepeatButton">
                                                <Border Background="Transparent"/>
                                            </ControlTemplate>
                                        </RepeatButton.Template>
                                    </RepeatButton>
                                </Track.IncreaseRepeatButton>
                                <Track.Thumb>
                                    <Thumb Cursor="Hand">
                                        <Thumb.Template>
                                            <ControlTemplate TargetType="Thumb">
                                                <Border x:Name="th" Width="10" Height="15" Background="#FFFFFF" BorderBrush="#0E1014" BorderThickness="1"/>
                                                <ControlTemplate.Triggers>
                                                    <Trigger Property="IsMouseOver" Value="True">
                                                        <Setter TargetName="th" Property="Background" Value="#FFE600"/>
                                                    </Trigger>
                                                </ControlTemplate.Triggers>
                                            </ControlTemplate>
                                        </Thumb.Template>
                                    </Thumb>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="EfSwitch" TargetType="CheckBox">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Foreground" Value="#E5E7EB"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="box" Width="40" Height="19" Background="#12141A" BorderBrush="#3A4050" BorderThickness="1" Padding="2">
                                <Grid>
                                    <TextBlock x:Name="stateTxt" Text="OFF" FontFamily="Consolas" FontSize="9" FontWeight="Bold" Foreground="#6B7280" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,2,0"/>
                                    <Border x:Name="knob" Width="13" Height="13" Background="#6B7280" HorizontalAlignment="Left"/>
                                </Grid>
                            </Border>
                            <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="box" Property="BorderBrush" Value="#FFE600"/>
                                <Setter TargetName="knob" Property="Background" Value="#FFE600"/>
                                <Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
                                <Setter TargetName="stateTxt" Property="Text" Value="ON"/>
                                <Setter TargetName="stateTxt" Property="Foreground" Value="#FFE600"/>
                                <Setter TargetName="stateTxt" Property="HorizontalAlignment" Value="Left"/>
                                <Setter TargetName="stateTxt" Property="Margin" Value="2,0,0,0"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Border Background="{StaticResource GridBg}" BorderBrush="#343947" BorderThickness="1" Margin="8">
        <Border.Effect>
            <DropShadowEffect BlurRadius="18" ShadowDepth="0" Opacity="0.55" Color="#000000"/>
        </Border.Effect>

        <Grid>
            <Border Height="3" Background="#FFE600" VerticalAlignment="Top"/>

            <StackPanel Margin="16,13,16,12">
                <!-- 标题栏 -->
                <Grid x:Name="TitleBar" Background="Transparent" Margin="0,0,0,7">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <StackPanel>
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <TextBlock Text="ENDFIELD" Foreground="#FFFFFF" FontFamily="Consolas" FontWeight="Bold" FontSize="15"/>
                            <TextBlock Text=" // " Foreground="#FFE600" FontFamily="Consolas" FontWeight="Bold" FontSize="15"/>
                            <TextBlock Text="PET_TERMINAL" Foreground="#9CA3AF" FontFamily="Consolas" FontSize="12.5" VerticalAlignment="Center"/>
                            <Border x:Name="BadgeAdmin" Background="#FFE600" Padding="5,1" Margin="7,0,0,0" VerticalAlignment="Center">
                                <TextBlock x:Name="TxtAdmin" Text="ADMIN" Foreground="#0E1014" FontFamily="Consolas" FontSize="9.5" FontWeight="Bold"/>
                            </Border>
                        </StackPanel>
                        <TextBlock x:Name="TxtSubTitle" Text="ENDFIELD INDUSTRIES · VIEWPORT CONTROLLER" Foreground="#4B5563" FontFamily="Consolas" FontSize="9.5" Margin="0,2,0,0"/>
                    </StackPanel>

                    <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Top">
                        <Button x:Name="BtnLang"    Style="{StaticResource EfIconBtn}" Content="EN" Margin="0,0,4,0"/>
                        <Button x:Name="BtnRefresh" Style="{StaticResource EfIconBtn}" Content="R"  Margin="0,0,4,0"/>
                        <Button x:Name="BtnMin"     Style="{StaticResource EfIconBtn}" Content="_"  Margin="0,0,4,0"/>
                        <Button x:Name="BtnClose"   Style="{StaticResource EfIconBtn}" Content="X"/>
                    </StackPanel>
                </Grid>

                <Border Height="4" Background="{StaticResource HazardStripe}" Margin="0,0,0,10" Opacity="0.85"/>

                <!-- 状态读数面板 -->
                <Border Background="#15181F" BorderBrush="#282C38" BorderThickness="1" Margin="0,0,0,11">
                    <Grid>
                        <Border x:Name="StatusAccent" Width="3" Background="#FFE600" HorizontalAlignment="Left"/>
                        <StackPanel Margin="11,8,10,8">
                            <TextBlock x:Name="TxtStatus" Text="SCANNING..." Foreground="#F3F4F6" FontSize="12" TextTrimming="CharacterEllipsis"/>
                            <TextBlock x:Name="TxtSize" Text="WAIT..." Foreground="#7C8599" FontFamily="Consolas" FontSize="11" Margin="0,3,0,0"/>
                        </StackPanel>
                    </Grid>
                </Border>

                <!-- 01 // 预设模式 -->
                <Grid Margin="0,0,0,6">
                    <TextBlock Text="01 // PRESET MODES" Foreground="#FFE600" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                    <TextBlock x:Name="LblSec1Right" Text="零黑屏 · 点击即生效" Foreground="#6B7280" FontSize="10.5" HorizontalAlignment="Right"/>
                </Grid>

                <Button x:Name="BtnGolden" Style="{StaticResource EfPrimaryBtn}" Content="▶  黄金竖屏桌宠  [ 左25% / 右21% ]" Margin="0,0,0,7"/>

                <Grid Margin="0,0,0,11">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="8"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="BtnSym"  Grid.Column="0" Style="{StaticResource EfSubBtn}" Content="对称竖屏 [ 22% / 22% ]"/>
                    <Button x:Name="BtnFull" Grid.Column="2" Style="{StaticResource EfSubBtn}" Content="完整无边框 [ 0% ]"/>
                </Grid>

                <!-- 02 // 视口裁剪微调 -->
                <Grid Margin="0,0,0,6">
                    <TextBlock Text="02 // VIEWPORT CROP" Foreground="#FFE600" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                    <TextBlock x:Name="LblSec2Right" Text="实时无损裁剪" Foreground="#6B7280" FontSize="10.5" HorizontalAlignment="Right"/>
                </Grid>

                <Border Background="#15181F" BorderBrush="#282C38" BorderThickness="1" Padding="12,10" Margin="0,0,0,11">
                    <StackPanel>
                        <Grid Margin="0,0,0,7">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="58"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="42"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock x:Name="LblLeft" Text="左裁剪" Foreground="#D1D5DB" FontSize="11.5" VerticalAlignment="Center"/>
                            <Slider x:Name="SldLeft" Grid.Column="1" Style="{StaticResource EfSlider}" Minimum="0" Maximum="65" Value="25" IsSnapToTickEnabled="True" TickFrequency="1"/>
                            <TextBlock x:Name="ValLeft" Grid.Column="2" Text="25%" Foreground="#FFE600" FontFamily="Consolas" FontSize="11.5" FontWeight="Bold" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <Grid Margin="0,0,0,7">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="58"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="42"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock x:Name="LblRight" Text="右裁剪" Foreground="#D1D5DB" FontSize="11.5" VerticalAlignment="Center"/>
                            <Slider x:Name="SldRight" Grid.Column="1" Style="{StaticResource EfSlider}" Minimum="0" Maximum="65" Value="21" IsSnapToTickEnabled="True" TickFrequency="1"/>
                            <TextBlock x:Name="ValRight" Grid.Column="2" Text="21%" Foreground="#FFE600" FontFamily="Consolas" FontSize="11.5" FontWeight="Bold" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <Grid Margin="0,0,0,7">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="58"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="42"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock x:Name="LblCorner" Text="圆角" Foreground="#D1D5DB" FontSize="11.5" VerticalAlignment="Center"/>
                            <Slider x:Name="SldCorner" Grid.Column="1" Style="{StaticResource EfSlider}" Minimum="0" Maximum="44" Value="24" IsSnapToTickEnabled="True" TickFrequency="1"/>
                            <TextBlock x:Name="ValCorner" Grid.Column="2" Text="24px" Foreground="#FFE600" FontFamily="Consolas" FontSize="11.5" FontWeight="Bold" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <Grid Margin="0,0,0,10">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="58"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="42"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock x:Name="LblOpacity" Text="透明度*" Foreground="#D1D5DB" FontSize="11.5" VerticalAlignment="Center"/>
                            <Slider x:Name="SldOpacity" Grid.Column="1" Style="{StaticResource EfSlider}" Minimum="30" Maximum="100" Value="100" IsSnapToTickEnabled="True" TickFrequency="1"/>
                            <TextBlock x:Name="ValOpacity" Grid.Column="2" Text="100%" Foreground="#FFE600" FontFamily="Consolas" FontSize="11.5" FontWeight="Bold" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="7"/>
                                <RowDefinition Height="Auto"/>
                            </Grid.RowDefinitions>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <CheckBox x:Name="ChkTop"       Grid.Row="0" Grid.Column="0" Style="{StaticResource EfSwitch}" Content="始终置顶" IsChecked="True"/>
                            <CheckBox x:Name="ChkPass"      Grid.Row="0" Grid.Column="1" Style="{StaticResource EfSwitch}" Content="鼠标穿透" IsChecked="False"/>
                            <CheckBox x:Name="ChkMute"      Grid.Row="2" Grid.Column="0" Style="{StaticResource EfSwitch}" Content="静音游戏" IsChecked="False"/>
                            <CheckBox x:Name="ChkKeepAlive" Grid.Row="2" Grid.Column="1" Style="{StaticResource EfSwitch}" Content="防AFK(Beta)" IsChecked="False"/>
                        </Grid>
                    </StackPanel>
                </Border>

                <!-- 03 // 多套配置 -->
                <Grid Margin="0,0,0,6">
                    <TextBlock Text="03 // PROFILES" Foreground="#FFE600" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                    <TextBlock x:Name="LblSec3Right" Text="左键套用 · 右键删除" Foreground="#6B7280" FontSize="10.5" HorizontalAlignment="Right"/>
                </Grid>

                <Border Background="#15181F" BorderBrush="#282C38" BorderThickness="1" Padding="10,9" Margin="0,0,0,11">
                    <StackPanel>
                        <WrapPanel x:Name="WrapProfiles" Margin="0,0,0,4"/>
                        <TextBlock x:Name="TxtProfileEmpty" Text="暂无已保存配置，调整好参数后在下方保存" Foreground="#5B6374" FontSize="11" Margin="2,0,0,7"/>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="7"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBox x:Name="TxtProfileName" Grid.Column="0" Background="#0E1014" Foreground="#F3F4F6" CaretBrush="#FFE600"
                                     BorderBrush="#2C313D" BorderThickness="1" Padding="7,5" FontSize="11.5" VerticalContentAlignment="Center"/>
                            <Button x:Name="BtnSaveProf" Grid.Column="2" Style="{StaticResource EfSubBtn}" Content="保存当前" Padding="12,5"/>
                        </Grid>
                    </StackPanel>
                </Border>

                <!-- 04 // 停靠矩阵 -->
                <Grid Margin="0,0,0,6">
                    <TextBlock Text="04 // DOCKING MATRIX" Foreground="#FFE600" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                    <TextBlock x:Name="LblSec4Right" Text="按住 Alt+左键 自由拖动并自动记忆位置" Foreground="#6B7280" FontSize="10.5" HorizontalAlignment="Right"/>
                </Grid>

                <Grid Margin="0,0,0,10">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="6"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="6"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="6"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="BtnTL" Grid.Column="0" Style="{StaticResource EfSubBtn}" Content="↖ 左上"/>
                    <Button x:Name="BtnTR" Grid.Column="2" Style="{StaticResource EfSubBtn}" Content="↗ 右上"/>
                    <Button x:Name="BtnBL" Grid.Column="4" Style="{StaticResource EfSubBtn}" Content="↙ 左下"/>
                    <Button x:Name="BtnBR" Grid.Column="6" Style="{StaticResource EfSubBtn}" Content="↘ 右下"/>
                </Grid>

                <!-- 05 // 游戏画质快照 -->
                <Grid Margin="0,0,0,6">
                    <TextBlock Text="05 // GAME GFX SNAPSHOT" Foreground="#FFE600" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                    <TextBlock x:Name="LblSec5Right" Text="需先关游戏 · 全量备份 video/分辨率键" Foreground="#6B7280" FontSize="10.5" HorizontalAlignment="Right"/>
                </Grid>

                <Border Background="#15181F" BorderBrush="#282C38" BorderThickness="1" Padding="10,9" Margin="0,0,0,10">
                    <StackPanel>
                        <Grid Margin="0,0,0,6">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="8"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <Button x:Name="BtnLoadPlay" Grid.Column="0" Style="{StaticResource EfSubBtn}" Content="⚡ 切回游玩画质"/>
                            <Button x:Name="BtnLoadPet"  Grid.Column="2" Style="{StaticResource EfSubBtn}" Content="⚡ 切到桌宠画质"/>
                        </Grid>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="8"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <Button x:Name="BtnSavePlay" Grid.Column="0" Style="{StaticResource EfIconBtn}" Height="24" Content="存为[游玩画质]" FontFamily="Microsoft YaHei UI" FontSize="10.5"/>
                            <Button x:Name="BtnSavePet"  Grid.Column="2" Style="{StaticResource EfIconBtn}" Height="24" Content="存为[桌宠画质]" FontFamily="Microsoft YaHei UI" FontSize="10.5"/>
                        </Grid>
                    </StackPanel>
                </Border>

                <!-- 底部操作栏 -->
                <Grid Margin="0,0,0,9">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="8"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="BtnRestore"  Grid.Column="0" Style="{StaticResource EfDangerBtn}" Content="RESET // 一键还原游戏窗口"/>
                    <Button x:Name="BtnHideTray" Grid.Column="2" Style="{StaticResource EfSubBtn}" Content="缩到托盘" Padding="14,7"/>
                </Grid>

                <!-- 页脚：版本号 + 手动检查更新 -->
                <Grid>
                    <TextBlock x:Name="TxtVersion" Text="BUILD v1.1.0 // MIT" Foreground="#4B5563" FontFamily="Consolas" FontSize="10" VerticalAlignment="Center"/>
                    <Button x:Name="BtnUpdate" Style="{StaticResource EfIconBtn}" Content="检查更新" HorizontalAlignment="Right" Height="22" Padding="8,0" FontFamily="Microsoft YaHei UI" FontSize="10.5"/>
                </Grid>
            </StackPanel>
        </Grid>
    </Border>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$win = [Windows.Markup.XamlReader]::Load($reader)

$TitleBar        = $win.FindName("TitleBar")
$BadgeAdmin      = $win.FindName("BadgeAdmin")
$TxtAdmin        = $win.FindName("TxtAdmin")
$TxtSubTitle     = $win.FindName("TxtSubTitle")
$BtnLang         = $win.FindName("BtnLang")
$BtnRefresh      = $win.FindName("BtnRefresh")
$BtnMin          = $win.FindName("BtnMin")
$BtnClose        = $win.FindName("BtnClose")
$StatusAccent    = $win.FindName("StatusAccent")
$TxtStatus       = $win.FindName("TxtStatus")
$TxtSize         = $win.FindName("TxtSize")
$LblSec1Right    = $win.FindName("LblSec1Right")
$BtnGolden       = $win.FindName("BtnGolden")
$BtnSym          = $win.FindName("BtnSym")
$BtnFull         = $win.FindName("BtnFull")
$LblSec2Right    = $win.FindName("LblSec2Right")
$LblLeft         = $win.FindName("LblLeft")
$SldLeft         = $win.FindName("SldLeft")
$ValLeft         = $win.FindName("ValLeft")
$LblRight        = $win.FindName("LblRight")
$SldRight        = $win.FindName("SldRight")
$ValRight        = $win.FindName("ValRight")
$LblCorner       = $win.FindName("LblCorner")
$SldCorner       = $win.FindName("SldCorner")
$ValCorner       = $win.FindName("ValCorner")
$LblOpacity      = $win.FindName("LblOpacity")
$SldOpacity      = $win.FindName("SldOpacity")
$ValOpacity      = $win.FindName("ValOpacity")
$ChkTop          = $win.FindName("ChkTop")
$ChkPass         = $win.FindName("ChkPass")
$ChkMute         = $win.FindName("ChkMute")
$ChkKeepAlive    = $win.FindName("ChkKeepAlive")
$LblSec3Right    = $win.FindName("LblSec3Right")
$WrapProfiles    = $win.FindName("WrapProfiles")
$TxtProfileEmpty = $win.FindName("TxtProfileEmpty")
$TxtProfileName  = $win.FindName("TxtProfileName")
$BtnSaveProf     = $win.FindName("BtnSaveProf")
$LblSec4Right    = $win.FindName("LblSec4Right")
$BtnTL           = $win.FindName("BtnTL")
$BtnTR           = $win.FindName("BtnTR")
$BtnBL           = $win.FindName("BtnBL")
$BtnBR           = $win.FindName("BtnBR")
$LblSec5Right    = $win.FindName("LblSec5Right")
$BtnLoadPlay     = $win.FindName("BtnLoadPlay")
$BtnLoadPet      = $win.FindName("BtnLoadPet")
$BtnSavePlay     = $win.FindName("BtnSavePlay")
$BtnSavePet      = $win.FindName("BtnSavePet")
$BtnRestore      = $win.FindName("BtnRestore")
$BtnHideTray     = $win.FindName("BtnHideTray")
$TxtVersion      = $win.FindName("TxtVersion")
$BtnUpdate       = $win.FindName("BtnUpdate")

$TxtVersion.Text = "BUILD v$AppVersion // MIT"

function New-Brush([string]$hex) {
    return (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex)
}

if (-not $isAdmin) {
    $BadgeAdmin.Background = New-Brush "#EF4444"
    $TxtAdmin.Text         = "USER"
    $TxtAdmin.Foreground   = New-Brush "#FFFFFF"
}

function Set-Status([string]$msg, [string]$barHex) {
    $TxtStatus.Text          = $msg
    $StatusAccent.Background = New-Brush $barHex
}

# ==================== 系统托盘与图标 ====================
$notifyIcon = New-Object System.Windows.Forms.NotifyIcon
$iconPath = Join-Path $AppDir "assets\endfield-pet.ico"
if (Test-Path $iconPath) {
    $notifyIcon.Icon = New-Object System.Drawing.Icon($iconPath)
    try { $win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.Uri($iconPath))) } catch {}
} elseif ($script:IsExe) {
    try {
        $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($procPath)
        $notifyIcon.Icon = $ico
        $win.Icon = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($ico.Handle, [System.Windows.Int32Rect]::Empty, [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    } catch { $notifyIcon.Icon = [System.Drawing.SystemIcons]::Application }
} else {
    $notifyIcon.Icon = [System.Drawing.SystemIcons]::Application
}
$notifyIcon.Text = "ENDFIELD PET v$AppVersion"
$notifyIcon.Visible = $true

$trayMenu  = New-Object System.Windows.Forms.ContextMenuStrip
$miShow    = $trayMenu.Items.Add("显示终末地终端面板")
$miGolden  = $trayMenu.Items.Add("黄金竖屏 (左25% / 右21%)")
$miPass    = $trayMenu.Items.Add("鼠标穿透（防误点）")
$miPass.CheckOnClick = $true
$miKeepAlive = $trayMenu.Items.Add("防 AFK 保活 (Beta · 闲置触发)")
$miKeepAlive.CheckOnClick = $true
$miMute    = $trayMenu.Items.Add("静音游戏（音量合成器）")
$miMute.CheckOnClick = $true
$miRestore = $trayMenu.Items.Add("一键还原游戏窗口")
$trayMenu.Items.Add("-") | Out-Null
$miExit    = $trayMenu.Items.Add("彻底退出工具")
$notifyIcon.ContextMenuStrip = $trayMenu

$script:syncingUI = $false
function Sync-Controls {
    $script:syncingUI = $true
    $SldLeft.Value     = [Math]::Min(65,  [Math]::Max(0,  $script:cfg.LeftPct))
    $SldRight.Value    = [Math]::Min(65,  [Math]::Max(0,  $script:cfg.RightPct))
    $SldCorner.Value   = [Math]::Min(44,  [Math]::Max(0,  $script:cfg.Corner))
    $SldOpacity.Value  = [Math]::Min(100, [Math]::Max(30, $script:cfg.Opacity))
    $ValLeft.Text      = "$($script:cfg.LeftPct)%"
    $ValRight.Text     = "$($script:cfg.RightPct)%"
    $ValCorner.Text    = "$($script:cfg.Corner)px"
    $ValOpacity.Text   = "$($script:cfg.Opacity)%"
    $ChkTop.IsChecked  = [bool]$script:cfg.TopMost
    $ChkPass.IsChecked      = [bool]$script:cfg.ClickThrough
    $miPass.Checked         = [bool]$script:cfg.ClickThrough
    $ChkKeepAlive.IsChecked = [bool]$script:cfg.KeepAlive
    $miKeepAlive.Checked    = [bool]$script:cfg.KeepAlive
    $script:syncingUI = $false
}

function Apply-Language {
    $BtnLang.Content          = T "LangBtn"
    $TxtSubTitle.Text         = T "SubTitle"
    $BtnRefresh.ToolTip       = T "TipRefresh"
    $BtnMin.ToolTip           = T "TipMin"
    $BtnClose.ToolTip         = T "TipClose"
    $LblSec1Right.Text        = T "Sec1Right"
    $BtnGolden.Content        = T "BtnGolden"
    $BtnSym.Content           = T "BtnSym"
    $BtnFull.Content          = T "BtnFull"
    $LblSec2Right.Text        = T "Sec2Right"
    $LblLeft.Text             = T "LblLeft"
    $LblRight.Text            = T "LblRight"
    $LblCorner.Text           = T "LblCorner"
    $LblOpacity.Text          = T "LblOpacity"
    $LblOpacity.ToolTip       = T "TipOpacity"
    $SldOpacity.ToolTip       = T "TipOpacity"
    $ChkTop.Content           = T "ChkTop"
    $ChkPass.Content          = T "ChkPass"
    $ChkPass.ToolTip          = T "TipPass"
    $ChkKeepAlive.Content     = T "ChkKeepAlive"
    $ChkKeepAlive.ToolTip     = T "TipKeepAlive"
    $ChkMute.Content          = T "ChkMute"
    $ChkMute.ToolTip          = T "TipMute"
    $LblSec3Right.Text        = T "Sec3Right"
    $TxtProfileEmpty.Text     = T "ProfileEmpty"
    $TxtProfileName.ToolTip   = T "ProfilePh"
    $BtnSaveProf.Content      = T "BtnSaveProf"
    $LblSec4Right.Text        = T "Sec4Right"
    $BtnTL.Content            = T "BtnTL"
    $BtnTR.Content            = T "BtnTR"
    $BtnBL.Content            = T "BtnBL"
    $BtnBR.Content            = T "BtnBR"
    $LblSec5Right.Text        = T "Sec5Right"
    $BtnSavePlay.Content      = T "BtnSavePlay"
    $BtnSavePet.Content       = T "BtnSavePet"
    Update-GfxButtons
    $BtnRestore.Content       = T "BtnRestore"
    $BtnHideTray.Content      = T "BtnHideTray"
    if (-not $script:latestReleaseUrl) { $BtnUpdate.Content = T "BtnCheckUpd" }
    $miShow.Text              = T "TrayShow"
    $miGolden.Text            = T "TrayGolden"
    $miPass.Text              = T "TrayPass"
    $miKeepAlive.Text         = T "TrayKeepAlive"
    $miMute.Text              = T "TrayMute"
    $miRestore.Text           = T "TrayRestore"
    $miExit.Text              = T "TrayExit"
}

function Apply-ExStyleEffects([IntPtr]$hwnd) {
    $exStyle = [EndfieldWinApi]::GetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_EXSTYLE).ToInt64()
    $needLayered = ($script:cfg.Opacity -lt 100) -or ([bool]$script:cfg.ClickThrough)

    if ($needLayered) {
        $exStyle = $exStyle -bor [EndfieldWinApi]::WS_EX_LAYERED
    } else {
        $exStyle = $exStyle -band (-bnot [EndfieldWinApi]::WS_EX_LAYERED)
    }

    if ([bool]$script:cfg.ClickThrough) {
        $exStyle = $exStyle -bor [EndfieldWinApi]::WS_EX_TRANSPARENT
    } else {
        $exStyle = $exStyle -band (-bnot [EndfieldWinApi]::WS_EX_TRANSPARENT)
    }

    [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_EXSTYLE, [IntPtr]$exStyle) | Out-Null
    if ($needLayered) {
        $alpha = [byte][Math]::Round(255 * ($script:cfg.Opacity / 100.0))
        [EndfieldWinApi]::SetLayeredWindowAttributes($hwnd, 0, $alpha, [EndfieldWinApi]::LWA_ALPHA) | Out-Null
    }
}

function Apply-PetCrop([bool]$reposition = $true) {
    $hwnd = Get-TargetWindow
    if ($hwnd -eq [IntPtr]::Zero) {
        Set-Status (T "StOffline") "#EF4444"
        return
    }

    $lPct = [int]$script:cfg.LeftPct
    $rPct = [int]$script:cfg.RightPct
    $rad  = [int]$script:cfg.Corner
    if (($lPct + $rPct) -ge 80) {
        Set-Status (T "StCropErr") "#EF4444"
        return
    }

    Save-OriginalState $hwnd
    [EndfieldWinApi]::ShowWindow($hwnd, [EndfieldWinApi]::SW_RESTORE) | Out-Null

    $oldStyle = [EndfieldWinApi]::GetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE).ToInt64()
    $mask = [EndfieldWinApi]::WS_CAPTION -bor [EndfieldWinApi]::WS_THICKFRAME -bor [EndfieldWinApi]::WS_MINIMIZEBOX -bor [EndfieldWinApi]::WS_MAXIMIZEBOX -bor [EndfieldWinApi]::WS_SYSMENU -bor [EndfieldWinApi]::WS_BORDER
    $newStyle = $oldStyle -band (-bnot $mask)
    [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE, [IntPtr]$newStyle) | Out-Null

    Apply-ExStyleEffects $hwnd

    $rect = New-Object EndfieldWinApi+RECT
    [EndfieldWinApi]::GetWindowRect($hwnd, [ref]$rect) | Out-Null
    $winW = $rect.Right - $rect.Left
    $winH = $rect.Bottom - $rect.Top

    $render = Get-RenderSize $hwnd $winW $winH
    $renW = $render.W
    $renH = $render.H

    $cropLeft   = [int][Math]::Round($renW * ($lPct / 100.0))
    $cropRight  = [int][Math]::Round($renW * (1.0 - ($rPct / 100.0)))
    $cropTop    = 0
    $cropBottom = $renH
    $visW = $cropRight - $cropLeft
    $visH = $cropBottom - $cropTop

    $script:lastCropLeft   = $cropLeft
    $script:lastCropTop    = $cropTop
    $script:lastVisCenterX = [int]($cropLeft + $visW / 2)
    $script:lastVisCenterY = [int]($cropTop  + $visH / 2)

    $zOrder = if ($script:cfg.TopMost) { [EndfieldWinApi]::HWND_TOPMOST } else { [EndfieldWinApi]::HWND_NOTOPMOST }

    if ($reposition) {
        $workArea = New-Object EndfieldWinApi+RECT
        [EndfieldWinApi]::SystemParametersInfo([EndfieldWinApi]::SPI_GETWORKAREA, 0, [ref]$workArea, 0) | Out-Null
        $margin = 16
        $useCustom = ($script:cfg.Dock -eq -1 -and $null -ne $script:cfg.CustomX -and $null -ne $script:cfg.CustomY)
        if ($useCustom) {
            $vs = [System.Windows.Forms.SystemInformation]::VirtualScreen
            $cx = [int]$script:cfg.CustomX
            $cy = [int]$script:cfg.CustomY
            if ($cx -lt ($vs.Left - $visW + 40) -or $cx -gt ($vs.Right - 40) -or $cy -lt ($vs.Top - 20) -or $cy -gt ($vs.Bottom - 40)) {
                $useCustom = $false
                $script:cfg.Dock = 0
            } else {
                $x = $cx - $cropLeft
                $y = $cy - $cropTop
            }
        }
        if (-not $useCustom) {
            switch ($script:cfg.Dock) {
                1 { $x = $workArea.Right - $margin - $cropRight; $y = $workArea.Top + $margin - $cropTop }
                2 { $x = $workArea.Left + $margin - $cropLeft;   $y = $workArea.Top + $margin - $cropTop }
                3 { $x = $workArea.Left + $margin - $cropLeft;   $y = $workArea.Bottom - $margin - $cropBottom }
                default { $x = $workArea.Right - $margin - $cropRight; $y = $workArea.Bottom - $margin - $cropBottom }
            }
        }
        $ok = [EndfieldWinApi]::SetWindowPos($hwnd, $zOrder, $x, $y, $winW, $winH, [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW -bor [EndfieldWinApi]::SWP_NOACTIVATE)
    } else {
        $ok = [EndfieldWinApi]::SetWindowPos($hwnd, $zOrder, 0, 0, 0, 0, [EndfieldWinApi]::SWP_NOMOVE -bor [EndfieldWinApi]::SWP_NOSIZE -bor [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW -bor [EndfieldWinApi]::SWP_NOACTIVATE)
    }

    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if (-not $ok -and $err -eq 5) {
        Set-Status (T "StDenied") "#EF4444"
        return
    }

    $rgn = [EndfieldWinApi]::CreateRoundRectRgn($cropLeft, $cropTop, $cropRight, $cropBottom, $rad, $rad)
    [EndfieldWinApi]::SetWindowRgn($hwnd, $rgn, $true) | Out-Null
    [EndfieldWinApi]::StartAltDrag($hwnd)
    Save-Config

    $TxtSize.Text = "NATIVE ${renW}x${renH} >> ACTIVE ${visW}x${visH} [L:${lPct}% R:${rPct}% A:$($script:cfg.Opacity)%]"
    Set-Status (T "StActive") "#4ADE80"
}

function Restore-Window {
    $hwnd = Get-TargetWindow
    if ($hwnd -eq [IntPtr]::Zero) {
        Set-Status (T "StOffline") "#EF4444"
        return
    }

    [EndfieldWinApi]::StopAltDrag()
    [EndfieldWinApi]::SetWindowRgn($hwnd, [IntPtr]::Zero, $true) | Out-Null

    $script:cfg.ClickThrough = $false
    $script:cfg.Opacity      = 100
    Sync-Controls

    if (-not (Test-Path $stateFile)) {
        $oldStyle = [EndfieldWinApi]::GetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE).ToInt64()
        $newStyle = $oldStyle -bor [EndfieldWinApi]::WS_CAPTION -bor [EndfieldWinApi]::WS_SYSMENU -bor [EndfieldWinApi]::WS_MINIMIZEBOX -bor [EndfieldWinApi]::WS_THICKFRAME
        [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE, [IntPtr]$newStyle) | Out-Null
        $oldEx = [EndfieldWinApi]::GetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_EXSTYLE).ToInt64()
        $newEx = $oldEx -band (-bnot ([EndfieldWinApi]::WS_EX_LAYERED -bor [EndfieldWinApi]::WS_EX_TRANSPARENT))
        [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_EXSTYLE, [IntPtr]$newEx) | Out-Null
        [EndfieldWinApi]::SetWindowPos($hwnd, [EndfieldWinApi]::HWND_NOTOPMOST, 200, 150, 0, 0, [EndfieldWinApi]::SWP_NOSIZE -bor [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW) | Out-Null
        Set-Status (T "StReset") "#FFE600"
        return
    }

    $state = Get-Content -Path $stateFile -Raw | ConvertFrom-Json
    [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE, [IntPtr]([int64]$state.Style)) | Out-Null
    [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_EXSTYLE, [IntPtr]([int64]$state.ExStyle)) | Out-Null
    $ok = [EndfieldWinApi]::SetWindowPos($hwnd, [EndfieldWinApi]::HWND_NOTOPMOST, [int]$state.Left, [int]$state.Top, [int]$state.Width, [int]$state.Height, [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if (-not $ok -and $err -eq 5) {
        Set-Status (T "StDenied") "#EF4444"
        return
    }
    Remove-Item $stateFile -Force -ErrorAction SilentlyContinue
    $TxtSize.Text = "RESTORED // $($state.ClientWidth)x$($state.ClientHeight)"
    Set-Status (T "StReset") "#FFE600"
}

function Refresh-Detection {
    $hwnd = Get-TargetWindow
    if ($hwnd -eq [IntPtr]::Zero) {
        Set-Status (T "StOffline") "#FFE600"
        $TxtSize.Text = T "StWait"
    } else {
        [EndfieldWinApi]::StartAltDrag($hwnd)
        $r = New-Object EndfieldWinApi+RECT
        [EndfieldWinApi]::GetWindowRect($hwnd, [ref]$r) | Out-Null
        $ren = Get-RenderSize $hwnd ($r.Right - $r.Left) ($r.Bottom - $r.Top)
        Set-Status (T "StLinked") "#4ADE80"
        $TxtSize.Text = "RENDER_CLIENT // $($ren.W)x$($ren.H) [READY]"
        $pidVal = [EndfieldWinApi]::GetWindowPid($hwnd)
        if ($pidVal -gt 0) {
            $m = [EndfieldAudio]::GetProcessMute($pidVal)
            $script:syncingUI = $true
            $ChkMute.IsChecked = $m
            $miMute.Checked    = $m
            $script:syncingUI = $false
        }
    }
}

# ==================== 游戏画质注册表全量快照 ====================
function Get-EndfieldRegSubPath {
    foreach ($sub in @("Software\Hypergryph\Endfield", "Software\Gryphline\Endfield")) {
        $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub)
        if ($k) { $k.Close(); return $sub }
    }
    return $null
}

function Get-GfxSnapPath([string]$slot) {
    return (Join-Path $cfgDir "gfx_$slot.json")
}

function Get-GfxSummary([string]$slot) {
    $path = Get-GfxSnapPath $slot
    if (-not (Test-Path $path)) { return (T "GfxNotSaved") }
    try {
        $d = Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($d.Summary) { return $d.Summary }
    } catch {}
    return "OK"
}

function Update-GfxButtons {
    $sPlay = Get-GfxSummary "play"
    $sPet  = Get-GfxSummary "pet"
    $BtnLoadPlay.Content = "$(T 'BtnLoadPlay') [$sPlay]"
    $BtnLoadPet.Content  = "$(T 'BtnLoadPet') [$sPet]"
}

function Save-GfxSnapshot([string]$slot, [string]$labelKey) {
    if ((Get-Process -Name "Endfield" -ErrorAction SilentlyContinue) -or (Get-TargetWindow) -ne [IntPtr]::Zero) {
        Set-Status (T "GfxNeedClose") "#FACC15"
        return
    }
    $sub = Get-EndfieldRegSubPath
    if (-not $sub) { Set-Status (T "GfxNoReg") "#EF4444"; return }

    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub)
    $entries = @()
    $rw = $null; $rh = $null; $fs = $null
    try {
        foreach ($name in ($k.GetValueNames() | Where-Object { $_ -match '^(Screenmanager|video_)' } | Sort-Object)) {
            $kind = $k.GetValueKind($name).ToString()
            $val  = $k.GetValue($name)
            if ($val -is [byte[]]) {
                $val = [Convert]::ToBase64String($val)
                $kind = "BinaryBase64"
            }
            $entries += [PSCustomObject]@{ Name = $name; Kind = $kind; Value = $val }
            if ($name -like 'video_resolution_width_h*')  { $rw = $val }
            if ($name -like 'video_resolution_height_h*') { $rh = $val }
            if ($name -like 'video_full_screen_h*')       { $fs = $val }
        }
    } finally { $k.Close() }

    $summary = if ($rw -and $rh) { "${rw}x${rh}" } else { "$($entries.Count)项" }
    if (-not (Test-Path $cfgDir)) { New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null }
    [PSCustomObject]@{
        RegSubPath = $sub
        SavedAt    = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        Summary    = $summary
        Entries    = $entries
    } | ConvertTo-Json -Depth 4 | Set-Content -Path (Get-GfxSnapPath $slot) -Encoding UTF8

    Update-GfxButtons
    Set-Status ((T "GfxSaved") -f (T $labelKey), $entries.Count, $summary) "#4ADE80"
}

function Load-GfxSnapshot([string]$slot, [string]$labelKey) {
    if ((Get-Process -Name "Endfield" -ErrorAction SilentlyContinue) -or (Get-TargetWindow) -ne [IntPtr]::Zero) {
        Set-Status (T "GfxNeedClose") "#FACC15"
        return
    }
    $path = Get-GfxSnapPath $slot
    if (-not (Test-Path $path)) {
        Set-Status ((T "GfxNoSnap") -f (T $labelKey)) "#FACC15"
        return
    }
    $snap = Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json
    $sub  = if ($snap.RegSubPath) { $snap.RegSubPath } else { Get-EndfieldRegSubPath }
    if (-not $sub) { Set-Status (T "GfxNoReg") "#EF4444"; return }

    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub, $true)
    if (-not $k) { Set-Status (T "GfxNoReg") "#EF4444"; return }
    $count = 0
    try {
        foreach ($e in $snap.Entries) {
            if ($e.Kind -eq "BinaryBase64") {
                $bytes = [Convert]::FromBase64String([string]$e.Value)
                $k.SetValue($e.Name, $bytes, [Microsoft.Win32.RegistryValueKind]::Binary)
            } elseif ($e.Kind -eq "DWord") {
                $k.SetValue($e.Name, [int]$e.Value, [Microsoft.Win32.RegistryValueKind]::DWord)
            } elseif ($e.Kind -eq "QWord") {
                $k.SetValue($e.Name, [int64]$e.Value, [Microsoft.Win32.RegistryValueKind]::QWord)
            } else {
                $k.SetValue($e.Name, [string]$e.Value, [Microsoft.Win32.RegistryValueKind]::String)
            }
            $count++
        }
    } finally { $k.Close() }

    Set-Status ((T "GfxLoaded") -f (T $labelKey), $count, $snap.Summary) "#4ADE80"
}

# ==================== 多套配置渲染 ====================
function Render-Profiles {
    $WrapProfiles.Children.Clear()
    $profs = @($script:cfg.Profiles)
    $TxtProfileEmpty.Visibility = if ($profs.Count -eq 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $tagStyle = $win.FindResource("EfTagBtn")

    foreach ($p in $profs) {
        $btn = New-Object System.Windows.Controls.Button
        $btn.Style   = $tagStyle
        $btn.Content = $p.Name
        $btn.Tag     = $p.Name
        $btn.ToolTip = "L:$($p.LeftPct)% R:$($p.RightPct)% Rad:$($p.Corner)px A:$($p.Opacity)%"

        $btn.Add_Click({
            param($s, $e)
            $targetName = $s.Tag
            $found = $script:cfg.Profiles | Where-Object { $_.Name -eq $targetName } | Select-Object -First 1
            if ($found) {
                $script:cfg.LeftPct      = [int]$found.LeftPct
                $script:cfg.RightPct     = [int]$found.RightPct
                $script:cfg.Corner       = [int]$found.Corner
                $script:cfg.Opacity      = if ($null -ne $found.Opacity) { [int]$found.Opacity } else { 100 }
                $script:cfg.ClickThrough = [bool]$found.ClickThrough
                $script:cfg.TopMost      = if ($null -ne $found.TopMost) { [bool]$found.TopMost } else { $true }
                $script:cfg.Dock         = if ($null -ne $found.Dock) { [int]$found.Dock } else { 0 }
                $script:cfg.CustomX      = $found.CustomX
                $script:cfg.CustomY      = $found.CustomY
                Sync-Controls
                Apply-PetCrop $true
                Set-Status ((T "ProfApplied") -f $found.Name) "#4ADE80"
            }
        })

        $btn.Add_MouseRightButtonUp({
            param($s, $e)
            $targetName = $s.Tag
            $res = [System.Windows.MessageBox]::Show(((T "ProfDelMsg") -f $targetName), (T "ProfDelTitle"), "YesNo", "Question")
            if ($res -eq "Yes") {
                $script:cfg.Profiles = @($script:cfg.Profiles | Where-Object { $_.Name -ne $targetName })
                Save-Config
                Render-Profiles
            }
        })

        $WrapProfiles.Children.Add($btn) | Out-Null
    }
}

# ==================== 手动检查更新（异步不卡界面） ====================
$script:updSync = [hashtable]::Synchronized(@{ Done = $false; Err = $false; Tag = ""; Url = "" })

function Start-UpdateCheck {
    if ($script:latestReleaseUrl) {
        Start-Process $script:latestReleaseUrl
        return
    }
    $BtnUpdate.IsEnabled = $false
    $BtnUpdate.Content   = T "CheckingUpd"
    $script:updSync.Done = $false
    $script:updSync.Err  = $false
    $script:updSync.Tag  = ""
    $script:updSync.Url  = ""

    $ps = [PowerShell]::Create()
    $ps.AddScript({
        param($sync, $slug)
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $headers = @{ "User-Agent" = "EndfieldDesktopPet" }
            $resp = Invoke-RestMethod -Uri "https://api.github.com/repos/$slug/releases/latest" -Headers $headers -TimeoutSec 8
            $sync.Tag = ($resp.tag_name -replace '^v', '').Trim()
            $sync.Url = $resp.html_url
        } catch {
            $sync.Err = $true
        } finally {
            $sync.Done = $true
        }
    }).AddArgument($script:updSync).AddArgument($RepoSlug) | Out-Null
    $script:updHandle = $ps.BeginInvoke()
    $script:updPs     = $ps
}

function Hide-ToTray {
    $win.Hide()
}

# ==================== 事件绑定 ====================
$TitleBar.Add_MouseLeftButtonDown({ $win.DragMove() })
$BtnRefresh.Add_Click({ Refresh-Detection })
$BtnMin.Add_Click({ $win.WindowState = [System.Windows.WindowState]::Minimized })
$BtnClose.Add_Click({ $win.Close() })
$BtnHideTray.Add_Click({ Hide-ToTray })
$BtnUpdate.Add_Click({ Start-UpdateCheck })

$BtnLang.Add_Click({
    $script:cfg.Lang = if ($script:cfg.Lang -eq "zh") { "en" } else { "zh" }
    Save-Config
    Apply-Language
    Refresh-Detection
})

$BtnGolden.Add_Click({
    $script:cfg.LeftPct = 25; $script:cfg.RightPct = 21; $script:cfg.Corner = 24
    Sync-Controls; Apply-PetCrop $true
})

$BtnSym.Add_Click({
    $script:cfg.LeftPct = 22; $script:cfg.RightPct = 22; $script:cfg.Corner = 24
    Sync-Controls; Apply-PetCrop $true
})

$BtnFull.Add_Click({
    $script:cfg.LeftPct = 0; $script:cfg.RightPct = 0; $script:cfg.Corner = 0
    Sync-Controls; Apply-PetCrop $true
})

$SldLeft.Add_ValueChanged({
    if ($script:syncingUI) { return }
    $script:cfg.LeftPct = [int]$SldLeft.Value
    $ValLeft.Text = "$($script:cfg.LeftPct)%"
    Apply-PetCrop $false
})

$SldRight.Add_ValueChanged({
    if ($script:syncingUI) { return }
    $script:cfg.RightPct = [int]$SldRight.Value
    $ValRight.Text = "$($script:cfg.RightPct)%"
    Apply-PetCrop $false
})

$SldCorner.Add_ValueChanged({
    if ($script:syncingUI) { return }
    $script:cfg.Corner = [int]$SldCorner.Value
    $ValCorner.Text = "$($script:cfg.Corner)px"
    Apply-PetCrop $false
})

$SldOpacity.Add_ValueChanged({
    if ($script:syncingUI) { return }
    $script:cfg.Opacity = [int]$SldOpacity.Value
    $ValOpacity.Text = "$($script:cfg.Opacity)%"
    Apply-PetCrop $false
})

$ChkTop.Add_Checked({
    if ($script:syncingUI) { return }
    $script:cfg.TopMost = $true; Apply-PetCrop $false
})
$ChkTop.Add_Unchecked({
    if ($script:syncingUI) { return }
    $script:cfg.TopMost = $false; Apply-PetCrop $false
})

$ChkPass.Add_Checked({
    if ($script:syncingUI) { return }
    $script:cfg.ClickThrough = $true; $miPass.Checked = $true; Apply-PetCrop $false
})
$ChkPass.Add_Unchecked({
    if ($script:syncingUI) { return }
    $script:cfg.ClickThrough = $false; $miPass.Checked = $false; Apply-PetCrop $false
})

$script:lastKeepAliveAt = [DateTime]::UtcNow

function Set-KeepAliveState([bool]$enabled) {
    $script:cfg.KeepAlive = $enabled
    $miKeepAlive.Checked  = $enabled
    Save-Config
    if ($enabled) {
        $script:lastKeepAliveAt = [DateTime]::UtcNow
        $h = Get-TargetWindow
        if ($h -ne [IntPtr]::Zero) { [EndfieldWinApi]::SendKeepAlivePulse($h, $script:lastVisCenterX, $script:lastVisCenterY) }
        Set-Status (T "StKeepAliveOn") "#4ADE80"
    } else {
        Set-Status (T "StKeepAliveOff") "#FFE600"
    }
}

$ChkKeepAlive.Add_Checked({
    if ($script:syncingUI) { return }
    Set-KeepAliveState $true
})
$ChkKeepAlive.Add_Unchecked({
    if ($script:syncingUI) { return }
    Set-KeepAliveState $false
})

function Set-GameMuteState([bool]$mute) {
    $h = Get-TargetWindow
    $pidVal = if ($h -ne [IntPtr]::Zero) { [EndfieldWinApi]::GetWindowPid($h) } else { 0 }
    if ($pidVal -eq 0) {
        $p = Get-Process -Name "Endfield" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($p) { $pidVal = [uint32]$p.Id }
    }
    if ($pidVal -eq 0) {
        Set-Status (T "StOffline") "#EF4444"
        return
    }
    $ok = [EndfieldAudio]::SetProcessMute($pidVal, $mute)
    $script:syncingUI = $true
    $ChkMute.IsChecked = $mute
    $miMute.Checked    = $mute
    $script:syncingUI = $false
    if ($ok) {
        Set-Status (if ($mute) { T "StMuteOn" } else { T "StMuteOff" }) (if ($mute) { "#FFE600" } else { "#4ADE80" })
    } else {
        Set-Status (T "StMuteNoAudio") "#FACC15"
    }
}

$ChkMute.Add_Checked({
    if ($script:syncingUI) { return }
    Set-GameMuteState $true
})
$ChkMute.Add_Unchecked({
    if ($script:syncingUI) { return }
    Set-GameMuteState $false
})

$BtnSaveProf.Add_Click({
    $name = $TxtProfileName.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($name)) {
        $name = "$(T 'ProfDefault') #$($script:cfg.Profiles.Count + 1)"
    }
    $item = [PSCustomObject]@{
        Name         = $name
        LeftPct      = $script:cfg.LeftPct
        RightPct     = $script:cfg.RightPct
        Corner       = $script:cfg.Corner
        Opacity      = $script:cfg.Opacity
        ClickThrough = $script:cfg.ClickThrough
        TopMost      = $script:cfg.TopMost
        Dock         = $script:cfg.Dock
        CustomX      = $script:cfg.CustomX
        CustomY      = $script:cfg.CustomY
    }
    $others = @($script:cfg.Profiles | Where-Object { $_.Name -ne $name })
    $script:cfg.Profiles = @($others + $item)
    Save-Config
    Render-Profiles
    $TxtProfileName.Text = ""
    Set-Status ((T "ProfSaved") -f $name) "#4ADE80"
})

$BtnTL.Add_Click({ $script:cfg.Dock = 2; $script:cfg.CustomX = $null; $script:cfg.CustomY = $null; Apply-PetCrop $true })
$BtnTR.Add_Click({ $script:cfg.Dock = 1; $script:cfg.CustomX = $null; $script:cfg.CustomY = $null; Apply-PetCrop $true })
$BtnBL.Add_Click({ $script:cfg.Dock = 3; $script:cfg.CustomX = $null; $script:cfg.CustomY = $null; Apply-PetCrop $true })
$BtnBR.Add_Click({ $script:cfg.Dock = 0; $script:cfg.CustomX = $null; $script:cfg.CustomY = $null; Apply-PetCrop $true })
$BtnSavePlay.Add_Click({ Save-GfxSnapshot "play" "GfxPlayName" })
$BtnSavePet.Add_Click({  Save-GfxSnapshot "pet"  "GfxPetName" })
$BtnLoadPlay.Add_Click({ Load-GfxSnapshot "play" "GfxPlayName" })
$BtnLoadPet.Add_Click({  Load-GfxSnapshot "pet"  "GfxPetName" })
$BtnRestore.Add_Click({ Restore-Window })

$notifyIcon.Add_DoubleClick({ $win.Show(); $win.WindowState = [System.Windows.WindowState]::Normal; $win.Activate() | Out-Null })
$miShow.Add_Click({ $win.Show(); $win.WindowState = [System.Windows.WindowState]::Normal; $win.Activate() | Out-Null })
$miGolden.Add_Click({
    $script:cfg.LeftPct = 25; $script:cfg.RightPct = 21; $script:cfg.Corner = 24
    Sync-Controls; Apply-PetCrop $true
})
$miPass.Add_Click({
    $script:cfg.ClickThrough = [bool]$miPass.Checked
    Sync-Controls
    Apply-PetCrop $false
})
$miKeepAlive.Add_Click({
    $enabled = [bool]$miKeepAlive.Checked
    $script:syncingUI = $true
    $ChkKeepAlive.IsChecked = $enabled
    $script:syncingUI = $false
    Set-KeepAliveState $enabled
})
$miMute.Add_Click({
    Set-GameMuteState ([bool]$miMute.Checked)
})
$miRestore.Add_Click({ Restore-Window })
$miExit.Add_Click({ $win.Close() })

$win.Add_Closing({
    [EndfieldWinApi]::StopAltDrag()
    $notifyIcon.Visible = $false
    $notifyIcon.Dispose()
    if ($script:wpfApp) { $script:wpfApp.Shutdown() }
})

# 主循环定时器：1) 唤醒信号  2) 拖动结束坐标保存  3) 异步更新检查完成回调
$mainTimer = New-Object System.Windows.Threading.DispatcherTimer
$mainTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$mainTimer.Add_Tick({
    if ($script:WakeEvent -and $script:WakeEvent.WaitOne(0)) {
        $win.Show()
        $win.WindowState = 'Normal'
        $win.Topmost = $true; $win.Activate() | Out-Null; $win.Topmost = $false
    }

    $dx = 0; $dy = 0
    if ([EndfieldWinApi]::ConsumeDragEnd([ref]$dx, [ref]$dy)) {
        $script:cfg.Dock    = -1
        $script:cfg.CustomX = $dx + $script:lastCropLeft
        $script:cfg.CustomY = $dy + $script:lastCropTop
        Save-Config
        Set-Status (T "StDragSaved") "#4ADE80"
    }

    if ($script:cfg.KeepAlive -and (([DateTime]::UtcNow - $script:lastKeepAliveAt).TotalSeconds -ge 2700) -and ([EndfieldWinApi]::GetIdleSeconds() -ge 30)) {
        $script:lastKeepAliveAt = [DateTime]::UtcNow
        $kh = Get-TargetWindow
        if ($kh -ne [IntPtr]::Zero) { [EndfieldWinApi]::SendKeepAlivePulse($kh, $script:lastVisCenterX, $script:lastVisCenterY) }
    }

    if ($script:updSync.Done) {
        $script:updSync.Done = $false
        if ($script:updPs) { try { $script:updPs.EndInvoke($script:updHandle); $script:updPs.Dispose() } catch {}; $script:updPs = $null }
        $BtnUpdate.IsEnabled = $true
        if ($script:updSync.Err -or [string]::IsNullOrWhiteSpace($script:updSync.Tag)) {
            $BtnUpdate.Content = T "BtnCheckUpd"
            Set-Status (T "UpdFail") "#F87171"
        } else {
            try {
                $curVer = [Version]$AppVersion
                $newVer = [Version]$script:updSync.Tag
                if ($newVer -gt $curVer) {
                    $script:latestReleaseUrl = $script:updSync.Url
                    $BtnUpdate.Content    = (T "BtnDownload") -f $script:updSync.Tag
                    $BtnUpdate.Background = New-Brush "#FFE600"
                    $BtnUpdate.Foreground = New-Brush "#0E1014"
                    Set-Status ((T "UpdFound") -f $script:updSync.Tag) "#FFE600"
                } else {
                    $BtnUpdate.Content = T "BtnCheckUpd"
                    Set-Status (T "UpdLatest") "#4ADE80"
                }
            } catch {
                $BtnUpdate.Content = T "BtnCheckUpd"
                Set-Status (T "UpdLatest") "#4ADE80"
            }
        }
    }
})
$mainTimer.Start()

Sync-Controls
Apply-Language
Render-Profiles
$win.Add_Loaded({ Refresh-Detection })

$script:wpfApp = [System.Windows.Application]::Current
if (-not $script:wpfApp) {
    $script:wpfApp = New-Object System.Windows.Application
}
$script:wpfApp.ShutdownMode = [System.Windows.ShutdownMode]::OnExplicitShutdown

try {
    $win.Show()
    $script:wpfApp.Run() | Out-Null
} finally {
    $mainTimer.Stop()
    if ($script:WakeEvent) { $script:WakeEvent.Dispose() }
    if ($script:AppMutex)  { try { $script:AppMutex.ReleaseMutex() } catch {}; $script:AppMutex.Dispose() }
}
