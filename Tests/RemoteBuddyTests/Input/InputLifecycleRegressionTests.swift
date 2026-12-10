import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Input lifecycle regressions")
@MainActor
struct InputLifecycleRegressionTests {
    private final class Probe {}
    private func defaults() -> UserDefaults {
        EphemeralUserDefaults()
    }

    @Test func accessibilityTimeoutFailureIsReportedWithoutRetries() {
        var attempts = 0
        var messages: [String] = []
        let result = AccessibilityMessaging.configureTimeout(
            install: { attempts += 1; return .invalidUIElement }, reportFailure: { messages.append($0) })
        #expect(result == .invalidUIElement)
        #expect(attempts == 1)
        #expect(messages == ["AX TIMEOUT configuration_failed code=\(result.rawValue)"])
        messages.removeAll()
        let successful = AccessibilityMessaging.configureTimeout(install: { .success }, reportFailure: { messages.append($0) })
        #expect(successful == .success)
        #expect(messages.isEmpty)
    }

    @Test func interruptedMonitoringRecoversEvenWhenCachedPermissionsNeverChanged() {
        for granted in [false, true] {
            let snapshot = HIDPermissionSnapshot(inputMonitoringGranted: granted, accessibilityGranted: granted)
            let shouldRecover = HIDPermissionRecoveryPolicy.shouldReapplySettings(
                started: true, monitoringInterrupted: true,
                previous: snapshot, current: snapshot)
            #expect(shouldRecover == granted)
        }
    }

