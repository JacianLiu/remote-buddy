import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Onboarding sessions")
@MainActor
struct OnboardingSessionTests {
    private func withSettings(_ body: (AppSettings) throws -> Void) throws {
        let defaults = EphemeralUserDefaults()
        try body(AppSettings(defaults: defaults))
    }

    @Test func completedWizardsOpenTheirCorrespondingSettingsPages() throws {
        try withSettings { settings in
            for (purpose, destination) in [
                (OnboardingPurpose.addDevice, SettingsSection.connection),
                (.integration, .integration), (.initialSetup, .general),
            ] {
                settings.onboardingPurpose = purpose
                settings.completeOnboarding()
                #expect(settings.isOnboardingComplete)
                #expect(settings.completedOnboardingDestination == destination)
                #expect(SettingsPageBehavior.initialSection(requestedSection: settings.completedOnboardingDestination) == destination)
            }
        }
    }

    @Test func freshLaunchDoesNotReuseTheLastWizardsDestination() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingPurpose = .integration
        settings.completeOnboarding()
        #expect(settings.completedOnboardingDestination == .integration)
        let restored = AppSettings(defaults: defaults)
        #expect(restored.isOnboardingComplete)
        #expect(restored.completedOnboardingDestination == .general)
    }

    @Test func unfinishedFirstSetupCannotBeDismissed() throws {
        try withSettings { settings in
            SettingsPageBehavior.beginDeviceSetup(settings: settings)
            #expect(!settings.canDismissOnboarding)
            #expect(settings.onboardingPurpose == .initialSetup)
            settings.dismissOnboarding()
            #expect(!settings.isOnboardingComplete)
            #expect(settings.onboardingStep == .permissions)
        }
    }

    @Test func cancellingAdditionalDeviceRestoresCompletedSetupAfterRelaunch() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(profile)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingVoiceTool(.voiceBuddy)
        settings.voiceKeyMode = .leftCommand
        settings.voiceTapModeEnabled = false
        settings.verifiedVoiceToolBinding = VoiceToolUserBinding(tool: .voiceBuddy, shortcut: .leftCommand,
            gestureMode: .hold, source: .manuallyConfirmed, validationState: .verified)
        let originalBinding = settings.verifiedVoiceToolBinding
        settings.completeOnboarding()
        let originalProfiles = settings.remoteDeviceProfiles
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        #expect(settings.canDismissOnboarding)
        settings.setOnboardingControlSource(.chromecastRemote)
        settings.setOnboardingVoiceTool(.weixin)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .weixin, controlSource: .chromecastRemote
        ))
        settings.beginOnboardingVoiceTrial(plan)
        settings.verifyOnboardingVoiceBinding()
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.canDismissOnboarding)
        #expect(reloaded.onboardingPurpose == .addDevice)
        reloaded.dismissOnboarding()
        #expect(reloaded.isOnboardingComplete)
        #expect(!reloaded.canDismissOnboarding)
        #expect(reloaded.onboardingStep == .complete)
        #expect(reloaded.onboardingControlSource == .xiaomiRemote)
        #expect(reloaded.onboardingVoiceTool == .voiceBuddy)
        #expect(reloaded.verifiedVoiceToolBinding == originalBinding)
        #expect(reloaded.voiceKeyMode == .leftCommand)
        #expect(!reloaded.voiceTapModeEnabled)
        #expect(reloaded.selectedRemoteProfileID == profile)
        #expect(reloaded.remoteDeviceProfiles == originalProfiles)
        #expect(AppSettings(defaults: defaults).isOnboardingComplete)
    }

    @Test func restartingIntegrationCanReturnToCompletedSetup() throws {
        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.setOnboardingVoiceTool(.voiceBuddy)
            settings.completeOnboarding()
            SettingsPageBehavior.beginIntegrationSetup(tool: .weixin, settings: settings)
            #expect(settings.canDismissOnboarding)
            settings.dismissOnboarding()
            #expect(settings.isOnboardingComplete)
            #expect(settings.onboardingVoiceTool == .voiceBuddy)
        }
    }

    @Test func completingIntegrationKeepsNewConfiguration() throws {
        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.setOnboardingVoiceTool(.voiceBuddy)
            settings.completeOnboarding()
            SettingsPageBehavior.beginIntegrationSetup(tool: .weixin, settings: settings)
            settings.completeOnboarding()
            settings.dismissOnboarding()
            #expect(settings.isOnboardingComplete)
            #expect(!settings.canDismissOnboarding)
            #expect(settings.onboardingVoiceTool == .weixin)
        }
    }

    @Test func integrationUsesSelectedRemoteAfterDeletedDeviceAndRelaunch() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(google)
        settings.setOnboardingControlSource(.chromecastRemote)
        settings.completeOnboarding()
        #expect(settings.removeRemoteProfile(google))
        #expect(settings.selectedRemoteProfileID == xiaomi)
        #expect(settings.onboardingControlSource == .xiaomiRemote)
        let restored = AppSettings(defaults: defaults)
        // Also cover previously persisted mismatches and switching devices.
        restored.setOnboardingControlSource(.chromecastRemote)
        SettingsPageBehavior.beginIntegrationSetup(tool: .weixin, settings: restored)
        #expect(restored.onboardingPurpose == .integration)
        #expect(restored.onboardingControlSource == .xiaomiRemote)
        #expect(restored.onboardingDevice == .xiaomi)
        restored.dismissOnboarding()
        #expect(restored.onboardingControlSource == .xiaomiRemote)
    }

    @Test func integrationWithoutRecognizedRemoteReturnsToDeviceSetup() throws {
        try withSettings { settings in
            let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
            settings.selectRemoteProfile(google)
            settings.setOnboardingControlSource(.chromecastRemote)
            settings.completeOnboarding()
            #expect(settings.removeRemoteProfile(google))
            #expect(settings.onboardingControlSource == .unselected)
            SettingsPageBehavior.beginIntegrationSetup(tool: .weixin, settings: settings)
            #expect(settings.onboardingPurpose == .initialSetup)
            #expect(settings.onboardingStep == .permissions)
            #expect(settings.canDismissOnboarding)
        }
    }

    @Test func integrationFollowsADeviceSwitchedAfterSetup() throws {
        try withSettings { settings in
            let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
            settings.selectRemoteProfile(xiaomi)
            settings.setOnboardingControlSource(.xiaomiRemote)
            settings.completeOnboarding()
            settings.selectRemoteProfile(google)
            SettingsPageBehavior.beginIntegrationSetup(tool: .weixin, settings: settings)
            #expect(settings.onboardingControlSource == .chromecastRemote)
            #expect(settings.onboardingDevice == .chromecastG9N9N)
            settings.dismissOnboarding()
            #expect(settings.selectedRemoteProfileID == google)
            #expect(settings.onboardingControlSource == .chromecastRemote)
        }
    }

    @Test func shortenedFlowsNavigateOnlyThroughTheirOwnSteps() {
        let device = OnboardingPurpose.addDevice
        #expect(device.steps == [.permissions, .remoteAvailability, .remote, .controls, .complete])
        #expect(device.previousStep(before: .remoteAvailability) == .permissions)
        #expect(device.nextStep(after: .controls) == .complete)
        #expect(device.previousStep(before: .complete) == .controls)
        #expect(device.progress(at: .permissions) == 0)
        #expect(device.progress(at: .controls) == 3.0 / 4.0)
        #expect(device.progress(at: .complete) == 1)
        let integration = OnboardingPurpose.integration
        #expect(integration.steps == [.permissions, .voiceTrigger, .voiceTool, .voiceTest, .complete])
        #expect(integration.previousStep(before: .voiceTrigger) == .permissions)
        #expect(integration.previousStep(before: .voiceTool) == .voiceTrigger)
        #expect(integration.nextStep(after: .voiceTool) == .voiceTest)
        #expect(integration.previousStep(before: .complete) == .voiceTest)
        #expect(integration.nextStep(after: .complete) == nil)
        #expect(integration.progress(at: .voiceTest) == 3.0 / 4.0)
        #expect(OnboardingPurpose.initialSetup.steps == OnboardingStep.visibleCases)
    }

    @Test func additionalDevicePermissionStepPreservesFlowAndExit() throws {
        try withSettings { settings in
            settings.completeOnboarding()
            SettingsPageBehavior.beginDeviceSetup(settings: settings)
            #expect(settings.onboardingPurpose == .addDevice)
            #expect(settings.onboardingStep == .permissions)
            #expect(settings.canDismissOnboarding)
            settings.dismissOnboarding()
            #expect(settings.isOnboardingComplete)
        }
    }

    @Test func dismissingRestoresSelectedDeviceGainAndMappings() throws {
        try withSettings { settings in
            let original = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(original)
            settings.gainDB = 6
            let originalBindings = settings.buttonBindings
            settings.completeOnboarding()
            SettingsPageBehavior.beginDeviceSetup(settings: settings)
            let added = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(added)
            settings.gainDB = 15
            settings.dismissOnboarding()
            #expect(settings.selectedRemoteProfileID == original)
            #expect(settings.gainDB == 6)
            #expect(settings.buttonBindings == originalBindings)
            #expect(settings.remoteDeviceProfiles.map(\.id) == [original])
        }
    }

    @Test func cancellingSubWizardsReturnsToOriginatingSettingsSection() throws {
        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.setOnboardingControlSource(.xiaomiRemote)
            settings.completeOnboarding()
            #expect(settings.completedOnboardingDestination == .general)

            SettingsPageBehavior.beginDeviceSetup(settings: settings)
            settings.dismissOnboarding()
            #expect(settings.completedOnboardingDestination == .connection)
            #expect(SettingsPageBehavior.initialSection(requestedSection: settings.completedOnboardingDestination) == .connection)

            SettingsPageBehavior.beginIntegrationSetup(tool: .weixin, settings: settings)
            settings.dismissOnboarding()
            #expect(settings.completedOnboardingDestination == .integration)
            #expect(SettingsPageBehavior.initialSection(requestedSection: settings.completedOnboardingDestination) == .integration)

            // Switching from an earlier .integration completion to adding a device must still return to .connection.
            SettingsPageBehavior.beginDeviceSetup(settings: settings)
            #expect(settings.onboardingPurpose == .addDevice)
            settings.dismissOnboarding()
            #expect(settings.completedOnboardingDestination == .connection)
        }
    }

    @Test func onboardingReturnConfigurationReadsLegacyFnTapKeyAndWritesNewTapKey() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.voiceTapModeEnabled = true
        settings.completeOnboarding()
        SettingsPageBehavior.beginDeviceSetup(settings: settings)

        let savedData = try #require(defaults.data(forKey: "onboarding.returnConfiguration"))
        var json = try #require(
            try JSONSerialization.jsonObject(with: savedData) as? [String: Any]
        )
        #expect(json["tapModeEnabled"] as? Bool == true)
        #expect(json["fnTapModeEnabled"] == nil)

        json.removeValue(forKey: "tapModeEnabled")
        json["fnTapModeEnabled"] = true
        defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: "onboarding.returnConfiguration")

        let restored = AppSettings(defaults: defaults)
        restored.voiceTapModeEnabled = false
        restored.dismissOnboarding()
        #expect(restored.voiceTapModeEnabled)
    }
}

