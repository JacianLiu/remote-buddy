import CoreGraphics
import Foundation

enum OnboardingVoiceTool: String, CaseIterable, Codable, Identifiable, Sendable {
    case unselected
    case weixin
    case doubao
    case chatterfly
    case voiceBuddy = "voice_buddy"
    case bageshuo
    case typeless
    case wisprFlow = "wispr_flow"
    case macosDictation = "macos_dictation"
    case other

    var id: String { rawValue }

    var descriptor: VoiceToolDescriptor {
        VoiceToolRegistry.descriptor(for: self)
    }

    var titleKey: String {
        "onboarding.voice_tool.\(rawValue).title"
    }

    var detailKey: String {
        "onboarding.voice_tool.\(rawValue).detail"
    }

    var preferredInputSourceID: String? {
        descriptor.preferredInputSourceID
    }

    var applicationBundleIdentifier: String? {
        descriptor.applicationBundleIdentifier
    }

    var requiresInputSourceSelection: Bool {
        preferredInputSourceID != nil
    }

    var supportsNonTextConfirmation: Bool {
        descriptor.supportsNonTextConfirmation
    }

    /// Fn taps that start one voice session. macOS Dictation uses "Press 🌐 Twice"
    /// to start and one Fn press to stop.
    var functionKeyStartTapCount: Int {
        descriptor.functionKeyStartTapCount
    }

    var supportsHoldVoiceRecording: Bool {
        descriptor.supportsHoldVoiceRecording
    }
}

struct OnboardingInputMethodGuideStep: Identifiable, Sendable {
    enum Content: Sendable {
        case screenshot(String)
        case instruction(systemImage: String, detailKey: String)
        case systemFunctionKey
        case microphoneIntegration
    }

    let id: Int
    let titleKey: String
    let content: Content
}

struct OnboardingGuideScreenshotShortcutCallout: Equatable, Sendable {
    let trailingX: CGFloat
    let centerY: CGFloat
}

enum OnboardingGuideScreenshotShortcutNotice: Equatable, Sendable {
    case configureShortcut

    var localizationKey: String {
        switch self {
        case .configureShortcut:
            "onboarding.voice_tool.guide.screenshot.example_notice"
        }
    }
}

struct VoiceToolGuideScreenshot: Equatable, Sendable {
    let resourceName: String
    let shortcutCallout: OnboardingGuideScreenshotShortcutCallout?
    let shortcutNotice: OnboardingGuideScreenshotShortcutNotice?

    init(
        resourceName: String,
        shortcutCallout: OnboardingGuideScreenshotShortcutCallout? = nil,
        shortcutNotice: OnboardingGuideScreenshotShortcutNotice? = nil
    ) {
        self.resourceName = resourceName
        self.shortcutCallout = shortcutCallout
        self.shortcutNotice = shortcutNotice
    }
}

struct VoiceToolGuideStepSpec: Sendable {
    enum Content: Sendable {
        case screenshot(VoiceToolGuideScreenshot)
        case instruction(systemImage: String, detailKey: String)
    }

    let id: Int
    let titleKey: String
    let content: Content

    var onboardingStep: OnboardingInputMethodGuideStep {
        switch content {
        case let .screenshot(screenshot):
            OnboardingInputMethodGuideStep(
                id: id,
                titleKey: titleKey,
                content: .screenshot(screenshot.resourceName)
            )
        case let .instruction(systemImage, detailKey):
            OnboardingInputMethodGuideStep(
                id: id,
                titleKey: titleKey,
                content: .instruction(systemImage: systemImage, detailKey: detailKey)
            )
        }
    }
}

struct VoiceToolSupplementalLink: Sendable {
    enum Style: Equatable, Sendable {
        case plainLink
        case installWhenMissing
        case introCard
    }

    let style: Style
    let probeID: String
    let linkTitleKey: String
    let introKey: String?
    let installDetailKey: String?
    let showsInSettingsCard: Bool
    let destination: @Sendable (Locale) -> URL

    init(
        style: Style,
        probeID: String,
        linkTitleKey: String,
        introKey: String? = nil,
        installDetailKey: String? = nil,
        showsInSettingsCard: Bool = false,
        destination: @escaping @Sendable (Locale) -> URL
    ) {
        self.style = style
        self.probeID = probeID
        self.linkTitleKey = linkTitleKey
        self.introKey = introKey
        self.installDetailKey = installDetailKey
        self.showsInSettingsCard = showsInSettingsCard
        self.destination = destination
    }
}