    @Test func systemDisabledSharedFilterAlsoStopsDeviceMappings() {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        let model = BridgeAppModel(settings: settings)
        let monitor = HIDRemoteMonitor(settings: settings, profileID: nil,
            eventSuppressor: model.hidEventSuppressor, ownsEventSuppressor: false,
            runtimePermissions: { true }, actionPerformer: { _, _, _ in true }, diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: UUID())
        var resets = 0
        monitor.onInputReset = { _ in resets += 1 }
        model.hidMonitors["test"] = monitor
        model.remoteInput.activeRemoteButtons = [.right]
        model.hidEventSuppressor.onSystemDisabled?()
        #expect(resets == 1)
        #expect(model.hidMonitors.isEmpty)
        #expect(model.remoteInput.activeRemoteButtons.isEmpty)
        #expect(model.hidMonitoringInterrupted)
        // UI messages can change independently; recovery uses the explicit interruption flag.
        model.hidStatus = LocalizedMessage("button_mapping.status.disabled")
        let granted = HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
        #expect(HIDPermissionRecoveryPolicy.shouldReapplySettings(
            started: true,
            monitoringInterrupted: model.hidMonitoringInterrupted, previous: granted, current: granted))
        monitor.onInputReset = nil
    }

    @Test(arguments: [VoiceKeyMode.function, .leftCommand, .rightOption])
    func deniedVoiceReleaseKeepsLatchUntilSuccessfulRetry(mode: VoiceKeyMode) {
        let values = defaults()
        let model = BridgeAppModel(settings: AppSettings(defaults: values))
        _ = model.voiceKeyLatch.transition(streaming: true)
        model.heldVoiceKeyMode = mode
        var attempts = 0
        let denied = model.releaseVoiceKeyIfNeeded { actualMode in
            attempts += 1
            #expect(actualMode == mode)
            return false
        }
        #expect(!denied)
        #expect(attempts == 1)
        #expect(model.voiceKeyLatch.isHeld)
        #expect(model.heldVoiceKeyMode == mode)
        let recovered = model.releaseVoiceKeyIfNeeded { _ in attempts += 1; return true }
        #expect(recovered)
        #expect(attempts == 2)
        #expect(!model.voiceKeyLatch.isHeld)
        #expect(model.heldVoiceKeyMode == nil)
    }

    @Test func deniedFilterStartDoesNotCreateTapAndClearsPendingSuppression() throws {
        let filter = KeyboardEventSuppressor(uptime: { 0 }, permissionsGranted: { false })
        filter.arm(button: .right, edge: .down)
        #expect(!filter.start())
        #expect(!filter.isRunning)
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 124, keyDown: true))
        #expect(!filter.handle(type: .keyDown, event: event))
    }

    @Test func accessibilityTraversalStopsOnEitherNodeOrTimeBudget() {
        var now: TimeInterval = 10
        var budget = AccessibilityTraversalBudget(maximumNodes: 2, uptime: { now })
        func admit() -> Bool { budget.admitNode() }
        #expect(admit())
        #expect(admit())
        #expect(!admit())
        budget = AccessibilityTraversalBudget(maximumNodes: 5_000, uptime: { now })
        #expect(admit())
        now = 11
        #expect(!admit())
        now = 100
        #expect(!admit())
    }

    @Test(arguments: [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput])
    func tapRecoveryReturnsBeforePermissionChecksAndDoesNotReviveStoppedPorts(type: CGEventType) {
        var work: [() -> Void] = []
        var current = true
        var permissionChecks = 0, enables = 0, stops = 0
        EventTapPort.deferRecovery(type: type, dispatch: { work.append($0) },
            isCurrent: { current }, permissionsGranted: { permissionChecks += 1; return true },
            enable: { enables += 1 }, stop: { stops += 1 })
        #expect(permissionChecks == 0 && enables == 0 && stops == 0)
        current = false
        work.removeFirst()()
        #expect(permissionChecks == 0 && enables == 0 && stops == 0)
    }

    @Test(arguments: [false, true])
    func bothTapDisableNotificationsRecoverOnlyWithPermission(granted: Bool) {
        var work: [() -> Void] = []
        var enables = 0, stops = 0, checks = 0
        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            EventTapPort.deferRecovery(type: type, dispatch: { work.append($0) },
                isCurrent: { true }, permissionsGranted: { checks += 1; return granted },
                enable: { enables += 1 }, stop: { stops += 1 })
            work.removeFirst()()
        }
        #expect(checks == 2)
        #expect(enables == (granted ? 2 : 0))
        #expect(stops == (granted ? 0 : 2))
    }

    @Test func revokedPermissionsClearSharedFilterBeforeInputReset() throws {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        var granted = true
        let filter = KeyboardEventSuppressor(uptime: { 0 })
        let monitor = HIDRemoteMonitor(settings: settings, profileID: nil,
            eventSuppressor: filter, ownsEventSuppressor: false, runtimePermissions: { granted },
            actionPerformer: { _, _, _ in true }, diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: UUID())
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 124, keyDown: true))
        filter.arm(button: .right, edge: .down)
        #expect(filter.handle(type: .keyDown, event: event))
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(filter.handle(type: .keyDown, event: event))
        var resets = 0
        var interruptions = 0
        monitor.onMonitoringInterrupted = { interruptions += 1 }
        monitor.onInputReset = { _ in
            resets += 1
            #expect(!filter.handle(type: .keyDown, event: event))
        }
        granted = false
        monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
        #expect(resets == 1)
        #expect(interruptions == 1)
    }

    @Test func failedFnReleaseDoesNotReportCleanupCompleteOrReenter() {
        var operations: [() -> Void] = []
        var allowRelease = false
        var callbacks = 0
        let session = VoiceTapSessionController(
            startDelay: 0, tapDuration: 0,
            schedule: { _, operation in
                operations.append(operation)
                return ScheduledOperation(cancellation: {})
            },
            setTriggerPressed: { pressed in pressed || allowRelease },
            enqueueAudio: { _ in }, drainAudio: { _, completion in completion() },
            onFailure: { _ in }
        )
        session.setEnabled(true)
        #expect(session.startVoice())
        operations.removeFirst()()
        operations.removeFirst()()
        #expect(session.requiresCleanupBeforeMapping)
        session.setEnabled(false) { _ in callbacks += 1 }
        #expect(callbacks == 0)
        allowRelease = true
        session.suspend()
        #expect(callbacks == 1)
        #expect(!session.requiresCleanupBeforeMapping)
    }

    @Test func mixedReportDeliversReleaseDespiteRejectedNewPress() {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        for button in RemoteButton.allCases {
            settings.setAction(.escape, for: button, trigger: .singleClick)
        }
        let profile = UUID()
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            runtimePermissions: { true }, actionPerformer: { _, _, _ in false }, diagnosticLogger: { _ in })
        var releases: [RemoteButton] = []
        monitor.onRuntimeButton = { _, button, edge in
            if edge == .release { releases.append(button) }
            return false
        }
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: profile)
        func report(_ button: RemoteButton) {
            let usage = button.hidUsage
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
        }
        report(.up)
        report(.right)
        #expect(releases == [.up])
        monitor.disconnectSimulatedDevice()
    }

    @Test func stoppedMonitorDoesNotDispatchRemainingPressesInSameReport() {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        for button in RemoteButton.allCases {
            settings.setAction(.escape, for: button, trigger: .singleClick)
        }
        var allowed = true
        let profile = UUID()
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            runtimePermissions: { allowed }, actionPerformer: { _, _, _ in allowed = false; return false },
            diagnosticLogger: { _ in })
        var presses: [RemoteButton] = []
        monitor.onRuntimeButton = { _, button, edge in
            if edge == .press { presses.append(button) }
            return false
        }
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: profile)
        let usages = [RemoteButton.up.hidUsage, RemoteButton.right.hidUsage].sorted()
        let bytes = usages.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
        monitor.handleSimulatedReport(reportID: 1, data: Data(bytes))
        #expect(presses.count == 1)
    }

    @Test(arguments: [false, true])
    func appSwitcherNavigationOwnsNativeArrowsOnUnseizedDevice(delayedNativeEvents: Bool) throws {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        settings.setAction(.appSwitcher, for: .tv)
        settings.setAction(.arrowRight, for: .right)
        settings.setAction(.arrowLeft, for: .left)
        // This exercises delivery order, not wall-clock expiry. AppKit event
        // creation can exceed the pending window on a busy UI/build machine.
        let filter = KeyboardEventSuppressor(uptime: { 0 })
        var selections: [UInt16] = []
        let profile = UUID()
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            eventSuppressor: filter, ownsEventSuppressor: false,
            runtimePermissions: { true }, nativeSuppressionAvailable: { true },
            diagnosticLogger: { _ in },
            appSwitcherKeyStatePoster: { code, down, _ in
                if down && (code == 123 || code == 124) { selections.append(code) }
                return true
            },
            appSwitcherHardwareFlags: { [] })
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: profile, isSeized: false)
        func report(_ button: RemoteButton?) {
            let usage = button?.hidUsage ?? 0
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
        }
        report(.tv)
        report(nil)
        for (button, code): (RemoteButton, UInt16) in [(.right, 124), (.left, 123), (.right, 124)] {
            report(button)
            // An identical held report must not inject a second navigation step.
            report(button)
            let nativeDown = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
            if delayedNativeEvents { report(nil) }
            #expect(filter.handle(type: .keyDown, event: nativeDown))
            if !delayedNativeEvents { report(nil) }
            nativeDown.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
            #expect(filter.handle(type: .keyDown, event: nativeDown))
            let nativeUp = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false))
            #expect(filter.handle(type: .keyUp, event: nativeUp))
        }
        #expect(selections == [124, 123, 124])
        monitor.disconnectSimulatedDevice()
    }

    @Test func rejectedActionDoesNotDisableMonitorWhilePermissionsRemainValid() {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        let profile = UUID()
        var actions: [RemoteButton] = []
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            runtimePermissions: { true }, actionPerformer: { button, _, _ in
                actions.append(button)
                return button != .right
            }, diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: profile)
        for button: RemoteButton? in [.right, nil, .left] {
            let usage = button?.hidUsage ?? 0
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
        }
        #expect(actions == [.right, .left])
        monitor.disconnectSimulatedDevice()
    }

    @Test func physicalKeyUpIsNeverConsumedAfterItsDownPassed() throws {
        let filter = KeyboardEventSuppressor()
        let down = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 50, keyDown: true))
        let up = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 50, keyDown: false))
        filter.arm(nativeEvents: [.keyboard(keyCode: 50)], edge: .down)
        #expect(filter.handle(type: .keyDown, event: down))
        filter.arm(nativeEvents: [.keyboard(keyCode: 50)], edge: .up)
        #expect(!filter.handle(type: .keyDown, event: down))
        #expect(!filter.handle(type: .keyUp, event: up))
    }

    @Test func unpairedReleaseAndExpiredHoldPass() throws {
        var now = 0.0
        let filter = KeyboardEventSuppressor(uptime: { now })
        let up = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 50, keyDown: false))
        filter.arm(nativeEvents: [.keyboard(keyCode: 50)], edge: .up)
        #expect(!filter.handle(type: .keyUp, event: up))
        let down = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 50, keyDown: true))
        filter.arm(nativeEvents: [.keyboard(keyCode: 50)], edge: .down)
        #expect(filter.handle(type: .keyDown, event: down))
        now = 31
        down.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(!filter.handle(type: .keyDown, event: down))
    }

    @Test func restartWizardClearsPriorValidationHistory() throws {
        let values = defaults()
        let binding = VoiceToolUserBinding(tool: .weixin, shortcut: .function,
            gestureMode: .hold, source: .manuallyConfirmed, validationState: .verified)
        values.set(try JSONEncoder().encode(binding), forKey: "onboarding.verifiedVoiceBinding")
        let settings = AppSettings(defaults: values)
        #expect(settings.verifiedVoiceToolBinding != nil)
        settings.completeOnboarding()
        settings.recordFirstUseEvent(.completed, step: .voiceTrigger)
        settings.restartOnboarding()
        #expect(!settings.isOnboardingComplete)
        #expect(settings.firstUseEvents.isEmpty)
        #expect(settings.verifiedVoiceToolBinding == nil)
    }

    @Test func recorderIgnoresReleaseOfModifierHeldBeforeOpening() throws {
        var captured: [CustomKeyboardShortcut] = []
        let recorder = ShortcutCaptureMonitor(onCapture: { captured.append($0) },
            accessibilityTrusted: { true }, modifierIsPressed: { $0 == 55 }, dispatchCallback: { $0() })
        recorder.resetCaptureState()
        let command = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: true))
        command.type = .flagsChanged
        command.flags = []
        #expect(recorder.handle(type: .flagsChanged, event: command))
        #expect(captured.isEmpty)
        command.flags = .maskCommand
        #expect(recorder.handle(type: .flagsChanged, event: command))
        #expect(captured.isEmpty)
        let x = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 7, keyDown: true))
        x.flags = .maskCommand
        #expect(recorder.handle(type: .keyDown, event: x))
        #expect(captured.count == 1)
        #expect(captured.first?.keyCode == 7)
    }

    @Test func duplicateModifierPressAndTwoSidedChordCannotCaptureAStandaloneKey() throws {
        var captured: [CustomKeyboardShortcut] = []
        let recorder = ShortcutCaptureMonitor(onCapture: { captured.append($0) },
            modifierIsPressed: { _ in false }, dispatchCallback: { $0() })
        func send(_ code: CGKeyCode, _ flags: CGEventFlags) throws {
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
            event.type = .flagsChanged
            event.flags = flags
            #expect(recorder.handle(type: .flagsChanged, event: event))
        }
        let left = CGEventFlags.maskCommand.union(CGEventFlags(rawValue: 0x08))
        let right = CGEventFlags.maskCommand.union(CGEventFlags(rawValue: 0x10))
        try send(55, left)
        try send(55, left)
        #expect(captured.isEmpty)
        try send(54, left.union(right))
        try send(55, right)
        try send(54, [])
        #expect(captured.isEmpty)
        try send(54, right)
        try send(54, [])
        #expect(captured == [StandaloneKeyboardModifier.rightCommand.shortcut])
    }

    @Test func mediaReleasePassesAfterFreshMediaDown() throws {
        let filter = KeyboardEventSuppressor(uptime: { 0 })
        func event(_ state: Int) throws -> CGEvent {
            let ns = try #require(NSEvent.otherEvent(with: .systemDefined, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                subtype: 8, data1: state << 8, data2: -1))
            return try #require(ns.cgEvent)
        }
        let down = try event(0xA), up = try event(0xB)
        let type = CGEventType(rawValue: 14)!
        filter.arm(nativeEvents: [.systemKey(type: 0)], edge: .down)
        #expect(filter.handle(type: type, event: down))
        filter.arm(nativeEvents: [.systemKey(type: 0)], edge: .up)
        #expect(!filter.handle(type: type, event: down))
        #expect(!filter.handle(type: type, event: up))
    }

    @Test func volumeActionsUseInjectedPoster() {
        var keys: [Int32] = []
        for action: ButtonAction in [.volumeUp, .volumeDown, .volumeMute, .playPause] {
            #expect(KeyboardInjector.send(action, accessibilityTrusted: { true }, systemKeyPoster: { keys.append($0) }))
        }
        #expect(keys == [0, 1, 7, 16])
    }

    @Test func mappingJournalSurvivesRestartAndOfflineRestore() {
        let values = defaults()
        let original = HIDUsageMapping(source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source, destination: 99)
        var mappings = [original]
        var online = true
        let provider = { () -> [RemoteHIDMappingService] in
            guard online else { return [] }
            return [.init(registryID: 123, readMappings: { mappings }, setMappings: { mappings = $0; return true })]
        }
        let first = RemoteHIDKeyMapper(serviceProvider: provider, recoveryDefaults: values, bootID: "boot-test")
        #expect(first.apply())
        let restarted = RemoteHIDKeyMapper(serviceProvider: provider, recoveryDefaults: values, bootID: "boot-test")
        online = false
        restarted.restore()
        online = true
        let reconnected = RemoteHIDKeyMapper(serviceProvider: provider, recoveryDefaults: values, bootID: "boot-test")
        reconnected.restore()
        #expect(mappings == [original])
    }

    @Test func restorationPreservesLaterUserMappings() {
        let foreignVoice = HIDUsageMapping(source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source, destination: 101)
        let foreignPower = HIDUsageMapping(source: RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey.source, destination: 102)
        #expect(RemoteHIDKeyMappingPolicy.restoring(originalVoiceMapping: nil,
            originalPowerMapping: nil, in: [foreignVoice, foreignPower]) == [foreignVoice, foreignPower])
    }

    @Test func mappingJournalDoesNotCrossSystemBoots() {
        let values = defaults()
        let source = RemoteHIDKeyMappingPolicy.remoteVoiceKey.source
        var mappings = [HIDUsageMapping(source: source, destination: 99)]
        let provider = { [RemoteHIDMappingService(registryID: 123,
            readMappings: { mappings }, setMappings: { mappings = $0; return true })] }
        let previous = RemoteHIDKeyMapper(serviceProvider: provider, recoveryDefaults: values, bootID: "old")
        #expect(previous.apply())
        mappings = [HIDUsageMapping(source: source, destination: 42)]
        let nextBoot = RemoteHIDKeyMapper(serviceProvider: provider, recoveryDefaults: values, bootID: "new")
        #expect(nextBoot.apply())
        nextBoot.restore()
        #expect(mappings == [HIDUsageMapping(source: source, destination: 42)])
    }

    @Test func oneShotAndCancelledTimersReleaseCallbackCaptures() async throws {
        var probe: Probe? = Probe()
        weak let observed = probe
        let handle = DispatchHIDRemoteScheduler().schedule(afterMilliseconds: 0, repeatingEveryMilliseconds: nil) { [retained = probe!] in
            withExtendedLifetime(retained) {}
        }
        probe = nil
        try await waitForTestCondition("one-shot timer releases captured probe") { observed == nil }
        #expect(observed == nil)
        withExtendedLifetime(handle) {}
        var second: Probe? = Probe()
        weak let secondObserved = second
        var task: HIDRemoteScheduledTask? = DispatchHIDRemoteScheduler().schedule(afterMilliseconds: 1000, repeatingEveryMilliseconds: 10) { [retained = second!] in
            withExtendedLifetime(retained) {}
        }
        second = nil
        withExtendedLifetime(task) {}
        task = nil
        try await waitForTestCondition("cancelled timer releases captured probe") { secondObserved == nil }
        #expect(secondObserved == nil)
    }

    @Test func sharedAppSwitcherCoordinatesAcrossRemotesAndSuppressesNativeArrows() throws {
        struct PostedKeyEvent: Equatable {
            let code: CGKeyCode
            let down: Bool
            let command: Bool
        }
        let values = defaults()
        let settings = AppSettings(defaults: values)
        let remoteAProfile = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let remoteBProfile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.setBaseBinding(
            .init(action: .appSwitcher, shortcut: nil),
            for: .home,
            trigger: .singleClick,
            profileID: remoteAProfile
        )
        settings.setBaseBinding(
            .init(action: .arrowRight, shortcut: nil),
            for: .right,
            trigger: .singleClick,
            profileID: remoteBProfile
        )
        settings.setBaseBinding(
            .init(action: .arrowLeft, shortcut: nil),
            for: .left,
            trigger: .singleClick,
            profileID: remoteBProfile
        )

        let clock = ControlledTestScheduler()
        let filter = KeyboardEventSuppressor(uptime: { 0 })
        var postedEvents: [PostedKeyEvent] = []
        var logs: [String] = []
        let session = KeyboardInjector.AppSwitcherSession(
            hardwareFlags: { [] },
            keyStatePoster: { code, down, flags, _ in
                postedEvents.append(PostedKeyEvent(code: code, down: down, command: flags.contains(.maskCommand)))
                return true
            },
            scheduleRelease: clock.voiceSchedule
        )
        let coordinator = HIDAppSwitcherCoordinator(
            session: session,
            scheduler: clock,
            frontmostBundleIdentifier: { "test.editor" },
            switcherHUDVisible: { true },
            diagnosticLogger: { logs.append($0) }
        )
        let monitorA = HIDRemoteMonitor(
            settings: settings,
            enabledFamilies: [.xiaomi, .googleATVV],
            profileID: remoteAProfile,
            eventSuppressor: filter,
            ownsEventSuppressor: false,
            scheduler: clock,
            runtimePermissions: { true },
            nativeSuppressionAvailable: { true },
            frontmostBundleIdentifier: { "test.editor" },
            diagnosticLogger: { logs.append($0) },
            appSwitcherCoordinator: coordinator
        )
        let monitorB = HIDRemoteMonitor(
            settings: settings,
            profileID: remoteBProfile,
            eventSuppressor: filter,
            ownsEventSuppressor: false,
            scheduler: clock,
            runtimePermissions: { true },
            nativeSuppressionAvailable: { true },
            frontmostBundleIdentifier: { "test.editor" },
            diagnosticLogger: { logs.append($0) },
            appSwitcherCoordinator: coordinator
        )
        monitorA.connectSimulatedDevice(fingerprint: "remote-a", profileID: remoteAProfile, isSeized: true)
        monitorB.connectSimulatedDevice(fingerprint: "remote-b", profileID: remoteBProfile, isSeized: false)
        defer {
            monitorA.disconnectSimulatedDevice()
            monitorB.disconnectSimulatedDevice()
        }

        func send(_ monitor: HIDRemoteMonitor, _ button: RemoteButton?) {
            let usage = button?.hidUsage ?? 0
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
        }

        // Remote A opens the app switcher.
        send(monitorA, .home)
        send(monitorA, nil)
        #expect(coordinator.isActive)

        // Advance near the initial timeout, then navigate with Remote B; B must own native arrows
        // (no passthrough) and refresh the shared timeout.
        clock.advance(to: HIDRemoteTiming.appSwitcherTimeoutMilliseconds - 1_000)
        #expect(coordinator.isActive)

        postedEvents.removeAll()
        send(monitorB, .right)
        let rightDown = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 124, keyDown: true))
        #expect(filter.handle(type: .keyDown, event: rightDown))
        send(monitorB, nil)
        let rightUp = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 124, keyDown: false))
        #expect(filter.handle(type: .keyUp, event: rightUp))

        // Initial deadline passes; shared timeout was refreshed by Remote B's navigation.
        clock.advance(to: HIDRemoteTiming.appSwitcherTimeoutMilliseconds + 1_000)
        #expect(coordinator.isActive)

        send(monitorB, .left)
        let leftDown = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 123, keyDown: true))
        #expect(filter.handle(type: .keyDown, event: leftDown))
        send(monitorB, nil)
        let leftUp = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 123, keyDown: false))
        #expect(filter.handle(type: .keyUp, event: leftUp))

        #expect(postedEvents == [
            PostedKeyEvent(code: 124, down: true, command: true),
            PostedKeyEvent(code: 124, down: false, command: true),
            PostedKeyEvent(code: 123, down: true, command: true),
            PostedKeyEvent(code: 123, down: false, command: true),
        ])
        #expect(!logs.contains { $0.contains("HID NATIVE PASSTHROUGH") })

        // Remote B confirms the switcher; Option is held to unminimize before Command releases.
        postedEvents.removeAll()
        send(monitorB, .ok)
        send(monitorB, nil)
        #expect(!coordinator.isActive)
        #expect(postedEvents == [
            PostedKeyEvent(code: KeyboardInjector.AppSwitcherSession.leftOptionKeyCode, down: true, command: true),
        ])
        clock.advance(to: clock.now + 200)
        #expect(postedEvents == [
            PostedKeyEvent(code: KeyboardInjector.AppSwitcherSession.leftOptionKeyCode, down: true, command: true),
            PostedKeyEvent(code: 55, down: false, command: false),
            PostedKeyEvent(code: KeyboardInjector.AppSwitcherSession.leftOptionKeyCode, down: false, command: false),
        ])

        send(monitorB, .right)
        send(monitorB, nil)
        #expect(logs.contains { $0.contains("HID NATIVE PASSTHROUGH button=right action=arrowRight") })
    }

    @Test func nonOwnerMonitorResetDoesNotCancelActiveAppSwitcher() {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        let remoteAProfile = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let remoteBProfile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.setBaseBinding(
            .init(action: .appSwitcher, shortcut: nil),
            for: .home,
            trigger: .singleClick,
            profileID: remoteAProfile
        )

        let clock = ControlledTestScheduler()
        let coordinator = HIDAppSwitcherCoordinator(
            session: KeyboardInjector.AppSwitcherSession(
                hardwareFlags: { [] },
                keyStatePoster: { _, _, _, _ in true }
            ),
            scheduler: clock,
            frontmostBundleIdentifier: { "test.editor" },
            switcherHUDVisible: { true },
            diagnosticLogger: { _ in }
        )
        let monitorA = HIDRemoteMonitor(
            settings: settings,
            enabledFamilies: [.xiaomi, .googleATVV],
            profileID: remoteAProfile,
            scheduler: clock,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { "test.editor" },
            diagnosticLogger: { _ in },
            appSwitcherCoordinator: coordinator
        )
        let monitorB = HIDRemoteMonitor(
            settings: settings,
            profileID: remoteBProfile,
            scheduler: clock,
            runtimePermissions: { true },
            frontmostBundleIdentifier: { "test.editor" },
            diagnosticLogger: { _ in },
            appSwitcherCoordinator: coordinator
        )
        monitorA.connectSimulatedDevice(fingerprint: "remote-a", profileID: remoteAProfile, isSeized: true)
        monitorB.connectSimulatedDevice(fingerprint: "remote-b", profileID: remoteBProfile, isSeized: false)

        let homeUsage = RemoteButton.home.hidUsage
        monitorA.handleSimulatedReport(reportID: 1, data: Data([UInt8(homeUsage & 255), UInt8(homeUsage >> 8)]))
        monitorA.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
        #expect(coordinator.isActive)

        // Disconnecting or resetting the idle second remote leaves Remote A's switcher active.
        monitorB.disconnectSimulatedDevice()
        #expect(coordinator.isActive)

        // Disconnecting the owning remote cleans up the active switcher.
        monitorA.disconnectSimulatedDevice()
        #expect(!coordinator.isActive)
    }

    @Test @MainActor func bridgeAppModelSharesAppSwitcherCoordinatorAcrossHIDMonitors() throws {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let xiaomiID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let googleID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let monitorA = model.makeHIDMonitor(profileID: xiaomiID, targetFingerprint: "fp-a", runtimePermissions: { true })
        let monitorB = model.makeHIDMonitor(profileID: googleID, targetFingerprint: "fp-b", runtimePermissions: { true })
        #expect(monitorA.appSwitcherCoordinator === model.appSwitcherCoordinator)
        #expect(monitorB.appSwitcherCoordinator === model.appSwitcherCoordinator)
    }

    @Test @MainActor func cancelPendingButtonActionsCleansActiveUsagesAndTimers() throws {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        var activeButtonsHistory: [Set<RemoteButton>] = []
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profile,
            runtimePermissions: { true },
            actionPerformer: { _, _, _ in true }
        )
        monitor.onActiveButtons = { _, buttons in
            activeButtonsHistory.append(buttons)
        }
        monitor.connectSimulatedDevice(fingerprint: "test-fp", profileID: profile, isSeized: false)
        defer { monitor.disconnectSimulatedDevice() }

        let okUsage = RemoteButton.ok.hidUsage
        monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(okUsage & 255), UInt8(okUsage >> 8)]))
        #expect(monitor.activeUsages.contains(okUsage))

        monitor.cancelPendingButtonActions()
        #expect(monitor.activeUsages.isEmpty)
        #expect(monitor.usageExpiryTimers.isEmpty)
        #expect(monitor.usageHardCeilingTimers.isEmpty)
        #expect(activeButtonsHistory.last?.isEmpty == true)
    }

    @Test @MainActor func bridgeAppModelCancelAllScheduledWorkCleansTimers() throws {
        let values = defaults()
        let settings = AppSettings(defaults: values)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.completedUpdateHIDRecoveryWorkItem = DispatchWorkItem {}
        model.hidFilterRetryWorkItem = DispatchWorkItem {}
        model.cancelAllScheduledWork(reason: "test")
        #expect(model.completedUpdateHIDRecoveryWorkItem == nil)
        #expect(model.hidFilterRetryWorkItem == nil)
    }

    @Test @MainActor func reselectingActiveProfileDoesNotReloadMappingsOrCancelAppSwitcher() {
        struct KeyEvent: Equatable {
            let code: CGKeyCode
            let down: Bool
            let command: Bool
        }
        let values = defaults()
        let settings = AppSettings(defaults: values)
        let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.setBaseBinding(.init(action: .appSwitcher, shortcut: nil), for: .home, trigger: .singleClick, profileID: profile)
        settings.selectRemoteProfile(profile)

        var settingsChanges = 0
        let cancellable = settings.objectWillChange.sink { _ in settingsChanges += 1 }
        defer { cancellable.cancel() }

        let clock = ControlledTestScheduler()
        var postedEvents: [KeyEvent] = []
        let coordinator = HIDAppSwitcherCoordinator(
            session: KeyboardInjector.AppSwitcherSession(
                hardwareFlags: { [] },
                keyStatePoster: { code, down, flags, _ in
                    postedEvents.append(KeyEvent(code: code, down: down, command: flags.contains(.maskCommand)))
                    return true
                },
                scheduleRelease: clock.voiceSchedule
            ),
            scheduler: clock,
            frontmostBundleIdentifier: { "test.editor" },
            switcherHUDVisible: { true },
            diagnosticLogger: { _ in }
        )

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.appSwitcherCoordinator = coordinator
        let monitor = HIDRemoteMonitor(
            settings: settings,
            enabledFamilies: [.xiaomi, .googleATVV],
            profileID: profile,
            scheduler: clock,
            runtimePermissions: { true },
            nativeSuppressionAvailable: { true },
            actionPerformer: { _, _, _ in true },
            appSwitcherCoordinator: coordinator
        )
        var inputResets = 0
        monitor.onInputReset = { (_: UUID?) in inputResets += 1 }
        monitor.onButtonPressed = { resolvedProfile, _, _ in
            guard let resolvedProfile else { return nil }
            model.selectRemoteProfile(resolvedProfile)
            return (resolvedProfile, true)
        }
        monitor.connectSimulatedDevice(fingerprint: "fp-reselect", profileID: profile, isSeized: true)
        defer { monitor.disconnectSimulatedDevice() }
        // Connect resets once up front; reselecting the active profile afterwards must not reset again.
        inputResets = 0

        // G9N9N consumer control report 2 uses consumer usages: Home (0x0223), Right (0x0045).
        monitor.handleSimulatedGoogleReport(reportID: 2, data: Data([0x02, 0x23, 0x02]), source: "device", origin: .iohid)
        monitor.handleSimulatedGoogleReport(reportID: 2, data: Data([0x02, 0x00, 0x00]), source: "device", origin: .iohid)
        #expect(coordinator.isActive)

        model.selectRemoteProfile(profile)
        settings.selectRemoteProfile(profile)
        monitor.handleSimulatedGoogleReport(reportID: 2, data: Data([0x02, 0x45, 0x00]), source: "device", origin: .iohid)
        monitor.handleSimulatedGoogleReport(reportID: 2, data: Data([0x02, 0x00, 0x00]), source: "device", origin: .iohid)

        #expect(settingsChanges == 0)
        #expect(inputResets == 0)
        #expect(coordinator.isActive)
        #expect(Array(postedEvents.suffix(2)) == [
            KeyEvent(code: 124, down: true, command: true),
            KeyEvent(code: 124, down: false, command: true),
        ])
    }
}

