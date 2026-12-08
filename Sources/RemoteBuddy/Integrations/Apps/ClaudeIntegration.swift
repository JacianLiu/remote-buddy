import Foundation

enum ClaudeIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .claude,
        presetApplication: .claude,
        bundleIdentifier: "com.anthropic.claudefordesktop",
        title: "Claude",
        detailKey: "application_integration.claude.detail",
        focusStrategy: .accessibilityComposer,
        focus: ComposerFocusProfile(
            verifiedExactIdentifiers: ["chat-input", "prompt-textarea", "prompt-editor"],
            verifiedNormalizedLabels: [
                "write your prompt to claude", "write your reply to claude", "write your draft", "write your message",
                "向 claude 发送消息", "回复 claude", "给 claude 发消息", "输入消息", "输入提示词"
            ],
            // Code tab: AXTitle / AXDescription is "Prompt" with an empty placeholder,
            // so only AXTextArea may use these hints.
            verifiedTextAreaLabels: ["prompt"],
            verifiedTextAreaLabelPrefixes: [
                "describe a task or ask a question",
                "reply at any time, even when claude is working",
                "type / for commands",
                "type / for skills"
            ],
            verifiedOnly: true
        )
    )
}
