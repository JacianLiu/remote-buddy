import AppKit
import Combine
import CoreBluetooth
import SwiftUI

extension OnboardingView {
    var voiceToolContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            voiceToolHeaderSection
            voiceToolBlockingSection
            voiceToolGridSection
            voiceToolSupplementalSection
        }
    }

    @ViewBuilder
    private var voiceToolHeaderSection: some View {
        onboardingTitle("onboarding.voice_tool.title")
        Text(verbatim: localization.text("onboarding.voice_tool.detail"))
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

        Text(voiceToolGuideText("onboarding.voice_tool.guide.match_shortcut"))
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var voiceToolBlockingSection: some View {
        if voiceToolBlockingHintKey == "onboarding.voice_tool.hold_required" {
            VStack(alignment: .leading, spacing: 8) {
                Text(localization.text("onboarding.voice_tool.hold_required"))
                    .foregroundStyle(.orange)
                onboardingActionButton(id: "voice-tool.enable-hold") {
                    settings.selectOnboardingTapMode(false)
                    stageCurrentDocumentedPairingPlanIfPossible()
                } label: { Text(localization.text("onboarding.voice_tool.enable_hold")) }
                .buttonStyle(.borderedProminent)
            }
        }

        if voiceToolBlockingHintKey == "onboarding.voice_tool.tap_required" {
            VStack(alignment: .leading, spacing: 8) {
                Text(localization.text("onboarding.voice_tool.tap_required"))
                    .foregroundStyle(.orange)
                HStack {
                    onboardingActionButton(id: "voice-tool.enable-tap") {
                        settings.selectOnboardingTapMode(true)
                        stageCurrentDocumentedPairingPlanIfPossible()
                    } label: { Text(localization.text("onboarding.voice_tool.enable_tap")) }
                    .buttonStyle(.borderedProminent)
                    onboardingActionButton(id: "voice-tool.choose-another") {
                        selectVoiceTool(.unselected)
                    } label: { Text(localization.text("onboarding.voice_tool.choose_another")) }
                    .buttonStyle(.bordered)
                }
            }
        }

        if voiceToolBlockingHintKey == "onboarding.voice_tool.trigger_incompatible" {
            VStack(alignment: .leading, spacing: 8) {
                Text(localization.text("onboarding.voice_tool.trigger_incompatible"))
                    .foregroundStyle(.orange)
                HStack {
                    onboardingActionButton(id: "voice-tool.use-fn") {
                        selectFunctionTriggerForVoiceTool()
                    } label: { Text(localization.text("onboarding.voice_tool.use_fn")) }
                    .buttonStyle(.borderedProminent)
                    onboardingActionButton(id: "voice-tool.choose-another") {
                        selectVoiceTool(.unselected)
                    } label: { Text(localization.text("onboarding.voice_tool.choose_another")) }
                    .buttonStyle(.bordered)
                }
            }
        }

        if allRecognizedVoiceToolsUnavailable {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.orange)
                Text(verbatim: localization.text("onboarding.voice_tool.none_detected"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.orange.opacity(0.22), lineWidth: 1)
            }
        }
    }

    private var voiceToolGridSection: some View {
        let tools = visibleVoiceTools
        return VStack(spacing: 8) {
            ForEach(Array(stride(from: 0, to: tools.count, by: 2)), id: \.self) { rowStart in
                HStack(alignment: .top, spacing: 8) {
                    voiceToolCard(for: tools[rowStart])
                    if rowStart + 1 < tools.count {
                        voiceToolCard(for: tools[rowStart + 1])
                    } else {
                        Color.clear
                            .frame(height: 1)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var voiceToolSupplementalSection: some View {
        let tool = settings.onboardingVoiceTool
        if let link = tool.descriptor.supplementalLink {
            switch link.style {
            case .plainLink:
                onboardingLink(id: link.probeID, destination: link.destination(localization.locale)) {
                    Text(localization.text(link.linkTitleKey))
                }
                .font(.system(size: 12, weight: .semibold))
            case .installWhenMissing:
                if voiceToolAvailability[tool] == .notInstalled {
                    HStack(spacing: 8) {
                        if let installDetailKey = link.installDetailKey {
                            Text(verbatim: localization.text(installDetailKey))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        onboardingLink(id: link.probeID, destination: link.destination(localization.locale)) {
                            Text(verbatim: localization.text(link.linkTitleKey))
                        }
                        .font(.system(size: 12, weight: .semibold))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            case .introCard:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: tool.descriptor.iconSystemName)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 5) {
                            if let introKey = link.introKey {
                                Text(verbatim: localization.text(introKey))
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            HStack(spacing: 8) {
                                if voiceToolAvailability[tool] == .notInstalled,
                                   let installDetailKey = link.installDetailKey {
                                    Text(verbatim: localization.text(installDetailKey))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                }
                                onboardingLink(
                                    id: link.probeID,
                                    destination: link.destination(localization.locale)
                                ) {
                                    Text(verbatim: localization.text(link.linkTitleKey))
                                }
                                .font(.system(size: 12, weight: .semibold))
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.accentColor.opacity(0.18), lineWidth: 1)
                }
            }
        }

        if proposedPairingPlan?.tapModeEnabled == true {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text(verbatim: tapExplanationText(fallbackKey: "onboarding.voice_tool.tap_banner"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }
    }
    func selectFunctionTriggerForVoiceTool() {
        settings.selectOnboardingVoiceTrigger(.function)
        selectedInputMethodGuideStep = nil
        viewedInputMethodGuideSteps.removeAll()
        refreshSystemFunctionKeyUsage()
        stageCurrentDocumentedPairingPlanIfPossible()
    }

}