@Suite("Onboarding completion summary")
struct OnboardingCompletionSummaryTests {
    @Test func summariesReflectTheCurrentValuesAndOnlyTheCurrentFlow() {
        for purpose in [OnboardingPurpose.initialSetup, .addDevice, .integration] {
            let summary = OnboardingCompletionSummary(purpose: purpose, remoteName: "Study T1",
                buttonsVerified: true, microphoneReady: false, voiceKeyMode: .rightOption,
                tapModeEnabled: false, voiceTool: .weixin, binding: nil)
            #expect(summary.remoteName == (purpose == .integration ? nil : "Study T1"))
            #expect(summary.buttonsVerified == (purpose == .integration ? nil : true))
            #expect(summary.microphoneReady == (purpose == .initialSetup ? false : nil))
            #expect(summary.voiceKeyMode == (purpose == .addDevice ? nil : .rightOption))
            #expect(summary.voiceVerified == (purpose == .addDevice ? nil : false))
        }
    }

    @Test func verificationMustMatchTheDisplayedToolShortcutAndMode() {
        let binding = VoiceToolUserBinding(tool: .weixin, shortcut: .rightOption, gestureMode: .hold,
            source: .manuallyConfirmed, validationState: .verified, verifiedToolVersion: nil, verifiedAt: Date())
        for tool in [OnboardingVoiceTool.weixin, .doubao] {
            for mode in [VoiceKeyMode.rightOption, .function] {
                for tap in [false, true] {
                    let summary = OnboardingCompletionSummary(purpose: .integration, remoteName: "Remote",
                        buttonsVerified: true, microphoneReady: true, voiceKeyMode: mode,
                        tapModeEnabled: tap, voiceTool: tool, binding: binding)
                    #expect(summary.voiceVerified == (tool == .weixin && mode == .rightOption && !tap))
                }
            }
        }
    }
}
