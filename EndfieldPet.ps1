<#
.SYNOPSIS
    Endfield Desktop Pet (明日方舟：终末地 无损竖屏桌宠 · 终末地工业机能风 UI)
.DESCRIPTION
    纯 Windows 原生零依赖工具：不注入进程、不修改游戏文件、不强改游戏渲染分辨率（零黑屏）。
    通过 Win32 SetWindowRgn 透明裁剪无边框窗口，将《明日方舟：终末地》变成可自由拖动的竖屏桌面挂件。
.NOTES
    GitHub: https://github.com/Pinsolution/endfield-desktop-pet
    License: MIT
#>

param(
    [switch]$NoElevate
)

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

# 1. 自动请求管理员权限
$identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
$isAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin -and -not $NoElevate) {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName  = "powershell.exe"
        $psi.Arguments = "-STA -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
        $psi.Verb      = "runas"
        # 释放互斥锁，交给提权后的新进程持有
        $script:AppMutex.ReleaseMutex()
        $script:AppMutex.Dispose()
        $script:AppMutex = $null
        [System.Diagnostics.Process]::Start($psi) | Out-Null
        exit
    } catch {
        # 用户取消 UAC：以普通权限继续运行（仍持有互斥锁）
    }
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

# 开启 Per-Monitor V2 DPI 感知
[EndfieldWinApi]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null

$stateFile = Join-Path $env:TEMP "endfield_pet_state.json"
$cfgDir    = Join-Path $env:LOCALAPPDATA "EndfieldDesktopPet"
$cfgFile   = Join-Path $cfgDir "config.json"

