import AppKit
import CoreGraphics
import Foundation
import Testing
import os
@testable import RemoteBuddy

@Suite("Button action catalog, labels and preset applications")
struct ButtonActionCatalogTests {
    @MainActor
    @Test func allActionsAndPresetApplicationsResolveLocalizedNamesInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))

        for language in [AppLanguage.english, .simplifiedChinese] {
            store.select(language)
            for action in ButtonAction.allCases {
                let name = action.displayName(using: store)
                #expect(!name.isEmpty, "Empty displayName for \(action) in \(language)")
                #expect(!name.hasPrefix("action."), "Unresolved key \(name) for \(action) in \(language)")
            }
            for application in PresetApplication.allCases {
                let name = application.displayName(using: store)
                #expect(!name.isEmpty, "Empty displayName for \(application) in \(language)")
                #expect(!name.hasPrefix("application."), "Unresolved key \(name) for \(application) in \(language)")
            }
            for shortKey in ["action.brightness_up_short", "action.brightness_down_short"] {
                let text = store.text(shortKey)
                #expect(text != shortKey, "Unresolved short key \(shortKey) in \(language)")
            }
        }
    }

    @MainActor
    @Test func shortcutActionsExposeDescriptiveNamesAndShortcutLabels() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))

        store.select(.simplifiedChinese)
        #expect(ButtonAction.toggleTemporaryVoiceShortcut.displayName(using: store) == "临时切换语音键快捷键")
        let overrideLabel = LocalizedMessage("settings.integration.temporary_voice_shortcut", arguments: ["Ctrl + Shift + N"])
        #expect(overrideLabel.text(using: store) == "临时快捷键：Ctrl + Shift + N")
        #expect(ButtonAction.appSwitcher.displayName(using: store) == "切换应用")
        #expect(ButtonAction.appSwitcher.shortcutDisplayLabel == "⌘Tab")
        #expect(ButtonAction.appSwitcher.detailedDisplayName(using: store) == "切换应用 (⌘Tab)")
        #expect(ButtonAction.missionControl.detailedDisplayName(using: store) == "调度中心 (⌃↑)")
        #expect(ButtonAction.notificationCenter.detailedDisplayName(using: store) == "通知中心 (fn N)")
        #expect(ButtonAction.showDesktop.detailedDisplayName(using: store) == "显示桌面 (fn F11)")
        #expect(ButtonAction.spotlight.detailedDisplayName(using: store) == "聚焦搜索 (⌘Space)")
        #expect(ButtonAction.spaceLeft.detailedDisplayName(using: store) == "上一桌面 (⌃←)")
        #expect(ButtonAction.spaceRight.detailedDisplayName(using: store) == "下一桌面 (⌃→)")
        #expect(ButtonAction.lockScreen.detailedDisplayName(using: store) == "锁定屏幕 (⌃⌘Q)")
        #expect(ButtonAction.screenshot.detailedDisplayName(using: store) == "截屏 (⇧⌘5)")
        #expect(ButtonAction.commandCopy.detailedDisplayName(using: store) == "复制 (⌘C)")
        #expect(ButtonAction.commandRefresh.detailedDisplayName(using: store) == "刷新 (⌘R)")
        #expect(ButtonAction.nextTab.detailedDisplayName(using: store) == "下一个标签页 (⌃Tab)")
        #expect(ButtonAction.commandMinimize.detailedDisplayName(using: store) == "最小化窗口 (⌘M)")
        #expect(ButtonAction.space.detailedDisplayName(using: store) == "空格 (Space)")
        #expect(ButtonAction.tab.detailedDisplayName(using: store) == "切换焦点 (⇥)")

        store.select(.english)
        #expect(overrideLabel.text(using: store) == "Temporary shortcut: Ctrl + Shift + N")
        #expect(ButtonAction.appSwitcher.detailedDisplayName(using: store) == "App Switcher (⌘Tab)")
        #expect(ButtonAction.missionControl.detailedDisplayName(using: store) == "Mission Control (⌃↑)")
        #expect(ButtonAction.notificationCenter.detailedDisplayName(using: store) == "Notification Center (fn N)")
        #expect(ButtonAction.commandCopy.detailedDisplayName(using: store) == "Copy (⌘C)")
        #expect(ButtonAction.commandRefresh.detailedDisplayName(using: store) == "Reload (⌘R)")
        #expect(ButtonAction.nextTab.detailedDisplayName(using: store) == "Next Tab (⌃Tab)")
        #expect(ButtonAction.commandMinimize.detailedDisplayName(using: store) == "Minimize Window (⌘M)")

        // Non-shortcut actions should not display a shortcut badge
        #expect(ButtonAction.scrollUp.shortcutDisplayLabel == nil)
        #expect(ButtonAction.volumeUp.shortcutDisplayLabel == nil)
        #expect(ButtonAction.brightnessUp.shortcutDisplayLabel == nil)
        #expect(ButtonAction.openWorkBuddy.shortcutDisplayLabel == nil)
    }

    @Test func newBasicKeysAndBrightnessMediaKeysInjectExpectedEvents() {
        var keys: [(CGKeyCode, CGEventFlags)] = []
        #expect(KeyboardInjector.send(.space, accessibilityTrusted: { true }, secureInputEnabled: { false },
            keyPoster: { keys.append(($0, $1)) }))
        #expect(KeyboardInjector.send(.tab, accessibilityTrusted: { true }, secureInputEnabled: { false },
            keyPoster: { keys.append(($0, $1)) }))
        #expect(keys.count == 2)
        #expect(keys[0].0 == 49 && keys[0].1.isEmpty)
        #expect(keys[1].0 == 48 && keys[1].1.isEmpty)

        var shortcutEvents: [(keyCode: Int64, type: CGEventType, flags: CGEventFlags)] = []
        #expect(KeyboardInjector.send(
            .nextTab,
            accessibilityTrusted: { true },
            secureInputEnabled: { false },
            shortcutEventPoster: { event in
                shortcutEvents.append((
                    event.getIntegerValueField(.keyboardEventKeycode),
                    event.type,
                    event.flags
                ))
                return true
            },
            shortcutHardwareFlags: { [] }
        ))
        let tabKeyEvents = shortcutEvents.filter { $0.type == .keyDown || $0.type == .keyUp }
        #expect(tabKeyEvents.count == 2)
        #expect(tabKeyEvents[0].keyCode == 48 && tabKeyEvents[0].type == .keyDown && tabKeyEvents[0].flags.contains(.maskControl))
        #expect(tabKeyEvents[1].keyCode == 48 && tabKeyEvents[1].type == .keyUp && tabKeyEvents[1].flags.contains(.maskControl))

        var mediaKeys: [Int32] = []
        #expect(KeyboardInjector.send(.brightnessUp, accessibilityTrusted: { true }, secureInputEnabled: { false },
            systemKeyPoster: { mediaKeys.append($0) }))
        #expect(KeyboardInjector.send(.brightnessDown, accessibilityTrusted: { true }, secureInputEnabled: { false },
            systemKeyPoster: { mediaKeys.append($0) }))
        #expect(mediaKeys == [2, 3])
    }

    @Test func secureInputPolicyClassifiesNewActionsCorrectly() {
        #expect(ButtonAction.space.requiresNonSecureInput == true)
        #expect(ButtonAction.tab.requiresNonSecureInput == true)
        #expect(ButtonAction.commandMinimize.category == .basicKeys)
        #expect(ButtonAction.nextTab.category == .basicKeys)
        for action: ButtonAction in [
            .commandRefresh, .nextTab, .commandMinimize, .missionControl, .notificationCenter, .spotlight, .spaceLeft, .spaceRight,
            .lockScreen, .screenshot, .brightnessUp, .brightnessDown,
            .openDeepSeekHarness, .openWorkBuddy, .openHermes, .openChatGPT, .openVSCode,
            .openGhostty, .openITerm2, .openTerminal, .openFeishu, .openDingTalk,
            .openAppleMusic, .openSpotify, .openFinder,
        ] {
            #expect(action.requiresNonSecureInput == false, "\(action) should not require non-secure input")
        }
        for action in ButtonAction.allCases {
            if action.presetApplication != nil {
                #expect(action.category == .applications)
                #expect(action.requiresNonSecureInput == false)
            } else {
                _ = action.category
            }
        }
    }

    @Test func temporaryVoiceShortcutKeepsItsPayloadWhenTheMappingIsSaved() throws {
        let mapping = ConfiguredButtonAction(
            action: .toggleTemporaryVoiceShortcut,
            shortcut: .init(keyCode: 15, modifierFlags: [.control, .command], keyLabel: "R"),
            urlString: "https://example.com"
        )
        let normalized = mapping.normalizedForAction()
        let restored = try JSONDecoder().decode(
            ConfiguredButtonAction.self, from: JSONEncoder().encode(normalized)
        )
        #expect(restored.action.category == .custom)
        #expect(restored.shortcut == mapping.shortcut)
        #expect(restored.urlString == nil)
    }

    @Test func presetApplicationsSupportAlternateBundleIdentifiersAndNewEntries() {
        #expect(PresetApplication.deepSeekHarness.bundleIdentifier == "com.deepseek.dsh")
        #expect(PresetApplication.workBuddy.bundleIdentifier == "com.tencent.workbuddy.mac")
        #expect(PresetApplication.hermes.bundleIdentifier == "com.nousresearch.hermes")
        #expect(PresetApplication.workBuddy.isInstalled(in: ["com.tencent.workbuddy.mac"]))
        #expect(PresetApplication.workBuddy.isInstalled(in: ["com.workbuddy.workbuddy"]))
        #expect(PresetApplication.workBuddy.isInstalled(in: ["com.workbuddy.workbuddy-ai"]))
        #expect(PresetApplication.feishu.isInstalled(in: ["com.bytedance.macos.feishu"]))
        #expect(PresetApplication.feishu.isInstalled(in: ["com.electron.lark"]))
        #expect(PresetApplication.dingTalk.isInstalled(in: ["5ZSL2CJU2T.com.dingtalk.mac"]))
        #expect(PresetApplication.dingTalk.isInstalled(in: ["com.alibaba.DingTalkMac"]))

        let installed: Set<String> = [
            "com.deepseek.dsh",
            "com.workbuddy.workbuddy-ai",
            "com.nousresearch.hermes",
            "com.bytedance.macos.feishu",
        ]
        let picker = ButtonAction.pickerActions(installedBundleIdentifiers: installed, current: .disabled)
        #expect(picker.contains(.openDeepSeekHarness))
        #expect(picker.contains(.openWorkBuddy))
        #expect(picker.contains(.openHermes))
        #expect(picker.contains(.openFeishu))
        #expect(!picker.contains(.openSpotify))

        nonisolated(unsafe) var openedURL: URL?
        KeyboardInjector.open(
            .workBuddy,
            focusRequestID: 1,
            applicationURL: { bundleID in
                bundleID == "com.workbuddy.workbuddy-ai" ? URL(fileURLWithPath: "/Applications/WorkBuddy AI.app") : nil
            },
            applicationOpener: { url, _, completion in
                openedURL = url
                completion(123, nil)
            },
            applicationFocuser: { _, _, _, _ in }
        )
        #expect(openedURL == URL(fileURLWithPath: "/Applications/WorkBuddy AI.app"))
    }

    @Test @MainActor func remoteActionOpensCustomAppFromSavedPathBeforeLaunchServicesRegistration() throws {
        let bundleID = "com.example.remote-buddy-test.\(UUID().uuidString.lowercased())"
        let defaults = EphemeralUserDefaults()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(bundleID, isDirectory: true)
        let app = directory.appendingPathComponent("Custom.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let info = ["CFBundleIdentifier": bundleID, "CFBundlePackageType": "APPL"]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        #expect(NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) == nil)

        let settings = AppSettings(defaults: defaults)
        let profileID = settings.addCustomApplicationProfile(.init(displayName: "Custom",
            bundleIdentifier: bundleID, applicationPath: app.path))
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let openedPath = OSAllocatedUnfairLock(initialState: Optional<String>.none)
        #expect(model.performExternalConfiguredAction(
            .init(action: .openCustomApplication, shortcut: nil, applicationProfileID: profileID),
            customApplicationOpener: { url, _, completion in
                openedPath.withLock { $0 = url.path }
                completion(nil, nil)
            }
        ))
        #expect(openedPath.withLock { $0 } == app.path)
    }

    @Test @MainActor func openURLActionValidatesPersistsAndOpensWithoutAccessibility() throws {
        #expect(ButtonAction.openURL.category == .custom)
        #expect(ButtonAction.openURL.requiresNonSecureInput == false)

        #expect(CustomActionURLPolicy.validatedURL(from: " https://remote.zfdang.com ")?.absoluteString == "https://remote.zfdang.com")
        #expect(CustomActionURLPolicy.validatedURL(from: "shortcuts://")?.absoluteString == "shortcuts://")
        #expect(CustomActionURLPolicy.validatedURL(from: "shortcuts://run-shortcut?name=Morning Brief") != nil)
        #expect(CustomActionURLPolicy.validatedURL(from: "shortcuts://run-shortcut?name=早安工作流") != nil)
        #expect(CustomActionURLPolicy.summaryLabel(for: "https://remote.zfdang.com/docs") == "remote.zfdang.com")
        #expect(CustomActionURLPolicy.summaryLabel(for: "shortcuts://run-shortcut?name=早安") == "shortcuts: 早安")

        for unsafeOrInvalid in [nil, "", "   ", "https://", "http://", "shortcuts://run-shortcut?name=", "file:///etc/passwd", "javascript:alert(1)", "data:text/html,test", "not a url"] {
            #expect(CustomActionURLPolicy.validatedURL(from: unsafeOrInvalid) == nil)
        }

        var launchedURLs: [URL] = []
        #expect(KeyboardInjector.send(
            .openURL,
            urlString: "shortcuts://run-shortcut?name=Test%20Flow",
            urlOpener: {
                launchedURLs.append($0)
                return true
            },
            accessibilityTrusted: { false }
        ))
        #expect(launchedURLs == [URL(string: "shortcuts://run-shortcut?name=Test%20Flow")!])

        #expect(!KeyboardInjector.send(
            .openURL,
            urlString: "file:///bin/sh",
            urlOpener: {
                launchedURLs.append($0)
                return true
            },
            accessibilityTrusted: { true }
        ))
        #expect(launchedURLs.count == 1)

        // Verify per-remote & secondary-trigger URL persistence across reload.
        let defaults = EphemeralUserDefaults()

        let settings = AppSettings(defaults: defaults)
        let profileID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(profileID)
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openURL, shortcut: nil, urlString: "https://example.com"),
            for: .home,
            trigger: .singleClick,
            profileID: profileID
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .openURL, shortcut: nil, urlString: "shortcuts://run-shortcut?name=Combo"),
            for: .home,
            trigger: .doubleClick,
            profileID: profileID
        )

        let reloaded = AppSettings(defaults: defaults)
        let single = reloaded.configuredAction(for: .home, trigger: .singleClick)
        let double = reloaded.configuredAction(for: .home, trigger: .doubleClick)
        #expect(single.action == .openURL)
        #expect(single.urlString == "https://example.com")
        #expect(double.action == .openURL)
        #expect(double.urlString == "shortcuts://run-shortcut?name=Combo")
    }

    @Test func shortcutsRunURLPercentEncodesPlainNames() {
        #expect(CustomActionURLPolicy.shortcutsRunURL(name: nil) == nil)
        #expect(CustomActionURLPolicy.shortcutsRunURL(name: "   ") == nil)

        let name = " 早安工作流 & Q1 "
        guard let url = CustomActionURLPolicy.shortcutsRunURL(name: name) else {
            Issue.record("expected encoded shortcuts URL")
            return
        }
        #expect(url.scheme == "shortcuts")
        #expect(url.host == "run-shortcut")
        let absolute = url.absoluteString
        #expect(absolute.hasPrefix("shortcuts://run-shortcut?name="))
        #expect(absolute.contains("%20"))
        #expect(!absolute.contains(" "))
        #expect(!absolute.contains("&"))

        let decodedName = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "name" })?.value
        #expect(decodedName == "早安工作流 & Q1")
        #expect(CustomActionURLPolicy.validatedURL(from: absolute) != nil)
        #expect(CustomActionURLPolicy.summaryLabel(for: absolute) == "shortcuts: 早安工作流 & Q1")
    }

    @Test func shortcutNameDecodesGeneratedAndRawURLs() {
        let generated = CustomActionURLPolicy.shortcutsRunURL(name: " 早安工作流 & Q1 ")
        #expect(generated != nil)
        #expect(CustomActionURLPolicy.shortcutName(from: generated?.absoluteString) == "早安工作流 & Q1")
        #expect(CustomActionURLPolicy.shortcutName(from: "shortcuts://run-shortcut?name=%E6%97%A9%E5%AE%89") == "早安")
        #expect(CustomActionURLPolicy.shortcutName(from: "shortcuts://run-shortcut?name=") == nil)
        #expect(CustomActionURLPolicy.shortcutName(from: "https://example.com") == nil)
        #expect(CustomActionURLPolicy.shortcutName(from: nil) == nil)
    }

    @Test @MainActor func textSnippetActionValidatesAndPersistsAcrossProfilesAndOverrides() throws {
        #expect(ButtonAction.textSnippet.category == .commonPhrases)
        #expect(ButtonAction.textSnippet.requiresNonSecureInput == true)
        #expect(ButtonAction.textSnippet.requiresAccessibilityForAction == true)
        #expect(ButtonAction.textSnippet.isAppInternal == false)

        #expect(DirectPhrasePolicy.normalizedInput(nil) == nil)
        #expect(DirectPhrasePolicy.normalizedInput("") == nil)
        #expect(DirectPhrasePolicy.normalizedInput("  keep ") == "  keep ")

        #expect(DirectPhrasePolicy.validatedText(from: nil) == nil)
        #expect(DirectPhrasePolicy.validatedText(from: "   \n\t ") == nil)
        #expect(DirectPhrasePolicy.validatedText(from: String(repeating: "a", count: DirectPhrasePolicy.maximumLength)) != nil)
        #expect(DirectPhrasePolicy.validatedText(from: String(repeating: "a", count: DirectPhrasePolicy.maximumLength + 1)) == nil)
        #expect(DirectPhrasePolicy.validatedText(from: "/handoff Q1 ") == "/handoff Q1 ")

        #expect(DirectPhrasePolicy.summaryLabel(for: nil) == nil)
        #expect(DirectPhrasePolicy.summaryLabel(for: "   ") == nil)
        #expect(DirectPhrasePolicy.summaryLabel(for: "第一行\n第二行") == "\"第一行 第二行\"")
        #expect(DirectPhrasePolicy.summaryLabel(for: "123456789") == "\"12345678…\"")

        let snippet = ConfiguredButtonAction(
            action: .textSnippet,
            shortcut: nil,
            urlString: "https://example.com",
            phraseText: " /handoff "
        ).normalizedForAction()
        #expect(snippet.phraseText == " /handoff ")
        #expect(snippet.urlString == nil)

        let cleared = ConfiguredButtonAction(
            action: .escape,
            shortcut: nil,
            phraseText: "stale"
        ).normalizedForAction()
        #expect(cleared.phraseText == nil)

        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let primaryID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let backgroundID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(primaryID)

        settings.setBaseBinding(
            ConfiguredButtonAction(action: .textSnippet, shortcut: nil, phraseText: " 单击短语 "),
            for: .home,
            trigger: .singleClick,
            profileID: primaryID
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .textSnippet, shortcut: nil, phraseText: "双击短语"),
            for: .home,
            trigger: .doubleClick,
            profileID: primaryID
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .textSnippet, shortcut: nil, phraseText: "长按短语"),
            for: .home,
            trigger: .longPress,
            profileID: primaryID
        )
        settings.setBaseBinding(
            ConfiguredButtonAction(action: .textSnippet, shortcut: nil, phraseText: "后台遥控器短语"),
            for: .menu,
            trigger: .singleClick,
            profileID: backgroundID
        )
        settings.addApplicationButtonProfile(bundleID: "com.apple.Notes", name: "Notes")
        settings.setApplicationScopedAction(
            ConfiguredButtonAction(action: .textSnippet, shortcut: nil, phraseText: "备忘录专用"),
            bundleID: "com.apple.Notes",
            button: .home,
            trigger: .singleClick
        )

        let reloaded = AppSettings(defaults: defaults)
        let single = reloaded.configuredAction(for: .home, trigger: .singleClick)
        let double = reloaded.configuredAction(for: .home, trigger: .doubleClick)
        let longPress = reloaded.configuredAction(for: .home, trigger: .longPress)
        let background = reloaded.configuredAction(for: .menu, trigger: .singleClick, profileID: backgroundID)
        let override = reloaded.configuredAction(
            for: .home,
            trigger: .singleClick,
            profileID: primaryID,
            applicationScope: .fixed("com.apple.Notes")
        )
        #expect(single.action == .textSnippet)
        #expect(single.phraseText == " 单击短语 ")
        #expect(double.action == .textSnippet)
        #expect(double.phraseText == "双击短语")
        #expect(longPress.action == .textSnippet)
        #expect(longPress.phraseText == "长按短语")
        #expect(background.action == .textSnippet)
        #expect(background.phraseText == "后台遥控器短语")
        #expect(override.action == .textSnippet)
        #expect(override.phraseText == "备忘录专用")

        // Switching away from .textSnippet clears phraseText so switching back never resurrects stale text.
        reloaded.setBaseBinding(
            ConfiguredButtonAction(action: .escape, shortcut: nil, phraseText: " 单击短语 "),
            for: .home,
            trigger: .singleClick,
            profileID: primaryID
        )
        reloaded.setBaseBinding(
            ConfiguredButtonAction(action: .escape, shortcut: nil, phraseText: "双击短语"),
            for: .home,
            trigger: .doubleClick,
            profileID: primaryID
        )
        reloaded.setBaseBinding(
            ConfiguredButtonAction(action: .escape, shortcut: nil, phraseText: "后台遥控器短语"),
            for: .menu,
            trigger: .singleClick,
            profileID: backgroundID
        )
        reloaded.setAction(.escape, for: .home, trigger: .longPress)
        reloaded.setBaseBinding(
            ConfiguredButtonAction(action: .textSnippet, shortcut: nil, phraseText: "待清理"),
            for: .ok,
            trigger: .singleClick,
            profileID: primaryID
        )
        #expect(reloaded.buttonPhraseTexts[.ok] == "待清理")
        reloaded.setAction(.escape, for: .ok)

        let afterSwitch = AppSettings(defaults: defaults)
        #expect(afterSwitch.buttonPhraseTexts[.home] == nil)
        #expect(afterSwitch.buttonPhraseTexts[.ok] == nil)
        #expect(afterSwitch.configuredAction(for: .home, trigger: .singleClick).phraseText == nil)
        #expect(afterSwitch.configuredAction(for: .home, trigger: .doubleClick).phraseText == nil)
        #expect(afterSwitch.configuredAction(for: .home, trigger: .longPress).phraseText == nil)
        #expect(afterSwitch.configuredAction(for: .menu, trigger: .singleClick, profileID: backgroundID).phraseText == nil)
        afterSwitch.setAction(.textSnippet, for: .home)
        #expect(afterSwitch.configuredAction(for: .home, trigger: .singleClick).phraseText == nil)
    }
}

