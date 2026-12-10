import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Keyboard filter recovery")
@MainActor
struct KeyboardFilterRecoveryTests {
    @Test func transientDisableReturnsBeforePermissionQueriesOrDeviceTeardown() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)
        let monitor = HIDRemoteMonitor(settings: settings, profileID: nil,
            eventSuppressor: model.hidEventSuppressor, ownsEventSuppressor: false,
            runtimePermissions: { true }, actionPerformer: { _, _, _ in true }, diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: UUID())
        var resets = 0
        monitor.onInputReset = { _ in resets += 1 }
        model.hidMonitors["test"] = monitor
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        #expect(!model.hidEventSuppressor.handle(type: .tapDisabledByTimeout, event: event))
        #expect(resets == 0)
        #expect(model.hidMonitors["test"] === monitor)
        #expect(!model.hidEventSuppressor.isRunning)
        // The terminal notification still tears down all mappings.
        model.hidEventSuppressor.onSystemDisabled?()
        #expect(resets == 1)
        #expect(model.hidMonitors.isEmpty)
        #expect(model.hidMonitoringInterrupted)
        monitor.onInputReset = nil
    }

    @Test(arguments: [false, true])
    func failedEnablesRetryWithoutAnotherSystemEventAndStopAtTheBudget(recovers: Bool) {
        let clock = ControlledTestScheduler()
        var permissionChecks = 0, enables = 0, stops = 0
        let recovery = EventTapRecovery(now: { Double(clock.now) / 1000 },
            dispatch: { delay, work in _ = clock.voiceSchedule(delay, work) })
        recovery.recover(type: .tapDisabledByTimeout, isCurrent: { true },
            permissionsGranted: { permissionChecks += 1; return true },
            enable: { enables += 1; return recovers && enables == 3 }, stop: { stops += 1 })
        #expect(permissionChecks == 0 && enables == 0 && stops == 0)
        clock.runAll()
        #expect(enables == (recovers ? 3 : 5))
        #expect(stops == (recovers ? 0 : 1))
        #expect(clock.activeCount == 0)
    }

    @Test(arguments: [false, true])
    func queuedRecoveryRespectsPermissionRevocationAndPortReplacement(replaced: Bool) {
        let clock = ControlledTestScheduler()
        var current = true, granted = true
        var checks = 0, enables = 0, stops = 0
        let recovery = EventTapRecovery(now: { Double(clock.now) / 1000 },
            dispatch: { delay, work in _ = clock.voiceSchedule(delay, work) })
        recovery.recover(type: .tapDisabledByUserInput, isCurrent: { current },
            permissionsGranted: { checks += 1; return granted },
            enable: { enables += 1; return true }, stop: { stops += 1 })
        granted = false
        if replaced { current = false }
        clock.runAll()
        #expect(checks == (replaced ? 0 : 1))
        #expect(enables == 0)
        #expect(stops == (replaced ? 0 : 1))
    }

    @Test func unavailableNativeFilterBlocksMappedActionsDuringRecovery() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let clock = ControlledTestScheduler()
        var available = true
        var actions = 0
        let monitor = HIDRemoteMonitor(settings: settings, profileID: UUID(), scheduler: clock,
            runtimePermissions: { true }, nativeSuppressionAvailable: { available },
            actionPerformer: { _, _, _ in actions += 1; return true }, diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "test", profileID: UUID(), isSeized: false)
        available = false
        monitor.handleSimulatedReport(reportID: 1, data: Data([0x28, 0x00]))
        clock.advance(to: 1000)
        #expect(actions == 0)
        monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
        available = true
        monitor.handleSimulatedReport(reportID: 1, data: Data([0x28, 0x00]))
        monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
        #expect(actions == 1)
        monitor.disconnectSimulatedDevice()
    }

    @Test func hidFilterRetryReplacementAndStopCancelPreviousTimersAndGuardStaleCallbacks() throws {
        let defaults = EphemeralUserDefaults()
        let model = BridgeAppModel(settings: AppSettings(defaults: defaults))
        model.started = true
        defer {
            model.stopHIDMonitors()
            model.started = false
        }
        model.hidMonitoringInterrupted = true
        model.hidFilterFailureState = .systemDisabled

        var scheduled: [(delay: TimeInterval, work: DispatchWorkItem)] = []
        model.scheduleHIDFilterRetry(after: 30) { delay, work in
            scheduled.append((delay, work))
        }
        let first = try #require(scheduled.first?.work)
        #expect(scheduled.first?.delay == 30)

        model.scheduleHIDFilterRetry(after: 30) { delay, work in
            scheduled.append((delay, work))
        }
        let second = try #require(scheduled.last?.work)
        #expect(scheduled.count == 2)
        #expect(first.isCancelled)
        #expect(!second.isCancelled)
        #expect(model.hidFilterRetryWorkItem === second)

        // Even if the superseded block executes directly, its stale token must not clear the latest work item.
        first.perform()
        #expect(model.hidFilterRetryWorkItem === second)

        model.stopHIDMonitors()
        #expect(second.isCancelled)
        #expect(model.hidFilterRetryWorkItem == nil)
        #expect(model.hidFilterRetryToken == nil)
    }
}

