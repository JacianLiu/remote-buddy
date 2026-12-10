import AppKit
import Foundation
import SwiftUI
import Testing
@testable import RemoteBuddy

@Suite("Settings window layout")
struct SettingsWindowLayoutTests {
    @Test(arguments: [CGRect(x: 0, y: 25, width: 800, height: 550),
                      CGRect(x: -1280, y: 40, width: 1280, height: 680),
                      CGRect(x: 200, y: -900, width: 640, height: 480)])
    func restoredLargeWindowFitsVisibleScreen(screen: CGRect) {
        let saved = CGRect(x: 1500, y: 100, width: 1020, height: 794)
        let fitted = SettingsWindowLayout.fittedFrame(saved, in: screen)
        #expect(screen.contains(fitted))
        let minimum = SettingsWindowLayout.minimumWindowSize(in: screen)
        #expect(minimum.width <= fitted.width)
        #expect(minimum.height <= fitted.height)
    }

    @Test(arguments: [CGFloat(500), 680, 732])
    func onboardingCanvasUsesActualViewportHeight(height: CGFloat) {
        let canvas = SettingsWindowLayout.canvasSize(viewport: CGSize(width: 720, height: height),
            minimum: SettingsWindowLayout.onboardingMinimumCanvasSize)
        #expect(canvas.height == height)
        #expect(canvas.width == 980)
    }

    @Test func onlyClosedWindowsMoveToAnotherTargetScreen() {
        #expect(SettingsWindowDisplayPolicy.shouldMove(isOpen: false, currentScreen: 0, targetScreen: 1))
        #expect(!SettingsWindowDisplayPolicy.shouldMove(isOpen: true, currentScreen: 0, targetScreen: 1))
        #expect(!SettingsWindowDisplayPolicy.shouldMove(isOpen: false, currentScreen: 1, targetScreen: 1))
        #expect(!SettingsWindowDisplayPolicy.shouldMove(isOpen: false, currentScreen: 0, targetScreen: nil))
    }

    @Test func compactViewportKeepsFullCanvasAndDesktopHasNoOverflow() {
        let compact = SettingsWindowLayout.canvasSize(viewport: CGSize(width: 720, height: 500))
        #expect(compact == CGSize(width: 980, height: 732))
        let desktop = CGSize(width: 1200, height: 900)
        #expect(SettingsWindowLayout.canvasSize(viewport: desktop) == desktop)
    }

    @Test func activationPolicyBecomesRegularWhileWindowIsOpen() {
        #expect(SettingsWindowActivationPolicy.value(showDockIcon: false, isSettingsWindowOpen: false) == .accessory)
        #expect(SettingsWindowActivationPolicy.value(showDockIcon: true, isSettingsWindowOpen: false) == .regular)
        #expect(SettingsWindowActivationPolicy.value(showDockIcon: false, isSettingsWindowOpen: true) == .regular)
        #expect(SettingsWindowActivationPolicy.value(showDockIcon: true, isSettingsWindowOpen: true) == .regular)
    }

    @Test func deactivationOnCloseOnlyWhenDockIconNotPersisted() {
        #expect(SettingsWindowActivationPolicy.shouldDeactivateOnClose(showDockIcon: false))
        #expect(!SettingsWindowActivationPolicy.shouldDeactivateOnClose(showDockIcon: true))
    }

    @Test @MainActor func completedUpdateVersionIsConsumedOnce() {
        var version: String? = "26.12.03"
        #expect(RemoteBuddyAppDelegate.consumeCompletedUpdateVersion(&version) == "26.12.03")
        #expect(version == nil)
        #expect(RemoteBuddyAppDelegate.consumeCompletedUpdateVersion(&version) == nil)
    }

    @Test @MainActor func releasingSettingsWindowControllerDetachesContentAndDelegate() {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        final class TestWindowDelegate: NSObject, NSWindowDelegate {}
        let windowDelegate = TestWindowDelegate()
        let contentController = NSViewController()
        window.delegate = windowDelegate
        window.contentViewController = contentController
        var controller: NSWindowController? = NSWindowController(window: window)
        let originalController = controller

        let retained = RemoteBuddyAppDelegate.releaseSettingsWindowController(&controller, window: window)

        #expect(controller == nil)
        #expect(retained === originalController)
        #expect(window.delegate == nil)
        #expect(window.contentViewController == nil)
    }

    @Test @MainActor func releasingSettingsWindowControllerClearsWindowImageCaches() throws {
        _ = NSApplication.shared
        defer {
            OnboardingImageCache.clear()
            AppBrandLogo.clearCache()
        }

        let logoURL = try #require(
            RemoteBuddyResourceBundle.mainOrDevelopment.url(
                forResource: AppBrandLogo.resourceName,
                withExtension: "png"
            )
        )
        let cachedIllustrationBefore = try #require(OnboardingImageCache.image(at: logoURL))
        #expect(OnboardingImageCache.image(at: logoURL) === cachedIllustrationBefore)
        let cachedBrandLogoBefore = AppBrandLogo.image()
        #expect(AppBrandLogo.image() === cachedBrandLogoBefore)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        var controller: NSWindowController? = NSWindowController(window: window)

        _ = RemoteBuddyAppDelegate.releaseSettingsWindowController(&controller, window: window)

