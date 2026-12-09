---
name: remote-buddy
description: 帮助用户完成 Remote Buddy（遥控搭子）在 macOS 与 Windows 上的安装、系统权限配置与排障、语音输入工具集成，以及遥控器全局与分应用按键映射（单击/双击/长按）。当用户要安装、配置权限、连接遥控器、排查蓝牙/虚拟麦克风问题，或设置/生成某应用的按键映射方案时使用。
---

# Remote Buddy（遥控搭子）安装与配置助手

本 Skill 覆盖三个核心场景：**安装部署**、**系统权限与环境配置**、**遥控器与分应用按键映射**，支持 macOS（`zfdang/remote-buddy`）和 Windows（`zfdang/remote-buddy-windows`）。

## 第一步：识别平台与用户诉求

先确认用户的操作系统（macOS / Windows）和当前目标，按需读取对应参考文档，不要把无关平台的内容一次性塞给用户：

| 用户诉求 | 先读哪份文档 |
|---|---|
| macOS 安装、驱动、蓝牙/输入监控/辅助功能权限、G9N9N 描述文件、语音工具设置 | `references/macos-setup.md` |
| Windows 安装（绿色压缩包 / VB-CABLE）、管理员权限与蓝牙连接、语音工具设置 | `references/windows-setup.md` |
| 查看或修改 macOS 配置文件（`UserDefaults` / plist）与合法键值 | `references/macos-mapping-schema.md` |
| 获取或定制按键映射方案（全局基线 + 分应用差异） | `mappings/default.md` + `devices/<设备>.md` + `apps/<应用>.md` |

## 核心安全规则

1. **权限边界**：macOS 的蓝牙、输入监控、辅助功能受系统 TCC 保护，**无法通过脚本静默授权**；只能检测状态、用系统设置 URL 直达对应页面，并引导用户手动勾选后验证。
2. **改配置前先备份**：修改 macOS `com.zfdang.remote-buddy` 配置前，必须先通过 `defaults export` 备份当前配置，退出 Remote Buddy 后再写入，写入后重启并经 `defaults export` 读回校验（同时检查 `~/Library/Logs/RemoteBuddy/` 是否出现 `SETTINGS decode_failed`；若需恢复，先退出 App 再用 `defaults import` 还原）。
3. **不要猜设备型号**：写入或推荐具体键位前，先识别当前遥控器型号（G9N9N / 小米 2 / T1）；无法识别、型号未知或存在多台设备时，先向用户确认，不要默认按小米处理。
4. **严格遵守 macOS 映射 Schema**：
   - `buttonBindings` 仅接受动作字符串；写成对象会导致解码失败并重置配置。
   - 自定义快捷键必须嵌套书写：`{"action":"customShortcut","shortcut":{"keyCode":N,"modifierFlagsRawValue":M,"keyLabel":"..."}}`，不得平铺字段。
   - 不要主动覆盖方向键、电源、音量的默认连发（`repeatSingleClick`）；读取现有分应用配置时须保留其内置值（如 G9N9N 的 Safari / Chrome 内置配置会显式将 `power` 长按设为 `disabled`）。
   - 方向键不配置双击，避免引入单击判定延迟并抑制连续点击。

## 标准工作流

### 场景 A：全新安装与初始化
1. 按操作系统读取 `references/macos-setup.md` 或 `references/windows-setup.md`。
2. 检测芯片/系统架构与依赖（macOS：Apple Silicon vs Intel；Windows：下载解压自包含绿色 zip，在应用内安装 VB-CABLE 并重启），引导下载并安装对应版本。
3. 校验安装结果与虚拟麦克风设备（macOS：`Remote Buddy Mic`；Windows：`VB-CABLE`）。
4. 引导完成系统权限授予与遥控器蓝牙配对。
5. 协助配置语音输入工具（推荐优先选「自动检测/自动选择」，无自动选项时选虚拟麦克风）并完成试说测试。

### 场景 B：权限配置与环境排障
1. 按操作系统读取对应 setup 文档中的权限检查清单。
2. 帮用户直达系统隐私设置页（macOS 使用 `open "x-apple.systempreferences:..."`；Windows 使用 `ms-settings:`）。
3. 排查常见问题：macOS 升级/重装后的 TCC 权限假失效（常规先关闭再重开对应开关并按需重启；签名变化或旧条目失效时再 `-` 移除后重新添加）、G9N9N 短报文批次缺少 `.mobileconfig` 描述文件、Karabiner-Elements 抢占设备等。

### 场景 C：按键映射与分应用配置
1. **识别设备**：在 macOS 上按 `references/macos-mapping-schema.md` 读取 `selectedRemoteProfileID` 与 `remoteDeviceProfiles` 确定 `model`，再读取对应的 `devices/<设备>.md`。
2. **确认方案**：以 `mappings/default.md` 为基线，叠加对应 `apps/<应用>.md`，并按目标 `devices/<设备>.md` 的可映射键位过滤或重映射（例如非小米设备跳过 `tv` / `menu`，T1 不覆盖直通的方向与 OK 键）。如果用户只需要参考方案，直接输出推荐键位，不改动本地配置；如果用户提出自定义需求，仅修改指定按键，其余保持不变。
3. **安全写入（macOS）**：`defaults export` 备份 → 退出 Remote Buddy → 读出完整 `remoteDeviceProfiles` 数组并仅合入目标 profile / `applicationButtonProfiles` 对应条目（保留其它遥控器与已有字段）→ 查找目标应用 `CFBundleIdentifier` → 写回完整数组 → 重启 App 并对照 diff 与日志校验。
4. **交付结果**：向用户列出最终生效的键位表，以及恢复默认基线的方法。

## 目录索引

| 路径 | 说明 |
|---|---|
| `references/macos-setup.md` | macOS 安装、虚拟麦克风、TCC 权限与语音工具配置 |
| `references/windows-setup.md` | Windows 安装、VB-CABLE、系统权限与配置指南 |
| `references/macos-mapping-schema.md` | macOS `com.zfdang.remote-buddy` 存储结构、合法动作、修饰键与 keyCode |
| `mappings/default.md` | 通用推荐基线：全局三档 + 常见应用差异 |
| `devices/<设备>.md` | 各型号遥控器键位、语音方式与硬件注意；新增设备参考 `_template.md` |
| `apps/<应用>.md` | 各应用分应用映射推荐；新增应用参考 `_template.md` |
