import Foundation
import Testing
@testable import RemoteBuddy

@Suite("G9N9N configurable buttons")
@MainActor
struct G9N9NButtonMappingTests {
    @Test(arguments: [ButtonTrigger.doubleClick, .longPress])
    func configuredGesturesUseTheSharedMappingEngine(trigger: ButtonTrigger) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingStep = .complete
        settings.setAction(.escape, for: .ok, trigger: .doubleClick)
        settings.setAction(.deleteBackward, for: .ok, trigger: .longPress)
        let clock = ControlledTestScheduler()
        let profile = UUID()
        var performed: [ButtonTrigger] = []
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile, scheduler: clock,
            runtimePermissions: { true }, actionPerformer: { _, kind, _ in
                performed.append(kind); return true
            }, diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "google", profileID: profile)
        defer { monitor.disconnectSimulatedDevice() }
        func report(_ pressed: Bool) {
            monitor.handleSimulatedGoogleReport(reportID: 1, data: Data([1,pressed ? 7 : 0,0]),
                descriptor: G9N9NProtocol.indexedConsumerDescriptor)
        }
        report(true)
        if trigger == .doubleClick {
            report(false)
            clock.advance(to: 100)
            report(true)
        } else {
            clock.advance(to: HIDRemoteTiming.longPressMilliseconds)
        }
        report(false)
        #expect(performed == [trigger])
    }

    @Test func allFourteenSingleButtonsHaveIndependentPressAndReleaseEdges() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingStep = .complete
        let profile = UUID()
        var active = Set<RemoteButton>()
        var actions: [RemoteButton] = []
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            runtimePermissions: { true }, actionPerformer: { button, _, _ in
                actions.append(button); return true
            }, diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "google", profileID: profile)
        defer { monitor.disconnectSimulatedDevice() }
        monitor.onActiveButtons = { _, buttons in active = buttons }
        let buttons: [(UInt8, RemoteButton)] = [(3,.up),(4,.down),(5,.left),(6,.right),
            (7,.ok),(11,.back),(10,.home),(8,.mute),(12,.volumeUp),(13,.volumeDown),
            (14,.youtube),(15,.netflix),(17,.input),(1,.power)]
        for (index, button) in buttons {
            settings.setAction(.escape, for: button, trigger: .singleClick)
            settings.setAction(.disabled, for: button, trigger: .doubleClick)
            settings.setAction(.disabled, for: button, trigger: .longPress)
            actions.removeAll()
            monitor.handleSimulatedGoogleReport(reportID: 1, data: Data([1,index,0]),
                descriptor: G9N9NProtocol.indexedConsumerDescriptor)
            #expect(active == [button])
            monitor.handleSimulatedGoogleReport(reportID: 1, data: Data([1,0,0]),
                descriptor: G9N9NProtocol.indexedConsumerDescriptor)
            #expect(active.isEmpty)
            #expect(actions == [button])
        }
    }

    @Test func simultaneousButtonsUseConfiguredActionsInsteadOfAFixedEnter() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingStep = .complete
        settings.setAction(.escape, for: .ok)
        settings.setAction(.deleteBackward, for: .up)
        let profile = UUID()
        var actions: [ButtonAction] = []
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            runtimePermissions: { true }, actionPerformer: { _, _, configured in
                actions.append(configured.action); return true
            }, diagnosticLogger: { _ in })
        monitor.connectSimulatedDevice(fingerprint: "google", profileID: profile)
        defer { monitor.disconnectSimulatedDevice() }
        monitor.handleSimulatedGoogleReport(reportID: 1, data: Data([1,7,3]),
            descriptor: G9N9NProtocol.indexedConsumerDescriptor)
        monitor.handleSimulatedGoogleReport(reportID: 1, data: Data([1,0,0]),
            descriptor: G9N9NProtocol.indexedConsumerDescriptor)
        #expect(Set(actions) == [.escape, .deleteBackward])
    }

    @Test func vendorTVControlNotificationParsesAllFiveButtonsAndRejectsInvalidPayloads() {
        let cases: [(UInt8, RemoteButton)] = [
            (0x18, .volumeUp),
            (0x19, .volumeDown),
            (0x1A, .power),
            (0xA4, .mute),
            (0xB2, .input),
        ]
        for (keyCode, expectedButton) in cases {
            #expect(
                G9N9NProtocol.parseVendorTVKeyNotification(Data([0x00, 0x00, keyCode])) ==
                    .init(button: expectedButton, isDown: true)
            )
            #expect(
                G9N9NProtocol.parseVendorTVKeyNotification(Data([0x01, 0x00, keyCode])) ==
                    .init(button: expectedButton, isDown: false)
            )
        }
        #expect(G9N9NProtocol.parseVendorTVKeyNotification(Data()) == nil)
        #expect(G9N9NProtocol.parseVendorTVKeyNotification(Data([0x00, 0x00])) == nil)
        #expect(G9N9NProtocol.parseVendorTVKeyNotification(Data([0x00, 0x00, 0x1A, 0x00])) == nil)
        #expect(G9N9NProtocol.parseVendorTVKeyNotification(Data([0x02, 0x00, 0x1A])) == nil)
        #expect(G9N9NProtocol.parseVendorTVKeyNotification(Data([0x00, 0x01, 0x1A])) == nil)
        #expect(G9N9NProtocol.parseVendorTVKeyNotification(Data([0x00, 0x00, 0xFF])) == nil)
    }

    @Test func vendorGATTButtonEventsTriggerConfiguredActionsWithoutNativeSuppression() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingStep = .complete
        let profile = UUID()
        var active = Set<RemoteButton>()
        var performed: [RemoteButton] = []
        let suppressor = KeyboardEventSuppressor()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profile,
            eventSuppressor: suppressor,
            ownsEventSuppressor: false,
            runtimePermissions: { true },
            nativeSuppressionAvailable: { false },
            actionPerformer: { button, _, _ in
                performed.append(button)
                return true
            },
            diagnosticLogger: { _ in }
        )
        monitor.onActiveButtons = { _, buttons in active = buttons }

        for button in [RemoteButton.power, .volumeUp, .volumeDown, .mute, .input] {
            settings.setAction(.escape, for: button, trigger: .singleClick)
            settings.setAction(.disabled, for: button, trigger: .doubleClick)
            settings.setAction(.disabled, for: button, trigger: .longPress)
            performed.removeAll()
            monitor.handleVendorGATTButtonEvent(button, isDown: true, model: .chromecastVoiceRemote)
            #expect(active == [button])
            monitor.handleVendorGATTButtonEvent(button, isDown: false, model: .chromecastVoiceRemote)
            #expect(active.isEmpty)
            #expect(performed == [button])
            #expect(monitor.status != LocalizedMessage("button_mapping.error.filter_unavailable"))
        }
    }

    @Test func vendorTVControlTestHelperRespectsBridgeLifecycleState() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        final class RecordingDelegate: BluetoothRemoteBridgeDelegate {
            var events: [(RemoteButton, Bool)] = []
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
            func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) {}
            func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
            func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
            func bluetoothBridge(
                _ bridge: BluetoothRemoteBridge,
                didReceiveVendorButtonEvent button: RemoteButton,
                isDown: Bool
            ) {
                events.append((button, isDown))
            }
        }
        let delegate = RecordingDelegate()
        let bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: delegate,
            enabledFamilies: .allSupported
        )
        // Before ready, protocol data must be ignored.
        #expect(bridge.simulateVendorTVControlPacketForTesting(Data([0x00, 0x00, 0x1A])) == false)
        #expect(delegate.events.isEmpty)

        bridge.simulateChromecastReadyStateForTesting()
        #expect(bridge.simulateVendorTVControlPacketForTesting(Data([0x00, 0x00, 0x1A])) == true)
        #expect(bridge.simulateVendorTVControlPacketForTesting(Data([0x01, 0x00, 0x1A])) == true)
        #expect(delegate.events.count == 2)
        #expect(delegate.events[0].0 == .power && delegate.events[0].1 == true)
        #expect(delegate.events[1].0 == .power && delegate.events[1].1 == false)
    }

    @Test func iohidReleaseReportDoesNotCancelHeldVendorGATTButton() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingStep = .complete
        settings.setAction(.volumeUp, for: .volumeUp, trigger: .singleClick)
        settings.setAction(.disabled, for: .volumeUp, trigger: .doubleClick)
        settings.setAction(.disabled, for: .volumeUp, trigger: .longPress)
        settings.setAction(.escape, for: .ok, trigger: .singleClick)
        let profile = UUID()
        var active = Set<RemoteButton>()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            profileID: profile,
            runtimePermissions: { true },
            nativeSuppressionAvailable: { true },
            actionPerformer: { _, _, _ in true },
            diagnosticLogger: { _ in }
        )
        monitor.connectSimulatedDevice(fingerprint: "google", profileID: profile)
        defer { monitor.disconnectSimulatedDevice() }
        monitor.onActiveButtons = { _, buttons in active = buttons }

        // Hold VolumeUp via vendor GATT while pressing and releasing OK via IOHID.
        monitor.handleVendorGATTButtonEvent(.volumeUp, isDown: true, model: .chromecastVoiceRemote)
        #expect(active == [.volumeUp])
        monitor.handleSimulatedGoogleReport(
            reportID: 1,
            data: Data([1, 7, 0]),
            descriptor: G9N9NProtocol.indexedConsumerDescriptor,
            origin: .iohid
        )
        #expect(active == [.volumeUp, .ok])
        monitor.handleSimulatedGoogleReport(
            reportID: 1,
            data: Data([1, 0, 0]),
            descriptor: G9N9NProtocol.indexedConsumerDescriptor,
            origin: .iohid
        )
        #expect(active == [.volumeUp])

        // Releasing vendor GATT interactions clears only GATT-held buttons.
        monitor.releaseVendorGATTInteractions()
        #expect(active.isEmpty)
    }

    @Test func settingsIntegrationModeKeyAppendsGATTOnlyWhenObserved() {
        #expect(
            SettingsView.integrationModeValueKey(for: .full, vendorGATTButtonObserved: false) ==
                "connection.g9n9n.integration.native_hid"
        )
        #expect(
            SettingsView.integrationModeValueKey(for: .full, vendorGATTButtonObserved: true) ==
                "connection.g9n9n.integration.native_hid_with_gatt"
        )
        #expect(
            SettingsView.integrationModeValueKey(for: .bluetoothLogRecovery, vendorGATTButtonObserved: false) ==
                "connection.g9n9n.integration.btle_log_profile"
        )
        #expect(
            SettingsView.integrationModeValueKey(for: .bluetoothLogRecovery, vendorGATTButtonObserved: true) ==
                "connection.g9n9n.integration.btle_log_profile_with_gatt"
        )
    }
}
