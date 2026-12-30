# AI 提示词版（Prompt Edition）

因为《明日方舟：终末地》游戏进程以管理员权限运行，Windows 安全机制（UIPI）要求调整其窗口的工具也必须具备管理员权限。

如果你**不放心直接运行别人写好的脚本**，可以直接复制下方整段提示词，发送给 **ChatGPT / Claude / Gemini / DeepSeek / Cursor** 等任意 AI，让它为你现场从零生成一份完全透明、零依赖的本地脚本！

---

## 复制以下提示词发给 AI

```markdown
请帮我写一个纯 Windows 原生零依赖的 PowerShell GUI 工具（单文件 `EndfieldPet.ps1` + 一个双击启动的 `.bat`），用来把正在运行的《明日方舟：终末地》（窗口标题为 `Endfield`、进程名为 `Endfield`）最小化窗口无损变成一个“圆角竖屏桌面挂件 / 桌宠”。

请严格遵循以下技术要求与安全边界：

1. **安全与零黑屏原则（核心）**：
   - 严禁读取或修改游戏内存、严禁 DLL 注入、严禁使用 `SetWindowsHookEx` 全局钩子、严禁修改游戏文件或注册表。
   - 严禁强行修改游戏窗口的真实渲染分辨率（否则游戏引擎会拦截弹回或黑屏）。
   - 采用 Windows 原生 `user32.dll` / `gdi32.dll` API：
     - 用 `SetWindowLongPtr` 去掉 `WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU | WS_BORDER` 标题栏与边框；
     - 用 `GetClientRect`（以及在已去标题栏时用 `AdjustWindowRectEx` 反推）获取游戏**真实渲染客户区大小**，自动裁掉去标题栏后底部残留的黑边；
     - 用 `CreateRoundRectRgn` + `SetWindowRgn` 对窗口做**透明圆角裁剪**，只露出中间/偏右的人物区域，裁掉的区域自动透明且鼠标穿透；
     - 调用 `SetProcessDpiAwarenessContext((IntPtr)(-4))` 开启 Per-Monitor V2 DPI 感知，确保 2K/4K 缩放屏幕下裁剪坐标与屏幕右下角停靠精准不偏移。

2. **交互与功能需求**：
   - 自动检测管理员权限，如果不是管理员则通过 `powershell -Verb RunAs` 弹出标准 UAC 提权（因为游戏进程是管理员权限，普通权限调用 `SetWindowPos` 会返回错误码 5）。
   - 使用 .NET WinForms 做一个简洁的暗色小窗控制面板（点击按钮即刻生效，不要弹窗确认也不要命令行回车等待）：
     - 默认主打预设：**黄金竖屏（左裁 25% / 右裁 21%，圆角 24px）**；
     - 其他预设：**对称竖屏（左 22% / 右 22%）**、**完整无边框（不裁剪）**；
     - 实时滑块：可分别拖动调整左裁剪 %、右裁剪 %、圆角半径 px，以及“始终置顶”复选框；
     - 四角快捷停靠按钮（左上 / 右上 / 左下 / 右下，基于可见裁剪区域边缘对齐屏幕工作区并留 16px 边距）；
     - **一键还原按钮**：调用 `SetWindowRgn(hwnd, IntPtr.Zero, true)` 解除裁剪，并恢复备份的原始窗口样式、坐标与取消置顶。
   - **支持无边框自由拖动**：
     - 开一个轻量后台线程，仅通过只读 API `GetAsyncKeyState(VK_MENU)` + `GetAsyncKeyState(VK_LBUTTON)` + `GetCursorPos` 检测，当用户按住 **`Alt + 鼠标左键`** 且鼠标在游戏窗口内时，用 `SetWindowPos(..., SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)` 丝滑拖动窗口；不按 Alt 时完全不影响游戏内正常点击与旋转角色。
   - **系统托盘支持**：点关闭按钮缩到右下角系统托盘（`NotifyIcon`），后台继续保持 `Alt + 左键` 拖动，托盘右键可切换黄金竖屏、一键还原、显示面板或彻底退出。

请直接给我完整的 `EndfieldPet.ps1` 和 `启动终末地桌宠.bat` 代码，并简要说明使用方法。
```
