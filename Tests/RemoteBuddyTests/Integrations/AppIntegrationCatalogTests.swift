import Foundation
import Testing
@testable import RemoteBuddy

@Suite("App integration catalog")
@MainActor
struct AppIntegrationCatalogTests {
    @Test func catalogCoversEveryIntegrationWithUniqueMetadata() {
        #expect(AppIntegrationCatalog.all.count == ApplicationIntegration.allCases.count)
        #expect(Set(AppIntegrationCatalog.all.map(\.id)) == Set(ApplicationIntegration.allCases.map(\.rawValue)))

        var ids: Set<String> = []
        var presets: Set<PresetApplication> = []
        var foregroundBundleIdentifiers: Set<String> = []
        for definition in AppIntegrationCatalog.all {
            #expect(ids.insert(definition.id).inserted)
            #expect(!definition.foregroundBundleIdentifiers.isEmpty)
            #expect(!definition.launchBundleIdentifiers.isEmpty)
            #expect(!definition.detailKey.isEmpty)
            #expect(AppIntegrationCatalog.definition(for: definition.integration).id == definition.id)
            #expect(AppIntegrationCatalog.definition(for: definition.id)?.id == definition.id)
            if let preset = definition.presetApplication {
                #expect(presets.insert(preset).inserted)
                #expect(AppIntegrationCatalog.definition(for: preset)?.id == definition.id)
            }
            for bundleIdentifier in definition.foregroundBundleIdentifiers {
                #expect(foregroundBundleIdentifiers.insert(bundleIdentifier).inserted)
                #expect(AppIntegrationCatalog.matching(bundleIdentifier) == definition.integration)
            }
        }
    }

    @Test func integrationEnumIsAThinViewOverTheCatalog() {
        for integration in ApplicationIntegration.allCases {
            let definition = AppIntegrationCatalog.definition(for: integration)
            #expect(integration.bundleIdentifier == definition.bundleIdentifier)
            #expect(integration.title == definition.title)
            #expect(integration.detailKey == definition.detailKey)
        }
        #expect(ApplicationIntegration.matching("com.openai.chat") == .chatGPT)
        #expect(ApplicationIntegration.matching("com.openai.codex") == .chatGPT)
        #expect(ApplicationIntegration.matching("com.unknown.app") == nil)
        #expect(ApplicationIntegration.matching(nil) == nil)
    }

    @Test func presetApplicationsUseCatalogLaunchMetadata() {
        for definition in AppIntegrationCatalog.all {
            guard let preset = definition.presetApplication else { continue }
            #expect(preset.bundleIdentifier == definition.launchBundleIdentifiers[0])
            #expect(preset.bundleIdentifiers == definition.launchBundleIdentifiers)
            #expect(preset.focusStrategy == definition.focusStrategy)
        }
        // Codex has no foreground integration descriptor, so it keeps its own preset rule.
        #expect(PresetApplication.codex.focusStrategy == .accessibilityComposer)
        #expect(PresetApplication.chatGPT.focusStrategy == nil)
        #expect(PresetApplication.feishu.bundleIdentifiers == ["com.electron.lark", "com.bytedance.macos.feishu"])
    }

    @Test func localizedNamesAndDetailsAreAvailableInBothLanguages() {
        for language in [AppLanguage.english, .simplifiedChinese] {
            let settings = AppSettings(defaults: EphemeralUserDefaults())
            let localization = LocalizationStore(settings: settings)
            localization.select(language)
            for definition in AppIntegrationCatalog.all {
                #expect(!definition.displayName(using: localization).isEmpty)
                if let titleKey = definition.titleLocalizationKey {
                    #expect(localization.text(titleKey) != titleKey)
                }
                #expect(!localization.text(definition.detailKey).isEmpty)
                #expect(localization.text(definition.detailKey) != definition.detailKey)
                #expect(definition.integration.displayName(using: localization) == definition.displayName(using: localization))
                #expect(definition.integration.detailKey == definition.detailKey)
            }
            #expect(AppIntegrationCatalog.sortedDefinitions(using: localization).count == ApplicationIntegration.allCases.count)
        }
    }

