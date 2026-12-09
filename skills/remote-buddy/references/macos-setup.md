# macOS 安装、权限与语音工具配置

适用系统：macOS 14 及以上（Apple Silicon 与 Intel 均支持）。

## 一、安装 Remote Buddy

### 1. 检测芯片架构并下载安装包

```bash
uname -m
```

- `arm64`（Apple Silicon）：下载 `Remote_Buddy_*_macOS_arm64.pkg`
- `x86_64`（Intel）：下载 `Remote_Buddy_*_macOS_intel.pkg`

官方下载入口：
- GitHub Releases：`https://github.com/zfdang/remote-buddy/releases`
- 官网下载镜像：`https://remote.zfdang.com/downloads/index.html`

每个 `.pkg` 安装包同时包含 **Remote Buddy.app** 与 **Remote Buddy Mic** 虚拟麦克风驱动。

### 2. 处理未公证拦截与执行安装

当前安装包未经过 Apple 公证，双击可能被 Gatekeeper 阻止。可选两种方式：

- **图形界面**：在「系统设置 → 隐私与安全性」底部点击「仍要打开」，或右键 `.pkg` 选择「打开」按向导安装。
- **命令行安装**（需管理员密码，请由用户确认执行）：
  ```bash
  ls ~/Downloads/Remote_Buddy_*.pkg
  # 替换为确认后的安装包文件名（切勿误选 Uninstaller 卸载包）
  sudo installer -pkg ~/Downloads/Remote_Buddy_<版本号>_macOS_<arm64|intel>.pkg -target /
  ```

> 首次安装或驱动版本变化时会短暂中断系统音频并重启 `coreaudiod`，属正常现象。

### 3. 验证安装结果

```bash
ls -ld "/Applications/Remote Buddy.app"
ls -ld /Library/Audio/Plug-Ins/HAL/RemoteBuddyMic.driver 2>/dev/null || \
  ls /Library/Audio/Plug-Ins/HAL/ | grep -i remote
```

确认 App 与虚拟麦克风驱动已就位后，打开 `/Applications/Remote Buddy.app`。

---

## 二、系统权限配置（引导流程）

Remote Buddy 在 macOS 上需要三项核心隐私权限，受 TCC 保护**无法通过命令行静默勾选**，可用以下命令直达设置页并引导用户完成：

| 权限 | 用途 | 一键打开设置页 |
|---|---|---|
| **蓝牙（Bluetooth）** | 连接遥控器并接收 BLE ATVV 语音流 | `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"` |
| **输入监控（Input Monitoring）** | 监听遥控器普通按键并执行按键映射 | `open "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"` |
| **辅助功能（Accessibility）** | 发送快捷键、语音触发键与自动聚焦聊天输入框 | `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"` |

### 常见权限排障

1. **权限假性失效（Permission Desync）**：
   - 表现：系统设置里明明已勾选 Remote Buddy，但 App 仍提示无权限或按键/快捷键无效。
   - **常规 TCC 状态不同步**：在对应隐私页先将 `Remote Buddy` 开关**关闭再重新开启**，必要时重启 Remote Buddy。
   - **签名变化或旧授权条目失效**（例如开发签名变化或手动覆盖安装后仍被拦截）：再在对应隐私页选中 `Remote Buddy` → 点底部 **`-` 号删除旧条目** → 点 `+` 重新添加 `/Applications/Remote Buddy.app` 并开启 → 退出并重新打开 Remote Buddy。
2. **G9N9N 短报文批次按键无反应**：
   - 批次 `26.7` / `26.0` / `0x011B` 等需要启用「蓝牙日志全键兼容」，并在「系统设置 → 通用 → 设备管理」安装对应的 `.mobileconfig` 描述文件。
   - 详情见 `devices/chromecast-g9n9n.md`。
3. **Karabiner-Elements 抢占遥控器**：
   - 若语音正常但普通按键全部失效，打开 Karabiner-Elements → Devices，取消勾选该遥控器的 **Modify events** 后重连。

### 检查运行日志

如权限或连接异常，可查看最新日志定位原因：

```bash
ls -lt ~/Library/Logs/RemoteBuddy/ | head -n 5
```

---

## 三、语音输入工具与麦克风设置

Remote Buddy 固定将遥控器音频输出到 **Remote Buddy Mic**（不回退到 BlackHole 或扬声器），本身不内置语音识别模型：

1. **麦克风选择**：在所用语音输入工具中优先选择「自动检测」或「自动选择」（方便交替使用电脑麦和遥控器）；若工具没有自动选项，手动选择 **Remote Buddy Mic**。
2. **语音快捷键**：在 Remote Buddy「输入法集成」中配置与输入工具一致的触发键（推荐默认 `Ctrl+Shift+R`，也可选 `Fn` 或自定义快捷键；全局快捷键类工具可开启「跳过输入法切换」）。
3. **常见工具要点**：
   - **微信输入法 / 豆包输入法 / 网易叭哥说**：App 内提供专用向导入口；豆包选「自动检测」可与键盘无缝交替。
   - **腾讯 Chatterfly**：仅支持按住说话，需开启全局快捷键。
   - **Voice Buddy（语音搭子）**：支持按住说话与点按切换，配合自动选麦或 `Remote Buddy Mic` + `Fn`。
   - **Typeless / Wispr Flow**：按工具自身的 Push-to-Talk 或单击切换方式，在 Remote Buddy 设置中匹配对应的触发模式。
   - **macOS 系统听写**：系统快捷键设为「按两下 🌐 键」，按住遥控器语音键时会自动连按两次 Fn 开始，松开后按一次 Fn 结束。

---

## 四、卸载方式

不要直接拖到废纸篓（会残留虚拟麦克风驱动）。从 Releases 下载 `Remote_Buddy_Uninstaller_*_macOS_universal.pkg` 运行卸载；如需保留个人设置和日志，在安装器中取消勾选个人数据删除项即可。
