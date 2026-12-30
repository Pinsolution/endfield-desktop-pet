# Endfield Desktop Pet · 明日方舟：终末地 无损竖屏桌宠

<p align="center"><img src="assets/endfield-pet.png" width="128" alt="Endfield Desktop Pet icon"></p>

将《明日方舟：终末地》（Arknights: Endfield）PC 端最小窗口化后，**无损裁剪成圆角竖屏桌面挂件**的 Windows 原生小工具（终末地工业机能风 WPF 界面）。

<p align="center"><img src="assets/preview.jpg" width="420" alt="效果图：圆角竖屏桌宠停靠在桌面右下角"></p>
<p align="center"><sub>实际效果：游戏原生 640×480 窗口 → 黄金竖屏裁剪（左25% / 右21%）+ 圆角 + 右下角置顶</sub></p>

> **核心特色：零黑屏 · 零依赖 · 启动无黑窗 · 不注入进程 · 不改游戏文件 · 裁掉区域鼠标穿透 · 支持 `Alt + 左键` 自由拖动**

---

## 功能一览（v1.1.0）

- **黄金竖屏预设**：默认 **左裁 25% / 右裁 21%**（实测干员 3D 展示界面最均衡的立绘比例），另附对称竖屏（22%/22%）与完整无边框
- **实时无损微调**：左裁剪 %、右裁剪 %、圆角半径（0~44px）滑动即刻生效，自动裁掉去标题栏后的底部黑边
- **透明度调节（实验性）**：支持 30%~100% 透明度滑块（部分 DirectX 窗口低于 100% 时若出现异常，拉回 100% 即恢复）
- **鼠标穿透模式**：开启后整个桌宠不响应点击，彻底防误点；可从右下角托盘一键关闭，且 `Alt + 左键` 拖动依然有效
- **记住拖动位置**：按住 `Alt + 鼠标左键` 拖到屏幕任意位置后自动保存坐标，下次套用直接回到该位置（点四角停靠按钮可重置）
- **多套配置（Profiles）**：不同干员/场景各存一套裁剪与位置参数，左键一键切换、右键删除
- **中英文切换**：点击右上角 `EN / 中` 实时切换界面与托盘语言
- **单实例防多开 + 系统托盘**：重复双击直接唤醒已有面板；点 `_` 缩到托盘，点 `X` 直接退出（裁剪效果保留，仅停止 `Alt` 拖动）
- **手动检查更新**：页脚点击「检查更新」异步查询 GitHub 最新 Release

---

## 快速使用

### 方式 A：直接下载单文件 `.exe`（最省事）
1. 前往 [Releases](https://github.com/Pinsolution/endfield-desktop-pet/releases/latest) 下载 **`EndfieldDesktopPet.exe`**。
2. 先通过官方启动器打开《明日方舟：终末地》，在画质设置里切换到 **窗口模式** 并选择最小分辨率（如 `640×480` 或 `800×600`），进入干员 3D 展示界面或照相模式。
3. 双击 `EndfieldDesktopPet.exe`（自动 UAC 提权、全程无命令行黑窗），点击 **「▶ 黄金竖屏桌宠」** 即可！

> ⚠️ **关于杀毒软件提示**：`EndfieldDesktopPet.exe` 使用开源工具 `ps2exe` 将纯文本 PowerShell 脚本封装为可执行文件，部分杀软/Windows Defender 可能会对 `ps2exe` 壳产生误报。如果不放心，请直接使用下方的**源码脚本版**或**AI 提示词版**。

### 方式 B：纯源码脚本版（零封装、一眼审计）
1. 点击右上角 `Code` → `Download ZIP` 并解压。
2. 双击 **`启动终末地桌宠.vbs`**（通过 Windows 原生 `wscript` 隐藏启动 PowerShell，**全程不闪黑窗**）。

### 方式 C：AI 提示词版（自己让 AI 从零写）
由于游戏进程带高权限，调整其窗口的工具必须申请管理员权限（UAC）。如果你不放心直接运行网上下载的脚本，直接打开 **[AI_PROMPT.md](./AI_PROMPT.md)**，把提示词复制给 ChatGPT / Claude / Gemini / Cursor，当场生成一份完全透明、自己信任的本地脚本。

---

## 安全声明

- 本工具完全开源，**不读取/修改游戏内存、不注入 DLL、不挂全局钩子、不发送模拟键鼠输入（无防 AFK 挂机脚本）、不修改游戏目录与注册表**；
- 仅调用 Windows 官方标准窗口排版 API（`SetWindowLongPtr` / `SetWindowPos` / `SetWindowRgn` / `SetLayeredWindowAttributes`）。

---

## Roadmap

- [ ] **自定义透明 PNG 相框叠加层**：将游戏内相框素材作为穿透悬浮层叠在桌宠外围
- [ ] **更多官方界面演示 GIF**

## License

[MIT](./LICENSE)
