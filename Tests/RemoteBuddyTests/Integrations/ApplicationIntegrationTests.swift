import AppKit
import ApplicationServices
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Application integrations")
@MainActor
struct ApplicationIntegrationTests {
    func withSettings(_ body: (AppSettings, UserDefaults) throws -> Void) throws {
        let defaults = EphemeralUserDefaults()
        try body(AppSettings(defaults: defaults), defaults)
    }

    @Test func switchesPersistIndependentlyAndSupportBulkChanges() throws {
        try withSettings { settings, defaults in
            let allIdentifiers = Set(ApplicationIntegration.allCases.map(\.rawValue))
            #expect(settings.enabledApplicationIntegrations == allIdentifiers)
            settings.setApplicationIntegration(.weChat, enabled: false)
            let afterSingleDisable = AppSettings(defaults: defaults)
            #expect(afterSingleDisable.enabledApplicationIntegrations.count == ApplicationIntegration.allCases.count - 1)
            #expect(!afterSingleDisable.isApplicationIntegrationEnabled(.weChat))
            #expect(afterSingleDisable.isApplicationIntegrationEnabled(.chatGPT))
            #expect(afterSingleDisable.isApplicationIntegrationEnabled(.deepSeek))

            settings.setAllApplicationIntegrations(enabled: false)
            #expect(AppSettings(defaults: defaults).enabledApplicationIntegrations.isEmpty)

            // Newly added integrations not present in the stored disabled list stay enabled by default.
            let priorIntegrations = allIdentifiers.subtracting([ApplicationIntegration.deepSeek.rawValue])
            defaults.set(priorIntegrations.sorted(), forKey: AppSettings.Keys.disabledApplicationIntegrations)
            let upgraded = AppSettings(defaults: defaults)
            #expect(upgraded.enabledApplicationIntegrations == [ApplicationIntegration.deepSeek.rawValue])

            settings.setAllApplicationIntegrations(enabled: true)
            #expect(AppSettings(defaults: defaults).enabledApplicationIntegrations == allIdentifiers)
        }
    }

    @Test func activationAloneNeverFocusesAndVoiceStartUsesOnlyEnabledForegroundApp() throws {
        try withSettings { settings, _ in
            let notifications = NotificationCenter()
            var current: (bundleIdentifier: String?, pid: pid_t)? = ("com.openai.codex", 42)
            var calls: [ApplicationIntegration] = []
            let controller = ApplicationIntegrationController(settings: settings, notifications: notifications,
                frontmost: { current }, focus: { app, pid, _ in
                    #expect(pid == 42)
                    calls.append(app)
                    return ScheduledOperation {}
                })
            settings.setAllApplicationIntegrations(enabled: true)
            controller.start()
            defer { controller.stop() }
            notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
            #expect(calls.isEmpty)
            _ = controller.prepareForVoiceInput { _ in }
            #expect(calls == [.chatGPT])
            settings.setApplicationIntegration(.chatGPT, enabled: false)
            _ = controller.prepareForVoiceInput { _ in }
            current = ("com.apple.TextEdit", 42)
            _ = controller.prepareForVoiceInput { _ in }
            current = nil
            _ = controller.prepareForVoiceInput { _ in }
            #expect(calls == [.chatGPT])
        }
    }

    @Test func switchingAppsCancelsPendingFocusWithoutStartingAnother() throws {
        try withSettings { settings, _ in
            settings.setAllApplicationIntegrations(enabled: true)
            let notifications = NotificationCenter()
            var calls = 0
            var cancelled = 0
            let controller = ApplicationIntegrationController(settings: settings, notifications: notifications,
                frontmost: { (ApplicationIntegration.chatGPT.bundleIdentifier, 10) }, focus: { _, _, _ in
                    calls += 1
                    return ScheduledOperation.mainQueueCancellation { cancelled += 1 }
                })
            controller.start()
            _ = controller.prepareForVoiceInput { _ in }
            notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
            #expect(calls == 1)
            #expect(cancelled == 1)
            _ = controller.prepareForVoiceInput { _ in }
            notifications.post(name: NSWorkspace.willSleepNotification, object: nil)
            #expect(cancelled == 2)
            _ = controller.prepareForVoiceInput { _ in }
            controller.stop()
            #expect(cancelled == 3)
            _ = controller.prepareForVoiceInput { _ in }
            #expect(calls == 3)
        }
    }

