import AppKit
import Combine
import CoreBluetooth
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    /// Bundle identifier of the application whose per-app overrides are being edited on the
    /// selected remote, or `nil` when editing the selected remote's default mapping.
    var editingApplicationBundleID: String? {
        guard let bundleID = mappingApplicationBundleID,
              settings.applicationButtonProfiles[bundleID] != nil
        else { return nil }
        return bundleID
    }

    func mappingConfiguration(for button: RemoteButton, trigger: ButtonTrigger) -> ConfiguredButtonAction {
        if let bundleID = editingApplicationBundleID {
            return settings.applicationScopedAction(bundleID: bundleID, button: button, trigger: trigger)
        }
        return settings.configuredBaseAction(for: button, trigger: trigger)
    }

    private func saveMappingBinding(_ configured: ConfiguredButtonAction, button: RemoteButton, trigger: ButtonTrigger) {
        if let bundleID = editingApplicationBundleID {
            settings.setApplicationScopedAction(configured, bundleID: bundleID, button: button, trigger: trigger)
            return
        }
        settings.setBaseBinding(configured, for: button, trigger: trigger, profileID: settings.selectedRemoteProfileID)
    }

    func setMappingAction(_ action: ButtonAction, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.action = action
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    func setMappingShortcut(
        _ shortcut: CustomKeyboardShortcut?,
        action: ButtonAction = .customShortcut,
        for button: RemoteButton, trigger: ButtonTrigger
    ) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.shortcut = shortcut
        if shortcut != nil { configured.action = action }
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    func setMappingApplicationProfileID(_ id: UUID?, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.applicationProfileID = id
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    func setMappingURLString(_ urlString: String?, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.urlString = CustomActionURLPolicy.normalizedInput(urlString)
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    func setMappingPhraseText(_ phraseText: String?, for button: RemoteButton, trigger: ButtonTrigger) {
        var configured = mappingConfiguration(for: button, trigger: trigger)
        configured.phraseText = DirectPhrasePolicy.normalizedInput(phraseText)
        saveMappingBinding(configured, button: button, trigger: trigger)
    }

    private var isSelectedChromecastBluetoothLogRecovery: Bool {
        guard let profile = settings.selectedRemoteProfile else { return false }
        return RemoteCatalog.descriptor(for: profile.model).supportsBluetoothLogKeyRecovery &&
            settings.hidInputMode(for: settings.selectedRemoteProfileID) == .bluetoothLogRecovery
    }

    private var mappingPageHeader: some View {
        let model = settings.selectedRemoteProfile?.model
        let descriptor = model.map(RemoteCatalog.descriptor(for:))
        let subtitleKey: String? = if isSelectedChromecastBluetoothLogRecovery {
            "button_mapping.google.btle_log_subtitle"
        } else {
            descriptor?.mappingPageSubtitleKey
        }
        return VStack(alignment: .leading, spacing: 6) {
            PageHeader(
                title: localization.text("button_mapping.page.title"),
                linkTitle: localization.text("button_mapping.faq_link"),
                linkDestination: AppLinks.buttonMappingFAQ(for: localization.locale),
                linkAccessibilityIdentifier: "button-mapping.faq-link"
            )
            .fixedSize(horizontal: true, vertical: false)
            if let subtitleKey {
                Text(localization.text(subtitleKey))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var mappingPage: some View {
        hardwareMappingPage {
            if let headerNoteKey = settings.selectedRemoteProfile.flatMap({
                RemoteCatalog.descriptor(for: $0.model).mappingCanvasHeaderNoteKey
            }) {
                Text(localization.text(headerNoteKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            RemoteMappingCanvas(
                selectedButton: $selectedRemoteButton,
                remoteInput: model.remoteInput,
                voiceActive: model.isStreaming,
                actionSummary: { button, trigger in mappingActionSummary(for: button, trigger: trigger) },
                actionHelpSummary: { button, trigger in mappingActionSummary(for: button, trigger: trigger, detailed: true) },
                onEdit: { button, trigger in
                    selectedRemoteButton = button
                    let current = mappingConfiguration(for: button, trigger: trigger).action
                    let validFilters = MappingActionFilter.visibleCases(for: button, trigger: trigger)
                    let targetFilter = MappingActionFilter(category: current.category)
                    mappingActionFilter = (current == .disabled || current == .repeatSingleClick)
                        ? (validFilters.contains(.directPassthrough) && current == .directPassthrough ? .directPassthrough : .basicKeys)
                        : (validFilters.contains(targetFilter) ? targetFilter : .basicKeys)
                    mappingEditingTarget = ShortcutEditingTarget(
                        button: button,
                        trigger: trigger
                    )
                },
                onVoiceSettings: { selectSection(.integration) },
                remoteModel: settings.selectedRemoteProfile?.model ?? .unknown,
                isOverridden: { button, trigger in
                    guard let bundleID = editingApplicationBundleID else { return false }
                    return settings.isApplicationOverride(bundleID: bundleID, button: button, trigger: trigger)
                }
            )
        }
    }


    private func hardwareMappingPage<HardwareCanvas: View>(
        @ViewBuilder hardwareCanvas: @escaping () -> HardwareCanvas
    ) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                mappingPageHeader
                mappingDevicePicker
                    .layoutPriority(1)
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            ScrollViewReader { proxy in
                Group {
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            Color.clear
                                .frame(height: 0)
                                .id("mapping-page-top")
                            persistenceFailureBanner

                            mappingApplicationScopeBar

                            hardwareCanvas()

                            if let target = mappingEditingTarget {
                                mappingEditorPanel(target)
                                    .id("mapping-action-editor")
                            }

                            if editingApplicationBundleID == nil {
                                mappingResetAllDefaultsSection
                            }
                            Color.clear.frame(height: 1).id("mapping-page-bottom")
                        }
                        .padding(22)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .id(settings.selectedRemoteProfileID)
                    .compatibilityScrollEdgeEffect()
                }
                .onChange(of: settings.selectedRemoteProfileID) { _, _ in
                    // 编辑器与适用应用作用域都属于上一只遥控器；切换设备后重回默认作用域。
                    mappingApplicationBundleID = nil
                    mappingEditingTarget = nil
                    shortcutCaptureTarget = nil
                    applicationShortcutCaptureProfileID = nil
                    shortcutCaptureFeedback = nil
                    mappingActionFilter = .basicKeys
                    DispatchQueue.main.async {
                        proxy.scrollTo("mapping-page-top", anchor: .top)
                    }
                }
                .onAppear {
                    guard mappingEditingTarget != nil else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo("mapping-action-editor", anchor: .top)
                    }
                }
                .onChange(of: mappingEditingTarget?.id) { _, targetID in
                    guard targetID != nil else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo("mapping-action-editor", anchor: .top)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var persistenceFailureBanner: some View {
        if let summary = PersistenceFailureNotice.visibleSummary(
            for: settings.persistenceFailedSettingKeys,
            dismissed: settings.persistenceFailureNoticeDismissed,
            localize: localization.text
        ) {
            settingsNoticeBanner(
                titleKey: PersistenceFailureNotice.titleKey,
                summary: summary,
                detailKeys: [PersistenceFailureNotice.detailKey],
                onDismiss: { settings.dismissPersistenceFailureNotice() }
            )
        }
    }

    private func settingsNoticeBanner(
        titleKey: String,
        summary: String,
        detailKeys: [String],
        onDismiss: @escaping () -> Void
    ) -> some View {
        GlassPanel {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 5) {
                    Text(localization.text(titleKey))
                        .font(.system(size: 12, weight: .semibold))
                    Text(summary)
                        .font(.system(size: 12))
                    ForEach(detailKeys, id: \.self) { detailKey in
                        Text(localization.text(detailKey))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(localization.text("notice.accessibility.dismiss"))
                .accessibilityIdentifier("settings.notice.dismiss")
            }
        }
    }

    private func mappingEditorPanel(_ target: ShortcutEditingTarget) -> some View {
        GlassPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(target.button.displayName(using: localization))
                        .font(.system(size: 18, weight: .semibold))
                    Text(target.trigger.displayName(using: localization))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    Spacer()
                    if target.trigger != .doubleClick || editingApplicationBundleID != nil {
                        Button {
                            restoreDefaultAction(for: target.button, trigger: target.trigger)
                        } label: {
                            Text(localization.text("button_mapping.action.restore_default"))
                        }
                        .compatibilityButtonStyle(.standard)
                        .help(localization.text("button_mapping.action.restore_default_help"))
                    }

                    Button {
                        saveMappingBinding(.disabled, button: target.button, trigger: target.trigger)
                        shortcutCaptureTarget = nil
                        applicationShortcutCaptureProfileID = nil
                    } label: {
                        Label(localization.text("button_mapping.action.clear"), systemImage:
                            mappingConfiguration(for: target.button, trigger: target.trigger).action == .disabled
                                ? "checkmark.circle.fill" : "circle")
                    }
                    .compatibilityButtonStyle(.standard)
                    .help(localization.text("button_mapping.action.not_set_help"))
                    Button(localization.text("button_mapping.editor.confirm")) {
                        mappingEditingTarget = nil
                        shortcutCaptureTarget = nil
                        applicationShortcutCaptureProfileID = nil
                    }
                    .compatibilityButtonStyle(.standard)
                }

                if mappingConfiguration(for: target.button, trigger: target.trigger).action == .disabled {
                    Text(localization.text("button_mapping.action.not_set_help"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                mappingTriggerEditor(target.button, trigger: target.trigger)
            }
        }
    }

    private func restoreDefaultAction(for button: RemoteButton, trigger: ButtonTrigger) {
        let defaultAction: ConfiguredButtonAction
        if let bundleID = editingApplicationBundleID {
            settings.clearApplicationOverride(bundleID: bundleID, button: button, trigger: trigger)
            defaultAction = settings.applicationInheritedAction(
                bundleID: bundleID,
                button: button,
                trigger: trigger
            )
        } else {
            defaultAction = settings.defaultAction(for: button, trigger: trigger)
            saveMappingBinding(defaultAction, button: button, trigger: trigger)
        }
        shortcutCaptureTarget = nil
        applicationShortcutCaptureProfileID = nil
        mappingActionFilter = (defaultAction.action == .disabled || defaultAction.action == .repeatSingleClick)
            ? .basicKeys
            : MappingActionFilter(category: defaultAction.action.category)
    }

    var voiceTriggerStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            let original = settings.voiceKeyMode
            let effective = settings.isTestingVoiceTrigger ? original : settings.effectiveVoiceKeyMode
            if effective != original {
                Label(
                    LocalizedMessage("settings.integration.temporary_voice_shortcut", arguments: [
                        effective.displayName(using: localization),
                    ]).text(using: localization),
                    systemImage: "arrow.left.arrow.right"
                )
            }
            Label(original.displayName(using: localization), systemImage: "keyboard")
            Label(localization.text(settings.voiceFnTapModeEnabled
                ? "settings.integration.tap_enabled" : "settings.integration.tap_disabled"),
                systemImage: "hand.tap")
        }
    }

    private var mappingResetAllDefaultsSection: some View {
        GlassPanel {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(localization.text("button_mapping.restore_all.title"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(localization.text("button_mapping.restore_all.hint"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Button(role: .destructive) {
                    isShowingRestoreAllDefaultsAlert = true
                } label: {
                    Label(
                        localization.text("button_mapping.action.restore_all_defaults"),
                        systemImage: "arrow.counterclockwise"
                    )
                    .foregroundStyle(.red)
                }
                .compatibilityButtonStyle(.standard)
            }
        }
        .alert(
            localization.text("button_mapping.restore_all.confirm_title"),
            isPresented: $isShowingRestoreAllDefaultsAlert
        ) {
            Button(
                localization.text("button_mapping.restore_all.confirm_action"),
                role: .destructive
            ) {
                settings.resetBindings()
                selectedRemoteButton = .ok
                mappingEditingTarget = nil
                shortcutCaptureTarget = nil
                applicationShortcutCaptureProfileID = nil
                shortcutCaptureFeedback = nil
                mappingActionFilter = .basicKeys
            }
            Button(localization.text("common.action.cancel"), role: .cancel) {}
        } message: {
            Text(localization.text("button_mapping.restore_all.confirm_message"))
        }
    }

    private var mappingDevicePicker: some View {
        let profiles = RemoteDeviceNamePolicy.sortedForCards(
            settings.remoteDeviceProfiles,
            modelName: remoteBaseModelName,
            systemName: { model.systemDeviceName(for: $0) }
        )
        return Picker(localization.text("remote.device.selector"), selection: Binding<UUID?>(
            get: { settings.selectedRemoteProfileID },
            set: { if let id = $0 { model.selectRemoteProfile(id) } }
        )) {
            if profiles.isEmpty || settings.selectedRemoteProfileID == nil {
                Text(localization.text("remote.device.select_placeholder")).tag(Optional<UUID>.none)
            }
            ForEach(profiles) { profile in
                Text(remoteModelName(profile)).tag(Optional(profile.id))
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: 340)
        .disabled(profiles.isEmpty)
    }
}
