import AppKit
import Foundation
import SwiftUI
import Testing
@testable import RemoteBuddy

@Suite("Onboarding permission regression")
struct OnboardingPermissionRegressionTests {
    @Test @MainActor func setupPermissionRowsPutInputMonitoringBeforeGlobalShortcut() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let view = OnboardingView(model: BridgeAppModel(settings: settings), allowsHardwareMonitoring: false,
            permissionOverrides: .init(bluetooth: .allowedAlways, inputMonitoring: false,
                accessibility: true, postEventAccess: false))

        #expect(view.setupPermissionRows.map(\.id) == [
            "permission.bluetooth", "permission.accessibility", "permission.input-monitoring", "permission.post-event",
        ])
        #expect(view.setupPermissionRows.map(\.granted) == [true, true, false, false])
        #expect(view.setupPermissionRows[2].titleKey == "permission.input_monitoring.title")
        #expect(view.setupPermissionRows.last?.titleKey == "permission.post_event.title")
    }

    @Test func setupRequiresBothAccessibilityAndGlobalShortcutPermission() {
        var capabilities = OnboardingCapabilities(bluetoothGranted: true,
            inputMonitoringGranted: true, accessibilityGranted: true,
            microphoneDriverInstalled: true, audioReady: true, audioOutputSelected: true)
        #expect(!OnboardingFlowPolicy.canContinue(from: .permissions, voiceTool: .unselected,
            capabilities: capabilities))
        #expect(FirstUseDiagnosticContext(step: .permissions, capabilities: capabilities,
            hasSelectedAudioUID: true).failureReason == .postEventAccessRestricted)

        capabilities.postEventAccessGranted = true
        #expect(OnboardingFlowPolicy.canContinue(from: .permissions, voiceTool: .unselected,
            capabilities: capabilities))
        capabilities.audioReady = false
        #expect(OnboardingFlowPolicy.canContinue(from: .permissions, voiceTool: .unselected,
            requiresMicrophoneSetup: false, capabilities: capabilities))
        capabilities.accessibilityGranted = false
        #expect(FirstUseDiagnosticContext(step: .permissions, capabilities: capabilities,
            hasSelectedAudioUID: true).failureReason == .accessibilityPermissionDenied)
    }

    @Test(arguments: [
        (15, 8, "24H241", KeyboardPermissionSettings.sharedAccessibility),
        (27, 2, "26B123", KeyboardPermissionSettings.sharedDeviceControl),
        (27, 3, "26C5035r", KeyboardPermissionSettings.sharedDeviceControl),
        (27, 3, " 26c5035r\n", KeyboardPermissionSettings.sharedDeviceControl),
        (27, 3, "26C5035R", KeyboardPermissionSettings.sharedDeviceControl),
        (27, 3, "26C5047e", KeyboardPermissionSettings.split),
        (27, 3, "26C100", KeyboardPermissionSettings.split),
    ])
    func permissionPaneRoutesByMacOSRelease(
        major: Int, minor: Int, build: String, expected: KeyboardPermissionSettings
    ) {
        let version = OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
        let result = KeyboardPermissionSettings.resolve(version: version, build: build)
        #expect(result == expected)
        #expect(result.postEventSettingsURL.hasSuffix(expected == .split ? "?Privacy" : "?Privacy_Accessibility"))
        switch expected {
        case .sharedAccessibility:
            #expect(result.postEventDetailKey(granted: true) == "permission.post_event.granted.accessibility")
            #expect(result.postEventDetailKey(granted: false) == "permission.post_event.setup.accessibility")
        case .sharedDeviceControl:
            #expect(result.postEventDetailKey(granted: true) == "permission.post_event.granted.device_control")
            #expect(result.postEventDetailKey(granted: false) == "permission.post_event.setup.device_control")
        case .split:
            #expect(result.postEventDetailKey(granted: true) == "permission.post_event.granted.split")
            #expect(result.postEventDetailKey(granted: false) == "permission.post_event.setup.split")
        }
    }

    @Test func buttonReportsCannotPassSetupWithoutTheVoiceConnection() {
        var capabilities = OnboardingCapabilities(bluetoothGranted: true,
            inputMonitoringGranted: true, accessibilityGranted: true,
            remoteConnected: false, remoteButtonObserved: true,
            audioReady: true, audioOutputSelected: true, testedRemoteButtonCount: 3)
        for step in [OnboardingStep.controls] {
            let context = FirstUseDiagnosticContext(step: step, capabilities: capabilities, hasSelectedAudioUID: true)
            #expect(context.failureReason == .remoteNotFound)
            #expect(!OnboardingFlowPolicy.canContinue(from: step, voiceTool: .weixin, capabilities: capabilities))
            #expect(OnboardingFlowPolicy.recoveryStep(from: step, voiceTool: .weixin,
                capabilities: capabilities, hasSelectedAudioUID: true) == .remote)
        }
        capabilities.remoteConnected = true
        #expect(OnboardingFlowPolicy.canContinue(from: .controls, voiceTool: .weixin, capabilities: capabilities))
        #expect(OnboardingFlowPolicy.canContinue(from: .complete, voiceTool: .weixin, capabilities: capabilities))
    }

    @Test func completionIsASummaryWithoutNewRuntimeChecks() {
        let capabilities = OnboardingCapabilities()
        let context = FirstUseDiagnosticContext(step: .complete, capabilities: capabilities, hasSelectedAudioUID: false)
        #expect(context.failureReason == nil)
        #expect(OnboardingFlowPolicy.canContinue(from: .complete, voiceTool: .other, capabilities: capabilities))
        #expect(OnboardingFlowPolicy.recoveryStep(from: .complete, voiceTool: .other,
            capabilities: capabilities, hasSelectedAudioUID: false) == nil)
    }

    @Test(arguments: [OnboardingStep.remote, .controls, .voiceTrigger, .voiceTest])
    func revokedPermissionOverridesLaterStepDiagnostics(step: OnboardingStep) {
        let capabilities = OnboardingCapabilities(bluetoothGranted: true,
            inputMonitoringGranted: true, accessibilityGranted: false,
            voiceSessionStarted: true, voiceSamplesReceived: true,
            voiceSessionEnded: true, transcriptionAppeared: true)
        let context = FirstUseDiagnosticContext(step: step, capabilities: capabilities, hasSelectedAudioUID: true)
        #expect(context.failureReason == .accessibilityPermissionDenied)
        #expect(!OnboardingFlowPolicy.canContinue(from: step, voiceTool: .other, capabilities: capabilities))
        #expect(OnboardingFlowPolicy.recoveryStep(from: step, voiceTool: .other,
            capabilities: capabilities, hasSelectedAudioUID: true) == .permissions)
    }

    @Test func voiceTestReportsMissingPostEventPermissionEvenWithoutRuntimeIssue() {
        var capabilities = OnboardingCapabilities(
            bluetoothGranted: true,
            inputMonitoringGranted: true,
            accessibilityGranted: true,
            postEventAccessGranted: false,
            voiceSessionStarted: true,
            voiceSamplesReceived: true,
            voiceSessionEnded: true,
            transcriptionAppeared: true
        )
        let restrictedContext = FirstUseDiagnosticContext(
            step: .voiceTest,
            capabilities: capabilities,
            hasSelectedAudioUID: true,
            runtimePermissionIssue: .bluetoothUnavailable(statusKey: BluetoothStatusKeys.off)
        )
        #expect(restrictedContext.failureReason == .postEventAccessRestricted)
        #expect(!OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .other, capabilities: capabilities))

        capabilities.postEventAccessGranted = true
        #expect(OnboardingFlowPolicy.canContinue(from: .voiceTest, voiceTool: .other, capabilities: capabilities))
    }

    @Test @MainActor func laterStepPermissionFailureOffersBackToPermissionsWithoutOpeningSettings() async throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingVoiceTool(.weixin)
        settings.setOnboardingStep(.voiceTest)
        var openedURLs: [URL] = []
        let probe = OnboardingInteractionProbe(openURL: { openedURLs.append($0) })
        let store = LocalizationStore(settings: settings, resourceBundle: RemoteBuddyResourceBundle.mainOrDevelopment)
        let overrides = SystemPermissionOverrides(
            bluetooth: .allowedAlways,
            inputMonitoring: true,
            accessibility: true,
            postEventAccess: false
        )
        let view = OnboardingView(
            model: BridgeAppModel(settings: settings, initialAudioDevices: []),
            allowsHardwareMonitoring: false,
            interactionProbe: probe,
            permissionOverrides: overrides
        )
        let controller = NSHostingController(rootView: view.environmentObject(store))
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
        try await waitForTestCondition("later step registers back-to-permissions recovery button") {
            probe.actions["recovery.permissions"] != nil
        }
        #expect(probe.actions["recovery.permission.post_event_restricted"] == nil)
        probe.invoke("recovery.permissions")
        #expect(settings.onboardingStep == .permissions)
        #expect(openedURLs.isEmpty)
    }

    @Test @MainActor func splitMacOSDefersInlinePostEventRestartUntilStep4Interaction() {
        #expect(!OnboardingView.shouldOfferInlinePostEventRestart(
            keyboardPermissions: .split,
            accessibilityGranted: true,
            postEventAccessGranted: false,
            canOfferPermissionRelaunch: true,
            hasRequestedPostEventPermission: false
        ))
        #expect(OnboardingView.shouldOfferInlinePostEventRestart(
            keyboardPermissions: .split,
            accessibilityGranted: true,
            postEventAccessGranted: false,
            canOfferPermissionRelaunch: true,
            hasRequestedPostEventPermission: true
        ))
        #expect(OnboardingView.shouldOfferInlinePostEventRestart(
            keyboardPermissions: .sharedDeviceControl,
            accessibilityGranted: true,
            postEventAccessGranted: false,
            canOfferPermissionRelaunch: true,
            hasRequestedPostEventPermission: false
        ))
        #expect(OnboardingView.shouldOfferInlinePostEventRestart(
            keyboardPermissions: .sharedAccessibility,
            accessibilityGranted: true,
            postEventAccessGranted: false,
            canOfferPermissionRelaunch: true,
            hasRequestedPostEventPermission: false
        ))
    }

    @Test func setupPermissionDisplayOrderMatchesAcrossOnboardingAndSettings() {
        #expect(SetupPermissionKind.displayOrder == [
            .bluetooth, .accessibility, .inputMonitoring, .postEvent,
        ])
    }
}
