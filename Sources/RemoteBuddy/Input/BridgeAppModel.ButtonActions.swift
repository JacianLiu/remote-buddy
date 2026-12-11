import AppKit
import AVFoundation
import Combine
import CoreAudio
import CoreBluetooth
import Foundation

extension BridgeAppModel {
    func performExternalConfiguredAction(
        _ configured: ConfiguredButtonAction,
        presetApplicationURL: @escaping (String) -> URL? = KeyboardInjector.defaultPresetApplicationURL,
        presetApplicationOpener: @escaping KeyboardInjector.ApplicationOpener = {
            KeyboardInjector.openApplication(at: $0, application: $1, completion: $2)
        },
        customApplicationURL: @escaping (CustomApplicationProfile) -> URL? = {
            KeyboardInjector.resolveCustomApplicationURL($0)
        },
        customApplicationOpener: @escaping KeyboardInjector.CustomApplicationOpener = {
            KeyboardInjector.openCustomApplication(at: $0, application: $1, completion: $2)
        },
        accessibilityTrusted: @escaping () -> Bool = { KeyboardInjector.isAccessibilityTrusted },
        secureInputEnabled: @escaping () -> Bool = SecureInputMonitor.isEnabled,
        sender: ((
            ConfiguredButtonAction,
            CustomApplicationProfile?,
            @escaping @Sendable (Bool) -> Void
        ) -> Bool)? = nil,
        directPhraseInserter: ((
            String,
            @escaping @MainActor @Sendable (String) -> Void
        ) -> Bool)? = nil
    ) -> Bool {
        let operationID = UUID().uuidString
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let applicationProfile = settings.customApplicationProfile(
            id: configured.applicationProfileID
        )
        let localization = LocalizationStore(settings: settings)
        let actionName = configured.feedbackDisplayName(
            using: localization,
            customApplicationName: applicationProfile?.displayName
        )
        let feedbackStrings = ActionFeedbackStrings(localization: localization)
        let retryHandler: @MainActor @Sendable () -> Void = { [weak self] in
            _ = self?.performExternalConfiguredAction(
                configured,
                presetApplicationURL: presetApplicationURL,
                presetApplicationOpener: presetApplicationOpener,
                customApplicationURL: customApplicationURL,
                customApplicationOpener: customApplicationOpener,
                accessibilityTrusted: accessibilityTrusted,
                secureInputEnabled: secureInputEnabled,
                sender: sender,
                directPhraseInserter: directPhraseInserter
            )
        }
        let canOpenApp = configured.action.presetApplication != nil
            || configured.action == .openCustomApplication
        let failureHandlers: @MainActor @Sendable () -> ActionFeedbackActionHandlers = {
            var handlers = ActionFeedbackActionHandlers(retry: retryHandler)
            if canOpenApp {
                handlers.openApplication = retryHandler
            }
            return handlers
        }
        let isAsyncFocusInput = (configured.action == .focusInput)
        let isAsyncAppLaunch = sender == nil && canOpenApp
        let isAsyncTextSnippet = sender == nil && configured.action == .textSnippet
        let isAsyncFeedback = isAsyncFocusInput || isAsyncAppLaunch || isAsyncTextSnippet
        let feedbackGate = ActionFeedbackCompletionGate()
        let presentsSuccess = !settings.hideAllActionFeedback
            && !settings.hideSuccessActionFeedback
            && configured.showsActionSuccessFeedback
        let presentsFailure = !settings.hideAllActionFeedback
        let record: @MainActor @Sendable (
            ActionFeedbackResult,
            ActionFeedbackActionHandlers?,
            String?
        ) -> Void = {
            [weak self] result, extraHandlers, detailOverride in
            guard let self, feedbackGate.take() else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            let elapsedMs = Int((now >= startedAt ? now - startedAt : 0) / 1_000_000)
            let handlers = extraHandlers ?? ActionFeedbackActionHandlers(retry: retryHandler)
            let displayName: String
            if configured.action == .toggleTemporaryVoiceShortcut, result == .success {
                displayName = LocalizedMessage("voice_shortcut.switched", arguments: [
                    self.settings.effectiveVoiceKeyMode.displayName(using: localization),
                ]).text(using: localization)
            } else {
                displayName = actionName
            }
            let event = ActionFeedbackEvent(
                operationID: operationID,
                actionID: configured.action.rawValue,
                actionName: displayName,
                result: result,
                elapsedMilliseconds: elapsedMs,
                presentsSuccess: presentsSuccess,
                presentsFailure: presentsFailure,
                detailOverride: detailOverride
            )
            self.actionFeedbackCenter.record(event, strings: feedbackStrings, handlers: handlers)
        }

        guard !audio.suspensionState.isSuspended else {
            record(.failure(.notStarted), nil, nil)
            return false
        }
        if configured.action == .toggleTemporaryVoiceShortcut {
            guard let shortcut = configured.shortcut,
                  let target = VoiceKeyMode(configuredShortcut: shortcut),
                  !settings.isTestingVoiceTrigger,
                  settings.onboardingVoiceTool != .macosDictation else {
                record(.failure(.configurationUnavailable), nil, nil)
                return false
            }
            toggleTemporaryVoiceShortcut(target) { applied in
                record(applied ? .success : .cancelled, nil, nil)
            }
            return true
        }
        if let presetApp = configured.action.presetApplication, sender == nil {
            guard KeyboardInjector.resolvePresetApplicationURL(
                presetApp,
                applicationURL: presetApplicationURL
            ) != nil else {
                record(.failure(.targetMissing), nil, nil)
                return false
            }
        }
        if configured.action == .openCustomApplication {
            guard let profile = applicationProfile,
                customApplicationURL(profile) != nil
            else {
                record(.failure(.targetMissing), nil, nil)
                return false
            }
        }
        if configured.action == .openURL {
            guard CustomActionURLPolicy.validatedURL(from: configured.urlString) != nil else {
                record(.failure(.configurationUnavailable), nil, nil)
                return false
            }
        }
        if configured.action == .textSnippet {
            guard DirectPhrasePolicy.validatedText(from: configured.phraseText) != nil else {
                record(.failure(.configurationUnavailable), nil, nil)
                return false
            }
        }
        if configured.action == .customShortcut, configured.shortcut == nil {
            record(.failure(.configurationUnavailable), nil, nil)
            return false
        }
        if configured.action.requiresNonSecureInput, secureInputEnabled() {
            record(.failure(.shortcutNotDelivered), nil, nil)
            return false
        }
        if configured.action.requiresAccessibilityForAction, !accessibilityTrusted() {
            record(.failure(.permissionDenied), nil, nil)
            return false
        }

        func dispatchCompletion(
            _ body: @escaping @MainActor @Sendable (Bool) -> Void
        ) -> @Sendable (Bool) -> Void {
            { succeeded in
                if Thread.isMainThread {
                    MainActor.assumeIsolated { body(succeeded) }
                } else {
                    DispatchQueue.main.async { body(succeeded) }
                }
            }
        }
        let focusCompletion = dispatchCompletion { succeeded in
            if isAsyncFocusInput {
                record(succeeded ? .success : .failure(.executionFailed), nil, nil)
            }
        }
        let launchCompletion = dispatchCompletion { succeeded in
            if isAsyncAppLaunch {
                record(
                    succeeded ? .success : .failure(.executionFailed),
                    succeeded ? nil : failureHandlers(),
                    nil
                )
            }
        }
        let handled: Bool
        if let sender {
            handled = sender(configured, applicationProfile, focusCompletion)
        } else if configured.action == .textSnippet,
                  let phraseText = DirectPhrasePolicy.validatedText(from: configured.phraseText) {
            let phraseCompletion: @MainActor @Sendable (String) -> Void = { key in
                switch key {
                case "common_phrases.inserted", "common_phrases.paste_submitted":
                    record(.success, nil, nil)
                case "common_phrases.error.cancelled":
                    record(.cancelled, nil, nil)
                case "common_phrases.error.accessibility_required":
                    record(.failure(.permissionDenied), nil, nil)
                case "common_phrases.error.target_changed":
                    record(.failure(.targetUnavailable), nil, localization.text(key))
                default:
                    record(.failure(.executionFailed), nil, localization.text(key))
                }
            }
            handled = directPhraseInserter?(phraseText, phraseCompletion)
                ?? self.commonPhrases.insertDirectText(phraseText, completion: phraseCompletion)
            if !handled {
                record(
                    .failure(.targetUnavailable),
                    nil,
                    localization.text("common_phrases.error.target_changed")
                )
                return false
            }
        } else {
            handled = KeyboardInjector.send(
                configured.action,
                shortcut: configured.shortcut,
                applicationProfile: applicationProfile,
                applicationURL: presetApplicationURL,
                applicationOpener: presetApplicationOpener,
                applicationOpenCompletion: launchCompletion,
                customApplicationURL: customApplicationURL,
                customApplicationOpener: customApplicationOpener,
                urlString: configured.urlString,
                focusInputCompletion: focusCompletion,
                accessibilityTrusted: accessibilityTrusted,
                secureInputEnabled: secureInputEnabled
            )
        }
        if !handled {
            record(.failure(.executionFailed), failureHandlers(), nil)
        } else if !isAsyncFeedback {
            record(.success, nil, nil)
        }
        return handled
    }