    @Test func composerEvidenceIsDeclaredPerDescriptor() {
        #expect(AppIntegrationCatalog.definition(for: .weChat).focus.exactComposerIdentifier == "chat_input_field")
        #expect(AppIntegrationCatalog.definition(for: .claude).focus.verifiedExactIdentifiers.contains("prompt-textarea"))
        #expect(AppIntegrationCatalog.definition(for: .deepSeek).focus.verifiedOnly)
        #expect(AppIntegrationCatalog.definition(for: .workBuddy).focus.verifiedControl == .workBuddyComposer)
        #expect(AppIntegrationCatalog.definition(for: .hermes).focus.verifiedTextAreaLabels ==
            ["消息", "message", "message hermes", "给 hermes 发消息", "傳訊息給 hermes"])
        #expect(AppIntegrationCatalog.definition(for: .hermes).focus.verifiedOnly)
        #expect(AppIntegrationCatalog.definition(for: .hermes).focusStrategy == .accessibilityComposer)
        #expect(AppIntegrationCatalog.normalizedLabel("Write your draft…") == "write your draft")
        #expect(AppIntegrationCatalog.containsHint(AppIntegrationCatalog.commonComposerHints, in: "Message input"))
        #expect(AppIntegrationCatalog.isExcludedComposerText("search field"))
        #expect(AppIntegrationCatalog.isExcludedComposerText("Search field"))
        #expect(!AppIntegrationCatalog.isExcludedComposerText("message input"))
        #expect(AppIntegrationCatalog.definition(for: .weChat).focus.coordinateFallback?.horizontalRatio == 0.68)
        #expect(AppIntegrationCatalog.definition(for: .weChat).focus.coordinateFallback?.preferredWindowTitles == ["微信", "WeChat"])
    }

    @Test func weChatScoresOnlyItsVerifiedComposerIdentifier() {
        let window = CGRect(x: 0, y: 0, width: 1200, height: 800)
        func candidate(_ placeholder: String, identifier: String = "") -> KeyboardInjector.AccessibilityTextCandidate {
            .init(role: "AXTextArea", identifier: identifier, title: "", description: "", help: "",
                  placeholder: placeholder, context: "",
                  frame: CGRect(x: 350, y: 620, width: 600, height: 140), enabled: true)
        }
        #expect(AppIntegrationCatalog.definition(for: .weChat).focus.verifiedOnly)
        #expect(KeyboardInjector.integratedComposerScore(candidate("", identifier: "chat_input_field"),
                                                        integration: .weChat, windowFrame: window) == 400)
        // The same label is scorable for an app that allows generic hints, so a nil score for
        // WeChat proves the verified-only rule instead of an unrelated exclusion.
        #expect(KeyboardInjector.integratedComposerScore(candidate("Message input"),
                                                        integration: .chatGPT, windowFrame: window) != nil)
        for placeholder in ["message", "Message input", "输入", "编辑消息", "chat_input"] {
            #expect(KeyboardInjector.integratedComposerScore(candidate(placeholder),
                                                            integration: .weChat, windowFrame: window) == nil)
        }
    }

    @Test func defaultLaunchBundleIdentifiersUsesOnlyPrimaryBundleIdentifier() {
        let definition = AppIntegrationDefinition(
            integration: .antigravity,
            bundleIdentifier: "com.example.primary",
            foregroundBundleIdentifiers: ["com.example.primary", "com.example.alias"],
            launchBundleIdentifiers: nil,
            title: "Example",
            detailKey: "application_integration.antigravity.detail"
        )
        #expect(definition.launchBundleIdentifiers == ["com.example.primary"])
    }

    @Test func composerFocusProfileNormalizesEvidenceStringsOnInit() {
        let profile = ComposerFocusProfile(
            verifiedExactRawLabels: ["Message Input"],
            verifiedExactIdentifiers: ["Prompt-Textarea"],
            verifiedNormalizedLabels: ["Write your draft…"],
            verifiedTextAreaLabels: ["Prompt."],
            verifiedTextAreaLabelPrefixes: ["Describe a task…"],
            exactComposerIdentifier: "Chat_Input_Field",
            specificHints: ["Ask Anything"]
        )
        #expect(profile.verifiedExactRawLabels == ["message input"])
        #expect(profile.verifiedExactIdentifiers == ["prompt-textarea"])
        #expect(profile.verifiedNormalizedLabels == ["write your draft"])
        #expect(profile.verifiedTextAreaLabels == ["prompt"])
        #expect(profile.verifiedTextAreaLabelPrefixes == ["describe a task"])
        #expect(profile.exactComposerIdentifier == "Chat_Input_Field")
        #expect(profile.specificHints == ["ask anything"])
    }
}
