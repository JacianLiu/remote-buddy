# Claude 桌面版 推荐映射

macOS bundle id：`com.anthropic.claudefordesktop`（Windows 对应 `Claude.exe`，将下表中的 `Cmd` 替换为 `Ctrl`）

## 与基线的差异

| 键 | 单击 | 双击 | 长按 |
|---|---|---|---|
| ← / → | 上一个 / 下一个会话（`Cmd+Shift+[` / `]`） | — | 继承连发 |
| ↑ / ↓ | 滚动聊天（`arrowUp` / `arrowDown`） | — | 继承连发 |
| OK | 发送（`returnKey`） | `Cmd+Shift+D` 查看改动 | `Shift+Enter` 换行 |
| 返回 | `escape` | 继承基线 | `Cmd+W` 关闭当前会话 |
| 主页 | `appSwitcher` | `Cmd+Shift+I` 模型菜单 | `Cmd+Shift+M` 权限模式菜单 |
| 菜单 | `tab` 接受建议 | `Cmd+N` 新会话 | `Cmd+/` 快捷键帮助 |
| 电源 | `deleteBackward` | `commandDelete` | 继承连发（`repeatSingleClick`） |
| TV | `@` | `/` | `Ctrl+O` 切换视图 |

未列出的键继承全局基线。

## macOS 配置片段

```json
"com.anthropic.claudefordesktop": {
  "name": "Claude",
  "buttons": {
    "left":  {"singleClick": {"action": "customShortcut", "shortcut": {"keyCode": 33, "modifierFlagsRawValue": 1179648, "keyLabel": "Cmd-Shift-["}}},
    "right": {"singleClick": {"action": "customShortcut", "shortcut": {"keyCode": 30, "modifierFlagsRawValue": 1179648, "keyLabel": "Cmd-Shift-]"}}},
    "up":    {"singleClick": {"action": "arrowUp"}},
    "down":  {"singleClick": {"action": "arrowDown"}},
    "ok":    {
      "singleClick": {"action": "returnKey"},
      "doubleClick": {"action": "customShortcut", "shortcut": {"keyCode": 2, "modifierFlagsRawValue": 1179648, "keyLabel": "Cmd-Shift-D"}},
      "longPress":   {"action": "shiftReturn"}
    },
    "back":  {
      "singleClick": {"action": "escape"},
      "longPress":   {"action": "customShortcut", "shortcut": {"keyCode": 13, "modifierFlagsRawValue": 1048576, "keyLabel": "Cmd-W"}}
    },
    "home":  {
      "singleClick": {"action": "appSwitcher"},
      "doubleClick": {"action": "customShortcut", "shortcut": {"keyCode": 34, "modifierFlagsRawValue": 1179648, "keyLabel": "Cmd-Shift-I"}},
      "longPress":   {"action": "customShortcut", "shortcut": {"keyCode": 46, "modifierFlagsRawValue": 1179648, "keyLabel": "Cmd-Shift-M"}}
    },
    "menu":  {
      "singleClick": {"action": "tab"},
      "doubleClick": {"action": "customShortcut", "shortcut": {"keyCode": 45, "modifierFlagsRawValue": 1048576, "keyLabel": "Cmd-N"}},
      "longPress":   {"action": "customShortcut", "shortcut": {"keyCode": 44, "modifierFlagsRawValue": 1048576, "keyLabel": "Cmd-/"}}
    },
    "tv":    {
      "singleClick": {"action": "customShortcut", "shortcut": {"keyCode": 19, "modifierFlagsRawValue": 131072, "keyLabel": "@"}},
      "doubleClick": {"action": "customShortcut", "shortcut": {"keyCode": 44, "modifierFlagsRawValue": 0, "keyLabel": "/"}},
      "longPress":   {"action": "customShortcut", "shortcut": {"keyCode": 31, "modifierFlagsRawValue": 262144, "keyLabel": "^o"}}
    },
    "power": {
      "singleClick": {"action": "deleteBackward"},
      "doubleClick": {"action": "commandDelete"}
    }
  }
}
```

## 配置注意

- 权限模式在桌面版是 `Cmd+Shift+M`，**不是** CLI 的 `Shift+Tab`。
- 桌面版没有 CLI 的 `Ctrl+G` 外部编辑器，不要照搬终端映射。
- `Cmd+W` 仅关闭当前会话标签，记录保留在侧边栏；停止生成用 `Esc`。
- `power` 长按不覆盖，以保留默认的退格连发（`repeatSingleClick`）。
