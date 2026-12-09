# 小米蓝牙遥控器 2 / 2 Pro（rc001 / rc003）

## 可映射键

`power` `up` `down` `left` `right` `ok` `back` `home` `menu` `tv` `volume_up` `volume_down`（共 12 个）

- **没有独立的 `mute`、`play_pause` 键**，不要为其写映射。
- 语音键为专用键，不参与普通按键映射。

## 语音方式

仅支持**长按（PTT）**：按住说话、松手结束；不支持点按免提。
硬件限制约 **60 秒**断流，长内容需分段输入。

## 配置注意

- 方向键、电源、音量的长按默认为 `repeatSingleClick`（连发），**不要覆盖**。
- 配置长按动作的键，持续按住约 **550ms** 触发。
- **方向键不要配双击**：会引入单击判定延迟并抑制连续点击；需要连点时保持双击为空。
- 出厂默认：`home` 单击 = 切换应用，`tv` 单击 = 播放/暂停，`ok` 长按 = ⌘+Enter。

## 推荐映射

与 [mappings/default.md](../mappings/default.md) 基线一致；
应用差异见 `apps/`（Claude 桌面版、QQ音乐）。

## 配对与失效排查

- 配对：系统设置 → 蓝牙，同时长按 **主页 + 菜单** 至指示灯闪烁。
- 若 TV / 返回键失效但语音正常：检查 Karabiner-Elements 的 Devices，
  关闭该遥控器的 **Modify events** 后重新连接。