@Suite("Configured action secure input")
struct ConfiguredActionSafetyTests {
    @Test(arguments: [ButtonAction.commandPaste, .commandCopy, .commandCut, .returnKey, .customShortcut])
    func sensitiveActionsAreRejectedBeforeSubmittingEvents(action: ButtonAction) {
        #expect(!KeyboardInjector.send(action, accessibilityTrusted: { true }, secureInputEnabled: { true },
            keyPoster: { _, _ in Issue.record("Blocked action posted an event") },
            shortcutEventPoster: { _ in Issue.record("Blocked shortcut posted an event"); return false }))
    }

    @Test func ordinaryNavigationAndMediaRemainAvailableAndPolicyIsReadAtSubmission() {
        var secure = false
        var keys = 0
        let send = { KeyboardInjector.send(.commandPaste, accessibilityTrusted: { true },
            secureInputEnabled: { secure }, shortcutEventPoster: { event in
                if event.type == .keyDown { keys += 1 }; return true
            }, shortcutHardwareFlags: { [] }) }
        #expect(send())
        secure = true
        #expect(!send())
        #expect(keys == 1)
        #expect(KeyboardInjector.send(.arrowLeft, accessibilityTrusted: { true }, secureInputEnabled: { true },
            keyPoster: { _, _ in keys += 1 }))
        var media = 0
        #expect(KeyboardInjector.send(.volumeUp, accessibilityTrusted: { true }, secureInputEnabled: { true },
            systemKeyPoster: { _ in media += 1 }))
        #expect(keys == 2)
        #expect(media == 1)
    }
}
