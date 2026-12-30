<#
.SYNOPSIS
    Endfield Desktop Pet (终末地无损竖屏桌宠)
.DESCRIPTION
    纯 Windows 原生零依赖工具：不注入进程、不修改游戏文件、不强改游戏渲染分辨率（零黑屏）。
    通过 Win32 SetWindowRgn 透明裁剪无边框窗口，将《明日方舟：终末地》变成可自由拖动的圆角竖屏桌面挂件。
.NOTES
    GitHub: https://github.com/Pinsolution/endfield-desktop-pet
    License: MIT
#>

param(
    [switch]$NoElevate
)

# 1. 自动请求管理员权限（因游戏进程通常以管理员权限运行，普通权限无法修改其窗口样式）
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -and -not $NoElevate) {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "powershell.exe"
        $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
        $psi.Verb = "runas"
        [System.Diagnostics.Process]::Start($psi) | Out-Null
        exit
    } catch {
        # 用户取消 UAC 时降级以普通权限启动并提示
    }
}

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
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT lpPoint);

    [StructLayout(LayoutKind.Sequential)] public struct RECT  { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }

    public const int  GWL_STYLE      = -16;
    public const int  GWL_EXSTYLE    = -20;
    public const long WS_CAPTION     = 0x00C00000L;
    public const long WS_THICKFRAME  = 0x00040000L;
    public const long WS_MINIMIZEBOX = 0x00020000L;
    public const long WS_MAXIMIZEBOX = 0x00010000L;
    public const long WS_SYSMENU     = 0x00080000L;
    public const long WS_BORDER      = 0x00800000L;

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

    // 后台 Alt+左键 拖动（纯只读键鼠状态查询，无全局钩子、无进程注入）
    private static volatile bool _dragRunning = false;
    private static IntPtr _dragHwnd = IntPtr.Zero;
    private static Thread _dragThread = null;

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
                    } else {
                        dragging = false;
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
"@

# 开启 Per-Monitor V2 DPI 感知（确保 2K/4K 缩放下像素裁剪与右下角停靠 100% 精准）
[EndfieldWinApi]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
[System.Windows.Forms.Application]::EnableVisualStyles()

$isAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$stateFile = Join-Path $env:TEMP "endfield_pet_state.json"
$cfgDir    = Join-Path $env:LOCALAPPDATA "EndfieldDesktopPet"
$cfgFile   = Join-Path $cfgDir "config.json"

# 默认配置（主打黄金竖屏：左25% / 右21%）
$script:cfg = @{
    LeftPct  = 25
    RightPct = 21
    Corner   = 24
    TopMost  = $true
    Dock     = 0 # 0=右下, 1=右上, 2=左上, 3=左下
}

if (Test-Path $cfgFile) {
    try {
        $loaded = Get-Content -Path $cfgFile -Raw | ConvertFrom-Json
        if ($null -ne $loaded.LeftPct)  { $script:cfg.LeftPct  = [int]$loaded.LeftPct }
        if ($null -ne $loaded.RightPct) { $script:cfg.RightPct = [int]$loaded.RightPct }
        if ($null -ne $loaded.Corner)   { $script:cfg.Corner   = [int]$loaded.Corner }
        if ($null -ne $loaded.TopMost)  { $script:cfg.TopMost  = [bool]$loaded.TopMost }
        if ($null -ne $loaded.Dock)     { $script:cfg.Dock     = [int]$loaded.Dock }
    } catch {}
}

function Save-Config {
    try {
        if (-not (Test-Path $cfgDir)) { New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null }
        $script:cfg | ConvertTo-Json | Set-Content -Path $cfgFile -Encoding UTF8
    } catch {}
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

# 应用裁剪（reposition=$true 时自动停靠到选定角落，滑动微调时保持当前拖动位置不乱跳）
function Apply-PetCrop([bool]$reposition = $true) {
    $hwnd = Get-TargetWindow
    if ($hwnd -eq [IntPtr]::Zero) {
        Set-Status "未检测到正在运行的 Endfield 窗口，请先打开游戏并切到窗口模式。" ([System.Drawing.Color]::FromArgb(248, 113, 113))
        return
    }

    $lPct = [int]$script:cfg.LeftPct
    $rPct = [int]$script:cfg.RightPct
    $rad  = [int]$script:cfg.Corner
    if (($lPct + $rPct) -ge 80) {
        Set-Status "左右裁剪比例之和不能超过 80%。" ([System.Drawing.Color]::FromArgb(248, 113, 113))
        return
    }

    Save-OriginalState $hwnd
    [EndfieldWinApi]::ShowWindow($hwnd, [EndfieldWinApi]::SW_RESTORE) | Out-Null

    # 1. 去标题栏与边框（绝不改窗口宽高，确保零黑屏）
    $oldStyle = [EndfieldWinApi]::GetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE).ToInt64()
    $mask = [EndfieldWinApi]::WS_CAPTION -bor [EndfieldWinApi]::WS_THICKFRAME -bor [EndfieldWinApi]::WS_MINIMIZEBOX -bor [EndfieldWinApi]::WS_MAXIMIZEBOX -bor [EndfieldWinApi]::WS_SYSMENU -bor [EndfieldWinApi]::WS_BORDER
    $newStyle = $oldStyle -band (-bnot $mask)
    [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE, [IntPtr]$newStyle) | Out-Null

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

    $zOrder = if ($script:cfg.TopMost) { [EndfieldWinApi]::HWND_TOPMOST } else { [EndfieldWinApi]::HWND_NOTOPMOST }

    if ($reposition) {
        $workArea = New-Object EndfieldWinApi+RECT
        [EndfieldWinApi]::SystemParametersInfo([EndfieldWinApi]::SPI_GETWORKAREA, 0, [ref]$workArea, 0) | Out-Null
        $margin = 16
        switch ($script:cfg.Dock) {
            0 { $x = $workArea.Right - $margin - $cropRight; $y = $workArea.Bottom - $margin - $cropBottom }
            1 { $x = $workArea.Right - $margin - $cropRight; $y = $workArea.Top + $margin - $cropTop }
            2 { $x = $workArea.Left + $margin - $cropLeft;   $y = $workArea.Top + $margin - $cropTop }
            3 { $x = $workArea.Left + $margin - $cropLeft;   $y = $workArea.Bottom - $margin - $cropBottom }
        }
        $ok = [EndfieldWinApi]::SetWindowPos($hwnd, $zOrder, $x, $y, $winW, $winH, [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW -bor [EndfieldWinApi]::SWP_NOACTIVATE)
    } else {
        $ok = [EndfieldWinApi]::SetWindowPos($hwnd, $zOrder, 0, 0, 0, 0, [EndfieldWinApi]::SWP_NOMOVE -bor [EndfieldWinApi]::SWP_NOSIZE -bor [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW -bor [EndfieldWinApi]::SWP_NOACTIVATE)
    }

    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if (-not $ok -and $err -eq 5) {
        Set-Status "权限不足：请以管理员身份运行本工具！" ([System.Drawing.Color]::FromArgb(248, 113, 113))
        return
    }

    # 2. 套用圆角透明裁剪相框（裁掉底部黑边 + 左右留白，透明区域鼠标穿透）
    $rgn = [EndfieldWinApi]::CreateRoundRectRgn($cropLeft, $cropTop, $cropRight, $cropBottom, $rad, $rad)
    [EndfieldWinApi]::SetWindowRgn($hwnd, $rgn, $true) | Out-Null

    # 3. 保持 Alt+左键 拖动支持
    [EndfieldWinApi]::StartAltDrag($hwnd)
    Save-Config

    $lblStatusSize.Text = "渲染 ${renW}×${renH}  →  可见 ${visW}×${visH}"
    Set-Status "已生效：左裁 ${lPct}% / 右裁 ${rPct}% / 圆角 ${rad}px" ([System.Drawing.Color]::FromArgb(74, 222, 128))
}

function Restore-Window {
    $hwnd = Get-TargetWindow
    if ($hwnd -eq [IntPtr]::Zero) {
        Set-Status "未检测到 Endfield 窗口。" ([System.Drawing.Color]::FromArgb(248, 113, 113))
        return
    }

    [EndfieldWinApi]::StopAltDrag()
    [EndfieldWinApi]::SetWindowRgn($hwnd, [IntPtr]::Zero, $true) | Out-Null

    if (-not (Test-Path $stateFile)) {
        $oldStyle = [EndfieldWinApi]::GetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE).ToInt64()
        $newStyle = $oldStyle -bor [EndfieldWinApi]::WS_CAPTION -bor [EndfieldWinApi]::WS_SYSMENU -bor [EndfieldWinApi]::WS_MINIMIZEBOX -bor [EndfieldWinApi]::WS_THICKFRAME
        [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE, [IntPtr]$newStyle) | Out-Null
        [EndfieldWinApi]::SetWindowPos($hwnd, [EndfieldWinApi]::HWND_NOTOPMOST, 200, 150, 0, 0, [EndfieldWinApi]::SWP_NOSIZE -bor [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW) | Out-Null
        Set-Status "已还原窗口边框并取消置顶。" ([System.Drawing.Color]::FromArgb(250, 204, 21))
        return
    }

    $state = Get-Content -Path $stateFile -Raw | ConvertFrom-Json
    [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE, [IntPtr]([int64]$state.Style)) | Out-Null
    [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_EXSTYLE, [IntPtr]([int64]$state.ExStyle)) | Out-Null
    $ok = [EndfieldWinApi]::SetWindowPos($hwnd, [EndfieldWinApi]::HWND_NOTOPMOST, [int]$state.Left, [int]$state.Top, [int]$state.Width, [int]$state.Height, [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if (-not $ok -and $err -eq 5) {
        Set-Status "权限不足：请以管理员身份运行本工具！" ([System.Drawing.Color]::FromArgb(248, 113, 113))
        return
    }
    Remove-Item $stateFile -Force -ErrorAction SilentlyContinue
    $lblStatusSize.Text = "原窗口 $($state.ClientWidth)×$($state.ClientHeight)"
    Set-Status "已完整还原窗口边框、位置并取消置顶。" ([System.Drawing.Color]::FromArgb(250, 204, 21))
}

# ==================== 工业暗色系 GUI 构建 ====================
$cBg       = [System.Drawing.Color]::FromArgb(24, 26, 31)
$cCard     = [System.Drawing.Color]::FromArgb(34, 37, 44)
$cBtn      = [System.Drawing.Color]::FromArgb(46, 50, 60)
$cAccent   = [System.Drawing.Color]::FromArgb(250, 204, 21) # 终末地工业黄
$cAccentFg = [System.Drawing.Color]::FromArgb(18, 20, 24)
$cDanger   = [System.Drawing.Color]::FromArgb(65, 38, 42)
$cDangerFg = [System.Drawing.Color]::FromArgb(252, 165, 165)
$cText     = [System.Drawing.Color]::FromArgb(243, 244, 246)
$cMuted    = [System.Drawing.Color]::FromArgb(156, 163, 175)

$fontTitle = New-Object System.Drawing.Font("Microsoft YaHei UI", 12, [System.Drawing.FontStyle]::Bold)
$fontBold  = New-Object System.Drawing.Font("Microsoft YaHei UI", 9.5, [System.Drawing.FontStyle]::Bold)
$fontNorm  = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Regular)
$fontSmall = New-Object System.Drawing.Font("Microsoft YaHei UI", 8.5, [System.Drawing.FontStyle]::Regular)

$form = New-Object System.Windows.Forms.Form
$form.Text = "Endfield Desktop Pet · 终末地无损竖屏桌宠"
$form.Size = New-Object System.Drawing.Size(430, 520)
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
$form.MaximizeBox = $false
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
$form.BackColor = $cBg
$form.ForeColor = $cText
$form.Font = $fontNorm

function New-FlatButton($text, $x, $y, $w, $h, $bg, $fg, $font) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text
    $b.Location = New-Object System.Drawing.Point($x, $y)
    $b.Size = New-Object System.Drawing.Size($w, $h)
    $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $b.FlatAppearance.BorderSize = 0
    $b.BackColor = $bg
    $b.ForeColor = $fg
    $b.Font = $font
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $b
}

# 顶部标题与状态卡片
$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = "ENDFIELD DESKTOP PET"
$lblTitle.Font = $fontTitle
$lblTitle.ForeColor = $cAccent
$lblTitle.Location = New-Object System.Drawing.Point(18, 14)
$lblTitle.AutoSize = $true
$form.Controls.Add($lblTitle)

$lblBadge = New-Object System.Windows.Forms.Label
$lblBadge.Text = if ($isAdmin) { "管理员" } else { "普通权限" }
$lblBadge.Font = $fontSmall
$lblBadge.ForeColor = if ($isAdmin) { [System.Drawing.Color]::FromArgb(74, 222, 128) } else { [System.Drawing.Color]::FromArgb(248, 113, 113) }
$lblBadge.Location = New-Object System.Drawing.Point(255, 19)
$lblBadge.AutoSize = $true
$form.Controls.Add($lblBadge)

$btnRefresh = New-FlatButton "刷新检测" 328 14 74 26 $cBtn $cText $fontSmall
$form.Controls.Add($btnRefresh)

$pnlStatus = New-Object System.Windows.Forms.Panel
$pnlStatus.Location = New-Object System.Drawing.Point(18, 48)
$pnlStatus.Size = New-Object System.Drawing.Size(384, 48)
$pnlStatus.BackColor = $cCard
$form.Controls.Add($pnlStatus)

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Location = New-Object System.Drawing.Point(12, 7)
$lblStatus.Size = New-Object System.Drawing.Size(360, 18)
$lblStatus.Font = $fontSmall
$lblStatus.ForeColor = $cText
$pnlStatus.Controls.Add($lblStatus)

$lblStatusSize = New-Object System.Windows.Forms.Label
$lblStatusSize.Location = New-Object System.Drawing.Point(12, 26)
$lblStatusSize.Size = New-Object System.Drawing.Size(360, 16)
$lblStatusSize.Font = $fontSmall
$lblStatusSize.ForeColor = $cMuted
$pnlStatus.Controls.Add($lblStatusSize)

function Set-Status([string]$msg, [System.Drawing.Color]$color) {
    $lblStatus.Text = $msg
    $lblStatus.ForeColor = $color
}

# 区块 1：一键预设（点击即生效，无需回车）
$lblPreset = New-Object System.Windows.Forms.Label
$lblPreset.Text = "一键预设（点击即刻生效，零黑屏）"
$lblPreset.Font = $fontSmall
$lblPreset.ForeColor = $cMuted
$lblPreset.Location = New-Object System.Drawing.Point(18, 108)
$lblPreset.AutoSize = $true
$form.Controls.Add($lblPreset)

$btnGolden = New-FlatButton "★ 黄金竖屏桌宠（左25% / 右21% · 推荐）" 18 128 384 38 $cAccent $cAccentFg $fontBold
$form.Controls.Add($btnGolden)

$btnSym = New-FlatButton "对称竖屏（左22% / 右22%）" 18 174 188 34 $cBtn $cText $fontNorm
$form.Controls.Add($btnSym)

$btnFull = New-FlatButton "完整无边框（不裁剪）" 214 174 188 34 $cBtn $cText $fontNorm
$form.Controls.Add($btnFull)

# 区块 2：实时微调面板
$pnlTune = New-Object System.Windows.Forms.Panel
$pnlTune.Location = New-Object System.Drawing.Point(18, 220)
$pnlTune.Size = New-Object System.Drawing.Size(384, 152)
$pnlTune.BackColor = $cCard
$form.Controls.Add($pnlTune)

$lblLeft = New-Object System.Windows.Forms.Label
$lblLeft.Text = "左裁剪: $($script:cfg.LeftPct)%"
$lblLeft.Location = New-Object System.Drawing.Point(12, 14)
$lblLeft.Size = New-Object System.Drawing.Size(92, 20)
$pnlTune.Controls.Add($lblLeft)

$tbLeft = New-Object System.Windows.Forms.TrackBar
$tbLeft.Minimum = 0; $tbLeft.Maximum = 65; $tbLeft.Value = $script:cfg.LeftPct
$tbLeft.TickStyle = [System.Windows.Forms.TickStyle]::None
$tbLeft.Location = New-Object System.Drawing.Point(104, 10)
$tbLeft.Size = New-Object System.Drawing.Size(266, 28)
$tbLeft.BackColor = $cCard
$pnlTune.Controls.Add($tbLeft)

$lblRight = New-Object System.Windows.Forms.Label
$lblRight.Text = "右裁剪: $($script:cfg.RightPct)%"
$lblRight.Location = New-Object System.Drawing.Point(12, 52)
$lblRight.Size = New-Object System.Drawing.Size(92, 20)
$pnlTune.Controls.Add($lblRight)

$tbRight = New-Object System.Windows.Forms.TrackBar
$tbRight.Minimum = 0; $tbRight.Maximum = 65; $tbRight.Value = $script:cfg.RightPct
$tbRight.TickStyle = [System.Windows.Forms.TickStyle]::None
$tbRight.Location = New-Object System.Drawing.Point(104, 48)
$tbRight.Size = New-Object System.Drawing.Size(266, 28)
$tbRight.BackColor = $cCard
$pnlTune.Controls.Add($tbRight)

$lblCorner = New-Object System.Windows.Forms.Label
$lblCorner.Text = "圆角: $($script:cfg.Corner)px"
$lblCorner.Location = New-Object System.Drawing.Point(12, 90)
$lblCorner.Size = New-Object System.Drawing.Size(92, 20)
$pnlTune.Controls.Add($lblCorner)

$tbCorner = New-Object System.Windows.Forms.TrackBar
$tbCorner.Minimum = 0; $tbCorner.Maximum = 44; $tbCorner.Value = $script:cfg.Corner
$tbCorner.TickStyle = [System.Windows.Forms.TickStyle]::None
$tbCorner.Location = New-Object System.Drawing.Point(104, 86)
$tbCorner.Size = New-Object System.Drawing.Size(266, 28)
$tbCorner.BackColor = $cCard
$pnlTune.Controls.Add($tbCorner)

$chkTop = New-Object System.Windows.Forms.CheckBox
$chkTop.Text = "始终置顶 (Always on Top)"
$chkTop.Checked = $script:cfg.TopMost
$chkTop.Location = New-Object System.Drawing.Point(14, 122)
$chkTop.AutoSize = $true
$chkTop.ForeColor = $cText
$pnlTune.Controls.Add($chkTop)

# 区块 3：快速停靠角落 + 一键还原
$lblDock = New-Object System.Windows.Forms.Label
$lblDock.Text = "一键停靠角落"
$lblDock.Font = $fontSmall
$lblDock.ForeColor = $cMuted
$lblDock.Location = New-Object System.Drawing.Point(18, 382)
$lblDock.AutoSize = $true
$form.Controls.Add($lblDock)

$btnDockTL = New-FlatButton "↖ 左上" 18  402 90 30 $cBtn $cText $fontSmall
$btnDockTR = New-FlatButton "↗ 右上" 116 402 90 30 $cBtn $cText $fontSmall
$btnDockBL = New-FlatButton "↙ 左下" 214 402 90 30 $cBtn $cText $fontSmall
$btnDockBR = New-FlatButton "↘ 右下" 312 402 90 30 $cBtn $cText $fontSmall
$form.Controls.AddRange(@($btnDockTL, $btnDockTR, $btnDockBL, $btnDockBR))

$btnRestore = New-FlatButton "一键还原游戏窗口" 18 442 220 32 $cDanger $cDangerFg $fontBold
$btnHideTray = New-FlatButton "缩到右下角托盘" 246 442 156 32 $cBtn $cText $fontNorm
$form.Controls.AddRange(@($btnRestore, $btnHideTray))

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.Text = "自由拖动：按住 Alt + 鼠标左键 即可拖动桌宠（缩到托盘仍生效）"
$lblHint.Font = $fontSmall
$lblHint.ForeColor = $cMuted
$lblHint.Location = New-Object System.Drawing.Point(18, 480)
$lblHint.AutoSize = $true
$form.Controls.Add($lblHint)

# ==================== 系统托盘图标 ====================
$notifyIcon = New-Object System.Windows.Forms.NotifyIcon
$notifyIcon.Icon = [System.Drawing.SystemIcons]::Application
$notifyIcon.Text = "Endfield Desktop Pet (Alt+左键可拖动桌宠)"
$notifyIcon.Visible = $true

$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miShow    = $trayMenu.Items.Add("显示控制面板")
$miGolden  = $trayMenu.Items.Add("应用黄金竖屏 (25% / 21%)")
$miRestore = $trayMenu.Items.Add("一键还原游戏窗口")
$trayMenu.Items.Add("-") | Out-Null
$miExit    = $trayMenu.Items.Add("彻底退出工具")
$notifyIcon.ContextMenuStrip = $trayMenu

$script:allowExit = $false
$script:syncingUI = $false

function Sync-Sliders {
    $script:syncingUI = $true
    $tbLeft.Value   = [Math]::Min($tbLeft.Maximum, [Math]::Max($tbLeft.Minimum, $script:cfg.LeftPct))
    $tbRight.Value  = [Math]::Min($tbRight.Maximum, [Math]::Max($tbRight.Minimum, $script:cfg.RightPct))
    $tbCorner.Value = [Math]::Min($tbCorner.Maximum, [Math]::Max($tbCorner.Minimum, $script:cfg.Corner))
    $lblLeft.Text   = "左裁剪: $($script:cfg.LeftPct)%"
    $lblRight.Text  = "右裁剪: $($script:cfg.RightPct)%"
    $lblCorner.Text = "圆角: $($script:cfg.Corner)px"
    $chkTop.Checked = $script:cfg.TopMost
    $script:syncingUI = $false
}

function Refresh-Detection {
    $hwnd = Get-TargetWindow
    if ($hwnd -eq [IntPtr]::Zero) {
        Set-Status "未检测到 Endfield 窗口（请先启动游戏并切到窗口模式）" ([System.Drawing.Color]::FromArgb(250, 204, 21))
        $lblStatusSize.Text = "等待游戏启动..."
    } else {
        [EndfieldWinApi]::StartAltDrag($hwnd)
        $r = New-Object EndfieldWinApi+RECT
        [EndfieldWinApi]::GetWindowRect($hwnd, [ref]$r) | Out-Null
        $ren = Get-RenderSize $hwnd ($r.Right - $r.Left) ($r.Bottom - $r.Top)
        Set-Status "已连接 Endfield 窗口（支持 Alt + 左键自由拖动）" ([System.Drawing.Color]::FromArgb(74, 222, 128))
        $lblStatusSize.Text = "真实渲染画面: $($ren.W)×$($ren.H)"
    }
}

# ==================== 事件绑定 ====================
$btnRefresh.Add_Click({ Refresh-Detection })

$btnGolden.Add_Click({
    $script:cfg.LeftPct = 25; $script:cfg.RightPct = 21; $script:cfg.Corner = 24
    Sync-Sliders; Apply-PetCrop $true
})

$btnSym.Add_Click({
    $script:cfg.LeftPct = 22; $script:cfg.RightPct = 22; $script:cfg.Corner = 24
    Sync-Sliders; Apply-PetCrop $true
})

$btnFull.Add_Click({
    $script:cfg.LeftPct = 0; $script:cfg.RightPct = 0; $script:cfg.Corner = 0
    Sync-Sliders; Apply-PetCrop $true
})

$tbLeft.Add_Scroll({
    if ($script:syncingUI) { return }
    $script:cfg.LeftPct = $tbLeft.Value
    $lblLeft.Text = "左裁剪: $($script:cfg.LeftPct)%"
    Apply-PetCrop $false
})

$tbRight.Add_Scroll({
    if ($script:syncingUI) { return }
    $script:cfg.RightPct = $tbRight.Value
    $lblRight.Text = "右裁剪: $($script:cfg.RightPct)%"
    Apply-PetCrop $false
})

$tbCorner.Add_Scroll({
    if ($script:syncingUI) { return }
    $script:cfg.Corner = $tbCorner.Value
    $lblCorner.Text = "圆角: $($script:cfg.Corner)px"
    Apply-PetCrop $false
})

$chkTop.Add_CheckedChanged({
    if ($script:syncingUI) { return }
    $script:cfg.TopMost = $chkTop.Checked
    Apply-PetCrop $false
})

$btnDockTL.Add_Click({ $script:cfg.Dock = 2; Apply-PetCrop $true })
$btnDockTR.Add_Click({ $script:cfg.Dock = 1; Apply-PetCrop $true })
$btnDockBL.Add_Click({ $script:cfg.Dock = 3; Apply-PetCrop $true })
$btnDockBR.Add_Click({ $script:cfg.Dock = 0; Apply-PetCrop $true })

$btnRestore.Add_Click({ Restore-Window })
$btnHideTray.Add_Click({ $form.Hide() })

$notifyIcon.Add_DoubleClick({ $form.Show(); $form.WindowState = 'Normal'; $form.Activate() })
$miShow.Add_Click({ $form.Show(); $form.WindowState = 'Normal'; $form.Activate() })
$miGolden.Add_Click({ $script:cfg.LeftPct = 25; $script:cfg.RightPct = 21; $script:cfg.Corner = 24; Sync-Sliders; Apply-PetCrop $true })
$miRestore.Add_Click({ Restore-Window })
$miExit.Add_Click({
    $script:allowExit = $true
    [EndfieldWinApi]::StopAltDrag()
    $notifyIcon.Visible = $false
    $notifyIcon.Dispose()
    $form.Close()
})

$form.Add_FormClosing({
    param($sender, $e)
    if (-not $script:allowExit) {
        $e.Cancel = $true
        $form.Hide()
        $notifyIcon.ShowBalloonTip(1500, "Endfield Desktop Pet", "已最小化到系统托盘，Alt+左键仍可自由拖动桌宠（右键托盘图标可退出）", [System.Windows.Forms.ToolTipIcon]::Info)
    }
})

$form.Add_Shown({ Refresh-Detection })
[System.Windows.Forms.Application]::Run($form)
