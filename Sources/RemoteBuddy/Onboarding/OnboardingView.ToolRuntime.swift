import AppKit
import Combine
import CoreBluetooth
import SwiftUI

extension OnboardingView {
    var externalToolExpectedVoiceKeyDiagnosticValue: String {
        guard let plan = proposedPairingPlan else { return "unresolved" }
        return "\(plan.binding.shortcut.rawValue)_\(plan.binding.gestureMode.rawValue)"
    }

    var voiceGestureInstruction: String {
        guard let plan = proposedPairingPlan else {
            return localization.text("onboarding.voice_test.waiting_voice")
        }
        return OnboardingVoiceGesturePrompt.text(
            for: plan.binding.gestureMode,
            tapModeEnabled: plan.tapModeEnabled,
            controlSource: settings.onboardingControlSource,
            locale: localization.locale
        )
    }

    func tapExplanationText(fallbackKey: String) -> String {
        let descriptor = settings.onboardingVoiceTool.descriptor
        if settings.onboardingControlSource == .t1Remote {
            return voiceToolGuideText(
                descriptor.t1TapExplanationKey ?? "onboarding.voice_test.t1_tap_explanation"
            )
        }
        return voiceToolGuideText(descriptor.tapExplanationKey ?? fallbackKey)
    }

    var externalToolGlobalVoiceConfirmationRequired: Bool {
        OnboardingVoiceTestConfigurationPolicy.requiresGlobalVoiceConfirmation(
            for: settings.onboardingVoiceTool
        )
    }

    var selectedVoiceToolRuntimeReady: Bool {
        let tool = settings.onboardingVoiceTool
        let runtimeState = voiceToolRuntimeState[tool] ?? .unknown
        return !OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: tool) ||
            runtimeState == .running
    }

    var selectedVoiceToolRuntimeStatusText: String? {
        switch voiceToolRuntimeState[settings.onboardingVoiceTool] ?? .unknown {
        case .running, .notApplicable:
            return nil
        case .notRunning:
            return LocalizedMessage(
                "onboarding.voice_tool.runtime.not_running",
                arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
            ).text(using: localization)
        case .unknown:
            guard OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(
                for: settings.onboardingVoiceTool
            ) else { return nil }
            return LocalizedMessage(
                "onboarding.voice_tool.runtime.unknown",
                arguments: [localization.text(settings.onboardingVoiceTool.titleKey)]
            ).text(using: localization)
        }
    }

    func openSelectedVoiceTool() {
        let tool = settings.onboardingVoiceTool
        if let interactionProbe {
            interactionProbe.recordVoiceToolLaunch(tool)
            refreshSelectedVoiceToolRuntimeState()
            return
        }
        _ = OnboardingInputSourceSwitcher.launchApplication(for: tool, activates: true) { success in
            DispatchQueue.main.async {
                AppLogger.shared.write(
                    "ONBOARDING VOICE_TOOL open tool=\(tool.rawValue) success=\(success)"
                )
                refreshSelectedVoiceToolRuntimeState()
            }
        }
    }

    func ensureSelectedVoiceToolRunning() {
        let tool = settings.onboardingVoiceTool
        guard OnboardingVoiceToolRuntimePolicy.requiresRunningApplication(for: tool),
              voiceToolRuntimeState[tool] != .running else { return }
        if let interactionProbe {
            interactionProbe.recordVoiceToolLaunch(tool)
            return
        }
        _ = OnboardingInputSourceSwitcher.launchApplication(for: tool, activates: false) { success in
            DispatchQueue.main.async {
                AppLogger.shared.write(
                    "ONBOARDING VOICE_TOOL auto_launch tool=\(tool.rawValue) success=\(success)"
                )
                refreshSelectedVoiceToolRuntimeState()
            }
        }
    }

    var voiceTestStatusText: String {
        let key = Self.voiceTestStatusKey(toolReady: selectedVoiceToolRuntimeReady,
            manualInput: manualTranscriptInputObserved, result: voiceAttempt.result,
            sessionStarted: voiceSessionStarted, samplesReceived: voiceSamplesReceived,
            sessionEnded: voiceSessionEnded, nonTextConfirmed: nonTextResponseConfirmed && !transcriptionAppeared,
            audioDelivery: voiceTestChecks.audioDelivery,
            runtimePermissionIssue: model.runtimePermissionIssue)
        if key == "onboarding.voice_test.receiving" {
            return LocalizedMessage(key, arguments: [recoveryVoiceFinishInstruction()]).text(using: localization)
        }
        return localization.text(key)
    }

    static func voiceTestStatusKey(toolReady: Bool, manualInput: Bool, result: FirstUseVoiceAttemptResult,
                                   sessionStarted: Bool, samplesReceived: Bool, sessionEnded: Bool,
                                   nonTextConfirmed: Bool = false,
                                   audioDelivery: OnboardingVoiceTestChecks.AudioDelivery = .pending,
                                   runtimePermissionIssue: RuntimePermissionIssue? = nil) -> String {
        if !toolReady { return "onboarding.voice_test.tool_not_running" }
        if manualInput { return "onboarding.voice_test.manual_input" }
        if result == .passed {
            return nonTextConfirmed
                ? "onboarding.voice_test.success_non_text"
                : "onboarding.voice_test.success"
        }
        if let failure = FirstUseVoiceAttemptPolicy.resolvedFailureReason(
            result: result,
            runtimePermissionIssue: runtimePermissionIssue
        ) {
            return "onboarding.recovery.\(failure.rawValue).title"
        }
        if audioDelivery == .interrupted { return "onboarding.voice_test.audio_interrupted" }
        if sessionStarted && !sessionEnded && !samplesReceived {
            return "onboarding.voice_test.waiting_samples"
        }
        if !sessionEnded && (sessionStarted || samplesReceived) { return "onboarding.voice_test.receiving" }
        if sessionEnded && samplesReceived {
            return audioDelivery == .delivered
                ? "onboarding.voice_test.waiting_text"
                : "onboarding.voice_test.waiting_audio_delivery"
        }
        if runtimePermissionIssue?.isPostEventAccessRestricted == true {
            return "onboarding.recovery.\(FirstUseFailureReason.postEventAccessRestricted.rawValue).title"
        }
        return "onboarding.voice_test.waiting_voice"
    }

    func bundledRemoteImage(resourceName: String) -> NSImage? {
        guard let url = RemoteBuddyResourceBundle.mainOrDevelopment.url(
            forResource: resourceName,
            withExtension: "png"
        ) else {
            return nil
        }
        return OnboardingImageCache.image(at: url)
    }

    func voiceToolIcon(_ tool: OnboardingVoiceTool) -> String {
        tool.descriptor.iconSystemName
    }

    func controlSourceIcon(_ source: OnboardingControlSource) -> String {
        RemoteCatalog.descriptor(for: source)?.controlSourceIconSystemName ?? "circle"
    }

    var systemFunctionKeyAvailable: Bool {
        systemFunctionKeyAvailableOverride ?? (systemFunctionKeyUsage == .available)
    }
}
