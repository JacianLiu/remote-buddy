import Foundation

enum AntigravityIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .antigravity,
        bundleIdentifier: "com.google.antigravity",
        title: "Antigravity",
        detailKey: "application_integration.antigravity.detail",
        focus: ComposerFocusProfile(
            verifiedExactRawLabels: ["message input"],
            specificHints: ["ask anything", "ask agent", "message agent", "agent input", "向 agent 提问"]
        )
    )
}
