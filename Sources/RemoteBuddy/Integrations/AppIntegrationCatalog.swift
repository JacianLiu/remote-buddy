import Foundation

/// Declarative description of how a composer is recognized and reached inside an integrated app.
/// The evidence mirrors the accessibility strings that used to be hardcoded in
/// `KeyboardInjector.Accessibility`; that file now only interprets profiles.
/// Per-app fallbacks that are not composer evidence (for example WeChat's coordinate click)
/// are declared here as well, so `KeyboardInjector` keeps no per-app constants.
enum ComposerVerifiedControl: Equatable, Sendable {
    case none
    case workBuddyComposer
}

/// Coordinate-click fallback for apps whose UI is self-drawn and exposes no AX composer candidate.
struct ComposerCoordinateFallback: Sendable {
    let horizontalRatio: Double
    let verticalRatio: Double
    let minimumWindowWidth: Double
    let minimumWindowHeight: Double
    let maximumBottomInset: Double
    let preferredWindowTitles: [String]

    init(
        horizontalRatio: Double,
        verticalRatio: Double,
        minimumWindowWidth: Double,
        minimumWindowHeight: Double,
        maximumBottomInset: Double,
        preferredWindowTitles: [String] = []
    ) {
        self.horizontalRatio = horizontalRatio
        self.verticalRatio = verticalRatio
        self.minimumWindowWidth = minimumWindowWidth
        self.minimumWindowHeight = minimumWindowHeight
        self.maximumBottomInset = maximumBottomInset
        self.preferredWindowTitles = preferredWindowTitles
    }
}

struct ComposerFocusProfile: Sendable {
    /// Comparing against raw field values (lowercased, without trimming), like Antigravity's "Message input".
    let verifiedExactRawLabels: [String]
    /// AX identifier values compared case-insensitively.
    let verifiedExactIdentifiers: [String]
    /// Labels normalized by `AppIntegrationCatalog.normalizedLabel`.
    let verifiedNormalizedLabels: [String]
    /// Labels accepted only on AXTextArea (Claude's "Prompt" tab).
    let verifiedTextAreaLabels: [String]
    /// Prefixes accepted only on AXTextArea (Claude code tab, DeepSeek task field).
    let verifiedTextAreaLabelPrefixes: [String]
    let verifiedControl: ComposerVerifiedControl
    /// Apps whose composer is accepted only through verified evidence.
    let verifiedOnly: Bool
    /// AX identifier that alone identifies the composer (WeChat's chat_input_field).
    let exactComposerIdentifier: String?
    /// Additional free-text hints used for the generic 200-point score.
    let specificHints: [String]
    /// Coordinate click used when the app exposes no AX composer candidate.
    let coordinateFallback: ComposerCoordinateFallback?

    init(
        verifiedExactRawLabels: [String] = [],
        verifiedExactIdentifiers: [String] = [],
        verifiedNormalizedLabels: [String] = [],
        verifiedTextAreaLabels: [String] = [],
        verifiedTextAreaLabelPrefixes: [String] = [],
        verifiedControl: ComposerVerifiedControl = .none,
        verifiedOnly: Bool = false,
        exactComposerIdentifier: String? = nil,
        specificHints: [String] = [],
        coordinateFallback: ComposerCoordinateFallback? = nil
    ) {
        self.verifiedExactRawLabels = verifiedExactRawLabels.map { $0.lowercased() }
        self.verifiedExactIdentifiers = verifiedExactIdentifiers.map { $0.lowercased() }
        self.verifiedNormalizedLabels = verifiedNormalizedLabels.map(AppIntegrationCatalog.normalizedLabel)
        self.verifiedTextAreaLabels = verifiedTextAreaLabels.map(AppIntegrationCatalog.normalizedLabel)
        self.verifiedTextAreaLabelPrefixes = verifiedTextAreaLabelPrefixes.map(AppIntegrationCatalog.normalizedLabel)
        self.verifiedControl = verifiedControl
        self.verifiedOnly = verifiedOnly
        self.exactComposerIdentifier = exactComposerIdentifier
        self.specificHints = specificHints.map { $0.lowercased() }
        self.coordinateFallback = coordinateFallback
    }

    static let generic = ComposerFocusProfile()
}

/// Self-contained descriptor for one foreground application integration.
/// Bundle identifiers, UI metadata, launch metadata and composer evidence live here
/// instead of being repeated in `ApplicationIntegration`, `PresetApplication` and
/// `KeyboardInjector`.
struct AppIntegrationDefinition: Sendable {
    let integration: ApplicationIntegration
    let id: String
    let presetApplication: PresetApplication?
    /// Primary bundle identifier used by foreground integration matching.
    let bundleIdentifier: String
    /// All bundle identifiers accepted as the foreground integration target.
    let foregroundBundleIdentifiers: [String]
    /// Bundle identifiers used when launching/installing the corresponding preset app.
    let launchBundleIdentifiers: [String]
    let title: String
    let titleLocalizationKey: String?
    let detailKey: String
    let focusStrategy: ApplicationFocusStrategy?
    let focus: ComposerFocusProfile

