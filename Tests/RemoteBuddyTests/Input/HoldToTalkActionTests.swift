import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Hold-to-talk button action") @MainActor
struct HoldToTalkActionTests {
    private final class Events {
        var actions: [ButtonAction] = []
        var holdEdges: [Bool] = []
    }

    private func monitor(_ settings: AppSettings, clock: ControlledTestScheduler, events: Events) -> HIDRemoteMonitor {
        let profile = UUID()
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            scheduler: clock, runtimePermissions: { true }, nativeSuppressionAvailable: { true },
            actionPerformer: { _, _, configured in
                events.actions.append(configured.action)
                return true
            }, frontmostBundleIdentifier: { "test.editor" }, diagnosticLogger: { _ in })
        monitor.onHoldToTalkChanged = { _, pressed in events.holdEdges.append(pressed) }
        monitor.connectSimulatedDevice(fingerprint: "hold-to-talk-test", profileID: profile, isSeized: true)
        return monitor
    }

    private func press(_ button: RemoteButton, on monitor: HIDRemoteMonitor) {
        let usage = button.hidUsage
        monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
    }

    private func release(_ monitor: HIDRemoteMonitor) {
        monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
    }

    @Test func pressStartsAndReleaseStopsWithoutKeyboardActionsOrGestures() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.setAction(.holdToTalk, for: .up)
        let clock = ControlledTestScheduler(), events = Events()
        let monitor = monitor(settings, clock: clock, events: events)
        defer { monitor.disconnectSimulatedDevice() }

        press(.up, on: monitor)
        #expect(events.holdEdges == [true])
        // Held well past the 15 s voice-key firmware limit and the 8 s missing-release timeout.
        clock.advance(to: 45_000)
        #expect(events.holdEdges == [true])
        release(monitor)
        #expect(events.holdEdges == [true, false])
        clock.advance(to: 46_000)
        #expect(events.holdEdges == [true, false])
        #expect(events.actions.isEmpty)
    }

    @Test func holdIsCappedByTheVoiceAutoStopDuration() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.voiceAutoStopDuration = .threeMinutes
        settings.setAction(.holdToTalk, for: .up)
        let clock = ControlledTestScheduler(), events = Events()
        let monitor = monitor(settings, clock: clock, events: events)
        defer { monitor.disconnectSimulatedDevice() }

        press(.up, on: monitor)
        clock.advance(to: 179_000)
        #expect(events.holdEdges == [true])
        clock.advance(to: 181_000)
        #expect(events.holdEdges == [true, false])
    }

    @Test func inputResetEndsAnActiveHold() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.setAction(.holdToTalk, for: .ok)
        let clock = ControlledTestScheduler(), events = Events()
        let monitor = monitor(settings, clock: clock, events: events)

        press(.ok, on: monitor)
        monitor.disconnectSimulatedDevice()
        #expect(events.holdEdges == [true, false])
    }

    @Test func secondaryTriggersAreDisabledAndOnlySingleClickOffersTheAction() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.setAction(.holdToTalk, for: .up)
        settings.setAction(.escape, for: .up, trigger: .doubleClick)
        #expect(settings.configuredAction(for: .up, trigger: .longPress).action == .disabled)
        #expect(settings.configuredAction(for: .up, trigger: .doubleClick).action == .disabled)

        settings.setAction(.escape, for: .down)
        settings.setAction(.holdToTalk, for: .down, trigger: .longPress)
        #expect(settings.configuredAction(for: .down, trigger: .longPress).action == .disabled)

        #expect(ButtonAction.pickerActions(installedBundleIdentifiers: [], current: .disabled,
                                           button: .up, trigger: .singleClick).contains(.holdToTalk))
        #expect(!ButtonAction.pickerActions(installedBundleIdentifiers: [], current: .disabled,
                                            button: .up, trigger: .longPress).contains(.holdToTalk))
        #expect(!ButtonAction.pickerActions(installedBundleIdentifiers: [], current: .disabled,
                                            button: .up, trigger: .doubleClick).contains(.holdToTalk))
        #expect(ButtonAction.holdToTalk.isAppInternal)
        #expect(ButtonAction.holdToTalk.category == .systemAndMedia)
        #expect(!ButtonAction.holdToTalk.requiresNonSecureInput)
    }
}

@Suite("Hold-to-talk recording ownership")
@MainActor
struct HoldToTalkRecordingTests {
    private func withRemote(_ body: (BridgeAppModel, BluetoothRemoteBridge) throws -> Void) rethrows {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let identifier = UUID()
        let profile = settings.registerBluetoothRemote(identifier: identifier, model: .rc003)
        settings.selectRemoteProfile(profile)
        let model = BridgeAppModel(settings: settings)
        let bridge = BluetoothRemoteBridge(settings: settings, delegate: model, targetIdentifier: identifier)
        model.connections.bridges[identifier] = bridge
        model.connections.states[ObjectIdentifier(bridge)] = .ready("Remote")
        model.refreshBluetoothPresentation()
        defer {
            model.finishLongRecording(reason: "test_cleanup")
            bridge.stop()
        }
        try body(model, bridge)
    }

    @Test func releaseStopsTheRecordingThePressStarted() {
        withRemote { model, bridge in
            #expect(model.setHoldToTalkPressed(true))
            #expect(model.longRecordingRequested)
            #expect(model.holdToTalkOwnsLongRecording)
            #expect(model.longRecordingBridge === bridge)
            #expect(!model.performInternalAction(.toggleLongRecording))
            #expect(model.longRecordingRequested)

            #expect(model.setHoldToTalkPressed(false))
            #expect(!model.longRecordingRequested)
            #expect(!model.holdToTalkOwnsLongRecording)
            #expect(!model.setHoldToTalkPressed(false))
        }
    }

    @Test func releaseLeavesAToggledRecordingRunning() {
        withRemote { model, _ in
            #expect(model.toggleLongRecording())
            #expect(!model.setHoldToTalkPressed(true))
            #expect(!model.holdToTalkOwnsLongRecording)
            #expect(!model.setHoldToTalkPressed(false))
            #expect(model.longRecordingRequested)
        }
    }

    @Test func externalStopClearsHoldOwnership() {
        withRemote { model, _ in
            #expect(model.setHoldToTalkPressed(true))
            model.stopLongRecording(reason: "system_sleep")
            #expect(!model.holdToTalkOwnsLongRecording)
            #expect(!model.setHoldToTalkPressed(false))
        }
    }
}
