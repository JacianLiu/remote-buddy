import Foundation
@testable import RemoteBuddy

/// Builds a `VoiceInputDestinationCoordinator` pointing at a ready, editable text field.
@MainActor
func makeReadyVoiceDestinationCoordinator(
    bundleIdentifier: String = "test.editor"
) -> VoiceInputDestinationCoordinator {
    VoiceInputDestinationCoordinator(snapshot: {
        VoiceInputDestinationSnapshot(
            bundleIdentifier: bundleIdentifier,
            role: "AXTextArea",
            subrole: "",
            enabled: true,
            editable: true,
            protectedContent: false,
            semanticText: "input"
        )
    })
}

/// Builds a no-op `PreferredInputSourceMonitor` suitable for tests that do not exercise TIS switching.
@MainActor
func makeStubPreferredInputSourceMonitor(
    voiceTool: @escaping () -> OnboardingVoiceTool = { .unselected }
) -> PreferredInputSourceMonitor {
    PreferredInputSourceMonitor(
        voiceTool: voiceTool,
        logger: { _ in }
    )
}