$script:cfg = @{
    LeftPct  = 25
    RightPct = 21
    Corner   = 24
    TopMost  = $true
    Dock     = 0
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

# ==================== 终末地工业机能风 WPF XAML ====================
# 视觉语言：哑光深黑 + 纯白 + 工程亮黄(#FFE600) + 硬派直角/45度切角 + 工程网格底 + 警示斜纹
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ENDFIELD // DESKTOP PET"
        Width="420" SizeToContent="Height"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" FontFamily="Microsoft YaHei UI">

    <Window.Resources>
        <!-- 工程点阵网格背景 -->
        <DrawingBrush x:Key="GridBg" TileMode="Tile" Viewport="0,0,18,18" ViewportUnits="Absolute">
            <DrawingBrush.Drawing>
                <DrawingGroup>
                    <GeometryDrawing Brush="#0E1014">
                        <GeometryDrawing.Geometry>
                            <RectangleGeometry Rect="0,0,18,18"/>
                        </GeometryDrawing.Geometry>
                    </GeometryDrawing>
                    <GeometryDrawing Brush="#1C2028">
                        <GeometryDrawing.Geometry>
                            <RectangleGeometry Rect="0,0,1.2,1.2"/>
                        </GeometryDrawing.Geometry>
                    </GeometryDrawing>
                </DrawingGroup>
            </DrawingBrush.Drawing>
        </DrawingBrush>

        <!-- 终末地警示斜纹条 -->
        <DrawingBrush x:Key="HazardStripe" TileMode="Tile" Viewport="0,0,12,12" ViewportUnits="Absolute">
            <DrawingBrush.Drawing>
                <DrawingGroup>
                    <GeometryDrawing Brush="#181A20">
                        <GeometryDrawing.Geometry>
                            <RectangleGeometry Rect="0,0,12,12"/>
                        </GeometryDrawing.Geometry>
                    </GeometryDrawing>
                    <GeometryDrawing Brush="#FFE600">
                        <GeometryDrawing.Geometry>
                            <PathGeometry Figures="M0,12 L6,0 L10,0 L4,12 Z"/>
                        </GeometryDrawing.Geometry>
                    </GeometryDrawing>
                </DrawingGroup>
            </DrawingBrush.Drawing>
        </DrawingBrush>

        <!-- 主按钮：终末地工程亮黄 + 硬朗悬停反白 -->
        <Style x:Key="EfPrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="#FFE600"/>
            <Setter Property="Foreground" Value="#0E1014"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Grid>
                            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#FFE600" BorderThickness="1" Padding="14,10">
                                <Grid>
                                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                    <!-- 右下切角工业装饰三角 -->
                                    <Polygon Points="10,0 10,10 0,10" Fill="#0E1014" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,-14,-10"/>
                                </Grid>
                            </Border>
                        </Grid>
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

        <!-- 次级按钮：哑光黑 + 锐利直角灰框 + 悬停左侧亮黄条 -->
        <Style x:Key="EfSubBtn" TargetType="Button">
            <Setter Property="Background" Value="#171A21"/>
            <Setter Property="Foreground" Value="#E5E7EB"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Grid>
                            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#2C313D" BorderThickness="1" Padding="10,8">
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

        <!-- 还原按钮：红线警示机能风 -->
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
                            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#5B262E" BorderThickness="1" Padding="10,8">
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

        <!-- 顶部小按钮 -->
        <Style x:Key="EfIconBtn" TargetType="Button">
            <Setter Property="Background" Value="#171A21"/>
            <Setter Property="Foreground" Value="#9CA3AF"/>
            <Setter Property="FontFamily" Value="Consolas"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Width" Value="26"/>
            <Setter Property="Height" Value="24"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="#2A2E39" BorderThickness="1">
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

        <!-- 精密工程滑块（硬朗方形滑块头 + 工业黄进度轨） -->
        <Style x:Key="EfSlider" TargetType="Slider">
            <Setter Property="IsMoveToPointEnabled" Value="True"/>
            <Setter Property="Height" Value="20"/>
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
                                                <Border x:Name="th" Width="10" Height="16" Background="#FFFFFF" BorderBrush="#0E1014" BorderThickness="1"/>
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

        <!-- 工业机械拨动开关 -->
        <Style x:Key="EfSwitch" TargetType="CheckBox">
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Foreground" Value="#E5E7EB"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Border x:Name="box" Width="44" Height="20" Background="#12141A" BorderBrush="#3A4050" BorderThickness="1" Padding="2">
                                <Grid>
                                    <TextBlock x:Name="stateTxt" Text="OFF" FontFamily="Consolas" FontSize="9.5" FontWeight="Bold" Foreground="#6B7280" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,3,0"/>
                                    <Border x:Name="knob" Width="14" Height="14" Background="#6B7280" HorizontalAlignment="Left"/>
                                </Grid>
                            </Border>
                            <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="box" Property="BorderBrush" Value="#FFE600"/>
                                <Setter TargetName="knob" Property="Background" Value="#FFE600"/>
                                <Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
                                <Setter TargetName="stateTxt" Property="Text" Value="ON"/>
                                <Setter TargetName="stateTxt" Property="Foreground" Value="#FFE600"/>
                                <Setter TargetName="stateTxt" Property="HorizontalAlignment" Value="Left"/>
                                <Setter TargetName="stateTxt" Property="Margin" Value="3,0,0,0"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <!-- 外层硬核工业主框架 -->
    <Border Background="{StaticResource GridBg}" BorderBrush="#343947" BorderThickness="1" Margin="8">
        <Border.Effect>
            <DropShadowEffect BlurRadius="18" ShadowDepth="0" Opacity="0.55" Color="#000000"/>
        </Border.Effect>

        <Grid>
            <!-- 顶部 3px 工程亮黄主标识线 -->
            <Border Height="3" Background="#FFE600" VerticalAlignment="Top"/>

            <StackPanel Margin="18,15,18,16">
                <!-- 自定义终端标题栏（可拖拽） -->
                <Grid x:Name="TitleBar" Background="Transparent" Margin="0,0,0,8">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <StackPanel>
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <TextBlock Text="ENDFIELD" Foreground="#FFFFFF" FontFamily="Consolas" FontWeight="Bold" FontSize="15"/>
                            <TextBlock Text=" // " Foreground="#FFE600" FontFamily="Consolas" FontWeight="Bold" FontSize="15"/>
                            <TextBlock Text="PET_TERMINAL" Foreground="#9CA3AF" FontFamily="Consolas" FontSize="13" VerticalAlignment="Center"/>
                            <Border x:Name="BadgeAdmin" Background="#FFE600" Padding="5,1" Margin="8,0,0,0" VerticalAlignment="Center">
                                <TextBlock x:Name="TxtAdmin" Text="ADMIN" Foreground="#0E1014" FontFamily="Consolas" FontSize="10" FontWeight="Bold"/>
                            </Border>
                        </StackPanel>
                        <TextBlock Text="ENDFIELD INDUSTRIES · VIEWPORT CONTROLLER V3" Foreground="#4B5563" FontFamily="Consolas" FontSize="9.5" Margin="0,2,0,0"/>
                    </StackPanel>

                    <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Top">
                        <Button x:Name="BtnRefresh" Style="{StaticResource EfIconBtn}" Content="R" ToolTip="重新检测游戏窗口" Margin="0,0,4,0"/>
                        <Button x:Name="BtnMin"     Style="{StaticResource EfIconBtn}" Content="_" ToolTip="缩到系统托盘" Margin="0,0,4,0"/>
                        <Button x:Name="BtnClose"   Style="{StaticResource EfIconBtn}" Content="X" ToolTip="缩到系统托盘（右键托盘可退出）"/>
                    </StackPanel>
                </Grid>

                <!-- 警示斜纹分割线 -->
                <Border Height="5" Background="{StaticResource HazardStripe}" Margin="0,0,0,12" Opacity="0.85"/>

                <!-- 状态读数面板 -->
                <Border Background="#15181F" BorderBrush="#282C38" BorderThickness="1" Margin="0,0,0,14">
                    <Grid>
                        <Border x:Name="StatusAccent" Width="3" Background="#FFE600" HorizontalAlignment="Left"/>
                        <StackPanel Margin="12,9,10,9">
                            <TextBlock x:Name="TxtStatus" Text="SCANNING TARGET WINDOW..." Foreground="#F3F4F6" FontSize="12" TextTrimming="CharacterEllipsis"/>
                            <TextBlock x:Name="TxtSize" Text="WAIT // 请通过启动器打开游戏并切换至窗口模式" Foreground="#7C8599" FontFamily="Consolas" FontSize="11" Margin="0,4,0,0"/>
                        </StackPanel>
                    </Grid>
                </Border>

                <!-- 01 // 预设模式 -->
                <Grid Margin="0,0,0,7">
                    <TextBlock Text="01 // PRESET MODES" Foreground="#FFE600" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                    <TextBlock Text="零黑屏 · 点击即生效" Foreground="#6B7280" FontSize="10.5" HorizontalAlignment="Right"/>
                </Grid>

                <Button x:Name="BtnGolden" Style="{StaticResource EfPrimaryBtn}" Content="▶  黄金竖屏桌宠  [ 左25% / 右21% ]" Margin="0,0,0,8"/>

                <Grid Margin="0,0,0,14">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="8"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="BtnSym"  Grid.Column="0" Style="{StaticResource EfSubBtn}" Content="对称竖屏 [ 22% / 22% ]"/>
                    <Button x:Name="BtnFull" Grid.Column="2" Style="{StaticResource EfSubBtn}" Content="完整无边框 [ 0% ]"/>
                </Grid>

                <!-- 02 // 视口裁剪微调 -->
                <Grid Margin="0,0,0,7">
                    <TextBlock Text="02 // VIEWPORT CROP" Foreground="#FFE600" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                    <TextBlock Text="实时无损裁剪" Foreground="#6B7280" FontSize="10.5" HorizontalAlignment="Right"/>
                </Grid>

                <Border Background="#15181F" BorderBrush="#282C38" BorderThickness="1" Padding="13,12" Margin="0,0,0,14">
                    <StackPanel>
                        <!-- 左裁剪 -->
                        <Grid Margin="0,0,0,9">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="58"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="42"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock Text="左裁剪" Foreground="#D1D5DB" FontSize="12" VerticalAlignment="Center"/>
                            <Slider x:Name="SldLeft" Grid.Column="1" Style="{StaticResource EfSlider}" Minimum="0" Maximum="65" Value="25" IsSnapToTickEnabled="True" TickFrequency="1"/>
                            <TextBlock x:Name="ValLeft" Grid.Column="2" Text="25%" Foreground="#FFE600" FontFamily="Consolas" FontSize="12" FontWeight="Bold" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <!-- 右裁剪 -->
                        <Grid Margin="0,0,0,9">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="58"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="42"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock Text="右裁剪" Foreground="#D1D5DB" FontSize="12" VerticalAlignment="Center"/>
                            <Slider x:Name="SldRight" Grid.Column="1" Style="{StaticResource EfSlider}" Minimum="0" Maximum="65" Value="21" IsSnapToTickEnabled="True" TickFrequency="1"/>
                            <TextBlock x:Name="ValRight" Grid.Column="2" Text="21%" Foreground="#FFE600" FontFamily="Consolas" FontSize="12" FontWeight="Bold" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <!-- 圆角 -->
                        <Grid Margin="0,0,0,12">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="58"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="42"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock Text="圆角" Foreground="#D1D5DB" FontSize="12" VerticalAlignment="Center"/>
                            <Slider x:Name="SldCorner" Grid.Column="1" Style="{StaticResource EfSlider}" Minimum="0" Maximum="44" Value="24" IsSnapToTickEnabled="True" TickFrequency="1"/>
                            <TextBlock x:Name="ValCorner" Grid.Column="2" Text="24px" Foreground="#FFE600" FontFamily="Consolas" FontSize="12" FontWeight="Bold" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                        </Grid>

                        <CheckBox x:Name="ChkTop" Style="{StaticResource EfSwitch}" Content="始终置顶 (ALWAYS ON TOP)" IsChecked="True"/>
                    </StackPanel>
                </Border>

                <!-- 03 // 停靠矩阵 -->
                <Grid Margin="0,0,0,7">
                    <TextBlock Text="03 // DOCKING MATRIX" Foreground="#FFE600" FontFamily="Consolas" FontSize="10.5" FontWeight="Bold"/>
                    <TextBlock Text="按住 Alt+左键 自由拖动" Foreground="#6B7280" FontSize="10.5" HorizontalAlignment="Right"/>
                </Grid>

                <Grid Margin="0,0,0,12">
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

                <!-- 底部控制栏 -->
                <Grid>
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="8"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="BtnRestore"  Grid.Column="0" Style="{StaticResource EfDangerBtn}" Content="RESET // 一键还原游戏窗口"/>
                    <Button x:Name="BtnHideTray" Grid.Column="2" Style="{StaticResource EfSubBtn}" Content="缩到托盘" Padding="14,8"/>
                </Grid>
            </StackPanel>
        </Grid>
    </Border>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$win = [Windows.Markup.XamlReader]::Load($reader)

$TitleBar     = $win.FindName("TitleBar")
$BadgeAdmin   = $win.FindName("BadgeAdmin")
$TxtAdmin     = $win.FindName("TxtAdmin")
$BtnRefresh   = $win.FindName("BtnRefresh")
$BtnMin       = $win.FindName("BtnMin")
$BtnClose     = $win.FindName("BtnClose")
$StatusAccent = $win.FindName("StatusAccent")
$TxtStatus    = $win.FindName("TxtStatus")
$TxtSize      = $win.FindName("TxtSize")
$BtnGolden    = $win.FindName("BtnGolden")
$BtnSym       = $win.FindName("BtnSym")
$BtnFull      = $win.FindName("BtnFull")
$SldLeft      = $win.FindName("SldLeft")
$ValLeft      = $win.FindName("ValLeft")
$SldRight     = $win.FindName("SldRight")
$ValRight     = $win.FindName("ValRight")
$SldCorner    = $win.FindName("SldCorner")
$ValCorner    = $win.FindName("ValCorner")
$ChkTop       = $win.FindName("ChkTop")
$BtnTL        = $win.FindName("BtnTL")
$BtnTR        = $win.FindName("BtnTR")
$BtnBL        = $win.FindName("BtnBL")
$BtnBR        = $win.FindName("BtnBR")
$BtnRestore   = $win.FindName("BtnRestore")
$BtnHideTray  = $win.FindName("BtnHideTray")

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

$script:syncingUI = $false
function Sync-Sliders {
    $script:syncingUI = $true
    $SldLeft.Value    = [Math]::Min(65, [Math]::Max(0, $script:cfg.LeftPct))
    $SldRight.Value   = [Math]::Min(65, [Math]::Max(0, $script:cfg.RightPct))
    $SldCorner.Value  = [Math]::Min(44, [Math]::Max(0, $script:cfg.Corner))
    $ValLeft.Text     = "$($script:cfg.LeftPct)%"
    $ValRight.Text    = "$($script:cfg.RightPct)%"
    $ValCorner.Text   = "$($script:cfg.Corner)px"
    $ChkTop.IsChecked = $script:cfg.TopMost
    $script:syncingUI = $false
}

function Apply-PetCrop([bool]$reposition = $true) {
    $hwnd = Get-TargetWindow
    if ($hwnd -eq [IntPtr]::Zero) {
        Set-Status "OFFLINE // 未检测到 Endfield 窗口，请先启动游戏" "#EF4444"
        return
    }

    $lPct = [int]$script:cfg.LeftPct
    $rPct = [int]$script:cfg.RightPct
    $rad  = [int]$script:cfg.Corner
    if (($lPct + $rPct) -ge 80) {
        Set-Status "ERR // 左右裁剪比例之和不能超过 80%" "#EF4444"
        return
    }

    Save-OriginalState $hwnd
    [EndfieldWinApi]::ShowWindow($hwnd, [EndfieldWinApi]::SW_RESTORE) | Out-Null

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
        Set-Status "DENIED // 权限不足，请以管理员身份运行本工具" "#EF4444"
        return
    }

    $rgn = [EndfieldWinApi]::CreateRoundRectRgn($cropLeft, $cropTop, $cropRight, $cropBottom, $rad, $rad)
    [EndfieldWinApi]::SetWindowRgn($hwnd, $rgn, $true) | Out-Null
    [EndfieldWinApi]::StartAltDrag($hwnd)
    Save-Config

    $TxtSize.Text = "NATIVE ${renW}x${renH}  >>  ACTIVE ${visW}x${visH}  [L:${lPct}% R:${rPct}%]"
    Set-Status "ACTIVE // 桌宠视口已锁定 · Alt+左键可自由拖动" "#4ADE80"
}

