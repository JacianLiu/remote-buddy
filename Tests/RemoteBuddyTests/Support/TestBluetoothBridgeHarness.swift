import Foundation
@testable import RemoteBuddy

/// Shared fixture for Chromecast G9N9N smart-toggle and ATVV voice stream tests.
@MainActor
func makeChromecastSmartToggleFixture(
    initialTimeMs: UInt64 = 1_000,
    voiceButtonMode: RemoteVoiceButtonMode = .smartToggle,
    tapModeEnabled: Bool = false
) throws -> (
    model: BridgeAppModel,
    bridge: BluetoothRemoteBridge,
    clock: ControlledTestScheduler,
    flushAudio: () async -> Void,
    defaults: UserDefaults,
    writtenCommands: () -> [Data],
    keyEdges: () -> [Bool]
) {
    let defaults = EphemeralUserDefaults()
    let settings = AppSettings(defaults: defaults)
    settings.voiceKeyMode = .rightOption
    settings.voiceTapModeEnabled = tapModeEnabled

    let bridgeID = UUID()
    let profileID = settings.registerBluetoothRemote(identifier: bridgeID, model: .chromecastVoiceRemote)
    settings.setVoiceButtonMode(voiceButtonMode, for: profileID)
    settings.selectRemoteProfile(profileID)

    let micDevice = AudioDeviceInfo(
        id: 202,
        uid: settings.selectedAudioDeviceUID,
        name: "Test Remote Buddy Mic"
    )
    let model = BridgeAppModel(
        settings: settings,
        initialAudioDevices: [micDevice],
        permissionSnapshotProvider: {
            HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
        }
    )
    model.started = true

    var recordedKeys: [Bool] = []
    model.voiceKeyStateSetter = { _, down in
        recordedKeys.append(down)
        return true
    }
    model.voiceTapTrigger = VoiceTapTrigger(selectedMode: { .rightOption }, setKey: { _, down in
        recordedKeys.append(down)
        return true
    })
    model.voiceInputDestinationCoordinator = makeReadyVoiceDestinationCoordinator()
    model.preferredInputSourceMonitor = makeStubPreferredInputSourceMonitor()

    let clock = ControlledTestScheduler()
    clock.advance(to: initialTimeMs)
    model.scheduleSmartToggle = clock.voiceSchedule
    model.voiceTapSession = model.makeVoiceTapSession(schedule: clock.voiceSchedule)
    model.voiceTapSession.setEnabled(tapModeEnabled)

    let audioQueue = DispatchQueue(label: "g9n9n.smart.toggle.test.\(UUID().uuidString)")
    let flushAudio: () async -> Void = {
        await flushDispatchQueueToMain(audioQueue)
    }

    var commands: [Data] = []
    let bridge = BluetoothRemoteBridge(
        settings: settings,
        delegate: model,
        targetIdentifier: bridgeID,
        enabledFamilies: [.xiaomi, .googleATVV],
        audioPipeline: BluetoothAudioPipeline(queue: audioQueue),
        voiceDiagnosticLogger: { _ in },
        scheduleMicrophoneClose: clock.voiceSchedule
    )
    bridge.testingControlWriteHandler = { data in
        commands.append(data)
        return true
    }
    model.connections.bridges[bridgeID] = bridge
    bridge.simulateChromecastReadyStateForTesting(nowUptime: { Double(clock.now) / 1_000 })
    model.connections.states[ObjectIdentifier(bridge)] = .ready("Chromecast Remote")
    model.refreshBluetoothPresentation()
    model.cancelVirtualAudioReleaseIfPending(trigger: "smart_toggle_fixture")
    model.audio.output.simulateReadyForTesting(device: micDevice)

    return (
        model,
        bridge,
        clock,
        flushAudio,
        defaults,
        { commands },
        { recordedKeys }
    )
}
