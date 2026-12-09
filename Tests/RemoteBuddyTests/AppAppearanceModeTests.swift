import AppKit
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("App appearance mode")
struct AppAppearanceModeTests {
    private func makeDefaults(function: String = #function) -> (UserDefaults, String) {
        let suiteName = "AppAppearanceModeTests.\(function).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    @Test func appKitAppearanceMapping() {
        #expect(AppAppearanceMode.system.appKitAppearance == nil)
        #expect(AppAppearanceMode.light.appKitAppearance?.name == .aqua)
        #expect(AppAppearanceMode.dark.appKitAppearance?.name == .darkAqua)
    }

    @Test func swiftUIPreferredColorSchemeMapping() {
        #expect(AppAppearanceMode.system.preferredColorScheme == nil)
        #expect(AppAppearanceMode.light.preferredColorScheme == .light)
        #expect(AppAppearanceMode.dark.preferredColorScheme == .dark)
    }

    @Test @MainActor func windowAppearanceUpdatesAcrossModeTransitions() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )

        window.appearance = AppAppearanceMode.dark.appKitAppearance
        #expect(window.appearance?.name == .darkAqua)

        window.appearance = AppAppearanceMode.light.appKitAppearance
        #expect(window.appearance?.name == .aqua)

        window.appearance = AppAppearanceMode.system.appKitAppearance
        #expect(window.appearance == nil)
    }

    @Test @MainActor func defaultAppearanceModeIsSystem() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.appearanceMode == .system)
    }

    @Test @MainActor func appearanceModePersistenceRoundTrip() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)

        settings.appearanceMode = .dark
        #expect(defaults.string(forKey: AppSettings.Keys.appearanceMode) == "dark")
        #expect(AppSettings(defaults: defaults).appearanceMode == .dark)

        settings.appearanceMode = .light
        #expect(defaults.string(forKey: AppSettings.Keys.appearanceMode) == "light")
        #expect(AppSettings(defaults: defaults).appearanceMode == .light)

        settings.appearanceMode = .system
        #expect(defaults.string(forKey: AppSettings.Keys.appearanceMode) == "system")
        #expect(AppSettings(defaults: defaults).appearanceMode == .system)
    }

    @Test @MainActor func invalidStoredAppearanceModeFallsBackToSystem() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("sepia", forKey: AppSettings.Keys.appearanceMode)

        let settings = AppSettings(defaults: defaults)
        #expect(settings.appearanceMode == .system)
    }

    @Test @MainActor func appearanceLocalizationKeysExistInEnglishAndSimplifiedChinese() {
        let (defaults, suiteName) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)
        let keys = [
            "about.preferences.appearance",
            "about.preferences.appearance_help",
        ] + AppAppearanceMode.allCases.map(\.titleKey)

        for language in [AppLanguage.english, AppLanguage.simplifiedChinese] {
            localization.select(language)
            for key in keys {
                let value = localization.text(key)
                #expect(!value.isEmpty)
                #expect(value != key)
            }
        }
    }
}
