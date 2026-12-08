import Foundation

enum ChatGptIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .chatGPT,
        presetApplication: .chatGPT,
        // The foreground integration is Codex (com.openai.codex); the launchable
        // ChatGPT preset is com.openai.chat. Keep both explicit instead of
        // silently picking one in a consumer.
        bundleIdentifier: "com.openai.codex",
        foregroundBundleIdentifiers: ["com.openai.codex", "com.openai.chat"],
        launchBundleIdentifiers: ["com.openai.chat"],
        title: "ChatGPT",
        detailKey: "application_integration.chatGPT.detail",
        focus: ComposerFocusProfile(
            specificHints: [
                "do anything", "work with chatgpt", "message chatgpt", "ask anything", "ask chatgpt",
                "询问任何问题", "询问 chatgpt"
            ]
        )
    )
}
