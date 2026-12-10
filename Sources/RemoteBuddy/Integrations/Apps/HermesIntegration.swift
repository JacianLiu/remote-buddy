import Foundation

enum HermesIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .hermes,
        presetApplication: .hermes,
        bundleIdentifier: "com.nousresearch.hermes",
        title: "Hermes",
        detailKey: "application_integration.hermes.detail",
        focusStrategy: .accessibilityComposer,
        focus: ComposerFocusProfile(
            // Hermes desktop (Electron) exposes its conversation input as an AXTextArea
            // whose AXDescription and AXPlaceholderValue come from the app's own
            // `messageHermes` string: 给 Hermes 发消息 (zh), 傳訊息給 Hermes (zh-Hant),
            // Message Hermes (en). Older builds used a bare 消息 / Message.
            verifiedTextAreaLabels: ["消息", "message", "message hermes",
                                     "给 Hermes 发消息", "傳訊息給 Hermes"],
            verifiedOnly: true
        )
    )
}