struct VoiceToolDescriptor: Sendable {
    let tool: OnboardingVoiceTool
    let iconSystemName: String
    let preferredInputSourceID: String?
    let applicationBundleIdentifier: String?
    let supportedModes: Set<VoiceGestureMode>
    let defaultShortcutByMode: [VoiceGestureMode: VoiceKeyMode]
    let recommendedMode: VoiceGestureMode?
    let requiredShortcut: VoiceKeyMode?
    let installationProbe: VoiceToolInstallationProbe
    let evidenceState: VoiceToolEvidenceState
    let supportsNonTextConfirmation: Bool
    let requiresGlobalVoiceConfirmation: Bool
    let functionKeyStartTapCount: Int
    let appendsSystemFunctionKeyStepWhenUsingFn: Bool
    let tapExplanationKey: String?
    let t1TapExplanationKey: String?
    let bypassInputSourceSwitchTitleKey: String?
    let bypassInputSourceSwitchDetailKey: String?
    let guideBannerDetailKey: String?
    let guideSteps: [VoiceToolGuideStepSpec]
    let microphoneGuideScreenshotResourceName: String?
    let supplementalLink: VoiceToolSupplementalLink?

    var supportsHoldVoiceRecording: Bool {
        supportedModes.contains(.hold)
    }

    init(
        tool: OnboardingVoiceTool,
        iconSystemName: String,
        preferredInputSourceID: String? = nil,
        applicationBundleIdentifier: String? = nil,
        supportedModes: Set<VoiceGestureMode>,
        defaultShortcutByMode: [VoiceGestureMode: VoiceKeyMode],
        recommendedMode: VoiceGestureMode?,
        requiredShortcut: VoiceKeyMode? = nil,
        installationProbe: VoiceToolInstallationProbe,
        evidenceState: VoiceToolEvidenceState,
        supportsNonTextConfirmation: Bool = false,
        requiresGlobalVoiceConfirmation: Bool = false,
        functionKeyStartTapCount: Int = 1,
        appendsSystemFunctionKeyStepWhenUsingFn: Bool = true,
        tapExplanationKey: String? = nil,
        t1TapExplanationKey: String? = nil,
        bypassInputSourceSwitchTitleKey: String? = nil,
        bypassInputSourceSwitchDetailKey: String? = nil,
        guideBannerDetailKey: String? = nil,
        guideSteps: [VoiceToolGuideStepSpec],
        microphoneGuideScreenshotResourceName: String? = nil,
        supplementalLink: VoiceToolSupplementalLink? = nil
    ) {
        self.tool = tool
        self.iconSystemName = iconSystemName
        self.preferredInputSourceID = preferredInputSourceID
        self.applicationBundleIdentifier = applicationBundleIdentifier
        self.supportedModes = supportedModes
        self.defaultShortcutByMode = defaultShortcutByMode
        self.recommendedMode = recommendedMode
        self.requiredShortcut = requiredShortcut
        self.installationProbe = installationProbe
        self.evidenceState = evidenceState
        self.supportsNonTextConfirmation = supportsNonTextConfirmation
        self.requiresGlobalVoiceConfirmation = requiresGlobalVoiceConfirmation
        self.functionKeyStartTapCount = functionKeyStartTapCount
        self.appendsSystemFunctionKeyStepWhenUsingFn = appendsSystemFunctionKeyStepWhenUsingFn
        self.tapExplanationKey = tapExplanationKey
        self.t1TapExplanationKey = t1TapExplanationKey
        self.bypassInputSourceSwitchTitleKey = bypassInputSourceSwitchTitleKey
        self.bypassInputSourceSwitchDetailKey = bypassInputSourceSwitchDetailKey
        self.guideBannerDetailKey = guideBannerDetailKey
        self.guideSteps = guideSteps
        self.microphoneGuideScreenshotResourceName = microphoneGuideScreenshotResourceName
        self.supplementalLink = supplementalLink
    }

    static let unselected = VoiceToolDescriptor(
        tool: .unselected,
        iconSystemName: "circle",
        supportedModes: [],
        defaultShortcutByMode: [:],
        recommendedMode: nil,
        installationProbe: .none,
        evidenceState: .unknown,
        appendsSystemFunctionKeyStepWhenUsingFn: false,
        guideSteps: []
    )
}