@Suite("Standalone modifier cleanup")
@MainActor
struct StandaloneModifierRecoveryTests {
    @Test func failedReleaseRecoversAsynchronouslyAndBlocksAnotherPress() {
        let clock = ControlledTestScheduler()
        let recovery = StandaloneModifierReleaseRecovery(schedule: clock.voiceSchedule)
        var edges: [Bool] = []
        var permitsRelease = false
        let post: KeyboardInjector.KeyStatePoster = { _, down, _ in
            edges.append(down)
            return down || permitsRelease
        }
        #expect(!KeyboardInjector.send(.customShortcut, shortcut: StandaloneKeyboardModifier.leftCommand.shortcut,
            accessibilityTrusted: { true }, secureInputEnabled: { false }, keyStatePoster: post,
            modifierReleaseRecovery: recovery))
        #expect(!recovery.permitsPress(55))
        #expect(edges.filter { $0 }.count == 1)
        permitsRelease = true
        clock.runAll()
        #expect(recovery.permitsPress(55))
        #expect(edges.filter { $0 }.count == 1)
    }
}

@Suite("Keyboard event filtering")
struct KeyboardEventFilteringTests {
    @Test func freshPhysicalKeyDownClearsStaleHeldState() throws {
        let suppressor = KeyboardEventSuppressor()
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 38, keyDown: true))
        suppressor.arm(nativeEvents: [.keyboard(keyCode: 38)], edge: .down)
        #expect(suppressor.handle(type: .keyDown, event: event))
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(suppressor.handle(type: .keyDown, event: event))
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        #expect(!suppressor.handle(type: .keyDown, event: event))
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(!suppressor.handle(type: .keyDown, event: event))
    }

    @Test func injectedKeysDoNotConsumeRemoteSuppression() throws {
        // This checks event ownership, not expiry. AppKit event creation can take
        // longer than the 180 ms pending window on a busy build machine.
        let suppressor = KeyboardEventSuppressor(uptime: { 0 })
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 38, keyDown: true))
        suppressor.arm(nativeEvents: [.keyboard(keyCode: 38)], edge: .down)
        event.setIntegerValueField(.eventSourceUserData, value: KeyboardInjector.syntheticEventMarker)
        #expect(!suppressor.handle(type: .keyDown, event: event))
        let physical = try #require(CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: 38, keyDown: true))
        #expect(physical.getIntegerValueField(.eventSourceUserData) != KeyboardInjector.syntheticEventMarker)
        #expect(suppressor.handle(type: .keyDown, event: physical))
    }
}
