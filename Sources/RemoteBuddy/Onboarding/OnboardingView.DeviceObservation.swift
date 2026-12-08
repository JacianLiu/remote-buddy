import AppKit
import Combine
import CoreBluetooth
import SwiftUI

extension OnboardingView {
    func copyDiagnosticSummary() {
        guard interactionProbe == nil else { diagnosticCopySucceeded = true; return }
        var diagnosticVoiceAttempt = voiceAttempt
        diagnosticVoiceAttempt.audioDelivery = model.voiceAudioDeliveryDiagnosticSnapshot()
        let voiceKeyMode = settings.effectiveVoiceKeyMode
        let snapshot = FirstUseDiagnosticSnapshot(
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            systemMajorVersion: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
            architecture: FirstUseDiagnosticSnapshot.architecture,
            voiceTool: settings.onboardingVoiceTool,
            voiceKeyMode: voiceKeyMode,
            voiceShortcutName: voiceKeyMode.displayName(using: localization),
            voiceTapModeEnabled: settings.effectiveVoiceTapModeEnabled,
            context: diagnosticContext,
            voiceAttempt: diagnosticVoiceAttempt,
            bluetoothStatus: model.connectionStatus.key,
            buttonStatus: model.hidStatus.key,
            audioStatus: model.audioStatus.key,
            events: settings.firstUseEvents,
            appLanguage: localization.locale.identifier,
            controlSource: settings.onboardingControlSource,
            voiceBinding: settings.stagedVoiceToolBinding ?? settings.verifiedVoiceToolBinding,
            postEventAccessGranted: postEventAccessGranted,
            g9n9nBluetoothLogRecoveryEnabled: settings.g9n9nBluetoothLogRecoveryEnabled,
            bluetoothLoggingProfileStatus: model.bluetoothLoggingProfileStatus,
            btleServerLogRedactedObserved: model.btleServerLogRedactedObserved
        )
        let logger = AppLogger.shared
        let summary = snapshot.redactedText
        let clipboardText = logger.appendingRecentLog(to: summary)
        NSPasteboard.general.clearContents()
        diagnosticCopySucceeded = NSPasteboard.general.setString(clipboardText, forType: .string)
        logger.write(
            "ONBOARDING DIAGNOSTICS copied step=\(settings.onboardingStep.rawValue) " +
                "failure=\(failureReason?.rawValue ?? "none")"
        )
        logger.writeDiagnosticSummary(
            summary,
            event: "ONBOARDING DIAGNOSTICS"
        )
    }

    func recoverRemoteConnectionIfNeeded() {
        guard settings.onboardingControlMethod == .physicalRemote else { return }
        guard OnboardingFlowPolicy.shouldRequestRemoteReconnect(
            remoteConnected: model.isConnected,
            remoteButtonObserved: !observedRemoteButtons.isEmpty,
            recoveryRequested: requestedRemoteConnectionRecovery
        ) else { return }
        requestedRemoteConnectionRecovery = true
        model.reconnect()
    }

    func recordRemoteVoiceButtonPress() {
        remoteInputDiagnostic.recordVoiceButtonPress()
        AppLogger.shared.write(
            "ONBOARDING REMOTE_INPUT observed=voice " +
                "source=\(model.activeVoiceSource?.rawValue ?? "unknown") " +
                "voice_count=\(remoteInputDiagnostic.voiceButtonPressCount) " +
                "control_count=\(remoteInputDiagnostic.controlButtonObservationCount) " +
                "last_input=\(remoteInputDiagnostic.lastInputKind.rawValue)"
        )
    }

    func recordRemoteControlButtons(_ buttons: Set<RemoteButton>, source: String) {
        let newlyObserved = buttons.subtracting(observedRemoteButtons)
        guard !newlyObserved.isEmpty else { return }
        observedRemoteButtons.formUnion(newlyObserved)
        for _ in newlyObserved {
            remoteInputDiagnostic.recordControlButtonObservation()
        }
        AppLogger.shared.write(
            "ONBOARDING REMOTE_INPUT observed=control source=\(source) " +
                "new_count=\(newlyObserved.count) " +
                "voice_count=\(remoteInputDiagnostic.voiceButtonPressCount) " +
                "control_count=\(remoteInputDiagnostic.controlButtonObservationCount) " +
                "last_input=\(remoteInputDiagnostic.lastInputKind.rawValue)"
        )
    }

    func resetRemoteInputProofIfSelectedProfileChanged() {
        let currentID = settings.selectedRemoteProfileID
        guard currentID != observedRemoteProfileID else { return }
        observedRemoteProfileID = currentID
        observedRemoteButtons.removeAll()
        testedControlButtons.removeAll()
        chromecastSingleKeyObserved = false
        requestedRemoteConnectionRecovery = false
        remoteInputDiagnostic = remoteInputDiagnosticOverride ?? FirstUseRemoteInputDiagnostic()
    }

    func handleObservedRemoteReport(_ observation: RemoteButtonObservation) {
        resetRemoteInputProofIfSelectedProfileChanged()
        guard settings.onboardingControlMethod == .physicalRemote,
              observation.profileID == settings.selectedRemoteProfileID,
              selectedPhysicalRemoteProfileMatchesSource,
              !observation.buttons.isEmpty else { return }
        if settings.onboardingControlSource == .chromecastRemote || settings.onboardingControlSource == .googleStreamerRemote {
            handleChromecastObservedButtons(observation.buttons, origin: observation.origin)
            return
        }
        if settings.onboardingStep == .remote {
            recordRemoteControlButtons(observation.buttons, source: "physical_remote")
            recoverRemoteConnectionIfNeeded()
        } else if settings.onboardingStep == .controls {
            testedControlButtons.formUnion(observation.buttons)
        }
    }

