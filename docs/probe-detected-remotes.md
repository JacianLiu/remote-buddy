# Probe 检测到的遥控器登记台账

本文件按**用户报告**登记通过「检测新遥控器」向导采集到的遥控器信息。每条记录直接链接到对应的 issue，可从结论回到原始 probe 日志与讨论。数据来自 probe 报告的 `Device Summary` 与 `[BLE_IDENTITY]` 段，未提交 probe 报告的型号不进入本表。

型号结论与接入方式见 [G9N9N 兼容型号速查](g9n9n-compatibility.md#已知型号速查收到-probe-报告时先对照此表)；本表只负责「哪份报告、看到什么、结论是什么」的对应关系。

## 有完整 probe 报告

| 报告 | 采集时间 / 版本 | 设备身份 | 按键 | 语音 | 结论 |
| --- | --- | --- | --- | --- | --- |
| [#367 — Chromecast Remote](https://github.com/zfdang/remote-buddy/issues/367) | 2026-12-05T10:55:02Z / build 1123 / macOS 15.8.3 arm64 | 广播名 `Chromecast Remote`，`Google Inc.`，`2A24=A0`，固件 `26.2`，硬件 `PVT/MP`，`2A50=18D1:9450 version=0x0110` | captured=11，not_present=1，no_response=0；原生 indexed consumer 格式 | `tap=control_only_no_audio`、`hold=supported`、`host_open=supported`；16 kHz ATVV（codec `0x02`） | 原生完全支持的 G9N9N 批次（`0x0110 / 26.2`） |
| [#374 — Google TV Remote（ZTKA-IR57）](https://github.com/zfdang/remote-buddy/issues/374) | 2026-12-06T10:34:06Z / build 1118 / macOS 26.6.2 arm64 | 广播名 `Google TV Remote`，`2A24=ZTKA-IR57`，固件 `V3.4.2.1`，硬件 `PVT`，软件 `V1.04`，`2A50=18D1:9451 version=0x0105` | Report ID `2` 紧凑 2 字节码 `01`–`0D`，音量走 Report ID `1` 6 字节；14 键全覆盖 | 8 kHz IMA-ADPCM / 134 字节帧（含 6 字节帧头）；三种语音模式均成功 | 新型号 ZTKA-IR57，已按 G9N9N 兼容款适配（PR #376），真机验收中 |

## 仅有 Device Summary（无完整 probe 日志）

| 报告 | 采集时间 / 版本 | 设备身份 | 按键 | 语音 | 结论 |
| --- | --- | --- | --- | --- | --- |
| [#378 — Chromecast Remote](https://github.com/zfdang/remote-buddy/issues/378) | 2026-12-06 / build 1120 / macOS 27.2.1 arm64 | 广播名 `Chromecast Remote`，`18D1:9450`，固件 `0.0.1` | captured=12，no_response=0，not_present=0，extra=0 | `tap=control_only_no_audio`、`hold=supported`、`host_open=supported`；ATVV v1.0 codec `0x02` | G9N9N 兼容款；issue 未提供完整 probe 日志，`2A24` 与 HID 版本未知，暂不能归到具体批次 |

## 相关但未提交 probe 报告的批次

这些报告提供了硬件信息与实测现象，但**不是 probe 报告**，仅作旁证：

| 报告 | 设备身份 | 实测要点 |
| --- | --- | --- |
| [#370 — A3 / 固件 26.5](https://github.com/zfdang/remote-buddy/issues/370) | `18D1:9450`，DIS `A3`，`0x0110`，固件 `26.5-GLOBAL`，硬件 `CR PVT/MP` | 按住说话在 15 秒被遥控器 `AUDIO_STOP`，`MIC_EXTEND` 无效；待 `MIC_OPEN` 与对照实验确认 |
| [#365 — GY3LE](https://github.com/zfdang/remote-buddy/issues/365) | `18D1:9451`，广播名 `Google TV Remote` | 用户自报 VID/PID 与广播名，无 probe、无受控抓包，按键与语音格式均未实测 |
| [#377 — Windows Home 键](https://github.com/zfdang/remote-buddy/issues/377) | G9N9N 兼容款，HID `0x011B` | Home 键映射显示桌面时原生 `VK_BROWSER_HOME` 同时打开浏览器首页；附 `app.log`，非 probe 报告 |

## 收到新报告时

1. 在本表登记 issue 链接、probe 的 `Device Summary` 与 `[BLE_IDENTITY]` 字段。
2. 有完整 probe 日志的，核对按键报文形状与语音格式，在 [型号速查表](g9n9n-compatibility.md#已知型号速查收到-probe-报告时先对照此表) 更新对应型号或新增一行。
3. 只有 Device Summary 的，先归入「仅有摘要」区，等完整日志再定型号。
4. 结论有变化时保留原始报告链接，不要删除历史记录。
