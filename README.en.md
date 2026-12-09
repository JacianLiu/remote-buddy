# Remote Buddy

[简体中文](README.md) | **English**

Turn a remote control into a voice-input button for your computer. Press to talk, release to finish, and let your preferred input method or dictation tool enter text into the current field.

[Website](https://remote.zfdang.com/index.en.html) · [Downloads](https://github.com/zfdang/remote-buddy/releases) · [Device Guide](https://remote.zfdang.com/device_en.html) · [FAQ](https://remote.zfdang.com/faq_en.html)

This repository is the native **macOS 14 and later** edition (Apple Silicon and Intel Macs). For **Windows 10/11**, please visit the companion open-source project [Remote Buddy for Windows](https://github.com/zfdang/remote-buddy-windows) (built with .NET 10 LTS C# / WPF + VB-CABLE, featuring full ATVV protocol support and button mapping for G9N9N, Xiaomi, and other remotes).

This repository also includes the [Remote Buddy Agent Skill](skills/remote-buddy/) to assist with installation, permissions, and button mapping:

```bash
npx skills add zfdang/remote-buddy --skill remote-buddy -g
```

## Screenshots

### General

<img src="pages/assets/screenshots/readme-general.jpg" alt="General" width="640">

---

### Remote connections

<img src="pages/assets/screenshots/readme-connection.jpg" alt="Remote connections" width="640">

---

### Voice tool integration

<img src="pages/assets/screenshots/readme-integration.jpg" alt="Voice tool integration with WeType selected" width="640">

---

### Button mapping

<img src="pages/assets/screenshots/readme-mapping.jpg" alt="Button mapping" width="640">

## What can it do?

- **Pick up the remote and speak.** Dictate with your preferred input method or voice tool while you lean back, step away from your desk, or speak softly into the remote. On a G9N9N, tap once to start hands-free dictation and tap again to stop. You can also hold to talk and release to stop.
- **Browse and reply one-handed.** Use the arrow keys to scroll or pass Left and Right arrows straight through in Safari or Chrome. Switch to a chat or AI app and the same button can send a message or insert a saved phrase. On supported buttons, single, double, and long presses can each do something different.
- **Find the conversation box before you speak.** Enable this for WeChat, ChatGPT, Claude, DeepSeek, WorkBuddy, Hermes, or the Antigravity desktop app. If you’ve already selected a text field, dictation stays there. Otherwise, Remote Buddy tries to focus the current conversation box.
- **Keep one remote at your desk and another by the couch.** The setup guide walks you through connecting a remote, choosing a voice tool, and trying a sentence. You can connect multiple remotes, and set the buttons and microphone level separately for each one.

Remote Buddy processes remote audio on your Mac. It doesn’t save recordings or transcript history or collect usage statistics. It doesn’t upload logs. Your chosen voice tool handles recognition, and its settings determine whether it goes online.

## How does it work?

```text
Remote microphone → Bluetooth audio → Remote Buddy → Virtual microphone → Input tool
Remote voice button → Remote Buddy → Voice shortcut → Text in the current field
Remote ordinary buttons → Remote Buddy → Per-app shortcuts / scroll / phrases → Active app
```

The app decodes remote audio into a virtual microphone while triggering the selected tool's voice shortcut, and maps ordinary remote buttons per frontmost app directly to shortcuts, scrolling, or common phrases. It bridges hardware and software without running its own speech-recognition model; live transcription, speed, and corrections depend on the input tool.

## How do I use it?

Download `Remote_Buddy_*.pkg` from [GitHub Releases](https://github.com/zfdang/remote-buddy/releases) or the [website download mirror](https://remote.zfdang.com/downloads/index.en.html). One installer includes both the app and its virtual microphone driver.

1. Install and open `/Applications/Remote Buddy.app`.
2. Follow the guide to grant Bluetooth, Input Monitoring, and Accessibility permissions. The app follows your system language by default; you can choose English or Chinese on the first screen.
3. Select and connect your remote, test its buttons, and wait for the driver and fixed output checks to pass. In your input tool, choose automatic microphone selection if available. Otherwise, choose **Remote Buddy Mic**. In Doubao, Auto Detect lets you alternate between keyboard and remote dictation. Remote Buddy sends remote audio to Remote Buddy Mic automatically, without an output picker or fallback to BlackHole or speakers.
4. Configure the tool's voice shortcut (`Ctrl+Shift+R` recommended by default, or `Fn`/custom shortcut) under **Integration**, then test it with the guide.
5. Focus a text field and use your remote's voice trigger: G9N9N defaults to Smart Toggle (tap once for hands-free listening and press again to stop, or normally hold for at least 0.7s to stop on release), T1 presses once to start and again to stop, and Xiaomi requires holding while speaking. Adjust the start/stop behavior for tap-based tools such as Typeless.

HID `0x011B` (`zhuhai_jieli`) units report a stop late after a quick tap. If no audio frames were decoded, a stop reported 1.0–1.5 seconds after the stream starts can still count as a hands-free tap. See the [G9N9N hardware matrix](docs/g9n9n-compatibility.md).

On the Connections page, remove an unused remote and its saved app settings. Its macOS Bluetooth pairing remains; choosing Add Device may rediscover previously removed remotes.

Configure single, double, and long presses for Xiaomi, T1, and validated G9N9N versions under **Buttons**. Use **Run Setup Guide Again** at the top of **General** settings to repeat validation. G9N9N hardware and firmware revisions vary; check **HID version** and firmware fields in **Connections**, and see the [G9N9N Hardware Matrix](https://remote.zfdang.com/g9n9n-compatibility_en.html) ([Chinese repo matrix](docs/g9n9n-compatibility.md)).

Driver installation requires administrator authorization and briefly interrupts audio; upgrades where the driver has not changed skip restarting macOS audio services. Current installers are not Apple-notarized and may be blocked by macOS. See [installation and release notes](docs/releases.md).

## Which devices are supported?

| Device & Model | Status | Voice Trigger | Voice Duration Limit | Ordinary Buttons | Purchase Link | Other Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Google Chromecast Voice Remote (G9N9N) | **Supported (recommended)** | **Varies by revision**: `0x0110 / FW 26.2` supports Tap & Hold (Smart Toggle default, ≥0.7s hold stops on release); `A3 / FW 26.5` tap-to-toggle reaches ~53.7s via capture-mode fallback (single Windows sample, [windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122)) | **Varies by revision**: `0x0110 / FW 26.2` extends past 60s via `MIC_EXTEND` (3–30 min host cap, [#367](https://github.com/zfdang/remote-buddy/issues/367)); `0x011B` caps at **~60.6s** ([#280](https://github.com/zfdang/remote-buddy/issues/280)); `A3 / FW 26.5` caps at **~15s** on hold (firmware limit), ~53.7s on tap ([#370](https://github.com/zfdang/remote-buddy/issues/370) · [windows#122](https://github.com/zfdang/remote-buddy-windows/issues/122)) | **All 14 buttons**: `IOHID` on `0x0110 / FW 26.2` and `A3 / FW 26.5`; opt-in `BTLEServer` log recovery (`.mobileconfig`) on `26.7`/`26.0`/`0x011B`/`ZTKA-IR57` | ~¥15 CNY (`0x0110 / FW 26.2`), [Pinduoduo](https://mobile.yangkeduo.com/goods.html?ps=wI005ehWCi) | Shared `18D1:9450` / `0x0110` IDs do not guarantee identical firmware behavior; see measured matrix on [Website](https://remote.zfdang.com/g9n9n-compatibility_en.html) · [GitHub (Chinese)](docs/g9n9n-compatibility.md) |
| Xiaomi Bluetooth Remote 2 / 2 Pro (`RC001` / `RC003`) | **Supported** | **Hold only** (hold to talk, release to stop) | **~60s** (hardware firmware limit) | **All control buttons** (single/double/long press & phrases, native HID) | 2 Pro ~¥99 CNY, [Youpin](https://www.xiaomiyoupin.com/detail?gid=183179) | `RC001` = Remote 2 (replaceable batteries), `RC003` = 2 Pro (USB-C rechargeable); identical voice and button mapping |
| T1 Air-Mouse & Keyboard Voice Remote (and compatible clones) | **Supported** | **Tap** (tested sample: press once to start, press again to stop) | **Configurable** (tested sample supports keepalive past 60s; auto-stop timeout configurable in General settings from 3–30 min, 5 min default; clone batches require individual verification) | **7 front buttons** remappable + D-pad/OK, rear QWERTY keyboard, and air mouse pass through | ~¥50 CNY, [Taobao Search](https://s.taobao.com/search?q=T1%20%E8%93%9D%E7%89%99%20%E9%A3%9E%E9%BC%A0%20%E8%AF%AD%E9%9F%B3) | Requires **direct Bluetooth** (not 2.4 GHz USB receiver); clones require individual verification; [Hardware notes](docs/t1-remote-hardware-debugging.md) (Chinese) |
| Google TV Streamer Voice Remote (GY3LE) | **Planned** | Not supported yet | — | Not supported yet | — | Adapter implementation and hardware validation pending |
| Apple Siri Remote | **Planned** | Not supported yet | — | Not supported yet | — | Adapter implementation and hardware validation pending |

See the **[Supported Remotes & Buying Guide](https://remote.zfdang.com/device_en.html)** for real photos, three-remote size comparisons, features, reference prices, and store links (see also [repo device archive](devices/supported-devices.md), Chinese). Changing the input tool to start/stop taps does not keep a pure push-to-talk remote (such as Xiaomi) recording after its physical button is released.

Unsure which remote to pick? Check the website comparison and buying guide above, or see our earlier [Xiaomi 2 Pro vs T1 Remote Comparison](devices/xiaomi-2pro-vs-t1-remote.md) (Chinese) with photos, dimensions, and voice-input differences.

The device scope is limited to these five entries. Google hardware model numbers follow [Google's regulatory documentation](https://support.google.com/product-documentation/answer/4541589?hl=en). Third-party replacements require separate validation; a seller's “compatible with G9N9N” label does not establish support.

Bluetooth pairing alone does not establish compatibility: the remote must use a supported button and audio protocol.

## Which input methods and tools can I use?

| Tool | Integration |
| --- | --- |
| [WeType / WeChat Input Method](https://z.weixin.qq.com/) | Dedicated setup entry with voice shortcut and microphone setup (prefer Auto Detect if available; otherwise Remote Buddy Mic) |
| [Doubao Input Method](https://shurufa.doubao.com/) | Dedicated setup entry with hold and tap behavior (choosing Auto Detect lets you alternate between keyboard and remote dictation) |
| [Tencent Chatterfly](https://chatterfly.tencent.com/) | Hold-to-talk only; enable global voice shortcuts, use automatic microphone selection if available (otherwise select Remote Buddy Mic), and verify with the guide |
| [Voice Buddy](https://myvoicebuddy.com/en.html) | 100% local offline AI voice input & polish tool on Apple Silicon, supporting Hold and Toggle modes with automatic microphone selection (or Remote Buddy Mic) and `Fn` trigger |
| [NetEase Bageshuo](https://bug.youdao.com/) | Dedicated setup entry with voice shortcut and microphone configuration |
| Typeless | Configure its voice shortcut and start/stop behavior |
| Wispr Flow | Configure the Push to talk shortcut. Try Auto-detect for the microphone, or select Remote Buddy Mic if needed |
| macOS Dictation | Built in, no third-party app; set the shortcut to Press 🌐 Twice. Holding the remote presses Fn twice to start, and releasing it presses Fn once to stop |
| Other voice-input tools | Configure a custom shortcut under Other Tools |

The tool must accept the virtual microphone and expose a usable voice shortcut (`Fn` or custom shortcut in Integration settings, with optional "Bypass Input Source Switching" for global-shortcut IMEs). Versions and settings vary: verify the actual behavior with the guide. A configuration entry does not mean every version has been tested.

## More information

- [FAQ & Troubleshooting](https://remote.zfdang.com/faq_en.html)
- [G9N9N Compatibility Guide](https://remote.zfdang.com/g9n9n-compatibility_en.html) ([Chinese repo notes](docs/g9n9n-compatibility.md))
- [Interface and troubleshooting](docs/interface.md)
- [Website and deployment](docs/website.md)
- [Development and builds](docs/development.md)
- [Builds and fixed signing certificates](docs/build-and-signing.md)
- [Releases and installers](docs/releases.md)
- [Architecture and scope](docs/architecture.md)
- [Privacy and testing](docs/privacy-and-testing.md)
- [Remote Buddy for Windows](https://github.com/zfdang/remote-buddy-windows)
- [Source provenance](docs/provenance.md), [GPL-3.0-only license](LICENSE), [third-party notices](THIRD_PARTY_NOTICES.md)

## Download and uninstall

Download from [GitHub Releases](https://github.com/zfdang/remote-buddy/releases) or the [website download mirror](https://remote.zfdang.com/downloads/index.en.html): choose `*_macOS_arm64.pkg` for Apple Silicon or `*_macOS_intel.pkg` for Intel. Each contains the app and its **Remote Buddy Mic** driver.

To uninstall, download `Remote_Buddy_Uninstaller_*_macOS_universal.pkg` (works on both architectures) and open the package in macOS Installer. The default removes the app, driver, and your settings, logs and caches. Uncheck the personal-data removal option to retain settings and logs. Installer’s fixed **Install** button executes uninstall actions; no software is installed. Administrator authorization is required; audio briefly restarts. See [uninstallation details](docs/uninstall.md).

## References

| Project / module | Role |
| --- | --- |
| [remote-mic-app](https://github.com/HD838A/remote-mic-app) | Code foundation for remote connectivity, audio bridging, button mappings, and interface |
| [remote-bridge-hub](https://github.com/xxb26553663-star/remote-bridge-hub) | Xiaomi ATVV protocol, ADPCM decoding, and HID mapping reference |
| [vibe-mote](https://github.com/Tilkmilk/vibe-mote) | Reference for Google TV / Chromecast remote HID buttons, ATVV audio, and third-party replacement differences (Windows implementation) |
| [ATVVoice](https://github.com/b0o/ATVVoice) | Linux implementation with verified G9N9N support; ATVV negotiation, synchronization, and keepalive reference |
| [mi-remote-mapper](https://github.com/81199000/mi-remote-mapper) | macOS CoreBluetooth, HID, and virtual audio reference; not G9N9N hardware acceptance evidence |
| [mi-ao](https://github.com/fanxeon/mi-ao) | macOS ATVV decoding and capability validation reference; unverified models such as GY3LE still require hardware validation |
| [mi_remote_control](https://github.com/godarrenw/mi_remote_control) | Reference for button actions, application profiles, and troubleshooting |
| [open-voice-bridge](https://github.com/nijez/open-voice-bridge) | Reference for device capability modeling and audio-path diagnostics |
| [BlackHole](https://github.com/ExistentialAudio/BlackHole) v0.7.2 | Virtual microphone driver |
| [MiRemoteVoice](https://github.com/VincentKingHsu/MiRemoteVoice) | USB-transport loopback compatibility design reference |
| [Sparkle](https://github.com/sparkle-project/Sparkle) 2.10.1 | macOS in-app updates with signed combined installers |
| [codex-siri-remote](https://github.com/luobosibing2/codex-siri-remote) | Historical reference for Apple remote HID and touch behavior |
| [SiriRemoteForge](https://github.com/HOLODATA-COM/SiriRemoteForge) | Historical reference for Apple remote audio and PacketLogger formats |
| [iRemote A2854](https://github.com/DaviBaum/iRemote-A2854) | Historical reference for Apple remote diagnostics and authorization |
| [Opus](https://www.opus-codec.org/) | Codec referenced by historical Apple remote compatibility code; its dynamic library is not included in the current installer |

Historical references do not imply current Apple remote support. See the [module inventory](docs/modules.md) for internal modules and macOS frameworks, and [third-party notices](THIRD_PARTY_NOTICES.md) for versions, copyrights, and licenses.

## Community Contributors

Thanks to everyone who opened an issue or pull request and helped find problems and improve Remote Buddy (ordered by date of first contribution):

[@freeyoung](https://github.com/freeyoung) · [@melotusme](https://github.com/melotusme) · [@CRENH](https://github.com/CRENH) · [@CLEVOZ](https://github.com/CLEVOZ) · [@MrTaoSix](https://github.com/MrTaoSix) · [@qingfengmingyue0811](https://github.com/qingfengmingyue0811)

[@zxy198717](https://github.com/zxy198717) · [@William-GitHu8](https://github.com/William-GitHu8) · [@xingkoo](https://github.com/xingkoo) · [@albertx2378-rgb](https://github.com/albertx2378-rgb) · [@MasterLuu](https://github.com/MasterLuu) · [@JEFFMEME](https://github.com/JEFFMEME)

[@ipcww](https://github.com/ipcww) · [@jisongkun](https://github.com/jisongkun) · [@gbxhq](https://github.com/gbxhq) · [@pengyanai](https://github.com/pengyanai) · [@brightac](https://github.com/brightac) · [@httcup](https://github.com/httcup)

[@beargege-sz](https://github.com/beargege-sz) · [@sendme365](https://github.com/sendme365) · [@wavever](https://github.com/wavever) · [@123456816-spec](https://github.com/123456816-spec) · [@s010s](https://github.com/s010s) · [@47code](https://github.com/47code)

[@tomoyachen](https://github.com/tomoyachen) · [@xgenonline](https://github.com/xgenonline) · [@forsignin](https://github.com/forsignin) · [@mayixp](https://github.com/mayixp) · [@smalllaji](https://github.com/smalllaji) · [@LaolongVincent](https://github.com/LaolongVincent)

[@killlller](https://github.com/killlller) · [@qist123](https://github.com/qist123) · [@jialun05](https://github.com/jialun05) · [@zhedian](https://github.com/zhedian) · [@jerry9692](https://github.com/jerry9692) · [@GD2021](https://github.com/GD2021)

This list is compiled from issue and pull request records. If someone is missing or you would prefer a different form of credit, please let us know in an issue.

## Trademarks and non-affiliation

Remote Buddy is an independent open-source project and is not affiliated with, endorsed by, or sponsored by **IOSPIRIT GmbH**, Apple Inc., Google LLC, Xiaomi Corporation, or Existential Audio Inc. All third-party product names, hardware models, and trademarks belong to their respective owners and are mentioned solely to describe compatibility.
