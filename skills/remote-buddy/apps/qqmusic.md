# QQ音乐 推荐映射

macOS bundle id：`com.tencent.QQMusicMac`（Windows 对应 `QQMusic.exe`）

## 与基线的差异

| 键 | 单击 | 双击 | 长按 |
|---|---|---|---|
| OK | `playPause` | 继承基线 | `disabled` |
| ← | `previousCommandLeft`（上一曲） | — | — |
| → | `nextCommandRight`（下一曲） | — | — |
| TV | `playPause` | `disabled` | 继承基线 |
| 菜单 | `disabled` | 继承基线 | 继承基线 |

未列出的键继承全局基线；↑ / ↓ 保持方向键用于列表导航，不要改为切歌。

## macOS 配置片段

```json
"com.tencent.QQMusicMac": {
  "name": "QQ音乐",
  "buttons": {
    "ok":    {"singleClick": {"action": "playPause"}, "longPress": {"action": "disabled"}},
    "left":  {"singleClick": {"action": "previousCommandLeft"}},
    "right": {"singleClick": {"action": "nextCommandRight"}},
    "tv":    {"singleClick": {"action": "playPause"}, "doubleClick": {"action": "disabled"}},
    "menu":  {"singleClick": {"action": "disabled"}}
  }
}
```

## 配置注意

- 媒体播放遵循通用布局：OK = 播放/暂停，左右 = 切歌，上下 = 列表导航，音量键 = 音量。
- 菜单键必须显式设为 `disabled`，否则会继承基线的 Tab，在播放器中无意义。
