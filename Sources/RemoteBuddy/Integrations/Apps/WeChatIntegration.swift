import Foundation

enum WeChatIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .weChat,
        presetApplication: .weChat,
        bundleIdentifier: "com.tencent.xinWeChat",
        title: "WeChat",
        titleLocalizationKey: "application.wechat",
        detailKey: "application_integration.weChat.detail",
        focus: ComposerFocusProfile(
            // WeChat exposes unlabeled search fields and a message list. Generic hints must never
            // score them: that would skip the coordinate fallback below and let the wrong element
            // be focused. Only the verified identifier may win.
            verifiedOnly: true,
            // Verified in the live WeChat accessibility tree; other text fields must not win.
            exactComposerIdentifier: "chat_input_field",
            // WeChat self-draws its composer, so some windows expose no AX candidate at all.
            coordinateFallback: ComposerCoordinateFallback(
                horizontalRatio: 0.68,
                verticalRatio: 0.85,
                minimumWindowWidth: 320,
                minimumWindowHeight: 400,
                maximumBottomInset: 100,
                preferredWindowTitles: ["微信", "WeChat"]
            )
        )
    )
}
