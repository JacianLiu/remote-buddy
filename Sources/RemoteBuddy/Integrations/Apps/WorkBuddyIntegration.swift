import Foundation

enum WorkBuddyIntegration {
    static let definition = AppIntegrationDefinition(
        integration: .workBuddy,
        presetApplication: .workBuddy,
        bundleIdentifier: "com.tencent.workbuddy.mac",
        // Foreground matching stays on the version the app actually reports.
        launchBundleIdentifiers: [
            "com.tencent.workbuddy.mac", "com.workbuddy.workbuddy", "com.workbuddy.workbuddy-ai"
        ],
        title: "WorkBuddy",
        detailKey: "application_integration.workBuddy.detail",
        focus: ComposerFocusProfile(
            verifiedControl: .workBuddyComposer,
            verifiedOnly: true
        )
    )
}
