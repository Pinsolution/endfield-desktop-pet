# AI 提示词版（Prompt Edition）

因为《明日方舟：终末地》游戏进程以管理员权限运行，Windows 安全机制（UIPI）要求调整其窗口的工具也必须具备管理员权限。

如果你**不放心直接运行别人写好的脚本或打包的 exe**，可以直接复制下方整段提示词，发送给 **ChatGPT / Claude / Gemini / DeepSeek / Cursor** 等任意 AI，让它为你现场从零生成一份完全透明、零依赖的本地脚本！

---

## 复制以下提示词发给 AI

```markdown
请帮我写一个纯 Windows 原生零依赖的 PowerShell WPF 工具（单文件 `EndfieldPet.ps1` + 一个不闪黑窗的 `启动终末地桌宠.vbs`），用来把正在运行的《明日方舟：终末地》（窗口标题为 `Endfield`、进程名为 `Endfield`）最小化窗口无损变成一个“圆角竖屏桌面挂件 / 桌宠”。

请严格遵循以下技术要求与安全边界：

1. **安全与零黑屏原则（核心）**：
   - 严禁读取或修改游戏内存、严禁 DLL 注入、严禁使用 `SetWindowsHookEx` 全局钩子、严禁发送模拟键鼠输入（不做防 AFK）、严禁修改游戏文件或注册表。
   - 严禁强行修改游戏窗口的真实渲染分辨率（否则游戏引擎会拦截弹回或黑屏）。
   - 采用 Windows 原生 `user32.dll` / `gdi32.dll` API：
     - 用 `SetWindowLongPtr` 去掉 `WS_CAPTION | WS_THICKFRAME | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU | WS_BORDER` 标题栏与边框；
     - 用 `GetClientRect`（以及在已去标题栏时用 `AdjustWindowRectEx` 反推）获取游戏**真实渲染客户区大小**，自动裁掉去标题栏后底部残留的黑边；
     - 用 `CreateRoundRectRgn` + `SetWindowRgn` 对窗口做**透明圆角裁剪**，裁掉的区域自动透明且鼠标穿透；
     - 调用 `SetProcessDpiAwarenessContext((IntPtr)(-4))` 开启 Per-Monitor V2 DPI 感知，确保 2K/4K 缩放下裁剪坐标与停靠精准不偏移。

2. **无黑窗启动与单实例保护**：
   - 提供 `.vbs` 启动器用 `WScript.Shell.Run(..., 0, False)` 隐藏启动 PowerShell；脚本内自提权时也设置 `WindowStyle = Hidden`，全程不闪命令行窗口。
   - 提权前用命名 `Mutex` + `EventWaitHandle`（赋予 WorldSid 权限以跨普通/管理员权限通信）实现单实例保护：重复双击不会多开、也不会重复弹 UAC，而是直接把已运行的面板唤醒到前台。

3. **终末地工业机能风 WPF 界面与完整功能**：
   - 无边框暗黑工业风 UI（哑光黑 `#0E1014` 点阵网格底 + 工程亮黄 `#FFE600` 高亮 + 警示斜纹分割线），点 `_` 缩到右下角托盘，点 `X` 直接退出（裁剪效果保留，仅停止拖动）。
   - **一键预设**：主打 `黄金竖屏（左25% / 右21%，圆角24px）`、对称竖屏（22%/22%）、完整无边框（0%）。
   - **实时微调**：左裁剪 %、右裁剪 %、圆角半径 px、透明度（30%~100%，通过 `WS_EX_LAYERED` + `SetLayeredWindowAttributes` 实现，100% 且未开启穿透时移除该样式）；两个开关：`始终置顶`、`鼠标穿透（WS_EX_TRANSPARENT，托盘右键也可关闭）`。
   - **多套配置（Profiles）**：支持输入名称保存当前裁剪/透明度/位置为配置卡片，左键套用、右键确认删除，持久化到 `%LOCALAPPDATA%\EndfieldDesktopPet\config.json`。
   - **自由拖动与位置记忆**：开一个轻量后台线程，仅通过只读 API `GetAsyncKeyState(VK_MENU)` + `GetAsyncKeyState(VK_LBUTTON)` + `GetCursorPos` 检测，按住 **`Alt + 鼠标左键`** 拖动窗口；松手时自动记录可见区域坐标并保存，下次套用直接回到拖动位置（点四角按钮可恢复角落停靠）。
   - **中英文切换**：右上角按钮一键切换中/英界面与托盘菜单。
   - **手动检查更新**：底部按钮异步查询 GitHub `releases/latest` 并在有新版本时提示下载。
```
