import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

struct OpenURLTestFeedback: Equatable {
    let button: RemoteButton
    let trigger: ButtonTrigger
    let urlString: String
    let succeeded: Bool
}

struct CommonPhrasesActionRow: View {
    struct LayoutGroups: Equatable {
        let showsOpenWithEdit: Bool
        let showsDirectSnippet: Bool
    }

    static func layoutGroups(for actions: [ButtonAction]) -> LayoutGroups {
        LayoutGroups(
            showsOpenWithEdit: actions.contains(.openCommonPhrases),
            showsDirectSnippet: actions.contains(.textSnippet)
        )
    }

    @EnvironmentObject private var localization: LocalizationStore
    let actions: [ButtonAction]
    let selectedAction: ButtonAction
    let onSelect: (ButtonAction) -> Void
    let onEditCommonPhrases: () -> Void

    var body: some View {
        let groups = Self.layoutGroups(for: actions)
        HStack(spacing: 12) {
            if groups.showsOpenWithEdit {
                HStack(spacing: 6) {
                    actionButton(
                        .openCommonPhrases,
                        accessibilityIdentifier: "button-mapping.action.open-common-phrases"
                    )
                    Button(action: onEditCommonPhrases) {
                        HStack(spacing: 5) {
                            Image(systemName: "pencil")
                                .font(.system(size: 12, weight: .medium))
                            Text(localization.text("common_phrases.adjust"))
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .fixedSize()
                        .modifier(MappingActionTileSurface(isSelected: false))
                    }
                    .buttonStyle(.plain)
                    .help(localization.text("common_phrases.adjust"))
                    .accessibilityLabel(localization.text("common_phrases.adjust"))
                    .accessibilityIdentifier("common-phrases-adjust")
                }
                .frame(maxWidth: .infinity)
            }

            if groups.showsOpenWithEdit && groups.showsDirectSnippet {
                Divider()
                    .frame(height: 20)
            }

            if groups.showsDirectSnippet {
                actionButton(
                    .textSnippet,
                    accessibilityIdentifier: "button-mapping.action.text-snippet"
                )
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func actionButton(_ action: ButtonAction, accessibilityIdentifier: String) -> some View {
        let isSelected = selectedAction == action
        return Button {
            onSelect(action)
        } label: {
            MappingActionLabel(
                title: action.displayName(using: localization),
                shortcutLabel: action.shortcutDisplayLabel,
                isSelected: isSelected,
                systemImage: isSelected ? "checkmark.circle.fill" : "circle"
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

private struct MappingActionLabel: View {
    let title: String
    var shortcutLabel: String? = nil
    let isSelected: Bool
    let systemImage: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            Text(title).lineLimit(2).truncationMode(.tail)
            Spacer(minLength: 4)
            if let shortcutLabel {
                Text(shortcutLabel)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                    )
                    .fixedSize()
            }
        }
        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .modifier(MappingActionTileSurface(isSelected: isSelected))
    }
}

private struct MappingActionTileSurface: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        content
            .background(isSelected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045), in: shape)
            .overlay {
                shape.stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.secondary.opacity(0.16))
            }
            .contentShape(shape)
    }
}

/// URL editor for `openURL`. Owns its shortcut-name draft locally so the draft
/// cannot leak between remotes, app scopes, buttons, or triggers.
private struct InlineURLEditor: View {
    @EnvironmentObject private var localization: LocalizationStore

    let button: RemoteButton
    let trigger: ButtonTrigger
    let configured: ConfiguredButtonAction
    @Binding var openURLTestFeedback: OpenURLTestFeedback?
    let setURLString: (String?) -> Void

    @State private var shortcutNameDraft: String

    init(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction,
        openURLTestFeedback: Binding<OpenURLTestFeedback?>,
        setURLString: @escaping (String?) -> Void
    ) {
        self.button = button
        self.trigger = trigger
        self.configured = configured
        self._openURLTestFeedback = openURLTestFeedback
        self.setURLString = setURLString
        _shortcutNameDraft = State(
            initialValue: CustomActionURLPolicy.shortcutName(from: configured.urlString) ?? ""
        )
    }