function Restore-Window {
    $hwnd = Get-TargetWindow
    if ($hwnd -eq [IntPtr]::Zero) {
        Set-Status "OFFLINE // 未检测到 Endfield 窗口" "#EF4444"
        return
    }

    [EndfieldWinApi]::StopAltDrag()
    [EndfieldWinApi]::SetWindowRgn($hwnd, [IntPtr]::Zero, $true) | Out-Null

    if (-not (Test-Path $stateFile)) {
        $oldStyle = [EndfieldWinApi]::GetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE).ToInt64()
        $newStyle = $oldStyle -bor [EndfieldWinApi]::WS_CAPTION -bor [EndfieldWinApi]::WS_SYSMENU -bor [EndfieldWinApi]::WS_MINIMIZEBOX -bor [EndfieldWinApi]::WS_THICKFRAME
        [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE, [IntPtr]$newStyle) | Out-Null
        [EndfieldWinApi]::SetWindowPos($hwnd, [EndfieldWinApi]::HWND_NOTOPMOST, 200, 150, 0, 0, [EndfieldWinApi]::SWP_NOSIZE -bor [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW) | Out-Null
        Set-Status "RESET // 已恢复边框并取消置顶" "#FFE600"
        return
    }

    $state = Get-Content -Path $stateFile -Raw | ConvertFrom-Json
    [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_STYLE, [IntPtr]([int64]$state.Style)) | Out-Null
    [EndfieldWinApi]::SetWindowLongPtr($hwnd, [EndfieldWinApi]::GWL_EXSTYLE, [IntPtr]([int64]$state.ExStyle)) | Out-Null
    $ok = [EndfieldWinApi]::SetWindowPos($hwnd, [EndfieldWinApi]::HWND_NOTOPMOST, [int]$state.Left, [int]$state.Top, [int]$state.Width, [int]$state.Height, [EndfieldWinApi]::SWP_FRAMECHANGED -bor [EndfieldWinApi]::SWP_SHOWWINDOW)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if (-not $ok -and $err -eq 5) {
        Set-Status "DENIED // 权限不足，请以管理员身份运行" "#EF4444"
        return
    }
    Remove-Item $stateFile -Force -ErrorAction SilentlyContinue
    $TxtSize.Text = "RESTORED // $($state.ClientWidth)x$($state.ClientHeight)"
    Set-Status "RESET // 游戏窗口已完整还原" "#FFE600"
}

