import Foundation

enum MacOSDictationVoiceTool {
    static let descriptor = VoiceToolDescriptor(
        tool: .macosDictation,
        iconSystemName: "mic.fill",
        supportedModes: [.toggle],
        defaultShortcutByMode: [.toggle: .function],
        recommendedMode: .toggle,
        // The Dictation adapter implements the system's double-Fn start sequence.
        requiredShortcut: .function,
        installationProbe: .none,
        evidenceState: .pending,
        functionKeyStartTapCount: 2,
        // Dictation needs 🌐 assigned to it, so the generic "release system Fn" step does not apply.
        appendsSystemFunctionKeyStepWhenUsingFn: false,
        tapExplanationKey: "onboarding.voice_tool.dictation_tap_explanation",
        t1TapExplanationKey: "onboarding.voice_tool.t1_dictation_tap_explanation",
        guideSteps: [
            VoiceToolGuideStepSpec(
                id: 1,
                titleKey: "onboarding.voice_tool.guide.enable_dictation",
                content: .screenshot(VoiceToolGuideScreenshot(resourceName: "macos-dictation-enable"))
            ),
            VoiceToolGuideStepSpec(
                id: 2,
                titleKey: "onboarding.voice_tool.guide.configure_dictation",
                content: .screenshot(VoiceToolGuideScreenshot(resourceName: "macos-dictation-shortcut"))
            ),
        ],
        microphoneGuideScreenshotResourceName: "macos-dictation-microphone"
    )
}
