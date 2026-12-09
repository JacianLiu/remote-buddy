# Google Chromecast Voice Remote（G9N9N / chromecast_voice_remote）

## 可映射键

`up` `down` `left` `right` `ok` `back` `home` `mute`
`volume_up` `volume_down` `youtube` `netflix` `input`（输入源）`power`（共 14 个）

出厂默认：`mute` = `returnKey`（长按 `commandReturn`），`youtube` = 上一首，`netflix` = 下一首，`input` = 播放/暂停；Safari / Chrome 已内置默认分应用覆盖，写入自定义规则前先读取现有配置。

## 语音方式

ATVV 语音，支持**点按免提**（短按开始、再按停止）与**长按**两种模式，可智能切换。
部分批次有 **60 秒**断流限制；仅 `0x0110 / 固件 26.2` 批次支持保活延长
（「通用」中可设自动停麦时长，默认 5 分钟）。

## 配置注意

- **部分批次必须安装蓝牙日志描述文件（`.mobileconfig`）**，否则**普通按键不生效、仅语音可用**。
  在「设置 → 遥控器连接 → 硬件信息」查看「按键接入方式」：
  - **标准系统 HID（原生）**：开箱即用，无需额外配置。
  - **蓝牙日志描述文件**：在添加设备向导中开启「蓝牙日志全键兼容」，
    并到「系统设置 → 通用 → 设备管理」安装描述文件。
- 同一型号的不同批次按键行为可能不同，**配置前先单按 OK 确认识别**，不要只按型号判断。

## 推荐映射

方向、OK、返回、主页、音量沿用 [mappings/default.md](../mappings/default.md) 基线；
`youtube` / `netflix` / `input` 保留默认媒体语义（上一首 / 下一首 / 播放暂停），
播放器场景与 [../apps/qqmusic.md](../apps/qqmusic.md) 的切歌布局保持一致。

## 配对与失效排查

- 配对：系统设置 → 蓝牙，同时长按 **返回 + 主页** 至指示灯闪烁。
- 单按 OK 无反应：先按上文确认是否属于需要安装描述文件的批次，再检查按键映射开关是否开启。
