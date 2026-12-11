import AppKit
import Combine
import CoreBluetooth
import SwiftUI

extension OnboardingView {
    var microphoneDriverInstalled: Bool {
        model.audioDevices.contains {
            OnboardingAudioSelectionPolicy.isSupportedDevice(uid: $0.uid, name: $0.name)
        }
    }

    var capabilities: OnboardingCapabilities {
        OnboardingCapabilities(
            systemFunctionKeyAvailable: systemFunctionKeyAvailable,
            bluetoothGranted: bluetoothAuthorization == .allowedAlways,
            inputMonitoringGranted: inputMonitoringGranted,
            accessibilityGranted: accessibilityGranted,
            postEventAccessGranted: postEventAccessGranted,
            remoteConnected: selectedControlConnected,
            remoteButtonObserved: !observedRemoteButtons.isEmpty,
            microphoneDriverInstalled: microphoneDriverInstalled,
            audioReady: model.isAudioOutputVerified,
            audioOutputSelected: audioOutputSelected,
            voiceSessionStarted: voiceSessionStarted,
            voiceSamplesReceived: voiceSamplesReceived,
            voiceSessionEnded: voiceSessionEnded,
            transcriptionAppeared: transcriptionAppeared,
            manualTranscriptInputObserved: manualTranscriptInputObserved,
            nonTextResponseConfirmed: nonTextResponseConfirmed,
            testedRemoteButtonCount: testedControlButtons.count
        )
    }

    var canContinue: Bool {
        if settings.onboardingStep == .voiceTest {
            return voiceTestChecks.canContinue
        }
        let policyAllowsContinue = OnboardingFlowPolicy.canContinue(
            from: settings.onboardingStep,
            voiceTool: settings.onboardingVoiceTool,
            remoteAvailability: settings.onboardingRemoteAvailability,
            controlMethod: settings.onboardingControlMethod,
            voiceKeyMode: settings.selectedVoiceTrigger.voiceKeyMode,
            voiceToolSetupReady: voiceToolBlockingHintKey == nil && proposedPairingPlan != nil,
            selectedDevice: settings.onboardingDevice,
            requiresMicrophoneSetup: settings.onboardingPurpose.requiresMicrophoneSetup,
            capabilities: capabilities
        )
        return policyAllowsContinue &&
            (settings.onboardingStep != .voiceTool ||
                (voiceToolSelectionIsValid &&
                    proposedPairingPlan != nil))
    }

    var voiceTestChecks: OnboardingVoiceTestChecks {
        OnboardingVoiceTestChecks(
            recordingCompleted: voiceSessionStarted && voiceSessionEnded,
            samplesReceived: voiceSamplesReceived,
            attempt: voiceAttempt,
            responseObserved: verifiedTranscriptionAppeared || nonTextResponseConfirmed,
            voiceToolReady: selectedVoiceToolRuntimeReady,
            trialActive: settings.isTestingVoiceTrigger,
            runtimePermissionFailure: diagnosticContext.runtimePermissionFailureReason
        )
    }

    var visibleVoiceTools: [OnboardingVoiceTool] {
        OnboardingVoiceToolVisibilityPolicy.tools
    }

    var allRecognizedVoiceToolsUnavailable: Bool {
        visibleVoiceTools
            .filter { VoiceToolRegistry.descriptor(for: $0).installationProbe != .none }
            .allSatisfy { voiceToolAvailability[$0] == .notInstalled }
    }

    private var voiceToolSelectionIsValid: Bool {
        let tool = settings.onboardingVoiceTool
        guard tool != .unselected else { return false }
        return VoiceToolRegistry.descriptor(for: tool).installationProbe == .none ||
            voiceToolAvailability[tool] == .available
    }

    var voiceToolRequiresHoldConfirmation: Bool {
        VoiceToolRegistry.descriptor(for: settings.onboardingVoiceTool).supportedModes == [.hold]
            && settings.selectedVoiceTrigger.voiceTapModeEnabled
    }

    var voiceToolRequiresTapConfirmation: Bool {
        VoiceToolRegistry.descriptor(for: settings.onboardingVoiceTool).supportedModes == [.toggle]
            && !settings.selectedVoiceTrigger.voiceTapModeEnabled
    }

    var voiceToolBlockingHintKey: String? {
        if settings.onboardingVoiceTool == .unselected { return "onboarding.voice_tool.choose_required" }
        if !voiceToolSelectionIsValid { return "onboarding.voice_tool.install_required" }
        if let requiredShortcut = settings.onboardingVoiceTool.descriptor.requiredShortcut,
           settings.selectedVoiceTrigger.voiceKeyMode != requiredShortcut {
            return "onboarding.voice_tool.trigger_incompatible"
        }
        if voiceToolRequiresHoldConfirmation { return "onboarding.voice_tool.hold_required" }
        if voiceToolRequiresTapConfirmation { return "onboarding.voice_tool.tap_required" }
        if !hasViewedInputMethodGuideSteps(viewedInputMethodGuideSteps) {
            return "onboarding.voice_tool.guide.continue_hint"
        }
        return nil
    }

    func hasViewedInputMethodGuideSteps(_ viewed: Set<Int>) -> Bool {
        let steps = inputMethodGuideSteps(for: settings.onboardingVoiceTool)
        return !steps.isEmpty && steps.allSatisfy { viewed.contains($0.id) }
    }