    var body: some View {
        let rawInput = configured.urlString ?? ""
        let trimmed = CustomActionURLPolicy.normalizedInput(rawInput)
        let validatedURL = CustomActionURLPolicy.validatedURL(from: rawInput)
        let generatedURL = CustomActionURLPolicy.shortcutsRunURL(name: shortcutNameDraft)

        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text("open_url.input_title"))
                .font(.system(size: 14, weight: .semibold))

            TextField(
                localization.text("open_url.placeholder"),
                text: Binding(
                    get: { configured.urlString ?? "" },
                    set: { setURLString($0) }
                )
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 13))
            .accessibilityIdentifier("button-mapping.open-url-field")

            if trimmed != nil && validatedURL == nil {
                Label(localization.text("open_url.invalid_hint"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if openURLTestFeedback?.button == button,
                      openURLTestFeedback?.trigger == trigger,
                      openURLTestFeedback?.urlString == rawInput,
                      openURLTestFeedback?.succeeded == false {
                Label(localization.text("open_url.test_failed"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(localization.text("open_url.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                TextField(localization.text("open_url.shortcuts_name_placeholder"), text: $shortcutNameDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .accessibilityIdentifier("button-mapping.shortcuts-name-field")
                    .onSubmit { apply(generatedURL) }

                Button(localization.text("open_url.shortcuts_generate")) {
                    apply(generatedURL)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(generatedURL == nil)
            }

            HStack(spacing: 8) {
                Spacer()

                Button(localization.text("common.action.clear")) {
                    openURLTestFeedback = nil
                    shortcutNameDraft = ""
                    setURLString(nil)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(trimmed == nil)

                Button(localization.text("open_url.test")) {
                    let succeeded = KeyboardInjector.send(.openURL, urlString: configured.urlString)
                    openURLTestFeedback = OpenURLTestFeedback(
                        button: button,
                        trigger: trigger,
                        urlString: rawInput,
                        succeeded: succeeded
                    )
                }
                .compatibilityButtonStyle(.prominent)
                .disabled(validatedURL == nil)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
        .onChange(of: configured.urlString) { _, newValue in
            let decoded = CustomActionURLPolicy.shortcutName(from: newValue) ?? ""
            if decoded != shortcutNameDraft { shortcutNameDraft = decoded }
        }
    }

    private func apply(_ url: URL?) {
        guard let url else { return }
        openURLTestFeedback = nil
        setURLString(url.absoluteString)
    }
}

extension SettingsView {
    func mappingTriggerEditor(
        _ button: RemoteButton,
        trigger: ButtonTrigger
    ) -> some View {
        let configured = mappingConfiguration(for: button, trigger: trigger)
        let singleClickAction = mappingConfiguration(for: button, trigger: .singleClick).action
        let isDirectPassthroughActive = singleClickAction.ownsHoldEdges
        let installedBundleIdentifiers = installedPresetBundleIdentifiers
        let visibleFilters = MappingActionFilter.visibleCases(for: button, trigger: trigger)
        let activeFilter = visibleFilters.contains(mappingActionFilter) ? mappingActionFilter : (visibleFilters.first ?? .basicKeys)
        let actions = ButtonAction.pickerActions(
            installedBundleIdentifiers: installedBundleIdentifiers,
            current: configured.action,
            button: button,
            trigger: trigger
        ).filter { $0 != .disabled && $0 != .repeatSingleClick }
        return VStack(alignment: .leading, spacing: 16) {
            if trigger != .singleClick && isDirectPassthroughActive {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.blue)
                        .font(.system(size: 16))
                    Text(singleClickAction == .holdToTalk
                        ? localization.text("button_mapping.hold_to_talk.active_note")
                        : button.directPassthroughActiveNote(using: localization))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            } else {
                if trigger == .longPress {
                    let isHoldRepeatSelected = configured.action == .repeatSingleClick
                    Button {
                        setMappingAction(.repeatSingleClick, for: button, trigger: .longPress)
                        shortcutCaptureTarget = nil
                        applicationShortcutCaptureProfileID = nil
                    } label: {
                        Label(localization.text("action.repeat_single_click"), systemImage:
                            isHoldRepeatSelected ? "checkmark.circle.fill" : "circle")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("button-mapping.hold-repeat")
                    .accessibilityAddTraits(isHoldRepeatSelected ? .isSelected : [])
                    Text(localization.text("button_mapping.hold_repeat.help"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                mappingActionFilterControl(filters: visibleFilters, activeFilter: activeFilter)

                let currentCategory = activeFilter.category
                let groupedActions = actions.filter { $0.category == currentCategory }
                if !groupedActions.isEmpty {
                    mappingActionGroup(
                        button: button,
                        category: currentCategory,
                        actions: groupedActions,
                        selectedAction: configured.action,
                        installedBundleIdentifiers: installedBundleIdentifiers,
                        onSelect: { action in
                            applicationShortcutCaptureProfileID = nil
                            if action.usesShortcutConfiguration {
                                shortcutCaptureAction = action
                                shortcutCaptureTarget = ShortcutEditingTarget(button: button, trigger: trigger)
                            } else {
                                setMappingAction(action, for: button, trigger: trigger)
                                shortcutCaptureTarget = nil
                            }
                        }
                    )

                    if currentCategory == .applications, configured.action == .openCustomApplication {
                        customApplicationEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }

                    if currentCategory == .commonPhrases, configured.action == .textSnippet {
                        inlineTextSnippetEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }

                    if currentCategory == .custom, configured.action.usesShortcutConfiguration {
                        inlineShortcutEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }

                    if currentCategory == .custom, configured.action == .openURL {
                        inlineURLEditor(
                            button: button,
                            trigger: trigger,
                            configured: configured
                        )
                    }
                }

                if trigger == .doubleClick && configured.action != .disabled {
                    Text(localization.text("button_mapping.double_click.effect"))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                } else if trigger == .longPress && configured.action != .disabled && configured.action != .repeatSingleClick {
                    Text(localization.text("button_mapping.long_press.effect"))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                } else if trigger == .singleClick {
                    Text(localization.text("button_mapping.single_click.help"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { shortcutCaptureTarget == ShortcutEditingTarget(button: button, trigger: trigger) },
            set: { if !$0 { shortcutCaptureTarget = nil } }
        )) {
            let action = shortcutCaptureAction
            KeyboardShortcutEditor(
                shortcut: configured.action == action ? configured.shortcut : nil,
                purpose: action == .toggleTemporaryVoiceShortcut ? .voice : .mapping,
                baseVoiceMode: action == .toggleTemporaryVoiceShortcut ? settings.voiceKeyMode : nil,
                onSelect: { shortcut in
                    setMappingShortcut(shortcut, action: action, for: button, trigger: trigger)
                    shortcutCaptureTarget = nil
                }, onCancel: { shortcutCaptureTarget = nil }
            )
        }
    }

    private func mappingActionFilterControl(filters: [MappingActionFilter], activeFilter: MappingActionFilter) -> some View {
        HStack(spacing: 8) {
            ForEach(filters) { filter in
                let isSelected = activeFilter == filter
                Button {
                    guard mappingActionFilter != filter else { return }
                    mappingActionFilter = filter
                } label: {
                    Text(localization.text(filter.localizationKey))
                        .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                        .lineLimit(1)
                        .foregroundStyle(
                            isSelected
                                ? Color(nsColor: .alternateSelectedControlTextColor)
                                : Color.secondary
                        )
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            isSelected ? Color.accentColor : Color.clear,
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .stroke(
                                    isSelected ? Color.clear : Color.secondary.opacity(0.22),
                                    lineWidth: 1
                                )
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder
    private func mappingActionGroup(
        button: RemoteButton,
        category: ButtonActionCategory,
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text(category.localizationKey))
                .font(.system(size: 14, weight: .semibold))

            if category == .commonPhrases {
                CommonPhrasesActionRow(
                    actions: actions,
                    selectedAction: selectedAction,
                    onSelect: onSelect,
                    onEditCommonPhrases: { selectSection(.commonPhrases) }
                )
            } else {
                mappingActionGrid(
                    button: button,
                    category: category,
                    actions: actions,
                    selectedAction: selectedAction,
                    installedBundleIdentifiers: installedBundleIdentifiers,
                    onSelect: onSelect
                )
            }

            if category == .directPassthrough {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                        .font(.system(size: 16))
                    Text(button.directPassthroughHelpText(using: localization))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func mappingActionGrid(
        button: RemoteButton,
        category: ButtonActionCategory,
        actions: [ButtonAction],
        selectedAction: ButtonAction,
        installedBundleIdentifiers: Set<String>,
        onSelect: @escaping (ButtonAction) -> Void
    ) -> some View {
        let columns = category == .directPassthrough
            ? [GridItem(.flexible(), spacing: 8)]
            : [GridItem(.adaptive(minimum: 164), spacing: 8)]
        return VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(
                columns: columns,
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(actions) { action in
                    let unavailableApplication = action.presetApplication.map {
                        !$0.isInstalled(in: installedBundleIdentifiers)
                    } ?? false
                    let shortcutLabel = action == .directPassthrough
                        ? (button.directPassthroughBadgeLabel(using: localization) ?? action.shortcutDisplayLabel)
                        : action.shortcutDisplayLabel
                    Button {
                        onSelect(action)
                    } label: {
                        MappingActionLabel(
                            title: action.displayName(using: localization) +
                                (unavailableApplication
                                    ? localization.text("common.suffix.not_installed")
                                    : ""),
                            shortcutLabel: shortcutLabel,
                            isSelected: selectedAction == action,
                            systemImage: selectedAction == action ? "checkmark.circle.fill" : "circle"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selectedAction == action ? .isSelected : [])
                    .disabled(unavailableApplication)
                }
            }
        }
    }

    @ViewBuilder
    private func inlineShortcutEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        let target = ShortcutEditingTarget(button: button, trigger: trigger)
        HStack(spacing: 10) {
            Text(configured.shortcut?.detailedDisplayName(using: localization, showsModifierSymbols: true)
                 ?? localization.text("shortcut.editor.not_recorded"))
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(localization.text("shortcut.keyboard.choose")) {
                applicationShortcutCaptureProfileID = nil
                shortcutCaptureAction = configured.action
                shortcutCaptureTarget = target
            }
            .compatibilityButtonStyle(.standard)
            Button(localization.text("common.action.clear")) {
                setMappingShortcut(nil, for: button, trigger: trigger)
            }
            .compatibilityButtonStyle(.standard)
            .disabled(configured.shortcut == nil)
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))

    }

    @ViewBuilder
    private func inlineTextSnippetEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        let rawInput = configured.phraseText ?? ""
        let isOverLimit = rawInput.count > DirectPhrasePolicy.maximumLength
        let isValid = DirectPhrasePolicy.validatedText(from: rawInput) != nil
        let countKey = rawInput.count == 1 ? "common_phrases.character_count_single" : "common_phrases.character_count"
        let countText = String(format: localization.text(countKey), locale: localization.locale,
                               rawInput.count, DirectPhrasePolicy.maximumLength)
        let boundaryState = CommonPhrase.boundaryWhitespaceState(for: rawInput)
        let libraryEntries = model.commonPhraseStore.archive.entries

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(localization.text("text_snippet.input_title"))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                if !libraryEntries.isEmpty {
                    Menu(localization.text("text_snippet.fill_from_library")) {
                        ForEach(libraryEntries) { phrase in
                            Button(phrase.label) {
                                setMappingPhraseText(phrase.insertionText, for: button, trigger: trigger)
                            }
                        }
                    }
                    .fixedSize()
                }
            }

            TextEditor(
                text: Binding(
                    get: { configured.phraseText ?? "" },
                    set: { setMappingPhraseText($0, for: button, trigger: trigger) }
                )
            )
            .scrollContentBackground(.hidden)
            .font(.system(size: 13))
            .frame(height: 84)
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))
            .accessibilityLabel(localization.text("text_snippet.input_title"))
            .accessibilityIdentifier("button-mapping.text-snippet-field")

            HStack(alignment: .center, spacing: 8) {
                Text(countText)
                    .font(.system(size: 12))
                    .foregroundStyle(isOverLimit ? Color.red : Color.secondary)

                switch boundaryState {
                case .trailingOnly:
                    Label(localization.text("common_phrases.trailing_invisible_hint"), systemImage: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                case .leadingOnly:
                    Label(localization.text("common_phrases.leading_invisible_hint"), systemImage: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                case .both:
                    Label(localization.text("common_phrases.both_invisible_hint"), systemImage: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                case .none:
                    EmptyView()
                }

                Spacer(minLength: 8)

                Button(localization.text("common.action.clear")) {
                    setMappingPhraseText(nil, for: button, trigger: trigger)
                }
                .compatibilityButtonStyle(.standard)
                .disabled(rawInput.isEmpty)
            }

            if isOverLimit {
                Label(localization.text("text_snippet.too_long_hint"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !isValid {
                Label(localization.text("text_snippet.empty_hint"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(localization.text("text_snippet.help"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func inlineURLEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        InlineURLEditor(
            button: button,
            trigger: trigger,
            configured: configured,
            openURLTestFeedback: $openURLTestFeedback,
            setURLString: { setMappingURLString($0, for: button, trigger: trigger) }
        )
        .id(
            "\(settings.selectedRemoteProfileID?.uuidString ?? "none")|" +
            "\(editingApplicationBundleID ?? "none")|" +
            "\(button.rawValue)|\(trigger.rawValue)"
        )
    }

    @ViewBuilder
    private func customApplicationEditor(
        button: RemoteButton,
        trigger: ButtonTrigger,
        configured: ConfiguredButtonAction
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {

            Text(localization.text("custom_application.target"))
                .font(.system(size: 14, weight: .semibold))

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), spacing: 8)],
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(settings.customApplicationProfiles) { profile in
                    profileSelectionButton(
                        profile,
                        selected: configured.applicationProfileID == profile.id
                    ) {
                        setMappingApplicationProfileID(profile.id, for: button, trigger: trigger)
                    }
                }

                Button {
                    chooseCustomApplication(for: button, trigger: trigger)
                } label: {
                    Label(localization.text("custom_application.add"), systemImage: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .compatibilityButtonStyle(.standard)
            }

            if let profile = settings.customApplicationProfile(id: configured.applicationProfileID) {
                Divider()

                Text(localization.text("custom_application.focus_strategy"))
                    .font(.system(size: 14, weight: .semibold))

                HStack(spacing: 8) {
                    ForEach(CustomApplicationFocusStrategy.allCases) { strategy in
                        Button {
                            var updated = profile
                            updated.focusStrategy = strategy
                            settings.updateCustomApplicationProfile(updated)
                            applicationShortcutCaptureProfileID = nil
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: profile.focusStrategy == strategy ? "checkmark.circle.fill" : "circle")
                                Text(strategy.displayName(using: localization))
                                    .lineLimit(1)
                            }
                            .font(.system(size: 13, weight: profile.focusStrategy == strategy ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(profile.focusStrategy == strategy ? Color.accentColor : Color.primary)
                        .background(
                            profile.focusStrategy == strategy
                                ? Color.accentColor.opacity(0.12)
                                : Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(
                                    profile.focusStrategy == strategy
                                        ? Color.accentColor.opacity(0.5)
                                        : Color.secondary.opacity(0.16)
                                )
                        }
                    }
                }

                if profile.focusStrategy == .keyboardShortcut {
                    inlineApplicationShortcutEditor(profile)
                }

                if profile.focusStrategy == .recordedAccessibility {
                    accessibilityLearningEditor(profile)
                }

                HStack {
                    Spacer()
                    Button(localization.text("custom_application.test")) {
                        _ = KeyboardInjector.send(
                            .openCustomApplication,
                            applicationProfile: profile
                        )
                    }
                    .compatibilityButtonStyle(.prominent)
                }
            } else {
                Text(localization.text("custom_application.not_configured"))
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func profileSelectionButton(
        _ profile: CustomApplicationProfile,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: selected ? "checkmark.circle.fill" : "app")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(profile.displayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .background(
                selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(selected ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.16))
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func inlineApplicationShortcutEditor(_ profile: CustomApplicationProfile) -> some View {
        let contextID = "application-\(profile.id.uuidString)"
        VStack(alignment: .leading, spacing: 10) {
            Text(localization.text("custom_application.shortcut.editor_instructions"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            if applicationShortcutCaptureProfileID == profile.id {
                HStack(spacing: 10) {
                    Label(localization.text("shortcut.editor.recording_prompt"), systemImage: "keyboard.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 10)

                    Button(localization.text("common.action.cancel")) {
                        applicationShortcutCaptureProfileID = nil
                    }
                    .compatibilityButtonStyle(.standard)
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))

                ShortcutCaptureView(
                    onCapture: { shortcut in
                        guard var updated = settings.customApplicationProfile(id: profile.id) else { return }
                        updated.focusShortcut = shortcut
                        settings.updateCustomApplicationProfile(updated)
                        AppLogger.shared.write("SHORTCUT CAPTURE completed target=application_focus")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .succeeded
                        )
                        applicationShortcutCaptureProfileID = nil
                    },
                    onFailure: { failure in
                        AppLogger.shared.write("SHORTCUT CAPTURE failed reason=\(failure)")
                        shortcutCaptureFeedback = ShortcutCaptureFeedback(
                            contextID: contextID,
                            result: .failed(failure)
                        )
                        applicationShortcutCaptureProfileID = nil
                        if failure == .accessibilityPermissionRequired {
                            _ = KeyboardInjector.requestAccessibilityAccess()
                        }
                    }
                )
                .frame(height: 1)
            } else {
                HStack(spacing: 10) {
                    Label {
                        Text(
                            profile.focusShortcut?.displayName(using: localization) ??
                                localization.text("shortcut.editor.not_recorded")
                        )
                    } icon: {
                        Image(systemName: profile.focusShortcut == nil ? "keyboard" : "keyboard.badge.checkmark")
                            .foregroundStyle(profile.focusShortcut == nil ? Color.secondary : Color.green)
                    }
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(profile.focusShortcut == nil ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                    .padding(.horizontal, 12)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))

                    Button(localization.text(profile.focusShortcut == nil ? "shortcut.action.record" : "shortcut.action.record_again")) {
                        shortcutCaptureTarget = nil
                        shortcutCaptureFeedback = nil
                        applicationShortcutCaptureProfileID = profile.id
                    }
                    .compatibilityButtonStyle(.prominent)

                    Button(localization.text("common.action.clear")) {
                        var updated = profile
                        updated.focusShortcut = nil
                        settings.updateCustomApplicationProfile(updated)
                        shortcutCaptureFeedback = nil
                    }
                    .compatibilityButtonStyle(.standard)
                    .disabled(profile.focusShortcut == nil)
                }

                shortcutCaptureFeedbackView(contextID: contextID)
            }
        }
    }
}
