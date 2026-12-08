import Foundation

enum OnboardingVoiceGesturePrompt {
    static func text(
        for mode: VoiceGestureMode,
        tapModeEnabled: Bool = false,
        controlSource: OnboardingControlSource = .unselected,
        locale: Locale
    ) -> String {
        let isChinese = locale.identifier.lowercased().hasPrefix("zh")
        let snapshot = LocalizationSnapshot(language: isChinese ? .simplifiedChinese : .english)
        if let descriptor = RemoteCatalog.descriptor(for: controlSource) {
            if tapModeEnabled, let tapKey = descriptor.voicePromptTapKey {
                return snapshot.text(tapKey)
            }
            if !tapModeEnabled, let holdKey = descriptor.voicePromptHoldKey {
                return snapshot.text(holdKey)
            }
        }
        if tapModeEnabled {
            return snapshot.text("onboarding.voice_prompt.generic.tap")
        }
        switch mode {
        case .hold:
            return snapshot.text("onboarding.voice_prompt.generic.hold")
        case .toggle:
            return snapshot.text("onboarding.voice_prompt.generic.toggle")
        }
    }
}