function Refresh-Detection {
    $hwnd = Get-TargetWindow
    if ($hwnd -eq [IntPtr]::Zero) {
        Set-Status "STANDBY // 未检测到 Endfield 窗口" "#FFE600"
        $TxtSize.Text = "WAIT // 请通过启动器打开游戏并切换至窗口模式"
    } else {
        [EndfieldWinApi]::StartAltDrag($hwnd)
        $r = New-Object EndfieldWinApi+RECT
        [EndfieldWinApi]::GetWindowRect($hwnd, [ref]$r) | Out-Null
        $ren = Get-RenderSize $hwnd ($r.Right - $r.Left) ($r.Bottom - $r.Top)
        Set-Status "LINKED // 已连接 Endfield 窗口" "#4ADE80"
        $TxtSize.Text = "RENDER_CLIENT // $($ren.W)x$($ren.H)  [READY]"
    }
}

# ==================== 系统托盘 ====================
$iconPath = Join-Path $PSScriptRoot "assets\endfield-pet.ico"
$notifyIcon = New-Object System.Windows.Forms.NotifyIcon
if (Test-Path $iconPath) {
    $notifyIcon.Icon = New-Object System.Drawing.Icon($iconPath)
    try { $win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.Uri($iconPath))) } catch {}
} else {
    $notifyIcon.Icon = [System.Drawing.SystemIcons]::Application
}
$notifyIcon.Text = "ENDFIELD PET (Alt+左键拖动桌宠)"
$notifyIcon.Visible = $true

