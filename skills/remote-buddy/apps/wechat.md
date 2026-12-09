# 微信 推荐映射

macOS bundle id：`com.tencent.xinWeChat`（Windows 对应 `WeChat.exe` / `Weixin.exe`）

## 与基线的差异

| 键 | 单击 | 双击 | 长按 |
|---|---|---|---|
| OK | 回车发送 | 继承基线 | **`commandReturn`（⌘+Enter 换行）** |

其余键继承全局基线。

## macOS 配置片段

```json
"com.tencent.xinWeChat": {
  "name": "微信",
  "buttons": {
    "ok": {"longPress": {"action": "commandReturn"}}
  }
}
```

## 配置注意

- 微信换行是 `commandReturn`（Windows 上按微信设置通常为 `Ctrl+Enter`），与终端的 `Ctrl+J`、Claude 桌面版的 `shiftReturn` 不同，不要混用。
- macOS 微信为自绘界面，辅助功能无法识别输入控件，Remote Buddy 语音聚焦依赖坐标点击；公众号文章留言框位置随滚动变化，需先手动点击后再语音输入。