@Suite("Inactive session input isolation") @MainActor
struct InactiveSessionInputTests {
    @Test(arguments: [SystemAudioLifecycleEvent.sessionDidResignActive, .screenDidSleep, .systemWillSleep])
    func suspensionRejectsNewInputAndAllowsKeyCleanup(event: SystemAudioLifecycleEvent) throws {
        let defaults = EphemeralUserDefaults()
        let model = BridgeAppModel(settings: AppSettings(defaults: defaults))
        var edges: [Bool] = []
        #expect(model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, down in edges.append(down); return true }))
        model.audio.suspensionState.apply(event)
        #expect(!model.canAcceptNewVoiceSession())
        #expect(!model.performExternalConfiguredAction(.init(action: .arrowRight, shortcut: nil)))
        #expect(!model.performInternalAction(.openCommonPhrases))
        #expect(model.updateVoiceKeyState(streaming: false, forceSoftware: true,
            keySetter: { _, down in edges.append(down); return true }))
        #expect(!model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, down in edges.append(down); return true }))
        #expect(edges == [true, false])
        let resume: SystemAudioLifecycleEvent = event == .sessionDidResignActive ? .sessionDidBecomeActive
            : (event == .screenDidSleep ? .screenDidWake : .systemDidWake)
        model.audio.suspensionState.apply(resume)
        #expect(model.canAcceptNewVoiceSession())
    }
}