$trayMenu  = New-Object System.Windows.Forms.ContextMenuStrip
$miShow    = $trayMenu.Items.Add("显示终末地终端面板")
$miGolden  = $trayMenu.Items.Add("黄金竖屏 (左25% / 右21%)")
$miRestore = $trayMenu.Items.Add("一键还原游戏窗口")
$trayMenu.Items.Add("-") | Out-Null
$miExit    = $trayMenu.Items.Add("彻底退出工具")
$notifyIcon.ContextMenuStrip = $trayMenu

$script:allowExit = $false

function Hide-ToTray {
    $win.Hide()
    $notifyIcon.ShowBalloonTip(1400, "ENDFIELD // PET", "已最小化到右下角托盘，Alt+左键仍可自由拖动桌宠", [System.Windows.Forms.ToolTipIcon]::Info)
}

# ==================== 事件绑定 ====================
$TitleBar.Add_MouseLeftButtonDown({ $win.DragMove() })
$BtnRefresh.Add_Click({ Refresh-Detection })
$BtnMin.Add_Click({ Hide-ToTray })
$BtnClose.Add_Click({ Hide-ToTray })
$BtnHideTray.Add_Click({ Hide-ToTray })

$BtnGolden.Add_Click({
    $script:cfg.LeftPct = 25; $script:cfg.RightPct = 21; $script:cfg.Corner = 24
    Sync-Sliders; Apply-PetCrop $true
})