        let cachedIllustrationAfter = try #require(OnboardingImageCache.image(at: logoURL))
        #expect(cachedIllustrationAfter !== cachedIllustrationBefore)
        let cachedBrandLogoAfter = AppBrandLogo.image()
        #expect(cachedBrandLogoAfter !== cachedBrandLogoBefore)
    }

    @Test @MainActor func generalPreferencesIsolationAllowsSegmentedPickersAndLanguageSwitchRefresh() async throws {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.applicationLanguage = .english
        let localization = LocalizationStore(settings: settings)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let view = SettingsView(
            model: model,
            updateInformation: UpdateInformationStore(),
            initialSection: .general,
            permissionOverrides: .allGranted
        )
        let controller = NSHostingController(rootView: view.environmentObject(localization))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 772),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer {
            window.contentViewController = nil
            window.close()
        }

        func subviews<T: NSView>(in root: NSView, as type: T.Type) -> [T] {
            var matches: [T] = []
            for child in root.subviews {
                if let match = child as? T {
                    matches.append(match)
                }
                matches.append(contentsOf: subviews(in: child, as: type))
            }
            return matches
        }

        // The language picker and the appearance picker both have 3 segments, so
        // segmentCount alone cannot tell them apart. The language picker carries
        // the native display names (e.g. "简体中文" / "English"), which the
        // appearance picker (System / Light / Dark) never contains.
        func isLanguageControl(_ control: NSSegmentedControl) -> Bool {
            guard control.segmentCount == AppLanguage.allCases.count else { return false }
            let labels = (0..<control.segmentCount).compactMap { control.label(forSegment: $0) }
            let nativeNames: [String] = [AppLanguage.simplifiedChinese, .english].map(\.nativeDisplayName)
            return nativeNames.allSatisfy { labels.contains($0) }
        }

        let contentView = try #require(window.contentView)
        contentView.layoutSubtreeIfNeeded()

        var segmentedControls: [NSSegmentedControl] = []
        var popUpButtons: [NSPopUpButton] = []
        try await waitForTestCondition("general page renders segmented pickers and menu bar icon picker") {
            contentView.layoutSubtreeIfNeeded()
            segmentedControls = subviews(in: contentView, as: NSSegmentedControl.self)
            popUpButtons = subviews(in: contentView, as: NSPopUpButton.self)
            return segmentedControls.contains { $0.segmentCount == VoiceAutoStopDuration.allCases.count } &&
                segmentedControls.contains(where: isLanguageControl) &&
                popUpButtons.contains { $0.numberOfItems == StatusItemIconStyle.allCases.count }
        }

        // Trigger an unrelated BridgeAppModel @Published change before interacting with isolated preference controls.
        model.isConnected.toggle()
        contentView.layoutSubtreeIfNeeded()

        let voiceAutoStopControl = try #require(
            segmentedControls.first { $0.segmentCount == VoiceAutoStopDuration.allCases.count }
        )
        let targetDurationIndex = try #require(VoiceAutoStopDuration.allCases.firstIndex(of: .fiveMinutes))
        voiceAutoStopControl.selectedSegment = targetDurationIndex
        #expect(voiceAutoStopControl.sendAction(voiceAutoStopControl.action, to: voiceAutoStopControl.target))
        try await waitForTestCondition("voice auto-stop segmented picker updates settings") {
            settings.voiceAutoStopDuration == .fiveMinutes
        }

        let languageControl = try #require(
            segmentedControls.first(where: isLanguageControl)
        )
        let chineseIndex = try #require(AppLanguage.allCases.firstIndex(of: .simplifiedChinese))
        let systemIndex = try #require(AppLanguage.allCases.firstIndex(of: .system))
        let englishSystemTitle = localization.text("language.system")
        #expect(languageControl.label(forSegment: systemIndex) == englishSystemTitle)

        languageControl.selectedSegment = chineseIndex
        #expect(languageControl.sendAction(languageControl.action, to: languageControl.target))
        try await waitForTestCondition("language segmented picker updates localization") {
            localization.language == .simplifiedChinese
        }
        try await waitForTestCondition("language switch updates segmented picker labels") {
            contentView.layoutSubtreeIfNeeded()
            let updatedLanguageControl = subviews(in: contentView, as: NSSegmentedControl.self)
                .first(where: isLanguageControl)
            return updatedLanguageControl?.label(forSegment: systemIndex) == localization.text("language.system") &&
                updatedLanguageControl?.label(forSegment: systemIndex) != englishSystemTitle
        }
        try await waitForTestCondition("language switch updates status item icon menu titles") {
            contentView.layoutSubtreeIfNeeded()
            let updatedPopUp = subviews(in: contentView, as: NSPopUpButton.self)
                .first { $0.numberOfItems == StatusItemIconStyle.allCases.count }
            return updatedPopUp?.itemTitles == StatusItemIconStyle.allCases.map { $0.title(for: localization.locale) }
        }

        let refreshedPopUp = try #require(
            subviews(in: contentView, as: NSPopUpButton.self)
                .first { $0.numberOfItems == StatusItemIconStyle.allCases.count }
        )
        let targetIconIndex = try #require(StatusItemIconStyle.allCases.firstIndex(of: .waveform))
        let popUpMenu = try #require(refreshedPopUp.menu)
        refreshedPopUp.selectItem(at: targetIconIndex)
        popUpMenu.performActionForItem(at: targetIconIndex)
        try await waitForTestCondition("status item icon menu picker updates settings") {
            settings.statusItemIconStyle == .waveform
        }
    }
}
