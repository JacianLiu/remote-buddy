import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Chromecast G9N9N smart-toggle voice mode")
@MainActor
struct G9N9NSmartToggleTests {
    private func makeSmartToggleFixture(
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
        model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(snapshot: {
            VoiceInputDestinationSnapshot(
                bundleIdentifier: "test.editor",
                role: "AXTextArea",
                subrole: "",
                enabled: true,
                editable: true,
                protectedContent: false,
                semanticText: "input"
            )
        })
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .unselected },
            logger: { _ in }
        )
        let clock = ControlledTestScheduler()
        clock.advance(to: initialTimeMs)
        model.scheduleSmartToggle = clock.voiceSchedule
        model.voiceTapSession = model.makeVoiceTapSession(schedule: clock.voiceSchedule)
        model.voiceTapSession.setEnabled(tapModeEnabled)

        let audioQueue = DispatchQueue(label: "g9n9n.smart.toggle.test.\(UUID().uuidString)")
        let flushAudio: () async -> Void = {
            await withCheckedContinuation { continuation in
                audioQueue.async {
                    DispatchQueue.main.async {
                        continuation.resume()
                    }
                }
            }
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
            defaults, { commands }, { recordedKeys })
    }

    @Test func smartToggleStateMachineEnforcesThresholdsAndSecondPressTriggers() {
        var state = G9N9NSmartToggleState()
        let id = UUID()
        let otherID = UUID()

        #expect(!state.isActive)
        state.beginPhysicalPress(bridgeID: id, at: 10.0)
        #expect(state.isActive)
        #expect(state.ownerBridgeID == id)

        // Standard G9N9N: short tap (< 0.7s) reopens; >= 0.7s always stops even with 0 audio.
        #expect(state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: false,
            at: 10.25
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: false,
            at: 11.29
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            allowsDelayedZeroAudioShortTap: true,
            at: 10.75
        ))
        // 0x011B zero-audio delayed remoteNotification stops only reopen inside 1.0s...1.5s.
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: true,
            at: 10.85
        ))
        #expect(state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: true,
            at: 11.00
        ))
        #expect(state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: true,
            at: 11.29
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            allowsDelayedZeroAudioShortTap: true,
            at: 11.29
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: false,
            allowsDelayedZeroAudioShortTap: true,
            at: 11.55
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .localStop,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.25
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: id,
            stopReason: .remoteNotification,
            localCloseRequested: true,
            hasReceivedAudio: true,
            at: 10.25
        ))
        #expect(!state.shouldReopenOnPhysicalStop(
            bridgeID: otherID,
            stopReason: .remoteNotification,
            localCloseRequested: false,
            hasReceivedAudio: true,
            at: 10.25
        ))

        // While pressed, 0x08/0x04 must not be treated as a second-press stop.
        #expect(!state.shouldStopOnRemoteOpenRequest(bridgeID: id))
        #expect(!state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x03,
            activeSessionID: 1,
            incomingSessionID: 2
        ))

        // Transition to awaitingReopen: 04 00 02 (0x0C response) is admitted; 04 03 02 or 0x08 stops.
        state.enterAwaitingReopen(bridgeID: id)
        #expect(state.isAwaitingReopen)
        #expect(state.shouldStopOnRemoteOpenRequest(bridgeID: id))
        #expect(!state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x00,
            activeSessionID: 0,
            incomingSessionID: 0
        ))
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x03,
            activeSessionID: 0,
            incomingSessionID: 1
        ))

        // Enter handsFreeActive: second press via 0x08, interaction=0x03, or new session ID stops.
        let deadlineGen = state.enterHandsFreeActive(bridgeID: id)
        #expect(deadlineGen != nil)
        #expect(!state.isAwaitingReopen)
        #expect(state.shouldStopOnRemoteOpenRequest(bridgeID: id))
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x03,
            activeSessionID: 0,
            incomingSessionID: 0
        ))
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x00,
            activeSessionID: 0,
            incomingSessionID: 1
        ))
        #expect(!state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x00,
            activeSessionID: 0,
            incomingSessionID: 0
        ))

        // Closing keeps rejecting any trailing AUDIO_START.
        #expect(state.enterClosing(bridgeID: id) != nil)
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x00,
            activeSessionID: 0,
            incomingSessionID: 0
        ))

        state.reset()
        #expect(!state.isActive)
        #expect(state.ownerBridgeID == nil)
    }

    @Test func voiceButtonModeDefaultsSmartToggleAndPersistsForChromecastOnly() throws {
        let defaults = EphemeralUserDefaults()

        let settings = AppSettings(defaults: defaults)
        let googleID = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let xiaomiID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)

        #expect(settings.voiceButtonMode(for: googleID) == .smartToggle)
        #expect(settings.voiceButtonMode(for: xiaomiID) == .holdToTalk)

        settings.setVoiceButtonMode(.holdToTalk, for: googleID)
        settings.setVoiceButtonMode(.smartToggle, for: xiaomiID)
        #expect(settings.voiceButtonMode(for: googleID) == .holdToTalk)
        #expect(settings.voiceButtonMode(for: xiaomiID) == .holdToTalk)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.voiceButtonMode(for: googleID) == .holdToTalk)
        #expect(reloaded.remoteDeviceProfiles.first(where: { $0.id == googleID })?.voiceButtonMode == .holdToTalk)

        reloaded.setVoiceButtonMode(.smartToggle, for: googleID)
        #expect(reloaded.voiceButtonMode(for: googleID) == .smartToggle)
        #expect(reloaded.remoteDeviceProfiles.first(where: { $0.id == googleID })?.voiceButtonMode == nil)

        let localization = LocalizationStore(settings: reloaded)
        for key in [
            "connection.g9n9n.voice_button_mode.title",
            "connection.g9n9n.voice_button_mode.hold",
            "connection.g9n9n.voice_button_mode.smart_toggle",
            "connection.g9n9n.voice_button_mode.hold_help",
            "connection.g9n9n.voice_button_mode.smart_toggle_help",
        ] {
            localization.select(.english)
            let en = localization.text(key)
            localization.select(.simplifiedChinese)
            let zh = localization.text(key)
            #expect(en != key && zh != key && en != zh)
        }
    }

    /// `A3 / 26.5` (#370): ignores `0C 00`, answers `0C 01` with a reason-`0x03` AUDIO_START,
    /// only honours `0D 00` for that stream, and reports a second press as a new `04 03 02`.
    @Test func captureModeFallbackReopensHandsFreeOnFirmware265AndClosesWithStreamZero() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushAudio()
        clock.advance(to: 1_134)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // No answer to Playback mode: Capture mode is sent once after the fallback delay.
        clock.advance(to: 2_133)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        clock.advance(to: 2_134)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])

        // The answer carries reason 0x03 and a fresh id; it must reopen, not count as a second press.
        clock.advance(to: 2_180)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true])

        // Keepalive addresses the host-opened stream as 0x00.
        clock.advance(to: 12_180)
        #expect(writtenCommands().last == Data([0x0E, 0x00]))

        // Second press arrives as a new physical AUDIO_START (no 0x08), then its release.
        clock.advance(to: 13_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x39]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase after second press")
            return
        }
        #expect(writtenCommands().last == Data([0x0D, 0x39]))
        clock.advance(to: 13_140)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])

        // Later host opens on the same connection go straight to Capture mode without a fallback,
        // and the host-opened stream is closed with 0x00.
        let beforeReopen = writtenCommands().count
        clock.advance(to: 20_000)
        #expect(bridge.requestMicrophoneOpen())
        clock.advance(to: 20_050)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x3A]))
        await flushAudio()
        #expect(bridge.streaming)
        clock.advance(to: 22_000)
        #expect(Array(writtenCommands().dropFirst(beforeReopen)) == [Data([0x0C, 0x01])])
        #expect(bridge.requestMicrophoneClose())
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
    }

    /// windows#122: A3 / 26.5 answers the capture-mode `0C 01` fallback with reason `0x03`
    /// asynchronously. Early samples were 40–70 ms, but community logs show 282 ms and even
    /// 1489 ms. A too-short answer window misclassifies that late answer as a physical second
    /// press: the host abandons the stream while the remote enters hands-free (stuck light).
    @Test(arguments: [282, 1_489])
    func delayedCaptureModeAnswerStillReopensHandsFree(answerDelayMs: Int) async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x37]))
        await flushAudio()
        clock.advance(to: 1_134)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Capture-mode fallback is sent 1 s after the unanswered playback-mode open.
        clock.advance(to: 2_134)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])

        // The reason-0x03 answer arrives after the old 250 ms window but within 1.5 s.
        clock.advance(to: 2_134 + UInt64(answerDelayMs))
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushAudio()

        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true])
        // No MIC_CLOSE: the late answer was credited to the open, not treated as a second press.
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])
    }

    @Test func playbackModeAnswerCancelsCaptureModeFallback() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        clock.advance(to: 1_226)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        clock.advance(to: 5_000)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
    }

    @Test func shortTapReopensHandsFreeAndSecondPress0x08StopsCleanly() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // 1. First physical press: 0x04 03 02 01 starts session and holds voice key down once.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(model.voiceSession.isActive)
        #expect(model.voiceKeyLatch.isHeld)
        #expect(keyEdges() == [true])

        // 2. Quick release at +250ms (< 0.7s): 0x00 does NOT release key or stop dictation; sends 0x0C 00.
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(model.isStreaming)
        #expect(model.shouldKeepVirtualAudioActive)
        #expect(model.voiceKeyLatch.isHeld)
        #expect(keyEdges() == [true])
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // 3. Hardware responds with 04 00 02 00: enters handsFreeActive without re-pressing key.
        clock.advance(to: 1_280)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        guard case .handsFreeActive = model.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase after reopen")
            return
        }
        #expect(model.voiceSession.isActive)
        #expect(model.isStreaming)
        #expect(keyEdges() == [true])

        // 4. Second press sends 0x08 -> Host sends 0x0D 00 -> remote confirms 0x00 -> clean stop.
        clock.advance(to: 5_000)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase after second press")
            return
        }
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])

        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.voiceSession.isActive)
        #expect(!model.isStreaming)
        #expect(!model.voiceKeyLatch.isHeld)
        #expect(!model.shouldKeepVirtualAudioActive)
        #expect(keyEdges() == [true, false])
    }

    @Test func secondPressAudioStart040302ClosesSessionInsteadOfReplacingStream() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(model.smartToggle.isActive)
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 1_230)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        guard case .handsFreeActive = model.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase")
            return
        }

        // Second physical press sends 04 03 02 02 directly -> must send MIC_CLOSE (0x0D 02), NOT replace stream.
        clock.advance(to: 4_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x02]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase")
            return
        }
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x02])])
        #expect(keyEdges() == [true])

        // Releasing 2nd press sends 0x00 -> completes stop without reopening again.
        clock.advance(to: 4_180)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x02])])
        #expect(keyEdges() == [true, false])
    }

    @Test func longHoldInSmartToggleModeStopsOnReleaseWithoutReopening() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        #expect(keyEdges() == [true])

        // Hold for 850ms (>= 0.7s) on standard G9N9N without injected audio then release: must stop.
        clock.advance(to: 1_850)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.voiceSession.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func shortTapInHoldToTalkModeDoesNotReopen() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .holdToTalk)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func secondPressWhileAwaitingReopenCancelsAndRejectsLateAudioStart() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Second press 0x08 arrives before 04 00 02: immediately stops session and sends 0x0D 01.
        clock.advance(to: 1_220)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x01])])

        // Late 04 00 02 00 from the cancelled 0x0C open must be rejected & closed without restarting.
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x01]), Data([0x0D, 0x00])])
    }

    @Test func smartToggleWorksWithTapModeVoiceToolsAcrossReopenAndStop() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_300)
        #expect(keyEdges() == [true, false])

        // Quick tap release reopens without sending stop tap yet.
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(keyEdges() == [true, false])

        // Hands-free reopen succeeds without sending a duplicate start tap.
        clock.advance(to: 1_330)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        clock.advance(to: 1_600)
        #expect(keyEdges() == [true, false])

        // Second press stops and sends the single stop tap pulse.
        bridge.simulateControlPacketForTesting(Data([0x08]))
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        clock.advance(to: 2_000)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false, true, false])
    }

    @Test func disconnectDuringHandsFreeClearsSmartToggleAndReleasesKey() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(model.smartToggle.isActive)
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 1_230)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        guard case .handsFreeActive = model.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase")
            return
        }

        model.bluetoothBridge(bridge, didChange: .reconnecting)
        #expect(!model.smartToggle.isActive)
        #expect(!model.voiceSession.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func holdDurationUsesProtocolStartTimestampAcrossDelayedStartDelivery() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // Physical press starts at 1_000, but audio/HID start delivery completes 500ms later.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        clock.advance(to: 1_500)
        await flushAudio()
        #expect(model.isStreaming)

        // Release at 1_750 (750ms after 0x04, only 250ms after didStartVoice): must stop as long hold.
        clock.advance(to: 1_750)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func zeroAudioDelayedStopOn011BWithinWindowReopensHandsFree() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        // Compatible 0x011B short tap emits 0x04, produces zero audio frames, and stops at ~1.29s.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(model.voiceKeyLatch.isHeld)
        #expect(keyEdges() == [true])

        clock.advance(to: 2_320)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        guard case .handsFreeActive = model.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase after zero-audio delayed reopen")
            return
        }
        #expect(model.voiceSession.isActive)
        #expect(model.isStreaming)
    }

    @Test(arguments: [850, 1_550])
    func zeroAudioHoldOutside011BDelayedWindowStopsWithoutReopening(durationMs: UInt64) async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_000 + durationMs)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func standard0110ZeroAudioAt1290msStopsWithoutReopening() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x0110
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func holdWithAudioOn011BWithinDelayedWindowStopsWithoutReopening() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_355)
        model.bluetoothBridge(bridge, didDecode: [250, -240, 180])
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func secondPress0x04FollowedBy0x08SendsSingleMicClose() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        clock.advance(to: 1_230)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        // Hardware sends 0x04 first and 0x08 a few ms later: MIC_CLOSE must only be written once.
        clock.advance(to: 4_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x02]))
        clock.advance(to: 4_020)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x02])])

        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func retransmittedAudioStartDuringClosingKeepsWatchdogIntact() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        clock.advance(to: 1_230)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        clock.advance(to: 4_000)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])

        // Original 5s stream-stop watchdog must still fire if 0x00 never arrives.
        clock.advance(to: 9_000)
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func startSearchThenAudioStartMeasuresFromActualAudioStartAndReopens() async throws {
        // 1. Short tap with 400ms BLE RTT: 0x08 at 1_000, 0x04 at 1_400, 0x00 0x02 at 1_900 (500ms audio, 900ms since 0x08).
        let shortFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (shortModel, shortBridge, shortClock, flushShort, _, shortCommands, shortKeyEdges) = shortFixture
        defer {
            shortModel.started = false
            shortBridge.stop()
        }

        shortBridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(shortCommands() == [Data([0x0C, 0x00])])

        shortClock.advance(to: 1_400)
        shortBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x01]))
        await flushShort()
        #expect(shortModel.isStreaming)
        #expect(shortKeyEdges() == [true])

        shortClock.advance(to: 1_900)
        shortBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushShort()
        #expect(shortModel.smartToggle.isAwaitingReopen)
        #expect(shortCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x00])])

        shortClock.advance(to: 1_930)
        shortBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushShort()
        guard case .handsFreeActive = shortModel.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase after 0x08 -> 0x04 short tap reopen")
            return
        }

        // 2. Long hold with 400ms BLE RTT: 0x08 at 1_000, 0x04 at 1_400, 0x00 0x02 at 2_150 (750ms audio) -> stops cleanly.
        let longFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (longModel, longBridge, longClock, flushLong, _, longCommands, longKeyEdges) = longFixture
        defer {
            longModel.started = false
            longBridge.stop()
        }

        longBridge.simulateControlPacketForTesting(Data([0x08]))
        longClock.advance(to: 1_400)
        longBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushLong()
        longClock.advance(to: 2_150)
        longBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushLong()
        #expect(longCommands() == [Data([0x0C, 0x00])])
        #expect(!longModel.smartToggle.isActive)
        #expect(!longModel.isStreaming)
        #expect(longKeyEdges() == [true, false])
    }

    @Test func directAudioStartA3Firmware260SequenceReopensAndStopsOnSecondPress() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // Direct AudioStart 04 03 02 5F (no prior 0x08) -> Streaming + PhysicalPressed
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(model.smartToggle.isActive)
        #expect(keyEdges() == [true])

        // Quick release at +282ms sends 00 02 -> reopens with MIC_OPEN (0C 00)
        clock.advance(to: 1_282)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Remote answers 04 00 02 00 -> enters handsFreeActive
        clock.advance(to: 1_313)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        guard case .handsFreeActive = model.smartToggle.phase else {
            Issue.record("Expected handsFreeActive phase after direct AudioStart reopen")
            return
        }

        // Second direct press 04 03 02 60 -> Closing + sends MIC_CLOSE (0D 60) -> 00 02 finishes stop
        clock.advance(to: 5_000)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase on second press")
            return
        }
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x60])])

        clock.advance(to: 5_200)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func audioStopReason0x00DoesNotReopenWhilePhysicalPressed() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()

        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func unsolicitedAudioStartInteraction0x00DoesNotArmSmartToggle() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.isStreaming)
        #expect(!model.smartToggle.isActive)

        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(writtenCommands().isEmpty)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func smartToggleStateMachineSupportsSegmentRolloverAndPreservesSessionGeneration() {
        var state = G9N9NSmartToggleState()
        let id = UUID()
        let otherID = UUID()

        state.beginPhysicalPress(bridgeID: id, at: 10.0)
        let initialSessionGen = state.sessionGeneration
        #expect(initialSessionGen > 0)

        _ = state.enterAwaitingReopen(bridgeID: id)
        #expect(state.sessionGeneration == initialSessionGen)
        let initialTransition = state.enterHandsFreeActive(bridgeID: id)
        #expect(initialTransition != nil)
        #expect(initialTransition?.isRollover == false)
        #expect(state.sessionGeneration == initialSessionGen)

        // Enter segment rollover: keeps sessionGeneration and still allows second-press stop.
        #expect(state.enterSegmentRollover(bridgeID: id) != nil)
        #expect(state.isRollingOverSegment)
        #expect(state.ownerBridgeID == id)
        #expect(state.sessionGeneration == initialSessionGen)
        #expect(state.shouldReopenOnSegmentRolloverStop(bridgeID: id, stopReason: .remoteNotification))
        #expect(state.shouldReopenOnSegmentRolloverStop(bridgeID: id, stopReason: .localStop))
        #expect(!state.shouldReopenOnSegmentRolloverStop(bridgeID: otherID, stopReason: .remoteNotification))
        #expect(state.shouldStopOnRemoteOpenRequest(bridgeID: id))
        #expect(state.shouldStopOnRemoteAudioStart(
            bridgeID: id,
            interaction: 0x03,
            activeSessionID: 0,
            incomingSessionID: 1
        ))

        // Reopen after rollover preserves sessionGeneration and reports isRollover == true.
        _ = state.enterAwaitingReopen(bridgeID: id, isRollover: true)
        let rolloverTransition = state.enterHandsFreeActive(bridgeID: id)
        #expect(rolloverTransition != nil)
        #expect(rolloverTransition?.isRollover == true)
        #expect(state.sessionGeneration == initialSessionGen)

        // New physical press advances sessionGeneration.
        state.reset()
        state.beginPhysicalPress(bridgeID: id, at: 20.0)
        #expect(state.sessionGeneration > initialSessionGen)
    }

    @Test func handsFree011BProactivelyRollsOverAt55SecondsAndAllowsSecondPressPast60s() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        // Short tap on 0x011B -> delayed zero-audio stop -> hands-free reopen at t=2_320.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(keyEdges() == [true, false])

        clock.advance(to: 2_320)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))

        // Just before 55s rollover (2_320 + 55_000 = 57_320): no MIC_CLOSE yet.
        clock.advance(to: 57_319)
        #expect(!model.smartToggle.state.isRollingOverSegment)
        #expect(!writtenCommands().contains(Data([0x0D, 0x00])))

        // At 55s: proactively sends MIC_CLOSE (0D 00) without sending a tap stop shortcut.
        clock.advance(to: 57_320)
        #expect(model.smartToggle.state.isRollingOverSegment)
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
        #expect(keyEdges() == [true, false])

        // Hardware confirms AUDIO_STOP (00 00) -> immediately reopens via MIC_OPEN (0C 00).
        clock.advance(to: 57_350)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().last == Data([0x0C, 0x00]))
        #expect(keyEdges() == [true, false])

        // Hardware answers AUDIO_START (04 00 02 00) -> back to handsFreeActive without duplicate tap.
        clock.advance(to: 57_380)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false])

        // Past 60s (at t=70_000): second voice key press stops cleanly and sends single stop tap.
        clock.advance(to: 70_000)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase after second press past 60s")
            return
        }
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        clock.advance(to: 70_500)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false, true, false])
    }

    @Test func handsFree011BSecondPressDuringSegmentRolloverStopsInsteadOfReopening() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 2_320)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        // Trigger 55s rollover.
        clock.advance(to: 57_320)
        #expect(model.smartToggle.state.isRollingOverSegment)

        // User presses voice key before 00 00 arrives -> must transition to closing, not reopen.
        clock.advance(to: 57_335)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase when second press arrives during rollover")
            return
        }

        let commandCountBeforeStop = writtenCommands().count
        clock.advance(to: 57_350)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(writtenCommands().count == commandCountBeforeStop)
        #expect(keyEdges() == [true, false])
    }

    @Test func standard0110DoesNotTrigger55SecondSegmentRollover() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = fixture
        bridge.deviceInformation.hidVersion = 0x0110
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_200)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_230)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        clock.advance(to: 61_230)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(!writtenCommands().contains(Data([0x0D, 0x00])))
    }

    @Test func tapModeSafeTimeoutSuppressesStopTapAfterSilenceNoticeAndPreservesOriginalDeadline() async throws {
        // 1. After 60s silence notice in Tap mode on 0x011B: rollovers preserve the original 3-min
        // deadline, and safe_timeout closes the mic WITHOUT emitting a toggle shortcut tap.
        let silentFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (silentModel, silentBridge, silentClock, flushSilent, _, silentCommands, silentKeyEdges) = silentFixture
        silentBridge.deviceInformation.hidVersion = 0x011B
        silentModel.settings.voiceAutoStopDuration = .threeMinutes
        silentModel.onVoiceSilenceNoticePresented = { _, _ in }
        defer {
            silentModel.started = false
            silentBridge.stop()
        }

        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushSilent()
        silentClock.advance(to: 2_290)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushSilent()
        silentClock.advance(to: 2_320)
        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSilent()
        #expect(silentKeyEdges() == [true, false])

        // Audio received at t=3.0s, then 60s silence notice fires at t=63.0s.
        silentModel.voiceSilenceNoticeTracker.audioReceived(at: 3.0)

        // First rollover at t=57_320.
        silentClock.advance(to: 57_320)
        #expect(silentModel.smartToggle.state.isRollingOverSegment)
        silentClock.advance(to: 57_350)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushSilent()
        silentClock.advance(to: 57_380)
        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSilent()

        // Silence notice presents at t=63.0s.
        silentClock.advance(to: 63_000)
        #expect(silentModel.evaluateVoiceSilenceNotice(now: 63.0))
        #expect(silentModel.voiceSilenceNoticeTracker.didPresent)

        // Second rollover at t=57_380 + 55_000 = 112_380.
        silentClock.advance(to: 112_380)
        #expect(silentModel.smartToggle.state.isRollingOverSegment)
        silentClock.advance(to: 112_410)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushSilent()
        silentClock.advance(to: 112_440)
        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSilent()

        // Third rollover at t=112_440 + 55_000 = 167_440.
        silentClock.advance(to: 167_440)
        #expect(silentModel.smartToggle.state.isRollingOverSegment)
        silentClock.advance(to: 167_470)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushSilent()
        silentClock.advance(to: 167_500)
        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSilent()

        // Original 3-minute deadline fires at t=2_320 + 180_000 = 182_320 (not extended by rollovers).
        silentClock.advance(to: 182_320)
        guard case .closing = silentModel.smartToggle.phase else {
            Issue.record("Expected closing phase on original 3-minute safe_timeout")
            return
        }
        #expect(silentCommands().last == Data([0x0D, 0x00]))
        silentClock.advance(to: 182_350)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushSilent()
        silentClock.advance(to: 183_000)
        #expect(!silentModel.smartToggle.isActive)
        #expect(!silentModel.isStreaming)
        #expect(silentKeyEdges() == [true, false])

        // 2. Active (non-silent) safe_timeout in Tap mode still emits the stop shortcut tap.
        let activeFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (activeModel, activeBridge, activeClock, flushActive, _, _, activeKeyEdges) = activeFixture
        activeBridge.deviceInformation.hidVersion = 0x0110
        activeModel.settings.voiceAutoStopDuration = .threeMinutes
        defer {
            activeModel.started = false
            activeBridge.stop()
        }

        activeBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushActive()
        activeClock.advance(to: 1_300)
        activeBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushActive()
        activeClock.advance(to: 1_330)
        activeBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushActive()
        #expect(activeKeyEdges() == [true, false])
        #expect(!activeModel.voiceSilenceNoticeTracker.didPresent)

        activeClock.advance(to: 181_330)
        activeBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushActive()
        activeClock.advance(to: 182_000)
        #expect(!activeModel.smartToggle.isActive)
        #expect(!activeModel.isStreaming)
        #expect(activeKeyEdges() == [true, false, true, false])
    }

    @Test func tapModeSafeTimeoutEmitsStopTapWhenAudioResumesAfterSilenceNotice() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x0110
        model.settings.voiceAutoStopDuration = .threeMinutes
        model.onVoiceSilenceNoticePresented = { _, _ in }
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_300)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_330)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(keyEdges() == [true, false])

        // Silence notice fires at t=63.0s after audio at t=3.0s.
        model.voiceSilenceNoticeTracker.audioReceived(at: 3.0)
        clock.advance(to: 63_000)
        #expect(model.evaluateVoiceSilenceNotice(now: 63.0))
        #expect(model.voiceSilenceNoticeTracker.didPresent)

        // User resumes speaking at t=150.0s (within 60s of the 181.33s safe_timeout).
        clock.advance(to: 150_000)
        model.bluetoothBridge(bridge, didDecode: [300, -280, 220])
        #expect(!model.voiceSilenceNoticeTracker.isCurrentlySilent(now: 181.33))

        // At safe_timeout, audio was recent so stop tap MUST still be emitted.
        clock.advance(to: 181_330)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        clock.advance(to: 182_000)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false, true, false])
    }

    @Test func handsFree011BRolloverReopensOnRemoteNotificationStop0002() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 2_320)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        // 55s rollover sends MIC_CLOSE; remote answers with 00 02 (remoteNotification).
        clock.advance(to: 57_320)
        #expect(model.smartToggle.state.isRollingOverSegment)
        #expect(writtenCommands().last == Data([0x0D, 0x00]))

        clock.advance(to: 57_350)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.phase == .awaitingReopen(bridgeID: bridge.deviceIdentifier!, isRollover: true))
        #expect(writtenCommands().last == Data([0x0C, 0x00]))

        clock.advance(to: 57_380)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false])
    }

    @Test func handsFree011BRolloverEntersAwaitingReopenDirectlyWhenNotStreaming() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 2_320)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        // Simulate bridge.streaming already false (mic already closed) before the 55s rollover timer fires.
        bridge.audioDecoder.reset()
        bridge.simulateMicrophoneOpenedForTesting(false)
        await flushAudio()
        #expect(!bridge.streaming)
        let commandsBeforeRollover = writtenCommands().count

        clock.advance(to: 57_320)
        #expect(model.smartToggle.phase == .awaitingReopen(bridgeID: bridge.deviceIdentifier!, isRollover: true))
        #expect(Array(writtenCommands().dropFirst(commandsBeforeRollover)) == [Data([0x0C, 0x00])])

        clock.advance(to: 57_350)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false])
    }
}