    func handleVoiceInputDestinationState(_ state: VoiceInputDestinationState) {
        guard settings.effectiveVoiceTapModeEnabled else { return }
        switch state {
        case .ready:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.input_ready")
        case .cancelled:
            voiceShortcutStatus = LocalizedMessage("voice_button.status.input_unavailable")
        }
    }

    static func commonPhraseHIDSource(_ profileID: UUID?) -> String {
        "hid:\(profileID?.uuidString ?? "unassigned")"
    }

    static func commonPhraseProfileID(fromSource source: String) -> UUID? {
        guard source.hasPrefix("hid:") else { return nil }
        return UUID(uuidString: String(source.dropFirst(4)))
    }

    /// The panel source a voice-key press may close: any non-Siri remote's
    /// own panel, and never while long recording owns the microphone.
    static func commonPhraseVoiceKeySource(profile: RemoteDeviceProfile?, longRecordingRequested: Bool) -> String? {
        guard !longRecordingRequested, let profile, !profile.model.isAppleSiriRemote else { return nil }
        return commonPhraseHIDSource(profile.id)
    }

    static func commonPhraseModel(forSource source: String, settings: AppSettings) -> RemoteModel? {
        commonPhraseProfileID(fromSource: source)
            .flatMap { id in settings.remoteDeviceProfiles.first { $0.id == id }?.model }
            ?? settings.selectedRemoteProfile?.model
    }

    func cancelPendingCommonPhraseButtonActions() {
        hidMonitors.values.forEach { $0.cancelPendingButtonActions() }
        discoveryHIDMonitor?.cancelPendingButtonActions()

    }

    @discardableResult
    func performInternalAction(_ action: ButtonAction, source: String = "host_action") -> Bool {
        guard !audio.suspensionState.isSuspended else { return false }
        if action == .openCommonPhrases {
            guard Thread.isMainThread else { return false }
            return MainActor.assumeIsolated {
                commonPhrases.open(
                    source: source,
                    model: Self.commonPhraseModel(forSource: source, settings: settings),
                    localization: LocalizationStore(settings: settings))
            }
        }
        guard action == .toggleLongRecording else { return false }
        if holdToTalkOwnsLongRecording {
            AppLogger.shared.write("LONG RECORDING toggle_ignored reason=hold_to_talk_active")
            return false
        }
        return toggleLongRecording()
    }
}