    func handleObservedRemoteButtons(_ buttons: Set<RemoteButton>) {
        resetRemoteInputProofIfSelectedProfileChanged()
        guard settings.onboardingControlMethod == .physicalRemote,
              selectedPhysicalRemoteProfileMatchesSource,
              !buttons.isEmpty else { return }
        if settings.onboardingControlSource == .chromecastRemote || settings.onboardingControlSource == .googleStreamerRemote {
            handleChromecastObservedButtons(buttons, origin: nil)
            return
        }
        if settings.onboardingStep == .remote {
            recordRemoteControlButtons(buttons, source: "physical_remote")
            recoverRemoteConnectionIfNeeded()
        } else if settings.onboardingStep == .controls {
            testedControlButtons.formUnion(buttons)
        }
    }

    func handleObservedRemoteButtonPress(_ button: RemoteButton) {
        guard settings.onboardingControlMethod == .physicalRemote,
              selectedPhysicalRemoteProfileMatchesSource else { return }
        // Chromecast relies strictly on complete multi-key reports (`$lastObservedRemoteButtonReport` /
        // `$activeRemoteButtons`) so representative keys from background devices cannot mimic single presses.
        if settings.onboardingControlSource == .chromecastRemote || settings.onboardingControlSource == .googleStreamerRemote {
            return
        }
        if settings.onboardingStep == .remote {
            recordRemoteControlButtons(Set([button]), source: "physical_remote")
            recoverRemoteConnectionIfNeeded()
        } else if settings.onboardingStep == .controls {
            testedControlButtons.insert(button)
        }
    }

    private func handleChromecastObservedButtons(_ buttons: Set<RemoteButton>, origin: HIDReportOrigin?) {
        let outcome = ChromecastOnboardingDetection.evaluate(
            step: settings.onboardingStep,
            buttons: buttons,
            singleKeyObserved: chromecastSingleKeyObserved
        )
        switch outcome {
        case let .recordSingleKey(observed):
            if observed.count == 1 {
                chromecastSingleKeyObserved = true
                if origin == .btleServerLog {
                    model.setHIDInputMode(.bluetoothLogRecovery, for: settings.selectedRemoteProfileID)
                } else if origin == .iohid {
                    model.setHIDInputMode(.full, for: settings.selectedRemoteProfileID)
                }
            }
            recordRemoteControlButtons(observed, source: "physical_remote")
            recoverRemoteConnectionIfNeeded()
        case let .awaitSingleKey(observed):
            AppLogger.shared.write(
                "ONBOARDING REMOTE_INPUT observed=chromecast_multi_key_awaiting_single_key count=\(observed.count)"
            )
        case let .controlsObserved(observed):
            testedControlButtons.formUnion(observed)
        }
    }

    func prepareSelectedControlConnection() {
        guard allowsHardwareMonitoring else { return }
        switch settings.onboardingControlSource {
        case .xiaomiRemote, .t1Remote, .chromecastRemote, .googleStreamerRemote:
            model.refreshRemoteDiscovery()
            model.applyHIDSettings()
        case .siriRemote:
            model.applyHIDSettings()
        case .unselected:
            break
        }
    }

    func routeConnectedPhysicalRemoteIfNeeded() {
        let suppressForUserBack = suppressConnectedPhysicalRemoteAutoRouteOnce
        suppressConnectedPhysicalRemoteAutoRouteOnce = false
        guard !suppressForUserBack,
              settings.onboardingStep == .remoteAvailability,
              settings.onboardingDevice == nil,
              settings.onboardingControlSource == .unselected,
              model.isOnboardingControlSourceConnected(.xiaomiRemote) else { return }
        // Keep the control-device page visible so the user can see and confirm the
        // selected hardware; an existing connection only preselects the card.
        selectControlSource(.xiaomiRemote)
        AppLogger.shared.write(
            "ONBOARDING CONTROL_SOURCE preselected=xiaomi_remote reason=connected_physical_remote"
        )
    }

    func preselectDefaultRemoteIfNeeded() {
        routeConnectedPhysicalRemoteIfNeeded()
        guard settings.onboardingStep == .remoteAvailability,
              settings.onboardingDevice == nil,
              settings.onboardingControlSource == .unselected,
              let defaultDevice = RemoteSetupDevice.allCases.first else { return }
        selectDevice(defaultDevice)
        AppLogger.shared.write(
            "ONBOARDING CONTROL_SOURCE preselected=\(defaultDevice.rawValue) reason=default_first_remote"
        )
    }

    func selectedControlAccepts(_ source: RemoteInputSource) -> Bool {
        switch settings.onboardingControlMethod {
        case .physicalRemote, .unselected:
            return false
        }
    }

    func selectedControlAcceptsVoice(_ source: RemoteInputSource?) -> Bool {
        switch settings.onboardingControlSource {
        case .xiaomiRemote, .t1Remote, .siriRemote, .chromecastRemote, .googleStreamerRemote:
            return source == .bluetoothRemote &&
                (model.activePhysicalVoiceControlSource.map { $0 == settings.onboardingControlSource }
                    ?? selectedPhysicalRemoteProfileMatchesSource)
        case .unselected:
            return false
        }
    }

    var selectedPhysicalRemoteProfileMatchesSource: Bool {
        guard let model = settings.selectedRemoteProfile?.model else { return false }
        switch settings.onboardingControlSource {
        case .xiaomiRemote:
            return !model.isAppleSiriRemote && !model.isATVVRemote
        case .t1Remote:
            return model.isT1Remote
        case .siriRemote:
            return model.isAppleSiriRemote
        case .chromecastRemote:
            return model.isChromecastRemote
        case .googleStreamerRemote:
            return model.isGoogleStreamerRemote
        case .unselected:
            return false
        }
    }
}
