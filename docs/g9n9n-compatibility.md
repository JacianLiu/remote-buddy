# G9N9N 语音与按键使用指南

更新日期：2026-12-09。市面上的 G9N9N 遥控器即使 VID/PID 同为 `18D1:9450`、DIS 型号同报 `A0`，**甚至连 `HID 版本` 同为 `0x0110`**，在不同硬件修订或固件版本下，macOS 公开 `IOHID` 层收到的普通按键行为以及 ATVV 长录音保活表现也存在显著分化。**现在 Remote Buddy 已通过两种接入途径完整支持已知 G9N9N 批次**——区别仅在于原生兼容批次走免配置的标准系统 HID，而短报文被 macOS 丢弃的批次通过可选蓝牙日志描述文件（`.mobileconfig`，默认关闭）在内存中恢复报文，最终都可获得相同的 14 键映射与语音体验。Remote Buddy 会读取并在「遥控器连接」页展示 **HID 版本**（来自蓝牙 `PnP ID 0x2A50` 与公开 `IOHID kIOHIDVersionNumberKey`）、固件版本、硬件修订以及当前设备标注的「按键接入方式」：

| 已知 HID / 固件批次 | 普通按键报告格式与长度 | macOS 系统层识别表现 | Remote Buddy 处理方式与支持结果 |
| --- | --- | --- | --- |
| **HID 版本 `0x0110` / 固件 `26.2`**（`PVT/MP`） | Report ID `1`，描述符 3 字节、固件实际发完整 3 字节索引格式（如松开 `01 00 00`） | 单键按下与松开均正常通过 `BTLEServer` 上送公开 `IOHID` | **完全支持 · 原生 HID（标准系统 HID，无需描述文件）**：<br>开箱即用；支持 ATVV 语音键（含智能切换，支持借助 `MIC_EXTEND` 保活突破 60 秒上限，主机停麦上限可在「通用」设置 3–30 分钟、默认 5 分钟）+ 全部 14 颗普通按键的单击、双击、长按、连发与常用语 |
| **DIS `A0` / 固件 `26.7`** | Report ID `1`，描述符 2 槽位（含 ID 3 字节），单键按下/松开固件仅发送 **1 字节**（`03` / `00`）；同时按两键发 2 字节（`03 0B`） | 单键与松开被 `BTLEServer` 丢弃，无法走原生单键 `IOHID` | **完全支持 · 蓝牙日志恢复（`.mobileconfig`，默认关闭）**：<br>主动开启开关、安装限定 `com.apple.bluetooth` 的内置 `.mobileconfig` 并确认生效后，从 `BTLEServer` 日志恢复 1 字节短包，解锁全部 14 颗普通按键 + ATVV 语音与智能切换（是否通过 `MIC_EXTEND` 突破 60 秒待该批次长时真机验证） |
| **`HID 0x0110` / 固件 `26.0`**（`CR PVT/MP`，见 [#256](https://github.com/zfdang/remote-buddy/issues/256)） | 最大输入报告 3 字节；公开 `IOHID` 仅能收到双键组合，单键未进入公开 `IOHID` | 单键按下与松开未进入公开 `IOHID`（现象与 `26.7` 相同） | **完全支持 · 蓝牙日志恢复（`.mobileconfig`，默认关闭）+ 原生 ATVV 语音**：<br>开启开关并安装内置 `.mobileconfig` 后由蓝牙日志恢复通道处理全部 14 颗普通按键，ATVV 语音与智能切换可用（是否通过 `MIC_EXTEND` 突破 60 秒待该批次长时真机验证） |
| **DIS `A3` / 固件 `26.0`**（韩国产 `CR PVT/MP`，`18D1:9450`，`HID 0x0110`，见 [remote-buddy-windows#118](https://github.com/zfdang/remote-buddy-windows/issues/118)） | Windows probe 实测 `attr=0x0046` 发送 1 字节索引（如主页 `0A` / 松开 `00`）；ATVV v1.0 `frame_size=240` / 16 kHz，**不发 `0x08` 直接发送 `0x04 03 02 <sid> -> 0x00 02`** | 1 字节短报告在 macOS 会被 `BTLEServer` 丢弃（需 `.mobileconfig` 日志恢复）；语音端不发 `StartSearch (0x08)` 而直接推流 `AudioStart (0x04)` | **待真机验收 · 智能切换双路径已适配**：<br>Windows 与 macOS 均已适配“跳过 `0x08` 直接 `0x04`”路径并按实际音频起止时间判定短按/长按；主机 `MIC_OPEN (0x0C 00 -> 0x04 00 02 00)` 正常（实测 129 包 / 3843 ms）。全键与 macOS 端真机验收待补 |
| **HID 版本 `0x011B`**（`zhuhai_jieli` 杰理方案兼容款，常见 DIS `HID_MOUSE` / `0.0.1` / `CR PVT/MP0.0.1`，详见 [brightac/remote-buddy#7](https://github.com/brightac/remote-buddy/issues/7) 与 [#280](https://github.com/zfdang/remote-buddy/issues/280)） | Report ID `2`（小端 16-bit consumer usage），描述符声明不含 ID 为 3 字节、固件实际仅发 **2 字节**（如按下 `42 00`、松开 `00 00`） | 因实际长度与描述符不符，**所有普通按键报告均在 macOS `BTLEServer` 层被丢弃** | **完全支持按键 · 语音受约 60 秒上限与短按延时特性限制**：<br>安装内置 `.mobileconfig` 启用蓝牙日志后直接解析 Report ID 2 的 14 键编码，提供与原生设备一致的 14 键映射、双击/长按/连发；ATVV 长按语音可用（首包音频约 `351–364 ms` 到达），实测（[#280](https://github.com/zfdang/remote-buddy/issues/280)）主机 `MIC_OPEN` 约 **60.6 秒**静默断流且 `MIC_EXTEND` 无效；此外 `2026-11-28` 用户日志显示该固件快速短按会发 `0` 音频包并延迟到 **`1.28–1.30 秒`** 才发 `AUDIO_STOP`（已由 PR #302 引入并在后续调整为 `1.0–1.5 秒` 零音频兼容窗口，待真机终验） |
| **DIS `ZTKA-IR57` / `V3.4.2.1`**（Telink 泰凌微方案兼容款，PnP `18D1:9451`，广播名 `Google TV Remote`，见 [#374](https://github.com/zfdang/remote-buddy/issues/374)） | Report ID `2`（2 字节紧凑键码 `01`–`0D`）、音量键走 Report ID `1`（6 字节 `01`/`02`）；ATVV 语音走 **8 kHz IMA-ADPCM + 134 字节帧（含 6 字节帧头）** | 在 macOS Tahoe 仅通过蓝牙“附近设备”建立 BLE GATT 连接，无可用公开 `IOHIDDevice` | **待真机验收 · 蓝牙日志恢复（`.mobileconfig`，默认关闭）+ 8 kHz ATVV 适配**：<br>通过 DIS `2A24 = ZTKA-IR57` 与 GY3LE 区分并按 G9N9N 外观接入，即使无 `IOHIDDevice` 也可凭 BLE 外设 UUID 绑定从 `BTLEServer` 日志恢复全部 14 颗普通按键，同时将 8 kHz 134 字节帧头 ADPCM 升采样至 16 kHz 输出；全键手感与 8 kHz 语音音质待真机验收 |

> **两种接入途径与新批次说明**：
> - Remote Buddy 对 G9N9N 的已知批次统一提供完整单键与语音支持，**区别仅在接入途径**：**原生 HID（Standard System HID）** 与 **蓝牙日志恢复（`.mobileconfig`）**。
> - `26.7` / `26.0` / `0x011B` 等无法走原生单键 `IOHID` 的批次，在添加设备向导中开启「蓝牙日志全键兼容」并安装内置 `.mobileconfig` 描述文件后，即可完成单键验证并使用全部普通按键；未安装时仅语音可用。
> - 理论上通过蓝牙日志恢复可以绕过 macOS 系统 HID 层的限制，支持任何类型的硬件；但如果遇到此前未见过的特殊版本硬件或新固件，仍需单独适配其报文格式。
> - 连上 Mac 后，可在 Remote Buddy **设置 → 遥控器连接 → 硬件信息网格** 查看 **`HID 版本`**（例如 `0x0110` 或 `0x011B`）、固件版本、硬件修订以及明确标示的「按键接入方式」。
> - 若不愿安装 `.mobileconfig` 描述文件，请购买已实测原生支持的 `0x0110 / 固件 26.2` 批次或其他原生支持的遥控器。

G9N9N 兼容款众多，同为 VID/PID `18D1:9450`、DIS 型号 `A0` 甚至同为 `HID 版本 0x0110` 的设备，仍可能属于上述不同固件或硬件表现。购买与版本识别请查看[设备页面](https://remote.zfdang.com/device.html)；型号名称、相同 VID/PID 或单一 HID 版本号都不能代替实际单键按键测试。

## 已知型号速查（收到 probe 报告时先对照此表）

上面按 HID / 固件批次展开，下表按**产品型号**汇总目前见过的 Google ATVV 遥控器。GY3LE 与 #374 ZTKA-IR57 批次的 VID/PID 完全相同；代码暂以 DIS `2A24`（probe 报告里的 `model_number_2A24`）做默认区分，但实测中也已见到 `2A24=ZTKA-IR57` 出现在不支持的 GY3LE 外壳高仿样机（固件 `26.5` / `V1.02`）上，因此仅凭 `2A24` 不能保证与 #374 兼容款行为一致；小米 RC001/RC003、T1-Remote 与 Apple Siri Remote 属于其他协议族，不在本文档范围。每条结论对应的用户报告、原始 probe 数据与不支持反例见 [Probe 检测遥控器台账](probe-detected-remotes.md)。

| 型号 | VID / PID | DIS `2A24`（`model_number_2A24`） | 普通按键格式 | 语音格式 | 接入方式 | 证据状态 |
| --- | --- | --- | --- | --- | --- | --- |
| **Chromecast Voice Remote（G9N9N）** | `18D1:9450` | 常见 `A0` / `A3`（也有 `0.0.1` / `HID_MOUSE` 等兼容款） | Report ID `1` 索引式或 Report ID `2` consumer usage，批次间长度分化 | 16 kHz IMA-ADPCM / ATVV（部分批次如 `A3 / 26.0` 跳过 `0x08` 直接发 `0x04`） | 原生 HID（`0x0110 / 26.2`）或 `.mobileconfig` 蓝牙日志恢复（`26.7` / `26.0` / `A3 26.0` / `0x011B`） | 已实测，完整支持（`A3 / 26.0` 真机验收中），详见上表 |
| **Google TV Streamer Voice Remote（GY3LE）** | `18D1:9451`（用户自报） | 尚无 probe 报告，无实测值 | 未实测；代码按 G9N9N 的 indexed consumer 表处理 | 未实测；按 16 kHz ATVV 处理 | 代码按 `.googleStreamerVoiceRemote` 接入 | 仅有 [#365](https://github.com/zfdang/remote-buddy/issues/365) 用户自报 VID/PID 与广播名，无 probe、无受控抓包，详见 [GY3LE 公开资料研究](gy3le-public-research.md) |
| **ZTKA-IR57**（G9N9N 外壳兼容款，Telink 方案） | `18D1:9451` | `ZTKA-IR57` | Report ID `2` 紧凑 2 字节码 `01`–`0D`，音量走 Report ID `1` 6 字节 | 8 kHz IMA-ADPCM / 134 字节帧（含 6 字节帧头） | 无公开 `IOHIDDevice`，BLE GATT + `.mobileconfig` 日志恢复 | [#374](https://github.com/zfdang/remote-buddy/issues/374) probe 实测；真机验收中 |

判断规则（对应 `G9N9NProtocol.resolveGoogleStreamerModel`）：

- `model_number_2A24=ZTKA-IR57` → 判为 `.chromecastVoiceRemote`（按 #374 紧凑键码 + 8 kHz 语音处理；注意不支持的 GY3LE 外壳高仿样机 `FW 26.5 / V1.02` 同样报此值，详见 [Probe 检测遥控器台账](probe-detected-remotes.md#已知不支持的反例--仿制样机)，因此不能仅凭 `2A24=ZTKA-IR57` 判定设备一定能按 #374 兼容款正常工作，仍需以实际按键与语音测试为准）。
- `18D1:9451` 且 `2A24` 为其他值 → 判为 `.googleStreamerVoiceRemote`（GY3LE，indexed consumer 键码 + 16 kHz 语音）。
- `2A24` 读取失败会回退成 GY3LE，日志里可查 `BLE MODEL fallback=google_streamer_voice_remote reason=...`；此时若按键全失效，优先怀疑这条回退路径。

**已知问题（Windows）**：G9N9N 兼容款（HID `0x011B`）的 Home 键映射为显示桌面／任务视图时，系统原生 Browser Home（`VK_BROWSER_HOME 0xAC`）行为会同时触发打开浏览器首页，出现原生功能与应用映射并存的现象（见 [#377](https://github.com/zfdang/remote-buddy/issues/377) 及 issue 附件的 `app.log`）。这是 Raw Input 旁路监听不拦截原生按键所致，不属于按键映射失效。

本次验证的原生完全支持样机（`0x0110 / 固件 26.2`）由项目维护者实际购买并验证，[购买链接（拼多多，实购约 ¥15）](https://mobile.yangkeduo.com/goods.html?ps=wI005ehWCi)（不同批次卖家的固件与硬件修订可能随时变更，仍请以上手向导实测为准）。

## 首次设置与接入判断

1. 在 macOS 蓝牙设置中连接遥控器；配对时同时按住返回和主页约 3 秒。
2. 在向导选择 G9N9N，先**单按 OK 键**测试：
   - **若原生 `IOHID` 收到单键输入**：自动判定为**原生完全支持**，随后依次单按三个不同的普通按键即可进入语音配置。
   - **若单按无反应**：可在向导中直接主动开启**「启用蓝牙日志全键兼容（需安装 `.mobileconfig` 描述文件）」**，点击打开内置描述文件并在「系统设置 → 通用 → 设备管理」完成安装后，单按 OK 键。如果向导收到单键，会标记为**蓝牙日志描述文件接入**，再按提示测试其他按键。

## 按键映射

在「按键映射」选择 G9N9N 并开启开关。应用提供 14 颗普通按键的配置，日志恢复批次需要确认各键能被识别：

- 方向、OK、返回、主页、静音、音量加减、YouTube、Netflix、输入源和电源共 14 颗普通按键均可配置单击、双击、长按与单键常用语。YouTube 默认上一首，Netflix 默认下一首，输入源默认播放／暂停；均支持自定义。
- 设备硬件信息网格会明确标出该设备通过「标准系统 HID（原生）」还是「蓝牙日志描述文件 (.mobileconfig)」实现按键接入。

语音键始终固定用于遥控器麦克风，电量服务有读数时设备卡片显示电量百分比。

## 语音操作

默认支持**智能切换（点按免提）**：短按 Google Assistant 语音键并松手后保持免提收音（再按语音键或按其他键停止），长按超过 0.7 秒则松手即停；也可在「遥控器连接」设置中切换为纯「按住说话」。智能切换按能力位统一适配所有支持智能切换的 Google ATVV 遥控器（`G9N9N`、`GY3LE`、`ZTKA-IR57`；不影响 `T1-Remote`、小米 `RC003` 与纯「按住说话」模式），同时兼容 `0x08 (StartSearch) -> MIC_OPEN -> 0x04 (AudioStart)` 与直接发送 `0x04 (AudioStart)`（如 `A3 / 26.0`、部分 `0x011B`）两条语音启动路径，默认按**实际音频流时长（`AudioStart` 至 `AudioStop` 的流持续时间，而非物理按键总按住时长；若 `0x08 -> MIC_OPEN -> 0x04` 握手存在明显 BLE 往返延迟，实际音频流不足 `0.7s` 的短暂按住也会进入免提）**判定短按/长按；仅 `HID 0x011B` 额外保留 `1.0–1.5s` 零音频延迟短按兼容窗口作为单独例外。音频由遥控器麦克风送入 Remote Buddy Mic 再交给所选输入工具识别。

**会话时长与 60 秒保活（按批次而异）**：Remote Buddy 在录音期间会每 10 秒发送 `ATVV MIC_EXTEND` 保活信号，并在到达主机默认约 5 分钟保护上限（可在「通用」设置调整为 3 / 5 / 10 / 15 / 30 分钟）时自动停麦；但是否真正能够突破 60 秒取决于对应批次固件是否响应 `MIC_EXTEND`：

- **`0x0110 / 固件 26.2`**（`Google Inc.`）：已验证通过 `MIC_EXTEND` 保活可突破 60 秒限制并持续至主机设置上限（智能切换与按住说话均可用；主机保护性自动停麦时长可在「通用」设置 3–30 分钟、默认 5 分钟）。
- **`HID 0x011B`**（`zhuhai_jieli` 杰理方案兼容款，DIS `HID_MOUSE / 0.0.1 / CR PVT/MP0.0.1`，详见 [#280](https://github.com/zfdang/remote-buddy/issues/280)）：社区实测显示固件会忽略 `MIC_EXTEND`，主机 `MIC_OPEN` 开麦在约 **60.6 秒**静默断流且不发 `AUDIO_STOP`；当前版本尚未实现主机端分段关麦重开，因此 `0x011B` 的单次连续录音仍受约 **60 秒**上限限制。另经 `2026-11-28` 用户实测，该批次快速短按后固件不发送音频帧并将 `AUDIO_STOP` 延迟至 **1.28–1.30 秒**才上报，Remote Buddy 仅针对 `0x011B` 的零音频延迟停止窗口（`1.0–1.5 秒`）判定重开免提（若按住超过 ~`1.4 秒` 则在 `351–364 ms` 后正常传出音频并走按住停止路径）。
- **`26.7` / `26.0` / `A3 26.0` / `ZTKA-IR57` 与其他兼容款**：ATVV 语音与智能切换可用（`A3 / 26.0` 直发 `0x04` 已通过智能切换单元测试，待真机终验），但是否支持 `MIC_EXTEND` 突破 60 秒尚待各自的长时真机测试。

[完整支持与非标批次真机记录](g9n9n-hardware-debugging.md) · [同机跨平台实测分析（macOS vs Windows）](g9n9n-cross-platform-probe-analysis.md)。

## 硬件与报告边界

- **原生设备不受日志恢复干扰**：已确认为原生完全支持的设备始终仅走公开 `IOHID` 通道，即使同时开启了蓝牙日志开关也不会通过日志分支重复按键。
- **可选蓝牙日志全键兼容（`.mobileconfig`，默认关闭）**：针对 `0x011B`、`26.7`、`26.0` 等被 macOS `BTLEServer` 丢弃短报文的批次，仅当用户主动开启该开关、设备完成 `HID` 指纹绑定、手动安装内置 `RemoteBuddy-BluetoothLogging.mobileconfig`（仅针对 `com.apple.bluetooth` 子系统启用 `Enable-Private-Data` 与 `Debug` 级别，不开启全局系统私有日志、不落盘）且静态检测明确确认描述文件为已安装（`.installed`）后才会启动仅限定 `subsystem == "com.apple.bluetooth"` 的 `/usr/bin/log stream`；若查询受限返回未知状态（`.unknown`）、检测到未安装、或监测到已归属的 `<private>` 脱敏报告，日志读取会保持停止或立即暂停，直到用户安装确认并点击「重新检测」。注意：由于 `BTLEServer` 日志行本身不含外设 UUID，若另一台拥有完全相同 G9N9N 报告长度/编码的蓝牙 HID 设备在 `100 ms` 窗口内恰好缺失 `bluetoothd` 派发行，系统统一日志层面仍无法区分。技术原理与归属边界见 [G9N9N 蓝牙日志按键恢复设计文档](g9n9n-btleserver-log-recovery-design.md)。
