# Windows 安装、权限与环境配置

Windows 10/11 使用同源开源项目 **[Remote Buddy for Windows](https://github.com/zfdang/remote-buddy-windows)**（基于 .NET 10 LTS C# / WPF + VB-CABLE 构建的**自包含单文件绿色版**，支持 ATVV 协议与 G9N9N / 小米遥控器等设备按键映射）。

## 一、环境检查与安装

### 1. 检查基础环境与虚拟驱动（PowerShell）

官方 Release（`Remote_Buddy_Windows_*_x64.zip`）为自包含单文件绿色压缩包，**无需另装 .NET 运行库**（仅当用户自行从源码构建时才需要 .NET 10 SDK）。

```powershell
# 检查系统架构与版本
[System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
(Get-CimInstance Win32_OperatingSystem).Caption

# 检查是否已安装 VB-CABLE 虚拟音频设备
Get-PnpDevice -Class AudioEndpoint -Status OK 2>$null |
  Where-Object { $_.FriendlyName -match "CABLE" } |
  Select-Object FriendlyName, Status
```

### 2. 下载与安装步骤

1. **下载并完整解压 Remote Buddy for Windows**：
   - 前往 [官网下载页](https://remote.zfdang.com/downloads/index.html#platform-windows) 或 [GitHub Releases](https://github.com/zfdang/remote-buddy-windows/releases/latest) 下载最新 `Remote_Buddy_Windows_*_x64.zip`。
   - **完整解压**到固定目录（例如 `D:\Tools\RemoteBuddy`）；如果打算启用管理员权限开机自启，建议放到仅管理员可写的受控目录（如 `C:\Program Files\RemoteBuddy`）。
2. **运行 `RemoteBuddy.App.exe`（按场景决定是否以管理员身份运行）**：
   - 首次运行若触发 Windows Defender SmartScreen，点击「更多信息 → 仍要运行」继续。
   - **建议以管理员身份运行的场景**（不限于）：
     - 需要 **BthPort ETW** 捕获（Chromecast G9N9N 普通键，以及小米 RC003 的返回、音量 ± 键）；
     - 使用 **豆包输入法 / 客户端** 或 **腾讯 Chatterfly**（它们会忽略 `SendInput`，必须管理员身份运行由 App 自动准备签名 USB/IP 驱动并激活虚拟键盘）；
     - 需要跨越 **UIPI** 权限隔离向管理员终端或提权窗口注入快捷键；
     - 在向导内安装驱动或重启异常的蓝牙适配器。
3. **在应用内安装 VB-CABLE 虚拟麦克风并重启 Windows**：
   - 在首次设置向导第 2 步或主界面「权限与驱动」中点击**「安装 VB-CABLE」**（应用会优先从官网镜像下载固定校验的 `VBCABLE_Driver_Pack46.zip`，并支持 VB-Audio 官网回退），在安装器中选择 `Install Driver` 后**重启电脑**。
   - 若安装后系统扬声器无声，点击任务栏音量图标，将 Windows 默认**播放输出设备**从 `CABLE Input` 切回你的物理扬声器或耳机。

---

## 二、Windows 权限、蓝牙连接与系统设置

Windows 无需像 macOS 那样逐项授予 TCC 辅助功能/输入监控权限，但需确认以下流程与系统设置：

| 检查项 | 说明 | 快速打开命令（PowerShell / Win+R） |
|---|---|---|
| **蓝牙配对与 App 内连接** | 先在 Windows 蓝牙设置中完成配对（或通过向导扫描），随后**务必在向导或「遥控器连接」页点击对应设备的「连接」**才能建立 ATVV 语音通道 | `Start-Process ms-settings:bluetooth` |
| **麦克风隐私权限** | 确保「允许桌面应用访问你的麦克风」已开启，否则输入法无法接收虚拟麦克风音频 | `Start-Process ms-settings:privacy-microphone` |
| **声音输入/输出设备** | 确认 VB-CABLE 未被禁用，且系统默认扬声器未被意外改成 `CABLE Input` | `Start-Process ms-settings:sound` |

### 权限与拦截排障

1. **蓝牙已配对但不能语音 / 普通键无响应**：
   - 仅在 Windows 系统蓝牙里完成配对不够，必须在 Remote Buddy 向导或「遥控器连接」页点击**「连接」**建立 ATVV 服务；若 G9N9N 普通键或 RC003 返回/音量键无响应，请确认以管理员权限运行以便启用 BthPort ETW。
2. **UAC / UIPI 提权隔离问题（管理员窗口无响应）**：
   - 如果当前前台窗口是以「管理员身份」运行的（例如管理员终端/任务管理器），普通权限运行的 Remote Buddy 发送 `SendInput` 会被 UIPI 拦截，需以管理员身份运行 Remote Buddy。
3. **输入法音频源**：
   - 在语音输入工具中优先选「自动检测/自动选择」，无自动选项时选择 **CABLE Output (VB-Audio Virtual Cable)**；不要把系统默认播放设备长期留在 `CABLE Input` 上。

---

## 三、按键映射与分应用配置

- 推荐的按键分配逻辑（全局基线 + 各设备物理键位差异 + 分应用覆盖思路）可参考本 Skill 的 `mappings/default.md`、`devices/` 和 `apps/`（**Windows 端请以实际设置界面支持项与实测为准**）。
- **分应用覆盖配置方式**：
  - 在 Windows 版设置界面的「按键映射 → 应用范围」中，通过「选择已安装应用」从桌面应用或 Microsoft Store 应用列表中添加目标程序（或点「浏览」手动指定 `.exe`），再配置独立映射；要停用某项动作，直接清除对应单击/双击/长按设置即可（Windows 版已移除按键映射总开关）。
- **跨平台快捷键参考注意**：
  - macOS 的 `Command (⌘)` 组合键在 Windows 上可参考替换为 `Ctrl`（例如 `Cmd+W` → `Ctrl+W`、`Cmd+N` → `Ctrl+N`、`Cmd+Shift+I` → `Ctrl+Shift+I`），但不同应用实际快捷键可能不同，需以 Windows 端实测为准。
- **存储差异**：
  - `references/macos-mapping-schema.md` 仅适用于 macOS 版的 `UserDefaults` plist 存储；在 Windows 端请直接在 Remote Buddy for Windows 设置界面的「按键映射」中配置，或对照 Windows 仓库当前的配置格式编辑。