@Suite("Scroll window targeting")
struct ScrollWindowTargetTests {
    @Test func windowServerSnapshotTargetsTheFrontmostProcessWithoutAX() {
        func window(_ pid: Int, _ layer: Int, _ frame: CGRect) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
             kCGWindowBounds as String: frame.dictionaryRepresentation]
        }
        let frame = CGRect(x: 100, y: 200, width: 400, height: 300)
        let result = KeyboardInjector.frontmostWindowFrame(windowInfo: [
            window(42, 0, frame), window(99, 0, CGRect(x: 0, y: 0, width: 2000, height: 2000)),
            window(42, 1, CGRect(x: 0, y: 0, width: 2000, height: 2000))
        ], processIdentifier: 42)
        #expect(result == frame)
        #expect(KeyboardInjector.scrollTargetLocation(windowFrame: result, mouseLocation: .zero)
            == CGPoint(x: 300, y: 350))
        #expect(KeyboardInjector.scrollTargetLocation(windowFrame: nil, mouseLocation: .init(x: 5, y: 6))
            == CGPoint(x: 5, y: 6))
    }
}

@Suite("Session and input integration") @MainActor
struct SessionInputIntegrationTests {
    @Test func deactivationDuringInputSourceActivationCannotPostFnAndRequiresAllResumeEvents() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setOnboardingVoiceTool(.weixin)
        settings.voiceKeyMode = .function
        let model = BridgeAppModel(settings: settings)
        var source = "previous"
        var posts: [Bool] = []
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .weixin }, prepareInputSource: { _ in .selected },
            currentInputSourceID: { source }, restoreInputSource: { source = $0; return .selected },
            waitForInputSourceActivation: { target, _, _, done in
                source = target
                model.handleSystemAudioLifecycle(.sessionDidResignActive)
                model.handleSystemAudioLifecycle(.screenDidSleep)
                done(true) // The external activation succeeded after suspension.
            }, installMonitor: { _ in nil }, logger: { _ in })
        let started = model.updateVoiceKeyState(streaming: true, forceSoftware: true,
            keySetter: { _, down in posts.append(down); return true })
        #expect(!started)
        #expect(posts.isEmpty)
        #expect(!model.voiceKeyLatch.isHeld)
        model.handleSystemAudioLifecycle(.screenDidWake)
        #expect(!model.canAcceptNewVoiceSession())
        #expect(!model.performInternalAction(.openCommonPhrases))
        model.handleSystemAudioLifecycle(.sessionDidBecomeActive)
        #expect(model.canAcceptNewVoiceSession())
        #expect(!model.voiceKeyActivationInProgress)
    }
}

