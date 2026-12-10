import AppKit
import Foundation
import SwiftUI
import Testing
@testable import RemoteBuddy

@Suite("Product privacy boundaries")
struct ProductBoundaryTests {
    @Test @MainActor func onboardingLoadsReplacementJPEGsAndRetainsDarkPNGSelection() throws {
        let resources = try testRepositoryRootURL().appendingPathComponent("Resources")
        let bundle = try #require(Bundle(path: resources.path))
        let paired = [
            "bageshuo-menu", "bageshuo-settings", "bageshuo-input-microphone",
        ]
        let lightOnly = [
            "doubao-menu", "doubao-settings", "doubao-input-microphone",
            "weixin-input-menu", "weixin-input-settings", "weixin-input-microphone",
            "voicebuddy-setting-fn", "voicebuddy-setting-mic",
            "chatterfly-settings", "chatterfly-input-microphone",
        ]
        for name in paired + lightOnly {
            let url = try #require(RemoteBuddyResourceBundle.onboardingImageURL(named: name, isDark: false, in: bundle))
            #expect(url.lastPathComponent == "\(name)-light.jpg")
            let image = try #require(NSImage(contentsOf: url))
            #expect(image.size.width > 0 && image.size.height > 0)
            let dark = try #require(RemoteBuddyResourceBundle.onboardingImageURL(named: name, isDark: true, in: bundle))
            #expect(dark.lastPathComponent == "\(name)-\(paired.contains(name) ? "dark.png" : "light.jpg")")
        }
        for name in ["typeless-settings", "typeless-input-microphone"] {
            for (language, suffix) in [(AppLanguage.simplifiedChinese, "zh"), (.english, "en")] {
                let locale = Locale(identifier: language.rawValue)
                let light = try #require(RemoteBuddyResourceBundle.onboardingImageURL(
                    named: name, isDark: false, locale: locale, in: bundle
                ))
                #expect(light.lastPathComponent == "\(name)-\(suffix)-light.jpg")
                let dark = try #require(RemoteBuddyResourceBundle.onboardingImageURL(
                    named: name, isDark: true, locale: locale, in: bundle
                ))
                #expect(dark.lastPathComponent == "\(name)-\(suffix)-light.jpg")
                let image = try #require(NSImage(contentsOf: light))
                #expect(image.size.width > 0 && image.size.height > 0)
            }
        }
        for name in ["wispr-flow-settings", "wispr-flow-input-microphone"] {
            for language in [AppLanguage.simplifiedChinese, .english] {
                for isDark in [false, true] {
                    let url = try #require(RemoteBuddyResourceBundle.onboardingImageURL(
                        named: name, isDark: isDark, locale: Locale(identifier: language.rawValue), in: bundle
                    ))
                    #expect(url.lastPathComponent == "\(name)-light.jpg")
                    #expect(NSImage(contentsOf: url) != nil)
                }
            }
        }
    }

    @Test func referencedLocalizationKeysExistInAllSupportedLanguages() throws {
        let root = try testRepositoryRootURL()
        let resources = root.appendingPathComponent("Resources")
        let appSources = root.appendingPathComponent("Sources/RemoteBuddy")
        let fileManager = FileManager.default
        let enumerator = fileManager.enumerator(at: appSources, includingPropertiesForKeys: nil)!
        var allSource = ""
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            allSource += try String(contentsOf: fileURL, encoding: .utf8) + "\n"
        }
        var referencedKeys = Set<String>()
        let patterns = [
            #"titleKey:\s*"([\w\.-]+)""#,
            #"detailKey:\s*"([\w\.-]+)""#,
            #"localization\.text\("([\w\.-]+)"\)"#,
            #"LocalizedMessage\(\s*"([\w\.-]+)""#,
        ]
        for pattern in patterns {
            let regex = try NSRegularExpression(pattern: pattern)
            let nsSource = allSource as NSString
            let matches = regex.matches(in: allSource, range: NSRange(location: 0, length: nsSource.length))
            for match in matches {
                referencedKeys.insert(nsSource.substring(with: match.range(at: 1)))
            }
        }
        let retiredPrefixes = [
            "connection.phone.",
            "connection.watch.",
            "connection.web.",
            "connection.approval.",
            "connection.trusted_devices.",
            "onboarding.apple_companion.",
            "onboarding.iphone_remote.",
            "onboarding.web_remote.",
            "onboarding.control_source.apple_companion.",
            "onboarding.control_source.web_remote.",
            "onboarding.control_method.iphone_app",
            "onboarding.control_method.web_remote",
            "onboarding.permissions.mobile_network",
            "onboarding.permissions.apple_companion",
            "onboarding.permissions.web_remote",
            "onboarding.controls.apple_companion",
            "onboarding.controls.web_remote",
            "onboarding.side.iphone",
            "onboarding.side.web",
            "macro.integration.",
        ]
        let placeholderRegex = try NSRegularExpression(
            pattern: #"%(?:\d+\$)?[+#0\- ]*(?:\d+)?(?:\.\d+)?(?:ll|l|hh|h|z|t|j)?[@dDuUxXoOfeEgGcCsSp]"#
        )
        var tablesByLanguage: [String: [String: String]] = [:]
        for lang in ["zh-Hans.lproj", "en.lproj"] {
            let stringsURL = resources.appendingPathComponent(lang).appendingPathComponent("Localizable.strings")
            let content = try String(contentsOf: stringsURL, encoding: .utf8)
            let keyRegex = try NSRegularExpression(pattern: #"^\s*"([^"\n]+)"\s*="#, options: .anchorsMatchLines)
            let nsContent = content as NSString
            let keyMatches = keyRegex.matches(in: content, range: NSRange(location: 0, length: nsContent.length))
            var definedKeys = Set<String>()
            for match in keyMatches {
                definedKeys.insert(nsContent.substring(with: match.range(at: 1)))
            }
            let missing = referencedKeys.subtracting(definedKeys)
            #expect(missing.isEmpty, "Missing keys in \(lang): \(missing)")
            let retiredFound = definedKeys.filter { key in
                retiredPrefixes.contains { key.hasPrefix($0) }
            }
            #expect(retiredFound.isEmpty, "Found retired keys in \(lang): \(retiredFound)")
            let table = try #require(NSDictionary(contentsOf: stringsURL) as? [String: String])
            #expect(Set(table.keys) == definedKeys, "Parsed keys differ from regex keys in \(lang)")
            tablesByLanguage[lang] = table
        }
        let zhTable = try #require(tablesByLanguage["zh-Hans.lproj"])
        let enTable = try #require(tablesByLanguage["en.lproj"])
        #expect(Set(zhTable.keys) == Set(enTable.keys))
        for key in zhTable.keys.sorted() {
            guard let zhValue = zhTable[key], let enValue = enTable[key] else { continue }
            let extractPlaceholders: (String) -> [String] = { text in
                let cleaned = text.replacingOccurrences(of: "%%", with: "")
                let nsCleaned = cleaned as NSString
                return placeholderRegex.matches(
                    in: cleaned,
                    range: NSRange(location: 0, length: nsCleaned.length)
                ).map { nsCleaned.substring(with: $0.range) }.sorted()
            }
            #expect(
                extractPlaceholders(zhValue) == extractPlaceholders(enValue),
                "Format placeholders mismatch for localization key \(key)"
            )
        }
    }

    @Test func releaseTagsCanBeCompared() {
        #expect(UpdateVersion.normalized("v26-10-11.021") == "26.10.11.021")
        #expect(UpdateVersion.isNewer("v26-10-11.022", than: "v26-10-11.021"))
        #expect(!UpdateVersion.isNewer("v26-10-11.021", than: "v26-10-11.022"))
    }

    @Test func updateFeedOnlyUsesProductHTTPSOrigin() {
        let selection = UpdateFeedSelection(stableFeedURLString: "https://remote.zfdang.com/appcast-arm64.xml")
        #expect(selection.feedURLString == "https://remote.zfdang.com/appcast-arm64.xml")
        for url in ["http://remote.zfdang.com/appcast-arm64.xml", "https://evil.example/appcast-arm64.xml",
                    "https://remote.zfdang.com/appcast-arm64.xml?redirect=evil", "https://user@remote.zfdang.com/appcast-arm64.xml",
                    "https://remote.zfdang.com:8443/appcast-arm64.xml", "https://remote.zfdang.com/other.xml"] {
            let rejected = UpdateFeedSelection(stableFeedURLString: url)
            #expect(rejected.validatedStableFeedURL == nil)
            #expect(rejected.feedURLString == nil)
        }
    }

    @Test func updateCheckPolicyNeverChecksInBackgroundAndFollowsNotificationToggle() {
        let enabled = UpdateCheckPolicy(receiveUpdateNotifications: true)
        #expect(!enabled.enablesSparkleAutomaticChecks)
        #expect(enabled.checksForUpdateInformationOnAboutAppear)

        let disabled = UpdateCheckPolicy(receiveUpdateNotifications: false)
        #expect(!disabled.enablesSparkleAutomaticChecks)
        #expect(!disabled.checksForUpdateInformationOnAboutAppear)
    }

    @Test @MainActor func receiveUpdateNotificationsDefaultsToTrueAndPersists() throws {
        let defaults = EphemeralUserDefaults()

        let initial = AppSettings(defaults: defaults)
        #expect(initial.receiveUpdateNotifications)

        initial.receiveUpdateNotifications = false
        let reloaded = AppSettings(defaults: defaults)
        #expect(!reloaded.receiveUpdateNotifications)
    }

    @Test @MainActor func voiceAutoStopDurationDefaultsToFiveMinutesPersistsAndFallsBackSafely() throws {
        let defaults = EphemeralUserDefaults()

        let initial = AppSettings(defaults: defaults)
        #expect(initial.voiceAutoStopDuration == .fiveMinutes)
        #expect(initial.voiceAutoStopDuration.minutes == 5)
        #expect(initial.voiceAutoStopDuration.timeInterval == 300)
        #expect(initial.voiceAutoStopDuration.maxKeepaliveExtensions == 30)

        initial.voiceAutoStopDuration = .threeMinutes
        let reloadedThree = AppSettings(defaults: defaults)
        #expect(reloadedThree.voiceAutoStopDuration == .threeMinutes)
        #expect(reloadedThree.voiceAutoStopDuration.timeInterval == 180)
        #expect(reloadedThree.voiceAutoStopDuration.maxKeepaliveExtensions == 18)

        reloadedThree.voiceAutoStopDuration = .tenMinutes
        let reloadedTen = AppSettings(defaults: defaults)
        #expect(reloadedTen.voiceAutoStopDuration == .tenMinutes)
        #expect(reloadedTen.voiceAutoStopDuration.timeInterval == 600)
        #expect(reloadedTen.voiceAutoStopDuration.maxKeepaliveExtensions == 60)

        reloadedTen.voiceAutoStopDuration = .fifteenMinutes
        let reloadedFifteen = AppSettings(defaults: defaults)
        #expect(reloadedFifteen.voiceAutoStopDuration == .fifteenMinutes)
        #expect(reloadedFifteen.voiceAutoStopDuration.timeInterval == 900)
        #expect(reloadedFifteen.voiceAutoStopDuration.maxKeepaliveExtensions == 90)

        reloadedFifteen.voiceAutoStopDuration = .thirtyMinutes
        let reloadedThirty = AppSettings(defaults: defaults)
        #expect(reloadedThirty.voiceAutoStopDuration == .thirtyMinutes)
        #expect(reloadedThirty.voiceAutoStopDuration.timeInterval == 1800)
        #expect(reloadedThirty.voiceAutoStopDuration.maxKeepaliveExtensions == 180)

        defaults.set(999, forKey: AppSettings.Keys.voiceAutoStopMinutes)
        let fallback = AppSettings(defaults: defaults)
        #expect(fallback.voiceAutoStopDuration == .fiveMinutes)
    }

    @Test @MainActor func settingsPersistPreferencesWithoutUsageData() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setAction(.commandCopy, for: .right)
        settings.gainDB = 12
        _ = settings.recordLaunchAndDetectCompletedUpdate(currentBuild: "80", sparkleHadLaunchedBefore: false)
        let persisted = defaults.persistentDomain(forName: "test") ?? [:]
        #expect(!persisted.isEmpty)
        #expect(persisted.keys.allSatisfy { !$0.hasPrefix("usage.") })
    }

    @Test @MainActor func everySetupScreenshotAndRemoteIllustrationDecodes() throws {
        let bundle = RemoteBuddyResourceBundle.mainOrDevelopment
        for name in ["doubao-menu", "doubao-settings", "system-fn",
                     "weixin-input-menu",
                     "weixin-input-settings", "bageshuo-menu",
                     "bageshuo-settings", "bageshuo-input-microphone"] {
            for theme in ["light", "dark"] {
                let url = try #require(RemoteBuddyResourceBundle.onboardingImageURL(
                    named: name, isDark: theme == "dark", in: bundle))
                let image = try #require(NSImage(contentsOf: url))
                #expect(image.isValid)
            }
        }
        let remote = try #require(bundle.url(forResource: "BuddyRemoteIllustration",
                                            withExtension: "png"))
        #expect(try #require(NSImage(contentsOf: remote)).isValid)
    }

    @Test func unavailableFeaturesStayOutOfNavigation() {
        let sections = SettingsPageBehavior.sidebarSections()
        #expect(sections.contains(.mapping))
        #expect(sections.contains(.connection))
        #expect(!SettingsSection.allCases.map(\.rawValue).contains("transcripts"))
        #expect(!SettingsSection.allCases.map(\.rawValue).contains("membership"))
    }

    @Test func generalOverviewIsFirstInNavigation() {
        let sections = SettingsPageBehavior.sidebarSections()
        #expect(sections == [.general, .permissions, .connection, .integration, .mapping, .applicationIntegration, .about])
        #expect(SettingsPageBehavior.visibleSection(for: .permissions) == .permissions)
        #expect(SettingsPageBehavior.visibleSection(for: .general) == .general)
        #expect(SettingsPageBehavior.visibleSection(for: .about) == .about)
        #expect(SettingsPageBehavior.marksUpdateAsSeen(whenSelecting: .about))
        for section in [SettingsSection.general, .permissions, .connection, .mapping, .integration, .applicationIntegration] {
            #expect(!SettingsPageBehavior.marksUpdateAsSeen(whenSelecting: section))
        }
        #expect(SettingsPageBehavior.initialSection(
            requestedSection: nil
        ) == .general)
        #expect(SettingsPageBehavior.initialSection(
            requestedSection: .permissions
        ) == .permissions)
        #expect(SettingsPageBehavior.initialSection(
            requestedSection: .general
        ) == .general)
    }

    @Test @MainActor func changingIntegrationKeepsHardwareAudioAndMappings() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let remote = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(remote)
        settings.gainDB = 6
        settings.setOnboardingControlSource(.chromecastRemote)
        settings.completeOnboarding()
        SettingsPageBehavior.beginIntegrationSetup(tool: .voiceBuddy, settings: settings)
        #expect(settings.selectedAudioDeviceUID == "BuddyMic2ch_UID")
        #expect(settings.gainDB == 6)
        #expect(settings.onboardingVoiceTool == .voiceBuddy)
        #expect(settings.onboardingControlSource == .chromecastRemote)
        #expect(settings.onboardingPurpose == .integration)
        #expect(settings.onboardingStep == .permissions)
        #expect(!settings.isOnboardingComplete)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.onboardingVoiceTool == .voiceBuddy)
        let tools = OnboardingVoiceToolVisibilityPolicy.tools
        #expect(tools.contains(.voiceBuddy))
        #expect(tools.contains(.other))
        #expect(OnboardingVoiceTool.voiceBuddy.applicationBundleIdentifier == "com.voicebuddy.app")
        #expect(OnboardingVoiceTool.voiceBuddy.supportsHoldVoiceRecording)
        let profile = VoiceToolRegistry.descriptor(for: .voiceBuddy)
        #expect(profile.supportedModes == [.hold, .toggle])
        #expect(profile.installationProbe == .applicationBundle)
        #expect(AppLinks.voiceBuddyWebsite(for: Locale(identifier: "zh-Hans")).absoluteString == "https://myvoicebuddy.com/")
        #expect(AppLinks.voiceBuddyWebsite(for: Locale(identifier: "en")).absoluteString == "https://myvoicebuddy.com/en.html")
        for source in [OnboardingControlSource.xiaomiRemote, .t1Remote, .siriRemote, .chromecastRemote] {
            let plan = OnboardingVoicePairingPlan.resolve(tool: .voiceBuddy, controlSource: source)
            #expect(plan?.binding.gestureMode == .hold)
            #expect(plan?.binding.shortcut == .function)
        }
        let chromecastTogglePlan = OnboardingVoicePairingPlan.resolve(
            tool: .voiceBuddy,
            controlSource: .chromecastRemote,
            preferredGesture: .toggle
        )
        #expect(chromecastTogglePlan?.binding.gestureMode == .toggle)
        #expect(chromecastTogglePlan?.tapModeEnabled == true)
    }

    @Test func chatterflyUsesGlobalHoldToTalkWithoutSwitchingInputSources() throws {
        let tool = OnboardingVoiceTool.chatterfly
        #expect(tool.applicationBundleIdentifier == "com.tencent.inputmethod.chatterfly")
        #expect(tool.preferredInputSourceID == nil)
        #expect(tool.supportsHoldVoiceRecording)
        let profile = VoiceToolRegistry.descriptor(for: tool)
        #expect(profile.supportedModes == [.hold])
        #expect(profile.installationProbe == .applicationBundle)
        #expect(profile.evidenceState == .pending)
        #expect(AppLinks.chatterflyWebsite.absoluteString == "https://chatterfly.tencent.com/")
        for source in [OnboardingControlSource.xiaomiRemote, .t1Remote, .chromecastRemote] {
            let plan = try #require(OnboardingVoicePairingPlan.resolve(tool: tool, controlSource: source))
            #expect(plan.binding.gestureMode == .hold)
            #expect(plan.binding.shortcut == .suggestedShortcut)
            #expect(!plan.tapModeEnabled)
        }
        let toggle = VoiceToolUserBinding(tool: tool, shortcut: .suggestedShortcut,
            gestureMode: .toggle, source: .manuallyConfirmed, validationState: .staged,
            verifiedToolVersion: nil, verifiedAt: nil)
        #expect(OnboardingVoicePairingPlan.resolve(tool: tool, controlSource: .xiaomiRemote,
            userBinding: toggle) == nil)
        var probedApplication = false
        #expect(OnboardingInputSourceSwitcher.integrationAvailability(for: tool,
            hasInputSource: { _, _ in Issue.record("Global voice must not probe input sources"); return true },
            hasApplication: { identifier in
                probedApplication = true
                return identifier == "com.tencent.inputmethod.chatterfly"
            }) == .available)
        #expect(probedApplication)
        #expect(OnboardingInputSourceSwitcher.integrationAvailability(for: tool,
            hasApplication: { _ in false }) == .notInstalled)
        #expect(OnboardingInputSourceSwitcher.validApplicationURL(
            forBundleIdentifier: "com.tencent.inputmethod.chatterfly",
            lookup: { _ in URL(fileURLWithPath: "/Users/example/.Trash/Chatterfly.app") },
            fileExists: { _ in true }
        ) == nil)
        #expect(OnboardingInputSourceSwitcher.validApplicationURL(
            forBundleIdentifier: "com.tencent.inputmethod.chatterfly",
            lookup: { _ in URL(fileURLWithPath: "/Applications/Chatterfly.app") },
            fileExists: { _ in false }
        ) == nil)
        #expect(OnboardingInputSourceSwitcher.validApplicationURL(
            forBundleIdentifier: "com.tencent.inputmethod.chatterfly",
            lookup: { _ in URL(fileURLWithPath: "/Applications/Chatterfly.app") },
            fileExists: { $0 == "/Applications/Chatterfly.app" }
        )?.path == "/Applications/Chatterfly.app")
    }

    @Test func wisprFlowDetectsTheDesktopAppAndUsesTheSelectedHoldShortcut() throws {
        let tool = OnboardingVoiceTool.wisprFlow
        #expect(tool.applicationBundleIdentifier == "com.electron.wispr-flow")
        #expect(tool.preferredInputSourceID == nil)
        #expect(OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: tool))
        #expect(VoiceToolRegistry.descriptor(for: tool).supportedModes == [.hold])
        #expect(OnboardingInputSourceSwitcher.integrationAvailability(
            for: tool, hasApplication: { $0 == "com.electron.wispr-flow" }
        ) == .available)
        #expect(OnboardingInputSourceSwitcher.integrationAvailability(
            for: tool, hasApplication: { _ in false }
        ) == .notInstalled)

        let shortcut = VoiceKeyMode.shortcut(CustomKeyboardShortcut(
            keyCode: 13, modifierFlags: [.control, .shift], keyLabel: "W"
        ))
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: tool, controlSource: .chromecastRemote, selectedShortcut: shortcut
        ))
        #expect(plan.binding.shortcut == shortcut)
        #expect(plan.binding.gestureMode == .hold)
        #expect(plan.binding.validationState == .staged)
        #expect(!plan.tapModeEnabled)
    }

    @Test func globalVoiceDiagnosticsIncludeChatterflyAndDoubaoOnly() {
        for tool in OnboardingVoiceTool.allCases {
            #expect(OnboardingVoiceTestConfigurationPolicy.requiresGlobalVoiceConfirmation(for: tool)
                == (tool == .doubao || tool == .chatterfly))
        }
    }

    @Test func integrationCatalogIncludesUninstalledToolsInConsistentOrder() {
        #expect(OnboardingVoiceToolVisibilityPolicy.tools == [
            .weixin, .doubao, .chatterfly, .voiceBuddy, .bageshuo, .typeless, .wisprFlow, .macosDictation, .other,
        ])
    }

    @Test @MainActor func integrationPageReadOnlyCopyExistsInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let localization = LocalizationStore(settings: AppSettings(defaults: defaults))
        let keys = [
            "settings.integration.title",
            "settings.integration.current",
            "settings.integration.configure",
            "settings.integration.supported_tools",
            "settings.integration.active_badge",
            "settings.integration.shortcut_title",
            "onboarding.voice_tool.voice_buddy.website",
            "onboarding.summary.tap_mode",
            "connection.voice_tap.enabled",
            "connection.voice_tap.hint_short",
        ]
        for language in [AppLanguage.english, .simplifiedChinese] {
            localization.select(language)
            for key in keys {
                let text = localization.text(key)
                #expect(!text.isEmpty && text != key)
            }
            #expect(!localization.text("onboarding.summary.tap_mode").contains("("))
            #expect(!localization.text("onboarding.summary.tap_mode").contains("（"))
        }
        localization.select(.simplifiedChinese)
        #expect(localization.text("settings.integration.shortcut_title") == "集成设置")
        #expect(localization.text("settings.integration.tap_enabled") == "点按模式：已开启")
        #expect(localization.text("settings.integration.tap_disabled") == "点按模式：未开启")
        #expect(localization.text("connection.voice_tap.enabled") == "点按热键模式（当输入工具只支持点按模式时）")
        #expect(!localization.text("connection.voice_tap.hint_short").contains("遥控器需一直按住"))
        #expect(localization.text("onboarding.summary.tap_mode") == "点按热键模式")
        localization.select(.english)
        #expect(localization.text("settings.integration.shortcut_title") == "Integration Settings")
        #expect(!localization.text("connection.voice_tap.hint_short").contains("hold-to-talk remote"))
        #expect(localization.text("onboarding.summary.tap_mode") == "Tap Hotkey Mode")
    }

    @Test @MainActor func firstRunLanguageFollowsSystemAndExplicitChoicePersists() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.applicationLanguage == .system)
        let localization = LocalizationStore(settings: settings)
        localization.select(.english)
        #expect(AppSettings(defaults: defaults).applicationLanguage == .english)
        localization.select(.simplifiedChinese)
        #expect(AppSettings(defaults: defaults).applicationLanguage == .simplifiedChinese)
    }

    @Test @MainActor func plannedRemoteIllustrationsLoadWithoutUsingTheXiaomiImage() throws {
        let resources = try testRepositoryRootURL().appendingPathComponent("Resources")
        let bundle = try #require(Bundle(path: resources.path))
        let planned = RemoteSetupDevice.allCases.filter { $0 != .xiaomi }
        #expect(Set(planned.map(\.illustrationResource)).count == 4)
        for device in planned {
            #expect(device.illustrationResource != RemoteSetupDevice.xiaomi.illustrationResource)
            let url = try #require(bundle.url(forResource: device.illustrationResource, withExtension: "png"))
            let image = try #require(NSImage(contentsOf: url))
            #expect(image.size.width > 0 && image.size.height > image.size.width)
        }
    }

    @Test func deviceScopeKeepsAllFiveRemotesOrderedAndDistinct() {
        #expect(RemoteSetupDevice.allCases == [
            .chromecastG9N9N, .t1Remote, .xiaomi, .googleStreamerGY3LE, .siriRemote,
        ])
        #expect(RemoteSetupDevice.chromecastG9N9N.googleHardwareModelNumber == "G9N9N")
        #expect(RemoteSetupDevice.googleStreamerGY3LE.googleHardwareModelNumber == "GY3LE")
        #expect(RemoteSetupDevice.allCases.filter(\.canStartSetup) == [
            .chromecastG9N9N, .t1Remote, .xiaomi, .googleStreamerGY3LE,
        ])
        // Listing non-Xiaomi devices must not admit them through the Xiaomi hardware bridge.
        #expect(RemoteCatalog.model(matchingDISModelNumber: "G9N9N") == nil)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "GY3LE") == nil)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "hid_mouse") == nil)
    }

    @Test @MainActor func t1RemoteSelectionPersistsAndResolvesCombinedSetupIllustration() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let view = OnboardingView(model: model)
        view.selectControlSource(.t1Remote)
        #expect(settings.onboardingControlSource == .t1Remote)
        #expect(settings.onboardingControlMethod == .physicalRemote)
        #expect(AppSettings(defaults: defaults).onboardingControlSource == .t1Remote)
        #expect(!model.isOnboardingControlSourceConnected(.t1Remote))
        #expect(OnboardingRemotePhotoKind.resolve(source: .t1Remote, selectedModel: .rc003)
            == .bundled(resourceName: "T1RemoteSetupIllustration"))
    }

    @Test @MainActor func g9n9nSelectionPersistsWithoutClaimingAConnection() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let view = OnboardingView(model: model)
        view.selectControlSource(.chromecastRemote)
        #expect(settings.onboardingControlSource == .chromecastRemote)
        #expect(settings.onboardingControlMethod == .physicalRemote)
        #expect(AppSettings(defaults: defaults).onboardingControlSource == .chromecastRemote)
        #expect(!model.isOnboardingControlSourceConnected(.chromecastRemote))
        #expect(OnboardingRemotePhotoKind.resolve(source: .chromecastRemote, selectedModel: .rc003)
            == .bundled(resourceName: "ChromecastG9N9NPhoto"))
        #expect(RemoteSetupDevice.chromecastG9N9N.canStartSetup)
    }

    @Test @MainActor func deviceChoicePersistsAndContinueBlocksOnlyUpcomingAdapters() throws {
        for device in RemoteSetupDevice.allCases {
            let defaults = EphemeralUserDefaults()
            let settings = AppSettings(defaults: defaults)
            settings.setOnboardingStep(.remoteAvailability)
            let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
            let view = OnboardingView(model: model)
            view.selectDevice(device)
            #expect(settings.onboardingDevice == device)
            #expect(view.canContinue == device.canStartSetup)
            #expect(AppSettings(defaults: defaults).onboardingDevice == device)
            view.continueFlow()
            if device.canStartSetup {
                #expect(settings.onboardingStep == .remote)
                #expect(!model.isOnboardingControlSourceConnected(settings.onboardingControlSource))
            } else {
                #expect(settings.onboardingStep == .remoteAvailability)
                #expect(settings.onboardingControlSource == .unselected)
                #expect(!settings.firstUseEvents.contains { $0.step == .remoteAvailability && $0.kind == .passed })
            }
            settings.restartOnboarding()
            #expect(settings.onboardingDevice == nil)
            settings.setOnboardingStep(.remoteAvailability)
            #expect(!view.canContinue)
        }
    }

    @Test @MainActor func googleSelectionKeepsItsOwnIllustrationAndConnectionValidation() throws {
        for (device, expectedSource) in [
            (RemoteSetupDevice.chromecastG9N9N, OnboardingControlSource.chromecastRemote),
            (RemoteSetupDevice.googleStreamerGY3LE, OnboardingControlSource.googleStreamerRemote),
        ] {
            let defaults = EphemeralUserDefaults()
            let settings = AppSettings(defaults: defaults)
            let view = OnboardingView(model: BridgeAppModel(settings: settings, initialAudioDevices: []))
            settings.setOnboardingStep(.remoteAvailability)
            view.selectDevice(device)
            view.continueFlow()
            #expect(settings.onboardingStep == .remote)
            #expect(settings.onboardingControlSource == expectedSource)
            let restored = AppSettings(defaults: defaults)
            #expect(restored.onboardingDevice == device)
            #expect(OnboardingRemotePhotoKind.resolve(source: restored.onboardingControlSource,
                selectedModel: .rc003, selectedDevice: restored.onboardingDevice)
                == .bundled(resourceName: device.illustrationResource))
            #expect(!OnboardingFlowPolicy.canContinue(from: .remote, voiceTool: .doubao,
                selectedDevice: device, capabilities: .init(bluetoothGranted: true,
                    inputMonitoringGranted: true, accessibilityGranted: true)))
            let expectedPairingTitle = device == .googleStreamerGY3LE
                ? "onboarding.remote.google_streamer_pairing.title"
                : "onboarding.remote.chromecast_pairing.title"
            let expectedControlsDetail = device == .googleStreamerGY3LE
                ? "onboarding.controls.google_streamer.detail"
                : "onboarding.controls.chromecast.detail"
            #expect(view.physicalRemotePairingKeys.title == expectedPairingTitle)
            #expect(view.physicalRemotePairingKeys.thirdStep == "onboarding.remote.chromecast_pairing.third")
            #expect(view.controlsDetailKey == expectedControlsDetail)
        }
        #expect(RemoteSetupDevice.googleStreamerGY3LE.canStartSetup)
        #expect(RemoteSetupDevice.googleStreamerGY3LE.onboardingSource == .googleStreamerRemote)
        #expect(OnboardingRemotePhotoKind.resolve(source: .chromecastRemote,
            selectedModel: .rc003, selectedDevice: .xiaomi)
            == .bundled(resourceName: RemoteSetupDevice.chromecastG9N9N.illustrationResource))
        #expect(AppLinks.hardwareFAQ(for: Locale(identifier: "zh_CN")).absoluteString
            == "https://remote.zfdang.com/faq.html#hardware")
        #expect(AppLinks.hardwareFAQ(for: Locale(identifier: "en_US")).absoluteString
            == "https://remote.zfdang.com/faq_en.html#hardware")
        #expect(AppLinks.permissionsFAQ(for: Locale(identifier: "zh_CN")).absoluteString
            == "https://remote.zfdang.com/faq.html#permissions-microphone")
        #expect(AppLinks.permissionsFAQ(for: Locale(identifier: "en_US")).absoluteString
            == "https://remote.zfdang.com/faq_en.html#permissions-microphone")
        #expect(AppLinks.inputMethodsFAQ(for: Locale(identifier: "zh_CN")).absoluteString
            == "https://remote.zfdang.com/faq.html#input-methods")
        #expect(AppLinks.inputMethodsFAQ(for: Locale(identifier: "en_US")).absoluteString
            == "https://remote.zfdang.com/faq_en.html#input-methods")
        #expect(AppLinks.buttonMappingFAQ(for: Locale(identifier: "zh_CN")).absoluteString
            == "https://remote.zfdang.com/faq.html#button-mapping")
        #expect(AppLinks.buttonMappingFAQ(for: Locale(identifier: "en_US")).absoluteString
            == "https://remote.zfdang.com/faq_en.html#button-mapping")
        #expect(AppLinks.applicationIntegrationFAQ(for: Locale(identifier: "zh_CN")).absoluteString
            == "https://remote.zfdang.com/faq.html#integrations")
        #expect(AppLinks.applicationIntegrationFAQ(for: Locale(identifier: "en_US")).absoluteString
            == "https://remote.zfdang.com/faq_en.html#integrations")
    }

    @Test @MainActor func gy3leDeviceOnboardingCompletesThroughControlsAndSummary() async throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingPurpose = .addDevice
        settings.setOnboardingStep(.remoteAvailability)
        let mapper = RemoteHIDKeyMapper(serviceProvider: { [] }, recoveryDefaults: defaults)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [], voiceFunctionMapper: mapper)
        let probe = OnboardingInteractionProbe(openURL: { _ in })
        let view = OnboardingView(
            model: model,
            allowsHardwareMonitoring: false,
            interactionProbe: probe,
            permissionOverrides: .allGranted
        )
        .environmentObject(LocalizationStore(settings: settings))
        let controller = NSHostingController(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 850),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer { window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        try await waitForTestCondition("GY3LE onboarding registers Continue action") {
            probe.actions["continue"] != nil
        }

        // 1. Select GY3LE on the device selection page and advance to pairing.
        settings.selectOnboardingDevice(.googleStreamerGY3LE)
        #expect(settings.onboardingControlSource == .googleStreamerRemote)
        probe.invoke("continue")
        #expect(settings.onboardingStep == .remote)

        // 2. Register a connected GY3LE profile and supply a single-key proof.
        let gy3leID = settings.registerBluetoothRemote(identifier: UUID(), model: .googleStreamerVoiceRemote)
        settings.selectRemoteProfile(gy3leID)
        model.isConnected = true
        model.connectedRemoteProfileIDs = [gy3leID]
        model.remoteInput.lastObservedRemoteButtonReport = RemoteButtonObservation(
            profileID: gy3leID,
            buttons: [.ok],
            origin: .iohid
        )
        try await waitForTestCondition("GY3LE onboarding observes single-key proof") {
            probe.lastHandledRemoteReport == RemoteButtonObservation(
                profileID: gy3leID,
                buttons: [.ok],
                origin: .iohid
            )
        }
        probe.invoke("continue")
        #expect(settings.onboardingStep == .controls)

        // 3. Verify three distinct GY3LE control buttons (including Star) advance to completion.
        let displayed = OnboardingView.displayedControlButtons(for: .googleStreamerRemote)
        #expect(displayed?.contains(.star) == true)
        #expect(displayed?.contains(.input) == false)
        for button in [RemoteButton.ok, .back, .star] {
            model.remoteInput.lastObservedRemoteButtonReport = RemoteButtonObservation(
                profileID: gy3leID,
                buttons: [button],
                origin: .iohid
            )
            try await waitForTestCondition("GY3LE controls observes \(button.rawValue)") {
                probe.lastHandledRemoteReport == RemoteButtonObservation(
                    profileID: gy3leID,
                    buttons: [button],
                    origin: .iohid
                )
            }
        }
        probe.invoke("continue")
        #expect(settings.onboardingStep == .complete)
    }

    @Test func wizardRequiresEachPermissionAndKeepsRemoteControl() {
        #expect(OnboardingBuildCapabilities.availableControlSources == [.chromecastRemote, .t1Remote, .xiaomiRemote, .googleStreamerRemote])
        let ready = OnboardingCapabilities(
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true, postEventAccessGranted: true,
            microphoneDriverInstalled: true, audioReady: true, audioOutputSelected: true
        )
        #expect(OnboardingFlowPolicy.canContinue(
            from: .permissions, voiceTool: .unselected, remoteAvailability: .unselected,
            controlMethod: .unselected, capabilities: ready
        ))
        for keyPath in [
            \OnboardingCapabilities.bluetoothGranted,
            \OnboardingCapabilities.inputMonitoringGranted,
            \OnboardingCapabilities.accessibilityGranted,
            \OnboardingCapabilities.postEventAccessGranted
        ] {
            var missing = ready
            missing[keyPath: keyPath] = false
            #expect(!OnboardingFlowPolicy.canContinue(
                from: .permissions, voiceTool: .unselected, capabilities: missing
            ))
        }
    }

    @Test func permissionsStepRequiresDriverAndPreparedAudio() {
        var ready = OnboardingCapabilities(
            bluetoothGranted: true, inputMonitoringGranted: true,
            accessibilityGranted: true, postEventAccessGranted: true, audioReady: true, audioOutputSelected: true
        )
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .permissions, voiceTool: .unselected, capabilities: ready
        ))
        ready.microphoneDriverInstalled = true
        #expect(OnboardingFlowPolicy.canContinue(
            from: .permissions, voiceTool: .unselected, capabilities: ready
        ))
    }

    @Test func inputToolRequiresViewedStepsButNoMicrophoneCheckbox() {
        let passed = OnboardingCapabilities(
            bluetoothGranted: true, inputMonitoringGranted: true, accessibilityGranted: true,
            postEventAccessGranted: true,
            voiceSessionStarted: true, voiceSamplesReceived: true,
            voiceSessionEnded: true, transcriptionAppeared: true
        )
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .voiceTool, voiceTool: .unselected, capabilities: passed
        ))
        for tool in [OnboardingVoiceTool.weixin, .doubao, .chatterfly, .voiceBuddy, .bageshuo, .typeless, .wisprFlow, .other] {
            #expect(!OnboardingFlowPolicy.canContinue(
                from: .voiceTool, voiceTool: tool, capabilities: OnboardingCapabilities()
            ))
            #expect(OnboardingFlowPolicy.canContinue(
                from: .voiceTool, voiceTool: tool,
                voiceToolSetupReady: true, capabilities: OnboardingCapabilities()
            ))
        }
        // Step 7 verifies the input result and has no configuration confirmations.
        #expect(OnboardingFlowPolicy.canContinue(
            from: .voiceTest, voiceTool: .weixin, capabilities: passed
        ))
        var incomplete = passed
        incomplete.voiceSamplesReceived = false
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .voiceTest, voiceTool: .weixin,
            capabilities: incomplete
        ))
        var typed = passed
        typed.manualTranscriptInputObserved = true
        #expect(!OnboardingFlowPolicy.canContinue(
            from: .voiceTest, voiceTool: .weixin,
            capabilities: typed
        ))
    }

    @Test @MainActor func wizardStartsWithEnvironmentAndUsesOnlyCurrentSteps() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.onboardingStep == .permissions)
        #expect(settings.onboardingControlMethod == .unselected)
        settings.setOnboardingControlSource(.xiaomiRemote)
        #expect(AppSettings(defaults: defaults).onboardingControlMethod == .physicalRemote)
        #expect(OnboardingStep.permissions.previous == nil)
        #expect(OnboardingStep.permissions.next == .remoteAvailability)
        #expect(OnboardingStep.remoteAvailability.next == .remote)
        #expect(OnboardingStep.remote.next == .controls)
        #expect(OnboardingStep.controls.next == .voiceTrigger)
        #expect(OnboardingStep.voiceTrigger.next == .voiceTool)
        #expect(OnboardingStep(rawValue: "welcome") == nil)
        #expect(OnboardingStep(rawValue: "controlMethod") == nil)
        settings.completeOnboarding()
        settings.restartOnboarding()
        #expect(settings.onboardingStep == .permissions)
        #expect(settings.onboardingControlMethod == .unselected)
    }

    @Test func independentMicrophoneIsAcceptedByWizard() {
        #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(
            uid: BuddyMicrophoneDevicePolicy.deviceUID,
            name: BuddyMicrophoneDevicePolicy.deviceName
        ))
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDevice(
            uid: "speaker", name: "MacBook Speakers"
        ))
    }

}

@Suite("Product runtime boundaries")
struct RetiredRuntimeBoundaryTests {
    @Test func retiredTransportValuesAreNotAcceptedAsConfiguration() {
        for value in ["iphone_app", "web_remote"] {
            #expect(OnboardingControlMethod(rawValue: value) == nil)
        }
        for value in ["apple_companion", "web_remote"] {
            #expect(OnboardingControlSource(rawValue: value) == nil)
        }
        #expect(OnboardingControlMethod.physicalRemote.requiresBluetoothPermission)
        #expect(OnboardingBuildCapabilities.availableControlSources == [.chromecastRemote, .t1Remote, .xiaomiRemote, .googleStreamerRemote])
    }
}
