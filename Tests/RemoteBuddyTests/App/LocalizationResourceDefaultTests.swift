import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Default localization resource lookup") @MainActor
struct LocalizationResourceDefaultTests {
    @Test func bareExecutableUsesResourcesAndLanguageChangesKeepOldSnapshotsStable() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))
        for key in [SettingsSection.permissions.titleKey, SettingsSection.general.titleKey, SettingsSection.about.titleKey] {
            store.select(.english)
            let english = store.text(key)
            let snapshot = store.snapshot
            store.select(.simplifiedChinese)
            let chinese = store.text(key)
            #expect(english != key)
            #expect(chinese != key)
            #expect(english != chinese)
            #expect(snapshot.text(key) == english)
            #expect(LocalizationSnapshot(language: .english).text(key) == english)
        }
    }

    @Test func rc003VoiceExtensionTestResolvesInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))
        let key = "about.preferences.rc003_voice_extension_test"
        store.select(.english)
        let english = store.text(key)
        store.select(.simplifiedChinese)
        let chinese = store.text(key)
        #expect(english == "Test extended voice feature")
        #expect(chinese == "测试长时间语音功能")
    }

    @Test func statusItemShowMenuResolvesInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))
        let key = "status_item.accessibility.show_menu"
        store.select(.english)
        let english = store.text(key)
        store.select(.simplifiedChinese)
        let chinese = store.text(key)
        #expect(english == "Show Menu")
        #expect(chinese == "显示菜单")
    }

    @Test func helpAndSupportResolvesInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))
        let key = "menu.help_and_support"
        store.select(.english)
        let english = store.text(key)
        store.select(.simplifiedChinese)
        let chinese = store.text(key)
        #expect(english == "Help & Support")
        #expect(chinese == "帮助与支持")
    }

    @Test func doubaoSettingsGuideUsesLongPressModeLabelInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))
        let key = "onboarding.voice_tool.guide.screenshot.doubao_settings"
        store.select(.simplifiedChinese)
        let chinese = LocalizedMessage(key, arguments: ["Ctrl (^) + Shift (⇧) + R"]).text(using: store)
        #expect(chinese.contains("「长按模式」"))
        #expect(!chinese.contains("「按住说话」"))

        store.select(.english)
        let english = LocalizedMessage(key, arguments: ["Ctrl (^) + Shift (⇧) + R"]).text(using: store)
        #expect(english.contains("Long-Press mode (长按模式)"))
        #expect(!english.contains("Hold-to-Talk"))
    }

    @Test func websiteURLResolvesPerLocale() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))
        store.select(.english)
        #expect(store.snapshot.localizedWebsiteURL == URL(string: "https://remote.zfdang.com/index.en.html")!)
        #expect(store.snapshot.localizedDownloadsURL == URL(string: "https://remote.zfdang.com/downloads/index.en.html")!)
        store.select(.simplifiedChinese)
        #expect(store.snapshot.localizedWebsiteURL == URL(string: "https://remote.zfdang.com/")!)
        #expect(store.snapshot.localizedDownloadsURL == URL(string: "https://remote.zfdang.com/downloads/")!)
        #expect(AppLinks.englishWebsite == URL(string: "https://remote.zfdang.com/index.en.html")!)
        #expect(AppLinks.chineseWebsite == URL(string: "https://remote.zfdang.com/")!)
        #expect(AppLinks.website(for: Locale(identifier: "en_US")) == URL(string: "https://remote.zfdang.com/index.en.html")!)
        #expect(AppLinks.website(for: Locale(identifier: "zh_CN")) == URL(string: "https://remote.zfdang.com/")!)
        #expect(AppLinks.downloads(for: Locale(identifier: "en_US")) == URL(string: "https://remote.zfdang.com/downloads/index.en.html")!)
        #expect(AppLinks.downloads(for: Locale(identifier: "zh_CN")) == URL(string: "https://remote.zfdang.com/downloads/")!)
    }

    @Test func unknownAndSiriRemoteModelDisplayNamesResolveInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))

        store.select(.simplifiedChinese)
        #expect(store.text(RemoteModel.unknown.localizationKey) == "未识别的遥控器")
        #expect(store.text(RemoteModel.rc001.localizationKey) == "小米遥控器 2")
        #expect(store.text(RemoteModel.rc003.localizationKey) == "小米遥控器 2 Pro")
        #expect(store.text(RemoteModel.appleSiriRemoteA2854.localizationKey) == "苹果遥控器第 7 代")
        #expect(store.text(RemoteModel.appleSiriRemoteA2540.localizationKey) == "苹果遥控器第 6 代")
        #expect(store.text(RemoteModel.chromecastVoiceRemote.localizationKey) == "G9N9N")
        #expect(store.text(RemoteModel.googleStreamerVoiceRemote.localizationKey) == "GY3LE")
        #expect(store.text(RemoteModel.t1Remote.localizationKey) == "T1-Remote")
        #expect(store.text(OnboardingControlSource.googleStreamerRemote.titleKey) == "Google TV Streamer 语音遥控器（GY3LE）")
        #expect(store.text(OnboardingControlSource.googleStreamerRemote.detailKey) == "支持按住说话或按一次说话。")
        #expect(RemoteButton.star.displayName(using: store) == "星号键")
        #expect(RemoteButton.star.shortLabel(using: store) == "★")

        let unknownProfile = RemoteDeviceProfile(
            model: .unknown,
            mappings: .init(buttonBindings: [:], buttonShortcuts: [:], secondaryButtonBindings: [:])
        )
        #expect(store.text(unknownProfile.displayNameFallbackKey) == "未识别的遥控器")

        store.select(.english)
        #expect(store.text(RemoteModel.unknown.localizationKey) == "Unrecognized Remote")
        #expect(store.text(RemoteModel.rc001.localizationKey) == "Xiaomi Remote 2")
        #expect(store.text(RemoteModel.rc003.localizationKey) == "Xiaomi Remote 2 Pro")
        #expect(store.text(RemoteModel.appleSiriRemoteA2854.localizationKey) == "Apple Remote (7th Generation)")
        #expect(store.text(RemoteModel.appleSiriRemoteA2540.localizationKey) == "Apple Remote (6th Generation)")
        #expect(store.text(RemoteModel.chromecastVoiceRemote.localizationKey) == "G9N9N")
        #expect(store.text(RemoteModel.googleStreamerVoiceRemote.localizationKey) == "GY3LE")
        #expect(store.text(RemoteModel.t1Remote.localizationKey) == "T1-Remote")
        #expect(store.text(OnboardingControlSource.googleStreamerRemote.titleKey) == "Google TV Streamer Voice Remote (GY3LE)")
        #expect(store.text(OnboardingControlSource.googleStreamerRemote.detailKey) == "Choose hold-to-talk or tap once to start and again to stop.")
        #expect(RemoteButton.star.displayName(using: store) == "Star button")
        #expect(RemoteButton.star.shortLabel(using: store) == "★")
        #expect(store.text(unknownProfile.displayNameFallbackKey) == "Unrecognized Remote")
    }

    @Test func statusItemActionResolverDecisionRules() {
        #expect(StatusItemActionResolver.shouldShowMenu(eventType: .rightMouseUp, modifierFlags: []))
        #expect(StatusItemActionResolver.shouldShowMenu(eventType: .rightMouseUp, modifierFlags: .control))
        #expect(StatusItemActionResolver.shouldShowMenu(eventType: .leftMouseUp, modifierFlags: .control))
        #expect(StatusItemActionResolver.shouldShowMenu(eventType: .leftMouseUp, modifierFlags: [.control, .shift]))
        #expect(!StatusItemActionResolver.shouldShowMenu(eventType: .leftMouseUp, modifierFlags: []))
        #expect(!StatusItemActionResolver.shouldShowMenu(eventType: .leftMouseUp, modifierFlags: .shift))
        #expect(!StatusItemActionResolver.shouldShowMenu(eventType: .leftMouseUp, modifierFlags: .command))
        #expect(!StatusItemActionResolver.shouldShowMenu(eventType: .leftMouseUp, modifierFlags: .option))
        #expect(!StatusItemActionResolver.shouldShowMenu(eventType: nil, modifierFlags: nil))
    }
}

@Suite("Localization snapshot immutability")
@MainActor
struct LocalizationSnapshotImmutabilityTests {
    @Test @MainActor func immutableLocalizationSnapshotKeepsItsLanguageWhenUISelectionChanges() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults),
                                      resourceBundle: RemoteBuddyResourceBundle.mainOrDevelopment)
        store.select(.english)
        let snapshot = store.snapshot
        store.select(.simplifiedChinese)
        #expect(snapshot.locale.identifier == "en")
        #expect(store.locale.identifier == "zh-Hans")
        #expect(snapshot.text("common.action.cancel") == "Cancel")
        #expect(store.text("common.action.cancel") != snapshot.text("common.action.cancel"))
    }
}