@Suite("Input capture and filter lifecycle")
@MainActor
struct InputCaptureAndFilterLifecycleTests {
    @Test func disabledCaptureNotifiesPromptAndCancelsQueuedKeys() throws {
        var pending: [() -> Void] = []
        var captures = 0
        var failures: [ShortcutCaptureStartFailure] = []
        let monitor = ShortcutCaptureMonitor(onCapture: { _ in captures += 1 },
            onUnavailable: { failures.append($0) }, accessibilityTrusted: { false },
            modifierIsPressed: { _ in false }, dispatchCallback: { pending.append($0) })
        monitor.resetCaptureState()
        let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 7, keyDown: true))
        #expect(monitor.handle(type: .keyDown, event: key))
        #expect(!monitor.handle(type: .tapDisabledByTimeout, event: key))
        pending.forEach { $0() }
        #expect(captures == 0)
        #expect(failures == [.accessibilityPermissionRequired])
    }

    @Test(arguments: [false, true])
    func cancelledRecorderDiscardsQueuedCapture(reset: Bool) throws {
        var pending: [() -> Void] = []
        var captured: [CustomKeyboardShortcut] = []
        let monitor = ShortcutCaptureMonitor(onCapture: { captured.append($0) },
            accessibilityTrusted: { true }, modifierIsPressed: { _ in false },
            dispatchCallback: { pending.append($0) })
        monitor.resetCaptureState()
        let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 7, keyDown: true))
        #expect(monitor.handle(type: .keyDown, event: key))
        #expect(pending.count == 1)
        if reset { monitor.resetCaptureState() } else { monitor.stop() }
        pending.removeFirst()()
        #expect(captured.isEmpty)
    }

    @Test func currentRecorderDeliversOnceAndDoesNotRetainStoppedMonitor() throws {
        var pending: [() -> Void] = []
        var captures = 0
        var monitor: ShortcutCaptureMonitor? = ShortcutCaptureMonitor(onCapture: { _ in captures += 1 },
            accessibilityTrusted: { true }, modifierIsPressed: { _ in false },
            dispatchCallback: { pending.append($0) })
        weak let weakMonitor = monitor
        monitor?.resetCaptureState()
        let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 7, keyDown: true))
        #expect(monitor?.handle(type: .keyDown, event: key) == true)
        pending.removeFirst()()
        #expect(captures == 1)
        monitor?.resetCaptureState()
        #expect(monitor?.handle(type: .keyDown, event: key) == true)
        monitor = nil
        #expect(weakMonitor == nil)
        pending.removeFirst()()
        #expect(captures == 1)
    }

    @Test func stoppedModifierRecorderDiscardsQueuedCapture() throws {
        var pending: [() -> Void] = []
        var captures = 0
        let monitor = ShortcutCaptureMonitor(onCapture: { _ in captures += 1 },
            accessibilityTrusted: { true }, modifierIsPressed: { _ in false },
            dispatchCallback: { pending.append($0) })
        monitor.resetCaptureState()
        let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: true))
        key.type = .flagsChanged
        key.flags = .maskCommand.union(CGEventFlags(rawValue: 0x08))
        #expect(monitor.handle(type: .flagsChanged, event: key))
        key.flags = []
        #expect(monitor.handle(type: .flagsChanged, event: key))
        #expect(pending.count == 1)
        monitor.stop()
        pending.removeFirst()()
        #expect(captures == 0)
    }

    @Test(arguments: [false, true])
    func unavailableNativeFilterCannotDuplicateMappedActions(seized: Bool) throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        settings.setAction(.commandQuit, for: .up)
        var actions = 0
        let profile = UUID()
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            runtimePermissions: { true }, actionPerformer: { _, _, _ in actions += 1; return true },
            diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: profile, isSeized: seized)
        let usage = RemoteButton.up.hidUsage
        monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
        monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
        #expect(actions == (seized ? 1 : 0))
        monitor.disconnectSimulatedDevice()
    }

    @Test(arguments: [false, true])
    func lostFilterCancelsDelayedActions(longPress: Bool) throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        if longPress { settings.setAction(.commandQuit, for: .up, trigger: .longPress) }
        let scheduler = ControlledTestScheduler()
        var filtering = true
        var actions = 0
        let profile = UUID()
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            scheduler: scheduler, runtimePermissions: { true }, nativeSuppressionAvailable: { filtering },
            actionPerformer: { _, _, _ in actions += 1; return true },
            diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: profile, isSeized: false)
        let usage = RemoteButton.up.hidUsage
        monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
        let beforeLoss = actions
        #expect(beforeLoss == (longPress ? 0 : 1))
        filtering = false
        scheduler.fire(afterMilliseconds: longPress ? HIDRemoteTiming.longPressMilliseconds : HIDRemoteTiming.repeatStartMilliseconds)
        #expect(actions == beforeLoss)
        monitor.disconnectSimulatedDevice()
    }
}
