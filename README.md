# Remote Buddy

**简体中文** | [English](README.en.md)

Remote Buddy（遥控搭子）把遥控器变成电脑上的语音输入按钮。拿起遥控器，按下说话、松开结束，就能在当前输入框中使用你喜欢的输入法或听写工具。

[产品官网](https://remote.zfdang.com) · [下载](https://github.com/zfdang/remote-buddy/releases) · [设备指南](https://remote.zfdang.com/device.html) · [常见问答 (FAQ)](https://remote.zfdang.com/faq.html)

本仓库为原生 **macOS 14 及以上版本**（支持 Apple Silicon 和 Intel Mac）。Windows 10/11 请移步同源开源项目 [Remote Buddy for Windows](https://github.com/zfdang/remote-buddy-windows)（基于 .NET 10 LTS C# / WPF + VB-CABLE 构建，完整支持 ATVV 协议与 G9N9N / 小米遥控器等设备按键映射）。

仓库附带 [Remote Buddy Agent Skill](skills/remote-buddy/)，可辅助完成安装、权限配置与按键映射：

```bash
npx skills add zfdang/remote-buddy --skill remote-buddy -g
```

## 界面预览

### 通用

<img src="pages/assets/screenshots/readme-general.jpg" alt="通用" width="640">

---

### 遥控器连接

<img src="pages/assets/screenshots/readme-connection.jpg" alt="遥控器连接" width="640">

---

### 输入法集成

<img src="pages/assets/screenshots/readme-integration.jpg" alt="输入法集成，当前工具为微信输入法" width="640">

---

### 按键映射

<img src="pages/assets/screenshots/readme-mapping.jpg" alt="按键映射" width="640">

## 能做什么

- **拿起遥控器就能说。** 靠在椅背上、离开桌子，或把遥控器拿到嘴边轻声说，都可以用你习惯的输入法或听写工具打字。用 G9N9N 时，点一下可以免提说一段，再点一下结束。也可以按住说、松手停。
- **刷网页、回消息，单手就够。** 在 Safari 或 Chrome 里用方向键上下滚动、左右方向键透传控制进度或光标。切回聊天或 AI 工具，同一颗键可以改成发送消息，也可以一键填入常用语。支持的按键可以分别给单击、双击和长按设置动作。
- **开口前帮你找到聊天框。** 微信、ChatGPT、Claude、DeepSeek、WorkBuddy、Hermes 和 Antigravity 桌面应用可单独开启集成。已经点进某个输入框，就在原处继续输入。还没点进输入框，应用会尝试定位当前对话框。
- **书桌和沙发旁各放一只。** 向导会带你连接遥控器、选输入工具并试说一句。也可以连接多只遥控器，分别设置按键和麦克风音量。

遥控搭子在本机处理遥控器音频，不保存录音或文字历史，也不收集使用统计或上传日志。语音识别交给你选的输入工具，是否联网取决于该工具的设置。

## 工作原理

```text
遥控器麦克风 → 蓝牙音频 → Remote Buddy → 虚拟麦克风 → 输入法／听写工具
遥控器语音键 → Remote Buddy → 触发工具的语音快捷键 → 当前输入框
遥控器普通键 → Remote Buddy → 分应用快捷键／滚动／常用语 → 当前前台应用
```

Remote Buddy 接收遥控器音频，解码后送入虚拟麦克风并将语音按键转换为目标工具快捷键；同时按当前应用和单击／双击／长按规则把普通按键直接映射到前台应用。它负责连接硬件与软件，本身不运行语音识别模型。实时文字、识别速度和自动修正效果取决于所选工具。

## 如何使用

从 [GitHub Releases](https://github.com/zfdang/remote-buddy/releases) 或[官网下载镜像](https://remote.zfdang.com/downloads/index.html)下载 `Remote_Buddy_*.pkg`。一个安装包包含 App 和虚拟麦克风驱动。

1. 安装后打开 `/Applications/Remote Buddy.app`。
2. 按设置向导授予蓝牙、输入监控和辅助功能权限。首次默认跟随系统语言，可在第一步选择中文或英文。
3. 选择并连接遥控器、测试按键，等待驱动检查与固定输出准备就绪，再在输入工具的麦克风设置中优先选「自动检测」或「自动选择」，没有自动选项时再选 **Remote Buddy Mic**。豆包选择「自动检测」后，可交替使用键盘和遥控器输入。遥控搭子固定输出到 Remote Buddy Mic，不需要选择输出，也不回退到 BlackHole 或扬声器。
4. 在“输入法集成”中配置语音快捷键（推荐默认 `Ctrl+Shift+R`，亦可选 `Fn` 或自定义快捷键），通过向导测试。
5. 打开文本输入框，按对应遥控器的语音方式说话：G9N9N 默认短按免提（再按停止）、通常按住至少 0.7 秒，松手即停，T1 为点按开始/再按结束，小米需按住说话松手停止。使用 Typeless 等单击触发的工具，可在设置中调整开始／结束行为。

HID `0x011B`（`zhuhai_jieli`）短按后会延迟报告停止。若期间没有解出音频，遥控器在 1.0–1.5 秒后上报的停止仍可判为点按免提。详见 [G9N9N 实测汇总](docs/g9n9n-compatibility.md)。

在“遥控器连接”页面可删除不再使用的遥控器及其应用内配置；macOS 蓝牙配对不会被删除。选择“添加设备”后，之前删除的设备可能被重新发现。

小米、T1 与已验证版本的 G9N9N 可在“按键映射”中配置普通按键的单击、双击和长按。重新检查环境可在**通用设置**顶部运行向导。G9N9N 存在不同硬件与固件版本，连上 Mac 后可在“遥控器连接”查看 **HID 版本**及固件版本，详见 [G9N9N 实测汇总](docs/g9n9n-compatibility.md) 或[官网实测表格](https://remote.zfdang.com/g9n9n-compatibility.html)。

安装需要管理员授权；首次安装或驱动变化、修复时会短暂中断音频，驱动未变化的升级会跳过音频服务重启。当前安装包未经过 Apple 公证，系统可能阻止安装。详见 [安装与发布说明](docs/releases.md)。

## 支持哪些设备

| 设备与型号 | 状态 | 语音键支持 | 语音时长限制 | 普通键支持 | 购买链接 | 其他说明 |
| --- | --- | --- | --- | --- | --- | --- |
| Google Chromecast Voice Remote（G9N9N） | **已支持（优先推荐）** | **按版本而异**：`0x0110 / 26.2` 支持点按免提与按住（默认智能切换，≥0.7s 松手即停）；`A3 / 26.5` 点按免提经 capture-mode 回退实测可达 53.7s（Windows 单样本，[windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122)） | **按版本而异**：`0x0110 / 26.2` 借助 `MIC_EXTEND` 可超 60s（主机 3–30 min 保护，[#367](https://github.com/zfdang/remote-buddy/issues/367)）；`0x011B` 约 **60.6s**（[#280](https://github.com/zfdang/remote-buddy/issues/280)）；`A3 / 26.5` 按住约 **15s** 固件硬上限、点按免提实测 53.7s（[#370](https://github.com/zfdang/remote-buddy/issues/370) · [windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122)） | **14 键全映射**：`0x0110 / 26.2`、`A3 / 26.5` 走 `IOHID`；`26.7`/`26.0`/`0x011B`/`ZTKA-IR57` 启用 `BTLEServer` 蓝牙日志恢复（`.mobileconfig`） | 实购约 ¥15（`0x0110 / 26.2`），[拼多多参考](https://mobile.yangkeduo.com/goods.html?ps=wI005ehWCi) | 即使同为 `18D1:9450` / `0x0110` 表现亦不同，以实际版本实测为准；[硬件版本实测汇总](docs/g9n9n-compatibility.md) · [网页表格](https://remote.zfdang.com/g9n9n-compatibility.html) |
| 小米蓝牙遥控器 2／2 Pro（`RC001` / `RC003`） | **已支持** | **仅长按**（按住说话，松手停止） | **约 60s**（硬件固件上限） | **全控制键映射**（单击/双击/长按/常用语，原生 HID） | 2 Pro 日常 ~¥99，[小米有品](https://www.xiaomiyoupin.com/detail?gid=183179) | `RC001` = 2（干电池），`RC003` = 2 Pro（Type-C 充电）；两者语音与按键功能一致 |
| T1 飞鼠键盘语音遥控器（含同款兼容版） | **已支持** | **点按**（已测样机按一下开始，再按一下结束） | **可配置**（已测样机支持突破 60s 持续保活，可在「通用」中设置保护性自动停麦时长 3–30 分钟，默认 5 分钟；兼容批次需另行验证） | **7 颗正面键映射** + 方向/OK、背面全键盘与飞鼠直通 | 约 ¥50，[淘宝搜索](https://s.taobao.com/search?q=T1%20%E8%93%9D%E7%89%99%20%E9%A3%9E%E9%BC%A0%20%E8%AF%AD%E9%9F%B3) | 须**蓝牙直连**（非 2.4G 接收器）；兼容批次需另行验证；[真机记录](docs/t1-remote-hardware-debugging.md) |
| Google TV Streamer Voice Remote（GY3LE） | **计划支持** | 尚未支持 | — | 尚未支持 | — | 尚未完成适配与真机验证 |
| Apple Siri Remote | **计划支持** | 尚未支持 | — | 尚未支持 | — | 尚未完成适配与真机验证 |

完整型号、实拍外观、三款尺寸对比、按键说明、参考价格与购买入口见 **[官网遥控器设备与选购指南](https://remote.zfdang.com/device.html)**（仓库内亦有[设备说明档案](devices/supported-devices.md)）。输入法的“点按开始/结束”设置不会让**纯按住型遥控器（如小米）**在松手后继续收音。

不知道怎么挑选？可查看官网指南中的三款实拍与选购建议，也可参考早期对比文章：[小米蓝牙遥控器 2 Pro vs T1 飞鼠键盘遥控器：对比与选购建议](devices/xiaomi-2pro-vs-t1-remote.md)（包含体积厚度实拍、功能与语音输入差异）。

设备范围限定为以上五项。Google 硬件型号依据 [Google 官方监管信息](https://support.google.com/product-documentation/answer/4541589?hl=en)。第三方兼容款必须单独验证，商品标注“兼容 G9N9N”不代表已经支持。

遥控器需支持对应的蓝牙按键与音频协议，不能仅凭“可以蓝牙配对”判断兼容。

## 支持哪些输入法与工具

| 输入工具 | 集成方式 |
| --- | --- |
| [微信输入法](https://z.weixin.qq.com/) | 专用配置向导入口，配置语音快捷键与麦克风（优先选「自动检测」，没有自动选项时选 Remote Buddy Mic） |
| [豆包输入法](https://shurufa.doubao.com/) | 专用配置向导入口，支持按住与点按触发设置（麦克风选「自动检测」可交替使用键盘和遥控器输入） |
| [腾讯Chatterfly](https://chatterfly.tencent.com/) | 仅按住说话，开启快捷键全局可用；麦克风优先自动选择，没有该选项时选 Remote Buddy Mic；按向导实际验证 |
| [Voice Buddy（语音搭子）](https://myvoicebuddy.com/) | 100% 本地离线 AI 语音输入与润色工具，支持按住说话与点按切换，配合自动选麦（或 Remote Buddy Mic）与 `Fn` 触发 |
| [网易叭哥说](https://bug.youdao.com/) | 专用配置向导入口，配置语音快捷键与麦克风 |
| Typeless | 配置其语音快捷键及开始／结束行为 |
| Wispr Flow | 配置 Push to talk 快捷键；麦克风先试 Auto-detect，必要时选 Remote Buddy Mic |
| macOS 听写 | 系统自带，无需安装第三方工具；快捷键设为“按两下 🌐 键”，按住遥控器时连按两次 Fn 开始，松开后按一次 Fn 结束 |
| 其他语音输入工具 | 使用“其他工具”配置自定义快捷键 |

目标工具需要能够接收虚拟麦克风音频，并支持可以触发的语音快捷键（可在设置中选择 `Fn` 或自定义热键；对于全局快捷键输入法，可启用“跳过输入法切换”）。每个工具的版本和设置可能不同，请通过向导实际测试；配置入口不代表所有版本都已验证兼容。

## 更多信息

- [常见问答与排障 (FAQ)](https://remote.zfdang.com/faq.html)
- [G9N9N 兼容性与版本说明](docs/g9n9n-compatibility.md)
- [界面与常见问题](docs/interface.md)
- [官网与部署](docs/website.md)
- [开发与构建](docs/development.md)
- [构建与固定签名证书](docs/build-and-signing.md)
- [发布与安装包说明](docs/releases.md)
- [架构与产品范围](docs/architecture.md)
- [隐私与验证记录](docs/privacy-and-testing.md)
- [Remote Buddy for Windows](https://github.com/zfdang/remote-buddy-windows)
- [源码来源](docs/provenance.md)、[GPL-3.0-only 许可证](LICENSE)、[第三方声明](THIRD_PARTY_NOTICES.md)

## 下载与卸载

可从 [GitHub Releases](https://github.com/zfdang/remote-buddy/releases) 或[官网下载镜像](https://remote.zfdang.com/downloads/index.html)下载：Apple Silicon 选择 `*_macOS_arm64.pkg`，Intel 选择 `*_macOS_intel.pkg`。每份包含 App 和 **Remote Buddy Mic** 驱动。

卸载时下载通用的 `Remote_Buddy_Uninstaller_*_macOS_universal.pkg`（Apple Silicon / Intel 共用），通过 macOS Installer 打开。默认删除 App、驱动和当前用户设置、日志、缓存；取消勾选个人数据删除选项即可保留设置与日志。系统固定的“安装”按钮实际执行卸载，不安装程序。需要管理员认证，音频服务会短暂重启。详见[卸载说明](docs/uninstall.md)。

## References

| 项目 / 模块 | 用途 |
| --- | --- |
| [remote-mic-app](https://github.com/HD838A/remote-mic-app) | 遥控器连接、音频桥接、按键映射与界面的代码基础 |
| [remote-bridge-hub](https://github.com/xxb26553663-star/remote-bridge-hub) | 小米 ATVV 协议、ADPCM 解码和 HID 映射参考 |
| [vibe-mote](https://github.com/Tilkmilk/vibe-mote) | Google TV／Chromecast 遥控器 HID 按键、ATVV 语音协议与第三方兼容款差异的参考（Windows 实现） |
| [ATVVoice](https://github.com/b0o/ATVVoice) | 已验证 G9N9N 的 Linux ATVV 实现；能力协商、音频同步与会话保活参考 |
| [mi-remote-mapper](https://github.com/81199000/mi-remote-mapper) | macOS CoreBluetooth、HID 和虚拟音频输出参考；未作为 G9N9N 真机验收依据 |
| [mi-ao](https://github.com/fanxeon/mi-ao) | macOS ATVV 协议、解码与能力验证参考；GY3LE 等未验收型号仍需真机验证 |
| [mi_remote_control](https://github.com/godarrenw/mi_remote_control) | 按键动作、应用预设与故障排查的设计参考 |
| [open-voice-bridge](https://github.com/nijez/open-voice-bridge) | 设备能力建模与语音链路诊断的设计参考 |
| [BlackHole](https://github.com/ExistentialAudio/BlackHole) v0.7.2 | 虚拟麦克风驱动 |
| [MiRemoteVoice](https://github.com/VincentKingHsu/MiRemoteVoice) | USB transport 回环音频设备的兼容设计参考 |
| [Sparkle](https://github.com/sparkle-project/Sparkle) 2.10.1 | macOS 应用内更新，验证一体安装包的签名 |
| [codex-siri-remote](https://github.com/luobosibing2/codex-siri-remote) | Apple 遥控器 HID 与触摸行为的历史参考 |
| [SiriRemoteForge](https://github.com/HOLODATA-COM/SiriRemoteForge) | Apple 遥控器音频与 PacketLogger 格式的历史参考 |
| [iRemote A2854](https://github.com/DaviBaum/iRemote-A2854) | Apple 遥控器诊断与授权流程的历史参考 |
| [Opus](https://www.opus-codec.org/) | Apple 遥控器音频兼容代码涉及的编解码器；当前安装包不包含其动态库 |

历史兼容代码的引用不代表当前支持 Apple 遥控器。系统框架和内部模块详见 [模块清单](docs/modules.md)，各模块版本、版权及许可见 [第三方声明](THIRD_PARTY_NOTICES.md)。

## 社区贡献者（Community Contributors）

感谢所有创建过 issue 或 Pull Request、帮助发现问题和改进 Remote Buddy 的社区成员（按首次贡献时间先后排序）：

[@freeyoung](https://github.com/freeyoung) · [@melotusme](https://github.com/melotusme) · [@CRENH](https://github.com/CRENH) · [@CLEVOZ](https://github.com/CLEVOZ) · [@MrTaoSix](https://github.com/MrTaoSix) · [@qingfengmingyue0811](https://github.com/qingfengmingyue0811)

[@zxy198717](https://github.com/zxy198717) · [@William-GitHu8](https://github.com/William-GitHu8) · [@xingkoo](https://github.com/xingkoo) · [@albertx2378-rgb](https://github.com/albertx2378-rgb) · [@MasterLuu](https://github.com/MasterLuu) · [@JEFFMEME](https://github.com/JEFFMEME)

[@ipcww](https://github.com/ipcww) · [@jisongkun](https://github.com/jisongkun) · [@gbxhq](https://github.com/gbxhq) · [@pengyanai](https://github.com/pengyanai) · [@brightac](https://github.com/brightac) · [@httcup](https://github.com/httcup)

[@beargege-sz](https://github.com/beargege-sz) · [@sendme365](https://github.com/sendme365) · [@wavever](https://github.com/wavever) · [@123456816-spec](https://github.com/123456816-spec) · [@s010s](https://github.com/s010s) · [@47code](https://github.com/47code)

[@tomoyachen](https://github.com/tomoyachen) · [@xgenonline](https://github.com/xgenonline) · [@forsignin](https://github.com/forsignin) · [@mayixp](https://github.com/mayixp) · [@smalllaji](https://github.com/smalllaji) · [@LaolongVincent](https://github.com/LaolongVincent)

[@killlller](https://github.com/killlller) · [@qist123](https://github.com/qist123) · [@jialun05](https://github.com/jialun05) · [@zhedian](https://github.com/zhedian) · [@jerry9692](https://github.com/jerry9692) · [@GD2021](https://github.com/GD2021)

[@SiAgentBuild](https://github.com/SiAgentBuild)

名单按创建 issue / Pull Request 的记录整理，如有遗漏或希望调整署名方式，欢迎在 issue 中告知。

## Star History

[![Star History Chart](https://api.star-history.com/svg?repos=zfdang/remote-buddy&type=Date)](https://star-history.com/#zfdang/remote-buddy&Date)

## 商标与免责声明

Remote Buddy（遥控搭子）是一个独立的开源软件项目，与 **IOSPIRIT GmbH**（同名商业软件 Remote Buddy 的商标持有者）、Apple Inc.、Google LLC、Xiaomi Corporation（小米）或 Existential Audio Inc. 无任何关联、授权、赞助或背书关系。文中提及的第三方产品名称、型号、图标与商标均归各自所有者所有，仅用于说明设备与系统兼容性。