    @Test(arguments: [VoiceKeyMode.function, .leftCommand])
    func voiceTriggerWaitsForFocusAndThenInputSource(mode: VoiceKeyMode) throws {
        try withSettings { settings, _ in
            settings.setAllApplicationIntegrations(enabled: true)
            settings.voiceKeyMode = mode
            let model = BridgeAppModel(settings: settings)
            var focusDone: ((ApplicationFocusResult) -> Void)?
            var resyncFlags: [Bool] = []
            var events: [String] = []
            let controller = ApplicationIntegrationController(settings: settings, notifications: NotificationCenter(),
                frontmost: { (ApplicationIntegration.weChat.bundleIdentifier, 42) }, focusWithResync: { _, _, resync, done in
                    resyncFlags.append(resync)
                    events.append("focus_requested")
                    focusDone = done
                    return ScheduledOperation {}
                }, onStateChange: { model.recordApplicationIntegrationStatus($0) })
            model.applicationIntegrationController = controller
            var source = "previous"
            model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
                voiceTool: { .weixin }, prepareInputSource: { _ in events.append("select_source"); return .selected },
                currentInputSourceID: { source }, restoreInputSource: { _ in .selected },
                waitForInputSourceActivation: { target, _, _, done in
                    source = target
                    events.append("source_ready")
                    done(true)
                }, installMonitor: { _ in nil }, logger: { _ in })
            controller.start()
            defer { controller.stop() }
            #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: false,
                keySetter: { _, down in events.append(down ? "voice_down" : "voice_up"); return true }))
            #expect(events == ["select_source", "source_ready", "focus_requested"])
            #expect(resyncFlags == [true])
            let buffered = model.voiceSession.commandAudio.appendIfWaiting([1, 2, 3])
            #expect(buffered)
            events.append("focus_confirmed")
            let finishFocus = try #require(focusDone)
            finishFocus(.focused)
            #expect(events == ["select_source", "source_ready", "focus_requested", "focus_confirmed", "voice_down"])
            #expect(model.voiceSession.commandAudio.drain() == [1, 2, 3])
            #expect(model.applicationIntegrationStatus == .voiceTriggered)
            #expect(model.updateVoiceKeyState(streaming: false, forceSoftware: true,
                keySetter: { _, down in events.append(down ? "voice_down" : "voice_up"); return true }))
            #expect(events.last == "voice_up")
        }
    }

    @Test(arguments: [false, true])
    func focusResyncRequestedOnlyWhenInputSourceSwitched(tapMode: Bool) throws {
        try withSettings { settings, _ in
            settings.setAllApplicationIntegrations(enabled: true)
            settings.setOnboardingVoiceTool(.weixin)
            settings.voiceKeyMode = .leftCommand
            settings.voiceTapModeEnabled = tapMode
            let target = try #require(OnboardingVoiceTool.weixin.preferredInputSourceID)
            for caseConfig in [(source: "ABC", bypass: false, expectedResync: true),
                               (source: target, bypass: false, expectedResync: false),
                               (source: "ABC", bypass: true, expectedResync: false)] {
                settings.bypassInputSourceSwitching = caseConfig.bypass
                var source = caseConfig.source
                var resyncFlags: [Bool] = []
                let model = BridgeAppModel(settings: settings)
                let controller = ApplicationIntegrationController(settings: settings, notifications: NotificationCenter(),
                    frontmost: { (ApplicationIntegration.antigravity.bundleIdentifier, 42) },
                    focusWithResync: { _, _, resync, done in
                        resyncFlags.append(resync)
                        done(.preserved)
                        return ScheduledOperation {}
                    }, onStateChange: { model.recordApplicationIntegrationStatus($0) })
                model.applicationIntegrationController = controller
                model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(snapshot: {
                    VoiceInputDestinationSnapshot(bundleIdentifier: ApplicationIntegration.antigravity.bundleIdentifier,
                        role: "AXTextArea", subrole: "", enabled: true, editable: true, protectedContent: false,
                        semanticText: "Message input")
                })
                model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
                    voiceTool: { .weixin },
                    bypassInputSourceSwitching: { settings.bypassInputSourceSwitching },
                    prepareInputSource: { _ in source = target; return .selected },
                    isInputSourceAvailable: { _ in true },
                    currentInputSourceID: { source },
                    restoreInputSource: { source = $0; return .selected },
                    waitForInputSourceActivation: { _, _, _, done in done(true) },
                    installMonitor: { _ in nil }, logger: { _ in })
                controller.start()
                defer { controller.stop() }
                if tapMode {
                    let clock = ControlledTestScheduler()
                    let session = VoiceTapSessionController(schedule: clock.voiceSchedule,
                        destinationReadiness: { model.prepareIntegratedVoiceInputDestination(completion: $0, schedule: clock.voiceSchedule) },
                        setTriggerPressed: { _ in true }, enqueueAudio: { _ in },
                        drainAudio: { _, done in done() }, onFailure: { _ in })
                    session.setEnabled(true)
                    #expect(session.startVoice())
                    clock.runAll()
                    session.shutdown()
                } else {
                    #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: true,
                        keySetter: { _, _ in true }))
                    #expect(model.updateVoiceKeyState(streaming: false, forceSoftware: true,
                        keySetter: { _, _ in true }))
                }
                #expect(resyncFlags == [caseConfig.expectedResync])
            }
        }
    }

    @Test(arguments: [false, true])
    func releaseOrAppChangeDuringFocusCannotTriggerVoice(switchApp: Bool) throws {
        try withSettings { settings, _ in
            settings.setAllApplicationIntegrations(enabled: true)
            settings.voiceKeyMode = .leftCommand
            let model = BridgeAppModel(settings: settings)
            let notifications = NotificationCenter()
            var focusDone: ((ApplicationFocusResult) -> Void)?
            var edges: [Bool] = []
            var completed: [Bool] = []
            let controller = ApplicationIntegrationController(settings: settings, notifications: notifications,
                frontmost: { (ApplicationIntegration.weChat.bundleIdentifier, 42) }, focus: { _, _, done in
                    focusDone = done
                    return ScheduledOperation {}
                })
            model.applicationIntegrationController = controller
            controller.start()
            defer { controller.stop() }
            #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: true,
                keySetter: { _, down in edges.append(down); return true }, completion: { completed.append($0) }))
            if switchApp { notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil) }
            else {
                #expect(model.updateVoiceKeyState(streaming: false, forceSoftware: true,
                    keySetter: { _, down in edges.append(down); return true }))
            }
            let finishFocus = try #require(focusDone)
            finishFocus(.focused)
            #expect(edges.isEmpty)
            #expect(completed == [false])
            #expect(!model.voiceKeyLatch.isHeld)
            #expect(!model.voiceKeyActivationInProgress)
            #expect(!model.voiceSession.commandAudio.isWaiting)
        }
    }

    @Test(arguments: [false, true])
    func unsuccessfulOptionalFocusStillStartsHoldVoiceAndTap(tapMode: Bool) throws {
        try withSettings { settings, _ in
            settings.setAllApplicationIntegrations(enabled: true)
            settings.voiceKeyMode = .function
            settings.voiceTapModeEnabled = tapMode
            let model = BridgeAppModel(settings: settings)
            var done: ((ApplicationFocusResult) -> Void)?
            var edges: [Bool] = []
            var results: [Bool] = []
            var states: [ApplicationIntegrationPreparationState] = []
            let controller = ApplicationIntegrationController(settings: settings, notifications: NotificationCenter(),
                frontmost: { (ApplicationIntegration.weChat.bundleIdentifier, 42) }, focus: { _, _, callback in
                    done = callback
                    return ScheduledOperation {}
                }, onStateChange: { states.append($0) })
            model.applicationIntegrationController = controller
            controller.start()
            defer { controller.stop() }
            model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(snapshot: {
                VoiceInputDestinationSnapshot(bundleIdentifier: ApplicationIntegration.weChat.bundleIdentifier,
                    role: "AXTextArea", subrole: "", enabled: true, editable: true, protectedContent: false,
                    semanticText: "chat_input_field")
            })
            let clock = ControlledTestScheduler()
            let session = VoiceTapSessionController(schedule: clock.voiceSchedule,
                destinationReadiness: { model.prepareIntegratedVoiceInputDestination(completion: $0, schedule: clock.voiceSchedule) },
                setTriggerPressed: { edges.append($0); return true }, enqueueAudio: { _ in },
                drainAudio: { _, callback in callback() }, onFailure: { _ in })
            if tapMode {
                session.setEnabled(true)
                #expect(session.startVoice())
            } else {
                #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: true,
                    keySetter: { _, down in edges.append(down); return true }, completion: { results.append($0) }))
            }
            let finish = try #require(done)
            finish(.unavailable)
            finish(.focused) // A late success must not undo a failure.
            clock.runAll()
            #expect(states == [.waiting, .unavailable])
            if tapMode { #expect(edges == [true, false]) }
            else {
                #expect(edges == [true])
                #expect(results == [true])
                #expect(model.voiceKeyLatch.isHeld)
                #expect(model.updateVoiceKeyState(streaming: false, forceSoftware: true,
                    keySetter: { _, down in edges.append(down); return true }))
            }
            session.shutdown()
        }
    }

    @Test func integrationStatusExpiresAndNeverOverridesVoiceShortcutStatus() throws {
        try withSettings { settings, _ in
            let model = BridgeAppModel(settings: settings)
            let clock = ControlledTestScheduler()
            model.scheduleApplicationIntegrationStatus = clock.voiceSchedule
            let shortcut = model.voiceShortcutStatus
            model.recordApplicationIntegrationStatus(.unavailable)
            #expect(model.applicationIntegrationStatus == .unavailable)
            #expect(model.voiceShortcutStatus == shortcut)
            clock.advance(to: 15000)
            #expect(model.applicationIntegrationStatus == nil)
            model.recordApplicationIntegrationStatus(.focusTimedOut)
            let oldTimer = clock.tasks.last
            model.recordApplicationIntegrationStatus(.waiting)
            oldTimer?.fire(includingCancelled: true)
            #expect(model.applicationIntegrationStatus == .waiting)
            model.stop()
            #expect(model.applicationIntegrationStatus == nil)
            #expect(model.voiceShortcutStatus == shortcut)
        }
    }

    @Test func nextNonIntegratedVoiceAttemptClearsPreviousIntegrationStatus() throws {
        try withSettings { settings, _ in
            let model = BridgeAppModel(settings: settings)
            model.recordApplicationIntegrationStatus(.unavailable)
            #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: false,
                keySetter: { _, _ in true }))
            #expect(model.applicationIntegrationStatus == nil)
        }
    }

    @Test func optionalFocusTimeoutContinuesExactlyOnceAndIgnoresLateSuccess() throws {
        try withSettings { settings, _ in
            settings.setAllApplicationIntegrations(enabled: true)
            let clock = ControlledTestScheduler()
            var focusDone: ((ApplicationFocusResult) -> Void)?
            var results: [VoiceInputDestinationWaitResult] = []
            let controller = ApplicationIntegrationController(settings: settings, notifications: NotificationCenter(),
                frontmost: { (ApplicationIntegration.weChat.bundleIdentifier, 42) }, focus: { _, _, done in
                    focusDone = done
                    return ScheduledOperation {}
                }, schedule: clock.voiceSchedule)
            controller.start()
            defer { controller.stop() }
            _ = controller.prepareForVoiceInput { results.append($0) }
            clock.advance(to: 3000)
            let finishFocus = try #require(focusDone)
            finishFocus(.focused)
            #expect(results == [.ready])
        }
    }

    @Test(arguments: [false, true])
    func tapWaitsForFocusAndRetainsEarlyAudioUnlessReleased(released: Bool) throws {
        try withSettings { settings, _ in
            settings.setAllApplicationIntegrations(enabled: true)
            settings.voiceTapModeEnabled = true
            let model = BridgeAppModel(settings: settings)
            let clock = ControlledTestScheduler()
            var focusDone: ((ApplicationFocusResult) -> Void)?
            var edges: [Bool] = []
            var audio: [[Int16]] = []
            let controller = ApplicationIntegrationController(settings: settings, notifications: NotificationCenter(),
                frontmost: { (ApplicationIntegration.weChat.bundleIdentifier, 42) }, focus: { _, _, done in
                    focusDone = done
                    return ScheduledOperation {}
                }, schedule: clock.voiceSchedule)
            model.applicationIntegrationController = controller
            model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(snapshot: {
                VoiceInputDestinationSnapshot(bundleIdentifier: ApplicationIntegration.weChat.bundleIdentifier,
                    role: "AXTextArea", subrole: "", enabled: true, editable: true, protectedContent: false,
                    semanticText: "chat_input_field")
            })
            let session = VoiceTapSessionController(schedule: clock.voiceSchedule,
                destinationReadiness: { model.prepareIntegratedVoiceInputDestination(completion: $0, schedule: clock.voiceSchedule) },
                setTriggerPressed: { edges.append($0); return true }, enqueueAudio: { audio.append($0) },
                drainAudio: { _, done in done() }, onFailure: { _ in Issue.record("Unexpected failure") })
            controller.start()
            defer { session.shutdown(); controller.stop() }
            session.setEnabled(true)
            #expect(session.startVoice())
            #expect(session.receive([1, 2, 3]))
            #expect(edges.isEmpty && audio.isEmpty)
            if released { #expect(session.stopVoice()) }
            let finishFocus = try #require(focusDone)
            finishFocus(.focused)
            clock.advance(to: 120)
            #expect(edges == (released ? [] : [true, false]))
            #expect(audio == (released ? [] : [[1, 2, 3]]))
            #expect(!model.requiresOrderedVoiceFn)
        }
    }

    @Test func focusAndDestinationShareOneDeadlineWithinAudioCapacity() {
        let clock = ControlledTestScheduler()
        let sequence = VoiceInputPreparationSequence(schedule: clock.voiceSchedule)
        var focusDone: ((VoiceInputDestinationWaitResult) -> Void)?
        var destinationDone: ((VoiceInputDestinationWaitResult) -> Void)?
        var results: [VoiceInputDestinationWaitResult] = []
        var cancelledDestination = false
        let wait = sequence.start(stages: [
            { focusDone = $0; return .waiting(ScheduledOperation {}) },
            { destinationDone = $0; return .waiting(.mainQueueCancellation { cancelledDestination = true }) },
        ], completion: { results.append($0) })
        clock.advance(to: 3500)
        focusDone?(.ready)
        clock.advance(to: 4000)
        #expect(results == [.cancelled(.timedOut)])
        #expect(cancelledDestination)
        destinationDone?(.ready)
        if case let .waiting(operation) = wait { operation.cancel() }
        #expect(results.count == 1)
        #expect(Int(VoiceInputPreparationSequence.maximumWait * 16_000) < VoicePlaybackQueueCapacity.maximumPreRollSamples)
    }

    @Test func cancellingPreparationIsSilentAndDiscardsAllLateCallbacks() {
        let clock = ControlledTestScheduler()
        let sequence = VoiceInputPreparationSequence(schedule: clock.voiceSchedule)
        var done: ((VoiceInputDestinationWaitResult) -> Void)?
        let wait = sequence.start(stages: [{ done = $0; return .waiting(ScheduledOperation {}) }],
            completion: { _ in Issue.record("Owning session cancellation must be silent") })
        if case let .waiting(operation) = wait { operation.cancel() }
        done?(.ready)
        clock.runAll()
    }

    @Test func focusTimeoutNeverClaimsVoiceStartedBeforeDestinationValidationCompletes() throws {
        try withSettings { settings, _ in
            settings.setAllApplicationIntegrations(enabled: true)
            settings.voiceTapModeEnabled = true
            let model = BridgeAppModel(settings: settings)
            let clock = ControlledTestScheduler()
            model.scheduleApplicationIntegrationStatus = clock.voiceSchedule
            let controller = ApplicationIntegrationController(settings: settings, notifications: NotificationCenter(),
                frontmost: { (ApplicationIntegration.weChat.bundleIdentifier, 42) },
                focus: { _, _, _ in ScheduledOperation {} }, schedule: clock.voiceSchedule,
                onStateChange: { model.recordApplicationIntegrationStatus($0) })
            model.applicationIntegrationController = controller
            model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(schedule: clock.voiceSchedule,
                querySnapshot: { _ in })
            var edges: [Bool] = []
            let session = VoiceTapSessionController(schedule: clock.voiceSchedule,
                destinationReadiness: { model.prepareIntegratedVoiceInputDestination(completion: $0, schedule: clock.voiceSchedule) },
                setTriggerPressed: { edges.append($0); return true }, enqueueAudio: { _ in },
                drainAudio: { _, done in done() }, onFailure: { _ in })
            controller.start()
            defer { session.shutdown(); controller.stop() }
            session.setEnabled(true)
            #expect(session.startVoice())
            clock.advance(to: 3000)
            #expect(model.applicationIntegrationStatus == .focusTimedOut)
            #expect(edges.isEmpty)
            clock.advance(to: 4000)
            #expect(model.applicationIntegrationStatus == .cancelled(.timedOut))
            #expect(edges.isEmpty)
        }
    }

    @Test func finalIntegrationFeedbackRequiresAnActualSuccessfulVoiceTrigger() throws {
        try withSettings { settings, _ in
            let model = BridgeAppModel(settings: settings)
            for pending in [ApplicationIntegrationPreparationState.unavailable, .focusTimedOut, .ready] {
                model.recordApplicationIntegrationStatus(pending)
                model.completeApplicationIntegrationVoiceTrigger(started: false)
                #expect(model.applicationIntegrationStatus == .cancelled(.actionFailed))
                model.recordApplicationIntegrationStatus(pending)
                model.completeApplicationIntegrationVoiceTrigger(started: true)
                #expect(model.applicationIntegrationStatus == (pending == .ready ? .voiceTriggered : .voiceTriggeredWithoutFocus))
            }
            model.clearApplicationIntegrationStatus()
        }
    }

    @Test func integrationWaitUsesBoundedPreRollAndRestoresNormalCapacityNextSession() {
        var buffer = CommandVoiceActivationAudioBuffer(maximumSampleCount: 4)
        buffer.begin(maximumSampleCount: 12)
        let bufferedDuringFocus = buffer.appendIfWaiting(Array(1...10))
        #expect(bufferedDuringFocus)
        #expect(buffer.drain() == Array(1...10))
        buffer.begin()
        let bufferedNormally = buffer.appendIfWaiting(Array(1...10))
        #expect(bufferedNormally)
        #expect(buffer.drain() == [7, 8, 9, 10])
    }

    let window = CGRect(x: 0, y: 0, width: 1000, height: 800)
}