    init(
        integration: ApplicationIntegration,
        presetApplication: PresetApplication? = nil,
        bundleIdentifier: String,
        foregroundBundleIdentifiers: [String]? = nil,
        launchBundleIdentifiers: [String]? = nil,
        title: String,
        titleLocalizationKey: String? = nil,
        detailKey: String,
        focusStrategy: ApplicationFocusStrategy? = nil,
        focus: ComposerFocusProfile = .generic
    ) {
        self.integration = integration
        self.id = integration.rawValue
        self.presetApplication = presetApplication
        self.bundleIdentifier = bundleIdentifier
        self.foregroundBundleIdentifiers = foregroundBundleIdentifiers ?? [bundleIdentifier]
        self.launchBundleIdentifiers = launchBundleIdentifiers ?? [bundleIdentifier]
        precondition(!self.foregroundBundleIdentifiers.isEmpty && !self.launchBundleIdentifiers.isEmpty,
                     "App integration '\(id)' needs at least one bundle identifier.")
        self.title = title
        self.titleLocalizationKey = titleLocalizationKey
        self.detailKey = detailKey
        self.focusStrategy = focusStrategy
        self.focus = focus
    }

    func displayName(using localize: (String) -> String) -> String {
        if let titleLocalizationKey { return localize(titleLocalizationKey) }
        return title
    }

    @MainActor
    func displayName(using localization: LocalizationStore) -> String {
        displayName { localization.text($0) }
    }
}

/// Central registry for application integrations. Consumers must read metadata from here.
enum AppIntegrationCatalog {
    static let all: [AppIntegrationDefinition] = [
        WeChatIntegration.definition,
        AntigravityIntegration.definition,
        ChatGptIntegration.definition,
        ClaudeIntegration.definition,
        DeepSeekIntegration.definition,
        WorkBuddyIntegration.definition,
        HermesIntegration.definition
    ]

    private static let byId: [String: AppIntegrationDefinition] = uniqueIndex(all.map { ($0.id, $0) }, label: "id")
    private static let byForegroundBundleIdentifier: [String: AppIntegrationDefinition] = uniqueIndex(
        all.flatMap { definition in definition.foregroundBundleIdentifiers.map { ($0, definition) } },
        label: "bundle identifier"
    )
    private static let byPresetApplication: [PresetApplication: AppIntegrationDefinition] = uniqueIndex(
        all.compactMap { definition in definition.presetApplication.map { ($0, definition) } },
        label: "preset application"
    )

    private static func uniqueIndex<Key: Hashable>(
        _ pairs: [(Key, AppIntegrationDefinition)], label: String
    ) -> [Key: AppIntegrationDefinition] {
        var index: [Key: AppIntegrationDefinition] = [:]
        for (key, definition) in pairs {
            precondition(index[key] == nil, "Duplicate app integration \(label) '\(key)'.")
            index[key] = definition
        }
        return index
    }

    static func definition(for integration: ApplicationIntegration) -> AppIntegrationDefinition {
        guard let definition = byId[integration.rawValue] else {
            preconditionFailure("Missing app integration definition for '\(integration.rawValue)'.")
        }
        return definition
    }

    static func definition(for id: String) -> AppIntegrationDefinition? { byId[id] }

    static func definition(matching bundleIdentifier: String?) -> AppIntegrationDefinition? {
        guard let bundleIdentifier else { return nil }
        return byForegroundBundleIdentifier[bundleIdentifier]
    }

    static func definition(for presetApplication: PresetApplication) -> AppIntegrationDefinition? {
        byPresetApplication[presetApplication]
    }

    static func matching(_ bundleIdentifier: String?) -> ApplicationIntegration? {
        definition(matching: bundleIdentifier)?.integration
    }

    /// Non-English display names first, then alphabetical, with the raw id as a stable tie-breaker.
    static func sortedDefinitions(using localize: (String) -> String) -> [AppIntegrationDefinition] {
        all.sorted { lhs, rhs in
            let lhsName = lhs.displayName(using: localize)
            let rhsName = rhs.displayName(using: localize)
            let lhsEnglish = lhsName.allSatisfy(\.isASCII)
            let rhsEnglish = rhsName.allSatisfy(\.isASCII)
            if lhsEnglish != rhsEnglish { return !lhsEnglish }
            let comparison = lhsName.localizedCaseInsensitiveCompare(rhsName)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    @MainActor
    static func sortedDefinitions(using localization: LocalizationStore) -> [AppIntegrationDefinition] {
        sortedDefinitions(using: { localization.text($0) })
    }

    /// Single implementation of composer label normalization.
    /// `KeyboardInjector.normalizedComposerLabel` forwards here so the two cannot drift.
    static func normalizedLabel(_ value: String) -> String {
        value.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".…")))
    }

    static let commonComposerHints: [String] = [
        "composer", "prompt-editor", "prompt_editor", "chat-input", "chat_input",
        "message-input", "message_input", "message input", "prompt input", "chat input",
        "输入消息", "消息输入", "发送消息"
    ]

    private static let excludedComposerTerms: [String] = [
        "search", "find", "filter", "password", "passcode", "secret", "api key",
        "token", "rename", "title", "terminal", "console", "monaco", "code editor",
        "搜索", "查找", "筛选", "密码", "密钥", "令牌", "重命名", "标题", "终端", "代码编辑器"
    ]

    static func containsHint(_ hints: [String], in text: String) -> Bool {
        let normalized = text.lowercased()
        return hints.contains { normalized.contains($0.lowercased()) }
    }

    static func isExcludedComposerText(_ text: String) -> Bool {
        let normalized = text.lowercased()
        return excludedComposerTerms.contains { normalized.contains($0) }
    }
}
