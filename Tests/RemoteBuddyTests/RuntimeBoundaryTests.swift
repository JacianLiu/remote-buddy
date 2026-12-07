import AppKit
import CoreAudio
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Runtime boundaries")
@MainActor
struct RuntimeBoundaryTests {
    private func values() -> UserDefaults {
        EphemeralUserDefaults()
    }

    @Test(arguments: [OnboardingStep.remote, .controls])
    func validationObservesButtonsWithoutExecutingConfiguredActions(step: OnboardingStep) {
        let defaults = values()
        let settings = AppSettings(defaults: defaults)
        settings.setAction(.commandQuit, for: .right)
        let profile = UUID()
        var observed = 0
        var actions = 0
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            runtimePermissions: { true }, actionPerformer: { _, _, _ in actions += 1; return true },
            diagnosticLogger: { _ in })
        monitor.onButtonPressed = { _, _, _ in
            observed += 1
            return (profile, !OnboardingControlValidationPolicy.suppressConfiguredActions(at: step, source: .xiaomiRemote))
        }
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: profile)
        let usage = RemoteButton.right.hidUsage
        monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
        monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
        #expect(observed == 1)
        #expect(actions == 0)
        monitor.disconnectSimulatedDevice()
        #expect(!OnboardingControlValidationPolicy.suppressConfiguredActions(at: .voiceTest, source: .xiaomiRemote))
    }

    @Test func resetPreservesReleaseOfNativePassthroughArrow() throws {
        let defaults = values()
        let settings = AppSettings(defaults: defaults)
        let filter = KeyboardEventSuppressor(uptime: { 0 })
        let profile = UUID()
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            eventSuppressor: filter, ownsEventSuppressor: false,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { "test.editor" },
            diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: profile, isSeized: false)
        let usage = RemoteButton.right.hidUsage
        monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
        let down = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 124, keyDown: true))
        #expect(!filter.handle(type: .keyDown, event: down))
        monitor.cancelMappingInteractions()
        let up = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 124, keyDown: false))
        #expect(!filter.handle(type: .keyUp, event: up))
        monitor.disconnectSimulatedDevice()
    }

    @Test(arguments: [ButtonTrigger.singleClick, .doubleClick, .longPress])
    func clearingGesturePersistsWithoutChangingOtherGestures(trigger: ButtonTrigger) {
        let defaults = values()
        let settings = AppSettings(defaults: defaults)
        for gesture in ButtonTrigger.allCases {
            settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil),
                for: .right, trigger: gesture, profileID: nil)
        }
        settings.setBaseBinding(.disabled, for: .right, trigger: trigger, profileID: nil)
        let reloaded = AppSettings(defaults: defaults)
        for gesture in ButtonTrigger.allCases {
            #expect(reloaded.configuredBaseAction(for: .right, trigger: gesture, profileID: nil).action
                == (gesture == trigger ? .disabled : .commandCopy))
        }
        settings.setBaseBinding(.init(action: .commandPaste, shortcut: nil),
            for: .right, trigger: trigger, profileID: nil)
        #expect(settings.configuredBaseAction(for: .right, trigger: trigger, profileID: nil).action == .commandPaste)
    }

    @Test func corruptedMappingsAreDiscardedWhileDefaultsRecover() {
        let defaults = values()
        let corrupt = Data("not json".utf8)
        defaults.set(corrupt, forKey: "buttonMappings")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.corruptedSettingKeys.contains("buttonMappings"))
        #expect(defaults.data(forKey: "buttonMappings.corrupt") == nil)
        #expect(settings.action(for: .right) == .arrowRight)
        #expect(defaults.data(forKey: "buttonMappings") == nil)
        let coldStart = AppSettings(defaults: defaults)
        #expect(!coldStart.corruptedSettingKeys.contains("buttonMappings"))
        #expect(coldStart.action(for: .right) == .arrowRight)
        #expect(defaults.data(forKey: "buttonMappings.corrupt") == nil)
        settings.setAction(.commandCopy, for: .right)
        let recovered = AppSettings(defaults: defaults)
        #expect(!recovered.corruptedSettingKeys.contains("buttonMappings"))
        #expect(recovered.action(for: .right) == .commandCopy)
        #expect(defaults.data(forKey: "buttonMappings.corrupt") == nil)
    }

    @Test func encodingPersistenceFailureSurfacesNoticeAndClearsOnSuccessfulSave() {
        struct UnencodableValue: Encodable {
            struct MarkerError: Error {}
            func encode(to encoder: Encoder) throws {
                throw MarkerError()
            }
        }

        let defaults = values()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.persistenceFailedSettingKeys.isEmpty)

        let english = LocalizationSnapshot(language: .english)
        settings.encodeAndSave(UnencodableValue(), forKey: AppSettings.Keys.buttonMappings)
        #expect(settings.persistenceFailedSettingKeys == [AppSettings.Keys.buttonMappings])
        let notice = PersistenceFailureNotice.visibleSummary(
            for: settings.persistenceFailedSettingKeys,
            dismissed: settings.persistenceFailureNoticeDismissed,
            localize: { english.text($0) }
        )
        #expect(notice?.contains("remote button mappings") == true)

        settings.setAction(.commandCopy, for: .right)
        #expect(settings.persistenceFailedSettingKeys.isEmpty)
        #expect(
            PersistenceFailureNotice.visibleSummary(
                for: settings.persistenceFailedSettingKeys,
                dismissed: settings.persistenceFailureNoticeDismissed,
                localize: { english.text($0) }
            ) == nil
        )
    }

    @Test func dismissedPersistenceFailureNoticeNeverReappears() {
        struct UnencodableValue: Encodable {
            struct MarkerError: Error {}
            func encode(to encoder: Encoder) throws {
                throw MarkerError()
            }
        }

        let defaults = values()
        let settings = AppSettings(defaults: defaults)
        let english = LocalizationSnapshot(language: .english)

        settings.encodeAndSave(UnencodableValue(), forKey: AppSettings.Keys.buttonMappings)
        #expect(
            PersistenceFailureNotice.visibleSummary(
                for: settings.persistenceFailedSettingKeys,
                dismissed: settings.persistenceFailureNoticeDismissed,
                localize: { english.text($0) }
            ) != nil
        )

        settings.dismissPersistenceFailureNotice()
        #expect(settings.persistenceFailureNoticeDismissed)
        #expect(settings.persistenceFailedSettingKeys.isEmpty)
        #expect(
            PersistenceFailureNotice.visibleSummary(
                for: settings.persistenceFailedSettingKeys,
                dismissed: settings.persistenceFailureNoticeDismissed,
                localize: { english.text($0) }
            ) == nil
        )

        settings.encodeAndSave(UnencodableValue(), forKey: AppSettings.Keys.buttonMappings)
        #expect(
            PersistenceFailureNotice.visibleSummary(
                for: settings.persistenceFailedSettingKeys,
                dismissed: settings.persistenceFailureNoticeDismissed,
                localize: { english.text($0) }
            ) == nil
        )

        let relaunched = AppSettings(defaults: defaults)
        #expect(relaunched.persistenceFailureNoticeDismissed)
        relaunched.encodeAndSave(UnencodableValue(), forKey: AppSettings.Keys.buttonMappings)
        #expect(
            PersistenceFailureNotice.visibleSummary(
                for: relaunched.persistenceFailedSettingKeys,
                dismissed: relaunched.persistenceFailureNoticeDismissed,
                localize: { english.text($0) }
            ) == nil
        )
    }

    @Test func modelDestructionRemovesHALListenersWithoutExplicitStopAndNeverRemovesTwice() {
        for explicitlyStopped in [false, true] {
            let defaults = values()
            var model: BridgeAppModel? = BridgeAppModel(settings: AppSettings(defaults: defaults), initialAudioDevices: [])
            weak var released = model
            let selectors: [AudioObjectPropertySelector] = [kAudioHardwarePropertyDevices,
                kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice,
                kAudioHardwarePropertyDefaultSystemOutputDevice]
            model?.audio.retainHardwareListener { _, _ in }
            model?.audio.observedHardwareAddresses = selectors.map {
                AudioObjectPropertyAddress(mSelector: $0, mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain)
            }
            var removed: [AudioObjectPropertySelector] = []
            model?.audio.hardwareListenerRemover = { address, _, _ in
                removed.append(address.mSelector)
                return noErr
            }
            if explicitlyStopped { model?.stopObservingAudioHardware() }
            model = nil
            #expect(released == nil)
            #expect(removed == selectors)
        }
    }

    @Test func oversizedFileIsRejectedBeforeReading() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data(repeating: 32, count: CommonPhraseFileReader.maximumBytes + 1)
        try data.write(to: file)
        #expect(throws: CommonPhraseFileReader.ReadError.self) { try CommonPhraseFileReader.read(from: file) }
        try Data("small".utf8).write(to: file)
        #expect(try CommonPhraseFileReader.read(from: file) == Data("small".utf8))
    }
    @Test func focusInputWaitsForActualFocusCompletionEvenIfOldFieldWasEditable() {
        let snapshot = VoiceInputDestinationSnapshot(bundleIdentifier: "example.editor", role: "AXTextArea", subrole: "", enabled: true, editable: true, protectedContent: false, semanticText: "Composer", focusIdentity: "old")
        let coordinator = VoiceInputDestinationCoordinator(schedule: { _, _ in ScheduledOperation(cancellation: {}) }, snapshot: { snapshot })
        let intent = VoiceInputDestinationIntent.resolve(configured: .init(action: .focusInput, shortcut: nil), applicationProfile: nil)
        #expect(intent == .focusInput)
        let id = coordinator.beginTargetSwitch(intent: .focusInput)
        var result: VoiceInputDestinationWaitResult?
        if case .waiting = coordinator.waitUntilReady(completion: { result = $0 }) {} else { Issue.record("Must wait for the focus callback") }
        #expect(result == nil)
        coordinator.completeFocusOperation(requestID: id + 1, succeeded: true)
        #expect(result == nil)
        coordinator.completeFocusOperation(requestID: id, succeeded: true)
        #expect(result == .ready)
        let failed = coordinator.beginTargetSwitch(intent: .focusInput)
        _ = coordinator.waitUntilReady { result = $0 }
        coordinator.completeFocusOperation(requestID: failed, succeeded: false)
        #expect(result == .cancelled(.actionFailed))
    }

    @Test func mergedHALChangesIgnoreOnlyPureDefaultInputChanges() {
        #expect(AudioHardwareChangeProperties(details: "properties=default_input,default_input").affectsOnlyDefaultInput)
        #expect(!AudioHardwareChangeProperties(details: "properties=devices,default_input").affectsOnlyDefaultInput)
        #expect(!AudioHardwareChangeProperties(details: "engine_change").affectsOnlyDefaultInput)
        #expect(VirtualAudioRecoveryPolicy.shouldIgnoreDefaultSystemOutputChange(details: "properties=default_system_output,default_system_output", configurationHealthy: true))
        #expect(!VirtualAudioRecoveryPolicy.shouldIgnoreDefaultSystemOutputChange(details: "properties=devices,default_system_output", configurationHealthy: true))
    }

    @Test func unpairedDiscoveryDoesNotOwnVoiceSession() {
        let device = UUID()
        #expect(!BluetoothVoiceDeviceOwnershipPolicy.matches(nil, active: nil))
        #expect(!BluetoothVoiceDeviceOwnershipPolicy.matches(nil, active: device))
        #expect(!BluetoothVoiceDeviceOwnershipPolicy.matches(UUID(), active: device))
        #expect(BluetoothVoiceDeviceOwnershipPolicy.matches(device, active: device))
    }

    @Test func outputStopAnswersDrainAndRejectsLaterReservations() async {
        let output = VirtualAudioOutput(logger: { _ in })
        output.registerPendingVoiceBuffer()
        let outcome = await withCheckedContinuation { continuation in
            output.endSessionAfterDraining { (outcome: VirtualAudioDrainOutcome) in continuation.resume(returning: outcome) }
            output.stop()
        }
        #expect(outcome == .forced)
        #expect(output.diagnosticSnapshot(deliveryGeneration: 0).pendingBuffers == 0)
        #expect(!output.enqueue(samples: [1, 2, 3]))
        #expect(output.diagnosticSnapshot(deliveryGeneration: 0).pendingBuffers == 0)
    }

    @Test func failedAudioConfigurationReleasesReservationsAndReadiness() async {
        let output = VirtualAudioOutput(logger: { _ in })
        output.registerPendingVoiceBuffer()
        let configured = await withCheckedContinuation { continuation in
            output.configureAsync(deviceUID: "nonexistent-test-device-" + UUID().uuidString) {
                continuation.resume(returning: $0)
            }
        }
        #expect(!configured)
        #expect(!output.isReadyForVoicePlayback)
        #expect(output.diagnosticSnapshot(deliveryGeneration: 0).pendingBuffers == 0)
    }

    @Test func onboardingSuppressionRespectsSourceModelAndWindowActivity() {
        #expect(
            OnboardingControlValidationPolicy.suppressConfiguredActions(
                at: .controls,
                source: .t1Remote,
                reportingModel: .rc003,
                onboardingWindowIsActive: true
            ) == false
        )
        #expect(
            OnboardingControlValidationPolicy.suppressConfiguredActions(
                at: .controls,
                source: .t1Remote,
                reportingModel: .t1Remote,
                onboardingWindowIsActive: false
            ) == false
        )
        #expect(
            OnboardingControlValidationPolicy.suppressConfiguredActions(
                at: .controls,
                source: .t1Remote,
                reportingModel: .t1Remote,
                onboardingWindowIsActive: true
            ) == true
        )

        let defaults = values()
        let settings = AppSettings(defaults: defaults)
        let emptyMappings = RemoteDeviceMappings(
            buttonBindings: [:],
            buttonShortcuts: [:],
            secondaryButtonBindings: [:]
        )
        let xiaomiProfile = RemoteDeviceProfile(
            model: .rc003,
            customName: "Xiaomi RC003",
            hidFingerprint: "xiaomi-fp",
            mappings: emptyMappings
        )
        let t1Profile = RemoteDeviceProfile(
            model: .t1Remote,
            customName: "T1-Remote",
            hidFingerprint: "t1-fp",
            mappings: emptyMappings
        )
        settings.remoteDeviceProfiles = [xiaomiProfile, t1Profile]
        settings.onboardingControlSource = .t1Remote
        settings.onboardingStep = .controls

        var windowActive = false
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            onboardingWindowIsActive: { windowActive }
        )

        let xiaomiMonitor = model.makeHIDMonitor(
            profileID: xiaomiProfile.id,
            targetFingerprint: "xiaomi-fp",
            runtimePermissions: { true }
        )
        let t1Monitor = model.makeHIDMonitor(
            profileID: t1Profile.id,
            targetFingerprint: "t1-fp",
            runtimePermissions: { true }
        )

        // When Settings/Onboarding window is backgrounded (e.g. user focused another app), neither remote suppresses actions.
        #expect(xiaomiMonitor.onButtonPressed?(xiaomiProfile.id, "xiaomi-fp", .ok)?.shouldPerformAction == true)
        #expect(t1Monitor.onButtonPressed?(t1Profile.id, "t1-fp", .back)?.shouldPerformAction == true)

        // Even when the T1 onboarding controls window is active in foreground, Xiaomi actions keep working normally.
        windowActive = true
        #expect(xiaomiMonitor.onButtonPressed?(xiaomiProfile.id, "xiaomi-fp", .ok)?.shouldPerformAction == true)
        #expect(t1Monitor.onButtonPressed?(t1Profile.id, "t1-fp", .back)?.shouldPerformAction == false)
    }

}
