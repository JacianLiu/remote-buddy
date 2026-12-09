# 遥控器设备指南

更新日期：2026-11-27。本文记录 Remote Buddy **macOS 版**的设备型号、外观、按键、语音操作、限制和选购信息。Windows 支持另行验证。

## 先看语音键怎么按

这里的“需要一直按住”指**遥控器上的实体语音键**，不是电脑输入法的 Fn 触发设置。

| 设备与型号 | 状态 | 语音键支持 | 语音时长限制 | 普通键支持 | 购买链接 | 其他说明 |
| --- | --- | --- | --- | --- | --- | --- |
| Chromecast Voice Remote · `G9N9N` | **已支持** | **点按、长按**（默认智能切换：短按免提再按停，长按 >0.7s 松手停；可切纯长按） | **按批次而异**：`0x0110 / 26.2` 支持突破 60s 限制（可在「通用」中设置保护性自动停麦时长 3–30 分钟，默认 5 分钟）；`0x011B` 等部分兼容款约 **60s**（60.6s 静默断流，[#280](https://github.com/zfdang/remote-buddy/issues/280)）；`A3 / 26.5` 点按免提经 capture-mode 回退实测可达 **53.7s**（Windows 单样本，[windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122)），但按住说话仍是约 **15s** 固件硬上限、`MIC_EXTEND` 无效（[#370](https://github.com/zfdang/remote-buddy/issues/370)），需单次长按时建议退换 | **14 键全映射**：`0x0110 / 26.2` 原生 HID 即插即用；短报文批次（`26.7`/`26.0`/`0x011B`）开启蓝牙日志恢复（`.mobileconfig`） | 实购约 ¥15，[拼多多参考](https://mobile.yangkeduo.com/goods.html?ps=wI005ehWCi) | 优先推荐；两节 AAA 电池，传音白灯常亮，支持电量显示 |
| 小米蓝牙遥控器 2 Pro · `RC003` | **已支持** | **仅长按**（按住说话，松手停止） | **约 60s**（硬件固件上限） | **全控制键映射**（按键本地验证、音频用户确认） | 中国大陆参考 **¥99**，[小米有品](https://www.xiaomiyoupin.com/detail?gid=183179) | 内置电池 Type-C 充电 |
| 小米蓝牙遥控器 2 · `RC001` | **部分核验** | **仅长按**（按住说话；完整音频待单独验收） | **约 60s**（待单独验收） | **全控制键适配**（不可直接沿用 2 Pro 全部验收） | 未核实 | 干电池供电 |
| T1 飞鼠键盘语音遥控器 · `T1-Remote` | **已支持** | **点按**（已测样机按一下开始，再按一下结束） | **可配置**（已测样机支持突破 60s 持续保活，可在「通用」中设置保护性自动停麦时长 3–30 分钟，默认 5 分钟；兼容批次需单独确认） | **7 颗正面键映射** + 方向/OK、背面键盘与飞鼠直通 | 样本约 **¥50**，[淘宝搜索](https://s.taobao.com/search?q=T1%20%E8%93%9D%E7%89%99%20%E9%A3%9E%E9%BC%A0%20%E8%AF%AD%E9%9F%B3) | 须**蓝牙直连**（非 2.4G 接收器）；非实时报价 |
| Google TV Streamer Voice Remote · `GY3LE` | **计划支持** | 尚未支持（电视端按住用法不代表已适配） | — | 尚未支持 | — | 未完成适配与真机验证 |
| Apple Siri Remote · 分代识别 | **计划支持** | 尚未支持 | — | 尚未支持 | — | 未按代际核实，未完成适配与真机验证 |

价格、商品链接不代表兼容性认证。标价可能变化，运费、优惠和地区限制以结算页为准；未知信息保留“未核实”。

**切换输入法的触发方式，不会改变遥控器的收音方式。** G9N9N 的免提由 Remote Buddy 的「智能切换」模式实现，T1 的免提则依赖已测样机松手后仍发送音频。

## 小米蓝牙遥控器 2 Pro（RC003）

<p><img src="images/mi-in-hand.jpg" width="220" alt="项目实拍：手持小米蓝牙遥控器 2 Pro RC003" /></p>

- **外观**：银灰色单面长条机身，正面圆形方向盘，底部 Type-C 充电口。上图为项目实拍。
- **主要按键**：电源、语音、方向与 OK、返回、主页、菜单、TV、音量加减。
- **语音操作**：按住语音键说话，松开停止收音。约 60 秒为当前记录中的单次按住上限；松手后还需等待尾音送完及输入法处理。
- **特点与限制**：适合短句输入和常用快捷键。电视 NFC 投屏等功能不属于本项目的 Mac 功能。
- **连接**：蓝牙直连 Mac。
- **价格与购买**：2026-11-14 核对的小米有品商品参考价为 **人民币 99 元**。[小米有品商品页](https://www.xiaomiyoupin.com/detail?gid=183179)。商品名须为“蓝牙遥控器 2 Pro”，收货后再确认型号。
- **详细对比**：[小米 2 Pro 与 T1：实拍、尺寸与使用差异](xiaomi-2pro-vs-t1-remote.md)。

## 小米蓝牙遥控器 2（RC001）

- **型号**：`RC001` 对应“2”，不是 `RC003` 的“2 Pro”。购买和反馈时请提供完整型号。
- **外观与按键**：尚未补齐独立核验的实拍和逐键资料；不要用上面的 2 Pro 照片作为 RC001 的型号依据。
- **语音操作与支持**：已有 ATVV 语音和按键适配，按住说话的完整音频流程仍待单独验收。
- **价格与购买**：暂未录入已核对的报价和指定商品链接。检索时使用“小米蓝牙遥控器 2 RC001”，避免只按“支持小米电视”的商品标题购买。

## T1 飞鼠键盘语音遥控器（T1-Remote）

<p><img src="../Resources/T1RemoteSetupIllustration.png" width="360" alt="项目原创示意图：T1 正面控制键和背面 QWERTY 键盘" /></p>

- **外观**：双面设计，正面方向盘和控制键，背面 QWERTY 小键盘；项目样机的 Type-C 与音量键位于侧面。示意图不代表所有贴牌批次。
- **主要按键**：7 颗可自定义的正面控制键为返回、主页、菜单、音量加、音量减、静音、电源。方向键、OK、背面键盘和空中飞鼠保持原生直通。
- **语音操作**：按一下语音键并松开，继续说话；说完再按一下结束。**不必持续按住**。
- **会话长度**：作者样机已实测连续口述近 2 分钟。程序每 10 秒保活，到达主机自动停麦时长后保护性结束（默认 5 分钟，可在「通用」中调整为 3 / 5 / 10 / 15 / 30 分钟）；该时长是程序侧保护上限，并非所有贴牌批次均支持突破 60 秒或均已实测通过。
- **连接**：必须使用**蓝牙直连**；不要用 2.4 GHz USB 接收器模式判断本项目的语音兼容性。
- **价格与购买**：项目[实拍对比记录](xiaomi-2pro-vs-t1-remote.md)约 **人民币 50 元**，并非本次核实的现价。[淘宝检索入口](https://s.taobao.com/search?q=T1%20%E8%93%9D%E7%89%99%20%E9%A3%9E%E9%BC%A0%20%E8%AF%AD%E9%9F%B3)仅提供搜索，不指定已验证店铺。确认蓝牙语音版本、双面键盘和退换条件；相同外壳不保证同一固件。
- **验收依据**：[T1 真机调试记录](../docs/t1-remote-hardware-debugging.md)。

## Google Chromecast Voice Remote（G9N9N）

<p><img src="../pages/assets/devices/g9n9j-in-hand.jpg" width="180" alt="Google G9N9N 遥控器真实照片" /></p>

- **IOHID 通道**：已测 `18D1:9450 / 0x0110 / A0 / 固件 26.2`（[#367](https://github.com/zfdang/remote-buddy/issues/367)）与 `A3 / 固件 26.5-GLOBAL`（[#370](https://github.com/zfdang/remote-buddy/issues/370)）可通过 `IOHID` 直接上送单键按下与松开，无需描述文件。
- **`BTLEServer` 日志通道**：`26.7`（[抓包记录](../docs/g9n9n-hardware-debugging.md)）、`26.0`（[#256](https://github.com/zfdang/remote-buddy/issues/256) / [windows#118](https://github.com/zfdang/remote-buddy-windows/issues/118)）、`0x011B`（[brightac#7](https://github.com/brightac/remote-buddy/issues/7) / [#280](https://github.com/zfdang/remote-buddy/issues/280)）以及 `18D1:9451 / ZTKA-IR57 / V3.4.2.1`（[#374](https://github.com/zfdang/remote-buddy/issues/374)）因报文长度短于描述符或无公开 `IOHIDDevice`，在向导开启「蓝牙日志全键兼容」并安装内置 `.mobileconfig` 后可在内存中恢复 14 颗普通按键。
- **语音**：默认支持短按免提（`MIC_OPEN`），再按语音键或按其他键停止；也可切换为纯按住说话。
- **会话长度（按批次分化）**：主机每 10 秒发送 `ATVV MIC_EXTEND`，可在「通用」设置中调整保护性自动停麦上限（3 / 5 / 10 / 15 / 30 分钟，默认 5 分钟）；是否能突破 60 秒取决于具体固件：`0x0110 / A0 / 固件 26.2` 已验证通过 `MIC_EXTEND` 可突破 60 秒持续至所设自动停麦上限；`HID 0x011B`（`zhuhai_jieli`，见 [#280](https://github.com/zfdang/remote-buddy/issues/280)）忽略 `MIC_EXTEND` 并在约 **60.6 秒**静默断流（无 `AUDIO_STOP`）；`A3 / 26.5-GLOBAL`（`CR PVT/MP`，同为 `HID 0x0110`，见 [#370](https://github.com/zfdang/remote-buddy/issues/370)）按住说话有约 **15 秒**固件硬上限、`MIC_EXTEND` 无效；点按免提此前因 playback `0C 00` 无应答判为不可用，加入 capture-mode `0C 01` 回退后 [windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122) 实测可达 **53.7 秒**（Windows 单样本，关闭 USB 选择性暂停）；macOS 端尚无对应复测；`26.7`、`26.0` 与 `ZTKA-IR57` 的长时保活待真机验证。
- **供电**：两节 AAA 电池；有电量读数时应用显示百分比。
- **设置**：向导单按 OK，然后逐个测试三个不同普通按键。语音键保持固定语音用途。
- **实购验证链接**：[拼多多本次测试设备（`0x0110 / 26.2`）](https://mobile.yangkeduo.com/goods.html?ps=wI005ehWCi)，实购约 ¥15。
- **资料**：[硬件版本实测汇总](../docs/g9n9n-compatibility.md)、[实机验证](../docs/g9n9n-hardware-debugging.md)。

## Google TV Streamer Voice Remote（GY3LE，计划支持）

<p><img src="../Resources/GoogleStreamerGY3LEIllustration.png" width="150" alt="项目原创示意图：Google TV Streamer GY3LE 遥控器" /></p>

- **外观与按键**：与 G9N9N 布局不同；有方向与 OK、语音、返回、主页、音量、静音、YouTube、Netflix、电源和自定义键，支持电视端寻回响铃功能。[Google 官方说明](https://support.google.com/googletv/answer/15323195?hl=en)。
- **语音方式**：Google 电视端说明为按住 Assistant/Mic 键说话；**这不代表 Remote Buddy 已能使用它的麦克风**。
- **当前状态**：计划支持，未完成适配与真机验证；不能用 G9N9N 的测试结果替代。
- **价格与购买**：暂不提供购买入口，不建议仅为本项目语音输入购买。

## Apple Siri Remote（计划支持）

<p><img src="../Resources/SiriRemoteA2854Illustration.png" width="150" alt="项目原创示意图：第三代 USB-C Siri Remote A2854，并非全部代际" /></p>

- **型号与外观**：图示为第三代 USB-C `A2854`，铝色长条机身和圆形触控点击板；不代表所有代际布局。请按 [Apple 型号识别说明](https://support.apple.com/en-au/103233)确认，不能仅写“Siri Remote”。
- **主要按键**：图示型号含点击板/方向、返回、电视/控制中心、播放暂停、音量、静音、电源及侧面 Siri 键。见 [Apple 第三代规格](https://support.apple.com/en-us/111844)。
- **语音方式与当前状态**：Remote Buddy 尚未完成适配与真机验证，**暂不能作为本项目的语音输入设备**，因此不承诺 Mac 上的长按或点按方式。
- **价格与购买**：在售产品可能已换代，不能将其价格或功能直接当作 A2854 的资料；当前暂不提供购买入口，也不建议仅为本项目购买。

## 补充设备记录

提交新设备或批次反馈时，请尽量提供：商品名和背标型号、固件、正反面/侧面实拍、连接方式、macOS 与应用版本，以及“按下—松手—再次按下”各阶段是否仍有语音。价格请注明币种、日期、店铺/商品链接，区分原装与兼容款。

设备图片复用项目实拍及[原创示意图](../Resources/RemoteIllustrations/README.md)，未复制厂商商品照片；示意图不按比例绘制，也不是兼容性证据。