    /// How many of the selected tool's guide steps have been opened, and how many exist.
    var inputMethodGuideProgress: (viewed: Int, total: Int) {
        inputMethodGuideProgress(for: viewedInputMethodGuideSteps)
    }

    func inputMethodGuideProgress(for viewed: Set<Int>) -> (viewed: Int, total: Int) {
        let steps = inputMethodGuideSteps(for: settings.onboardingVoiceTool)
        return (steps.filter { viewed.contains($0.id) }.count, steps.count)
    }

    var effectivePreferredGesture: VoiceGestureMode {
        settings.onboardingPreferredGesture ?? proposedPairingPlan?.binding.gestureMode ?? .hold
    }

    var proposedPairingPlan: OnboardingVoicePairingPlan? {
        guard !voiceToolRequiresTapConfirmation, !voiceToolRequiresHoldConfirmation else { return nil }
        let selectedBinding: VoiceToolUserBinding?
        if let staged = settings.stagedVoiceToolBinding,
           staged.tool == settings.onboardingVoiceTool {
            selectedBinding = staged
        } else if let verified = settings.verifiedVoiceToolBinding,
                  verified.tool == settings.onboardingVoiceTool,
                  verified.validationState == .verified {
            // Keep the tool binding, but a newly selected trigger or gesture must be tested again.
            selectedBinding = verified
        } else {
            selectedBinding = nil
        }
        return OnboardingVoicePairingPlan.resolve(
            tool: settings.onboardingVoiceTool,
            controlSource: settings.onboardingControlSource,
            preferredGesture: settings.selectedVoiceTrigger.voiceTapModeEnabled ? .toggle : .hold,
            userBinding: selectedBinding,
            selectedShortcut: settings.selectedVoiceTrigger.voiceKeyMode
        )
    }

    var diagnosticContext: FirstUseDiagnosticContext {
        FirstUseDiagnosticContext(
            step: settings.onboardingStep,
            remoteAvailability: settings.onboardingRemoteAvailability,
            controlMethod: settings.onboardingControlMethod,
            capabilities: capabilities,
            hasSelectedAudioUID: !settings.selectedAudioDeviceUID.isEmpty,
            requiresMicrophoneSetup: settings.onboardingPurpose.requiresMicrophoneSetup,
            voiceAttempt: settings.onboardingStep == .voiceTest ? voiceAttempt : nil,
            remoteInput: remoteInputDiagnostic,
            runtimePermissionIssue: model.runtimePermissionIssue
        )
    }

    var failureReason: FirstUseFailureReason? {
        return diagnosticContext.failureReason
    }

    var supportedAudioDevices: [AudioDeviceInfo] {
        model.audioDevices.filter { device in
            OnboardingAudioSelectionPolicy.isSupportedDevice(uid: device.uid, name: device.name)
        }
    }

    var selectedAudioDevice: AudioDeviceInfo? {
        BuddyMicrophoneDevicePolicy.resolveOutputDevice(
            for: settings.selectedAudioDeviceUID,
            in: supportedAudioDevices
        )
    }

    private var selectedAudioDeviceDiagnosticKind: VirtualAudioDeviceDiagnosticKind {
        .classify(selectedAudioDevice)
    }

    var audioOutputSelected: Bool {
        OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
            selectedUID: settings.selectedAudioDeviceUID,
            availableSupportedUIDs: supportedAudioDevices.lazy.map(\.uid)
        )
    }

    var onboardingAudioReady: Bool {
        audioOutputSelected && model.isAudioOutputVerified
    }

    var transcriptionAppeared: Bool {
        !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func captureVoiceTranscriptCandidate(_ text: String) {
        guard settings.onboardingStep == .voiceTest,
              voiceAttempt.phase == .recording || voiceAttempt.phase == .awaitingTranscript,
              !manualTranscriptInputObserved,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        lastVoiceTranscriptCandidate = text
    }

    var verifiedTranscriptionAppeared: Bool {
        transcriptionAppeared && !manualTranscriptInputObserved
    }

    var nonTextResponseConfirmed: Bool {
        settings.onboardingVoiceTool.supportsNonTextConfirmation &&
            nonTextVoiceToolConfirmed &&
            !manualTranscriptInputObserved
    }

    var selectedControlConnected: Bool {
        if settings.onboardingControlMethod == .physicalRemote {
            return OnboardingFlowPolicy.isPhysicalRemoteRecognized(
                at: settings.onboardingStep,
                voiceConnectionReady: model.isOnboardingControlSourceConnected(
                    settings.onboardingControlSource
                ),
                validatedHIDButtonObserved: !observedRemoteButtons.isEmpty
            )
        }
        return model.isOnboardingControlSourceConnected(settings.onboardingControlSource)
    }

    var selectedControlConnectedKey: String {
        switch settings.onboardingControlMethod {
        case .physicalRemote:
            return "onboarding.side.remote_connected"
        case .unselected:
            return "onboarding.side.control_selected"
        }
    }

    var primaryActionKey: String {
        switch settings.onboardingStep {
        case .complete: return "onboarding.action.open_app"
        default: return "onboarding.action.continue"
        }
    }
}