$BtnSym.Add_Click({
    $script:cfg.LeftPct = 22; $script:cfg.RightPct = 22; $script:cfg.Corner = 24
    Sync-Sliders; Apply-PetCrop $true
})

$BtnFull.Add_Click({
    $script:cfg.LeftPct = 0; $script:cfg.RightPct = 0; $script:cfg.Corner = 0
    Sync-Sliders; Apply-PetCrop $true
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

$ChkTop.Add_Checked({
    if ($script:syncingUI) { return }
    $script:cfg.TopMost = $true; Apply-PetCrop $false
})
$ChkTop.Add_Unchecked({
    if ($script:syncingUI) { return }
    $script:cfg.TopMost = $false; Apply-PetCrop $false
})

$BtnTL.Add_Click({ $script:cfg.Dock = 2; Apply-PetCrop $true })
$BtnTR.Add_Click({ $script:cfg.Dock = 1; Apply-PetCrop $true })
$BtnBL.Add_Click({ $script:cfg.Dock = 3; Apply-PetCrop $true })
$BtnBR.Add_Click({ $script:cfg.Dock = 0; Apply-PetCrop $true })
$BtnRestore.Add_Click({ Restore-Window })

$notifyIcon.Add_DoubleClick({ $win.Show(); $win.Activate() })
$miShow.Add_Click({ $win.Show(); $win.Activate() })
$miGolden.Add_Click({
    $script:cfg.LeftPct = 25; $script:cfg.RightPct = 21; $script:cfg.Corner = 24
    Sync-Sliders; Apply-PetCrop $true
})
$miRestore.Add_Click({ Restore-Window })
$miExit.Add_Click({
    $script:allowExit = $true
    [EndfieldWinApi]::StopAltDrag()
    $notifyIcon.Visible = $false
    $notifyIcon.Dispose()
    $win.Close()
})

$win.Add_Closing({
    param($s, $e)
    if (-not $script:allowExit) {
        $e.Cancel = $true
        Hide-ToTray
    }
})

# 监听重复启动的唤醒信号：把已运行的面板从托盘中拉回前台
$wakeTimer = New-Object System.Windows.Threading.DispatcherTimer
$wakeTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$wakeTimer.Add_Tick({
    if ($script:WakeEvent -and $script:WakeEvent.WaitOne(0)) {
        $win.Show()
        $win.WindowState = 'Normal'
        $win.Topmost = $true; $win.Activate() | Out-Null; $win.Topmost = $false
    }
})
$wakeTimer.Start()

Sync-Sliders
$win.Add_Loaded({ Refresh-Detection })
try {
    $win.ShowDialog() | Out-Null
} finally {
    $wakeTimer.Stop()
    if ($script:WakeEvent) { $script:WakeEvent.Dispose() }
    if ($script:AppMutex)  { try { $script:AppMutex.ReleaseMutex() } catch {}; $script:AppMutex.Dispose() }
}
