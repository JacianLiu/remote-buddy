import AppKit
import Combine
import CoreBluetooth
import SwiftUI

extension OnboardingView {
    var phaseHeader: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(settings.onboardingPurpose.steps.enumerated()), id: \.element.rawValue) { index, step in
                    let current = step == settings.onboardingStep
                    let completed = settings.onboardingPurpose.progress(at: step) < settings.onboardingPurpose.progress(at: settings.onboardingStep)
                    VStack(spacing: 7) {
                        Text(completed ? "✓" : "\(index + 1)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(current ? Color.white : Color.secondary)
                            .frame(width: 25, height: 25)
                            .background(current ? Color.accentColor : Color.primary.opacity(0.07), in: Circle())
                        let stepTitleKey = step == .permissions && !settings.onboardingPurpose.requiresMicrophoneSetup
                            ? "onboarding.side.permissions_only" : "onboarding.step.\(step.rawValue)"
                        Text(localization.text(stepTitleKey))
                            .font(.system(size: 11, weight: current ? .semibold : .regular))
                            .foregroundStyle(current ? Color.primary : Color.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 22)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.09))
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: proxy.size.width * settings.onboardingPurpose.progress(at: settings.onboardingStep))
                }
            }
            .frame(height: 3)
            .padding(.horizontal, 28)
        }
        .padding(.top, 12)
        .frame(height: 105)
    }

    var leftPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let previous = previousStep {
                onboardingActionButton(id: "back") {
                    goBack(to: previous)
                } label: {
                    Label {
                        Text(verbatim: localization.text("onboarding.action.back"))
                    } icon: {
                        Image(systemName: "arrow.left")
                    }
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("onboarding.back")
                .padding(.bottom, 24)
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    stepContent
                    if let failureReason, shouldShowStandaloneRecoveryCard(failureReason) {
                        if failureReason == .remoteButtonNotReady || failureReason == .controlsNotConfirmed {
                            buttonTroubleshooting(for: failureReason)
                        } else {
                            recoveryCard(for: failureReason)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .scrollIndicators(.visible)

            if settings.onboardingStep == .voiceTool, let hint = voiceToolBlockingHintKey,
               hint != "onboarding.voice_tool.tap_required",
               hint != "onboarding.voice_tool.hold_required",
               hint != "onboarding.voice_tool.trigger_incompatible" {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: localization.text(hint))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if hint == "onboarding.voice_tool.guide.continue_hint" {
                        let progress = inputMethodGuideProgress
                        Text(LocalizedMessage("onboarding.voice_tool.guide.progress", arguments: [
                            "\(progress.viewed)", "\(progress.total)"
                        ]).text(using: localization))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .fixedSize()
                            .accessibilityIdentifier("onboarding.guide.progress")
                    }
                }
                .padding(.top, 14)
            }

            HStack(alignment: .center, spacing: 16) {
                if settings.onboardingStep == .permissions {
                    Picker(selection: Binding(
                        get: { localization.language },
                        set: { localization.select($0) }
                    )) {
                        Text(localization.text("language.system")).tag(AppLanguage.system)
                        Text("简体中文").tag(AppLanguage.simplifiedChinese)
                        Text("English").tag(AppLanguage.english)
                    } label: {
                        Image(systemName: "globe")
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 190)
                    .accessibilityLabel(localization.text("about.preferences.language"))
                    .accessibilityIdentifier("onboarding.language")
                }
                Spacer(minLength: 0)
                if settings.onboardingStep != .complete && settings.canDismissOnboarding {
                    onboardingActionButton(id: "dismiss") {
                        model.dismissOnboardingSetup()
                    } label: {
                        Text(localization.text("onboarding.action.dismiss"))
                            .frame(minWidth: 92)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(model.isVoiceConfigurationBusy)
                    .accessibilityIdentifier("onboarding.dismiss")
                }
                if settings.onboardingStep != .complete && !settings.canDismissOnboarding {
                    onboardingActionButton(id: "skip", action: skipIncompleteSetup) {
                        Text(localization.text("onboarding.action.skip"))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(model.isVoiceConfigurationBusy)
                    .accessibilityIdentifier("onboarding.skip")
                }
                onboardingActionButton(id: "continue", action: continueFlow) {
                    Text(localization.text(primaryActionKey))
                        .font(.system(size: 14, weight: .semibold))
                        .frame(minWidth: 118)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!canContinue)
                .accessibilityIdentifier("onboarding.continue")
            }
            .padding(.top, 14)
        }
        .padding(.top, settings.onboardingStep == .permissions ? 12 : 28)
        .padding(.horizontal, 48)
        .padding(.bottom, 28)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var stepContent: some View {
        switch settings.onboardingStep {
        case .voiceTool:
            voiceToolContent
        case .remoteAvailability:
            remoteAvailabilityContent
        case .permissions:
            permissionsContent
        case .remote:
            remoteContent
        case .voiceTrigger:
            voiceTriggerContent
        case .voiceTest:
            voiceTestContent
        case .controls:
            controlsContent
        case .complete:
            completeContent
        }
    }

    func skipIncompleteSetup() {
        guard !settings.isOnboardingComplete, !settings.canDismissOnboarding,
              !model.isVoiceConfigurationBusy else { return }
        model.skipOnboardingSetup()
    }

    func continueFlow() {
        guard canContinue else { return }
        if settings.onboardingStep == .voiceTool {
            stageCurrentDocumentedPairingPlanIfPossible()
        }
        if settings.onboardingStep == .voiceTest {
            model.verifyOnboardingVoiceBinding()
        }
        if settings.onboardingStep != .voiceTest {
            settings.recordFirstUseEvent(.passed, step: settings.onboardingStep)
        }
        if settings.onboardingStep == .complete {
            model.completeOnboardingSetup()
            return
        }
        if let next = settings.onboardingPurpose.nextStep(after: settings.onboardingStep) {
            settings.setOnboardingStep(next)
        }
    }

    private var previousStep: OnboardingStep? {
        return settings.onboardingPurpose.previousStep(before: settings.onboardingStep)
    }

    private func goBack(to previous: OnboardingStep) {
        AppLogger.shared.write(
            "ONBOARDING NAVIGATION from=\(settings.onboardingStep.rawValue) " +
                "to=\(previous.rawValue) reason=user_back"
        )
        if settings.stagedVoiceToolBinding != nil {
            settings.discardOnboardingVoiceTrial()
            model.applyHIDSettings()
        }
        if previous == .remoteAvailability {
            model.removeUncommittedOnboardingRemotes()
        }
        settings.setOnboardingStep(previous)
    }

    func returnToPermissionsStep() {
        AppLogger.shared.write(
            "ONBOARDING NAVIGATION from=\(settings.onboardingStep.rawValue) " +
                "to=permissions reason=permission_recovery"
        )
        if settings.stagedVoiceToolBinding != nil {
            settings.discardOnboardingVoiceTrial()
            model.applyHIDSettings()
        }
        if settings.onboardingPurpose != .integration {
            model.removeUncommittedOnboardingRemotes()
        }
        settings.setOnboardingStep(.permissions)
    }

}
