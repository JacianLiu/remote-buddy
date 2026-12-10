import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Resumable onboarding") @MainActor
struct OnboardingPauseTests {
    @Test(arguments: [VoiceKeyMode.function, .leftCommand])
    func resumingDictationVoiceTestRestoresTheTrialAndRetainsCancellation(mode: VoiceKeyMode) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.voiceKeyMode = mode
        settings.voiceTapModeEnabled = false
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingVoiceTool(.macosDictation)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .macosDictation, controlSource: .xiaomiRemote
        ))
        settings.beginOnboardingVoiceTrial(plan)
        settings.setOnboardingStep(.voiceTest)
        for _ in 0..<2 {
            let resumed = AppSettings(defaults: defaults)
            #expect(resumed.onboardingStep == .voiceTest)
            #expect(resumed.voiceKeyMode == mode)
            #expect(resumed.effectiveVoiceKeyMode == .function)
            #expect(!resumed.voiceTapModeEnabled)
            #expect(resumed.effectiveVoiceTapModeEnabled)
            #expect(resumed.stagedVoiceToolBinding == plan.binding)
            #expect(resumed.verifiedVoiceToolBinding == nil)
        }
        let cancelled = AppSettings(defaults: defaults)
        cancelled.discardOnboardingVoiceTrial()
        #expect(cancelled.voiceKeyMode == mode)
        #expect(!cancelled.voiceTapModeEnabled)
        #expect(cancelled.stagedVoiceToolBinding == nil)
    }

    @Test func leavingVoiceTestingStillRollsBackAnInterruptedTrial() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.voiceKeyMode = .leftCommand
        settings.voiceTapModeEnabled = false
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingVoiceTool(.macosDictation)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .macosDictation, controlSource: .xiaomiRemote
        ))
        settings.beginOnboardingVoiceTrial(plan)
        settings.setOnboardingStep(.voiceTool)
        let resumed = AppSettings(defaults: defaults)
        #expect(resumed.voiceKeyMode == .leftCommand)
        #expect(!resumed.voiceTapModeEnabled)
        #expect(resumed.stagedVoiceToolBinding == nil)
    }

    @Test(arguments: [
        OnboardingStep.permissions,
        .remoteAvailability,
        .remote,
        .controls,
        .voiceTrigger,
        .voiceTool,
        .voiceTest,
    ])
    func skipSetupSkipsWizardIntoMainSettingsAndClearsUnverifiedState(step: OnboardingStep) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingVoiceTool(.weixin)
        settings.bypassInputSourceSwitching = true
        settings.setOnboardingPreferredGesture(.hold)
        settings.selectOnboardingVoiceTrigger(.leftCommand)
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .weixin, controlSource: .xiaomiRemote
        ))
        settings.beginOnboardingVoiceTrial(plan)
        settings.setOnboardingStep(step)

        let model = BridgeAppModel(settings: settings)
        let view = OnboardingView(model: model, permissionOverrides: .allGranted)

        model.isStreaming = true
        view.skipIncompleteSetup()
        #expect(!settings.isOnboardingComplete)
        #expect(settings.onboardingStep == step)
        #expect(settings.firstUseEvents.isEmpty)

        model.isStreaming = false
        view.skipIncompleteSetup()

        #expect(settings.firstUseEvents.count == 1)
        #expect(settings.firstUseEvents.last?.kind == .skipped)
        #expect(settings.firstUseEvents.last?.step == step)
        #expect(settings.isOnboardingComplete)
        #expect(settings.onboardingStep == .complete)
        #expect(settings.completedOnboardingDestination == .general)
        #expect(settings.onboardingVoiceTool == .unselected)
        #expect(!settings.bypassInputSourceSwitching)
        #expect(settings.onboardingPreferredGesture == nil)
        #expect(settings.onboardingVoiceTrigger == nil)
        #expect(settings.stagedVoiceToolBinding == nil)
        #expect(settings.verifiedVoiceToolBinding == nil)
        #expect(settings.onboardingControlSource == .unselected)
        #expect(settings.onboardingDevice == nil)
        #expect(settings.onboardingRemoteAvailability == .unselected)

        let restored = AppSettings(defaults: defaults)
        #expect(restored.isOnboardingComplete)
        #expect(restored.onboardingStep == .complete)
        #expect(restored.onboardingVoiceTool == .unselected)
        #expect(restored.verifiedVoiceToolBinding == nil)
        #expect(!OnboardingLaunchPolicy.shouldShowMainWindow(
            isComplete: restored.isOnboardingComplete,
            completedUpdate: false,
            openMainWindowAtLaunch: false
        ))
        #expect(OnboardingLaunchPolicy.shouldStartRuntime(
            isComplete: restored.isOnboardingComplete,
            step: restored.onboardingStep
        ))
    }

    @Test func skipSetupKeepsPairedRemoteAndAllowsResumingWizardFromSettings() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let pairedID = UUID()
        let transientForgottenID = UUID()
        let pairedProfileID = settings.registerBluetoothRemote(identifier: pairedID, model: .rc003)
        let forgottenProfileID = settings.registerBluetoothRemote(identifier: transientForgottenID, model: .t1Remote)
        settings.selectRemoteProfile(forgottenProfileID)
        _ = settings.removeRemoteProfile(forgottenProfileID, rememberAsForgotten: true)
        settings.selectRemoteProfile(pairedProfileID)
        _ = settings.registerBluetoothRemote(identifier: transientForgottenID, model: .t1Remote)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingStep(.voiceTool)
        settings.setOnboardingVoiceTool(.doubao)

        let model = BridgeAppModel(settings: settings)
        let view = OnboardingView(model: model, permissionOverrides: .allGranted)
        view.skipIncompleteSetup()

        #expect(settings.isOnboardingComplete)
        #expect(settings.firstUseEvents.last?.kind == .skipped)
        #expect(settings.firstUseEvents.last?.step == .voiceTool)
        #expect(settings.remoteDeviceProfiles.map(\.id) == [pairedProfileID])
        #expect(settings.selectedRemoteProfileID == pairedProfileID)
        #expect(settings.onboardingControlSource == .xiaomiRemote)
        #expect(settings.onboardingVoiceTool == .unselected)

        settings.restartOnboarding()
        #expect(!settings.isOnboardingComplete)
        #expect(settings.canDismissOnboarding)
        model.dismissOnboardingSetup()
        #expect(settings.isOnboardingComplete)
        #expect(settings.selectedRemoteProfileID == pairedProfileID)
    }

    @Test func skipSetupPreservesVerifiedVoiceConfiguration() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingVoiceTool(.weixin)
        settings.bypassInputSourceSwitching = true
        let plan = try #require(OnboardingVoicePairingPlan.resolve(
            tool: .weixin, controlSource: .xiaomiRemote
        ))
        settings.beginOnboardingVoiceTrial(plan)
        settings.verifyOnboardingVoiceBinding()
        let verified = try #require(settings.verifiedVoiceToolBinding)
        settings.onboardingVoiceTrigger = VoiceTriggerConfiguration(
            voiceKeyMode: .leftCommand, voiceTapModeEnabled: false
        )
        settings.setOnboardingPreferredGesture(.hold)
        settings.setOnboardingStep(.controls)

        let model = BridgeAppModel(settings: settings)
        let view = OnboardingView(model: model, permissionOverrides: .allGranted)
        view.skipIncompleteSetup()

        #expect(settings.isOnboardingComplete)
        #expect(settings.onboardingVoiceTool == .weixin)
        #expect(settings.verifiedVoiceToolBinding == verified)
        #expect(settings.bypassInputSourceSwitching)
        #expect(settings.onboardingPreferredGesture == .hold)
        #expect(settings.onboardingVoiceTrigger == nil)
        #expect(settings.stagedVoiceToolBinding == nil)
        #expect(settings.firstUseEvents.last?.kind == .skipped)
        #expect(settings.firstUseEvents.last?.step == .controls)
    }
}
