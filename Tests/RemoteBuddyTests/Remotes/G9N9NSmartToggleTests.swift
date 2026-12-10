import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Chromecast G9N9N smart-toggle voice mode")
@MainActor
struct G9N9NSmartToggleTests {
    func makeSmartToggleFixture(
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
        try makeChromecastSmartToggleFixture(
            initialTimeMs: initialTimeMs,
            voiceButtonMode: voiceButtonMode,
            tapModeEnabled: tapModeEnabled
        )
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
        bridge.audioStallTimeout = nil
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
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // No answer to Playback mode: Capture mode is sent once after the fallback delay.
        clock.advance(to: 2_253)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        clock.advance(to: 2_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])

        // The answer carries reason 0x03 and a fresh id; it must reopen, not count as a second press.
        clock.advance(to: 2_300)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x38]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true])

        // Keepalive addresses the host-opened stream as 0x00.
        clock.advance(to: 12_300)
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
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Capture-mode fallback is sent 1 s after the unanswered playback-mode open.
        clock.advance(to: 2_254)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])

        // The reason-0x03 answer arrives after the old 250 ms window but within 1.5 s.
        clock.advance(to: 2_254 + UInt64(answerDelayMs))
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
        clock.advance(to: 1_320)
        clock.advance(to: 1_346)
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

        // 2. Quick release at +250ms (< 0.7s): 0x00 does NOT release key or stop dictation; schedules 0x0C 00 after settle delay.
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(model.isStreaming)
        #expect(model.shouldKeepVirtualAudioActive)
        #expect(model.voiceKeyLatch.isHeld)
        #expect(keyEdges() == [true])
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // 3. Hardware responds with 04 00 02 00: enters handsFreeActive without re-pressing key.
        clock.advance(to: 1_400)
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
        clock.advance(to: 1_350)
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
        clock.advance(to: 1_320)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Second press 0x08 arrives before 04 00 02: immediately stops session and sends 0x0D 01.
        clock.advance(to: 1_340)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x01])])

        // Late 04 00 02 00 from the cancelled 0x0C open must be rejected & closed without restarting.
        clock.advance(to: 1_370)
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
        #expect(writtenCommands().isEmpty)
        #expect(keyEdges() == [true, false])

        clock.advance(to: 1_420)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Hands-free reopen succeeds without sending a duplicate start tap.
        clock.advance(to: 1_450)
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
        clock.advance(to: 1_350)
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
        #expect(writtenCommands().isEmpty)
        #expect(model.voiceKeyLatch.isHeld)
        #expect(keyEdges() == [true])

        clock.advance(to: 2_410)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        clock.advance(to: 2_440)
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
        clock.advance(to: 1_350)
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
        clock.advance(to: 1_350)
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
        #expect(shortCommands() == [Data([0x0C, 0x00])])

        shortClock.advance(to: 2_020)
        #expect(shortCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x00])])

        shortClock.advance(to: 2_050)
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

        // Quick release at +282ms sends 00 02 -> schedules MIC_OPEN (0C 00) after settle delay
        clock.advance(to: 1_282)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_402)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Remote answers 04 00 02 00 -> enters handsFreeActive
        clock.advance(to: 1_433)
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

    @Test func remainingReopenSettleDelayRespectsElapsedTimeSinceStop() {
        #expect(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: nil, now: 10.0) == 0)
        #expect(abs(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: 10.0, now: 10.0) - 0.12) < 0.000_001)
        #expect(abs(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: 10.0, now: 10.05) - 0.07) < 0.000_001)
        #expect(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: 10.0, now: 10.12) == 0)
        #expect(G9N9NSmartToggleState.remainingReopenSettleDelay(lastStreamStopAt: 10.0, now: 10.25) == 0)
    }

    @Test func smartToggleDelaysMicOpenAfterStreamStopAndCancelsOnSecondPressDuringSettleWindow() async throws {
        // 1. After ATVV STREAM STOP, MIC_OPEN stays deferred for the full 120ms settle window
        //    and the 5s reopenTimeout starts once MIC_OPEN is actually written.
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()

        #expect(model.smartToggle.isAwaitingReopen)
        #expect(model.smartToggle.reopenDelayTimer != nil)
        #expect(model.smartToggle.reopenTimer == nil)
        #expect(writtenCommands().isEmpty)

        clock.advance(to: 1_369)
        #expect(writtenCommands().isEmpty)
        #expect(model.smartToggle.isAwaitingReopen)

        clock.advance(to: 1_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(model.smartToggle.reopenDelayTimer == nil)
        #expect(model.smartToggle.reopenTimer != nil)

        // 1s capture-mode fallback and 5s reopen timeout both count from 1_370 (when MIC_OPEN was sent).
        clock.advance(to: 2_369)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        clock.advance(to: 2_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01])])
        clock.advance(to: 6_250)
        #expect(model.smartToggle.isAwaitingReopen)
        clock.advance(to: 6_370)
        #expect(!model.smartToggle.isActive)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0C, 0x01]), Data([0x0D, 0x5F])])
        #expect(keyEdges() == [true, false])

        // 2. Second press (0x08) during the 120ms settle window cancels the deferred MIC_OPEN cleanly.
        let cancelFixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (cancelModel, cancelBridge, cancelClock, flushCancel, _, cancelCommands, cancelKeyEdges) = cancelFixture
        defer {
            cancelModel.started = false
            cancelBridge.stop()
        }

        cancelBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushCancel()
        cancelClock.advance(to: 1_250)
        cancelBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushCancel()
        #expect(cancelModel.smartToggle.isAwaitingReopen)
        #expect(cancelCommands().isEmpty)

        cancelClock.advance(to: 1_310)
        cancelBridge.simulateControlPacketForTesting(Data([0x08]))
        #expect(!cancelModel.smartToggle.isActive)
        #expect(cancelModel.smartToggle.reopenDelayTimer == nil)
        #expect(cancelKeyEdges() == [true, false])

        cancelClock.advance(to: 1_500)
        #expect(cancelCommands().isEmpty)
    }

    /// #434: When a second physical press (`04 03 02`) arrives while host `MIC_OPEN` (`0C 00`)
    /// is still in flight, do not write `MIC_CLOSE` immediately (which triggers `0x0C` refusal
    /// and a BLE reconnect on G9N9N). Wait for the delayed `04 00 02 00` reply and close it then.
    @Test func secondPressAudioStartWhileMicOpenInFlightDefersMicCloseUntilDelayedReply() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // 1. Short tap -> quick release -> settle delay -> host writes MIC_OPEN (0C 00).
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(model.smartToggle.isAwaitingReopen)

        // 2. 165ms later, before 04 00 02 00 arrives, second physical press arrives as 04 03 02 60.
        //    Must abort smart toggle and release key WITHOUT writing MIC_CLOSE immediately.
        clock.advance(to: 1_535)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        await flushAudio()
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // 3. Delayed reply to the in-flight 0C 00 arrives: recognized via preserved
        //    hostMicrophoneOpenSentAt and safely closed with MIC_CLOSE(0x00).
        clock.advance(to: 1_620)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false])
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])

        // Capture-mode fallback must have been cancelled and never fire at +1000ms.
        clock.advance(to: 3_000)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])
    }

    /// #434 defense-in-depth: A `0x0C` refusal arriving during a local close / cancelled-open
    /// race must stop cleanly without failing the bridge or triggering a BLE reconnect.
    @Test func micRefusedDuringCancelledOpenRaceDoesNotFailOrReconnect() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_370)
        clock.advance(to: 1_535)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        await flushAudio()

        // Remote replies 0C 0F 80 right after the cancelled open: bridge stays .ready.
        clock.advance(to: 1_560)
        bridge.simulateControlPacketForTesting(Data([0x0C, 0x0F, 0x80]))
        await flushAudio()
        guard case .ready = bridge.state else {
            Issue.record("Expected bridge to remain ready on benign close-race 0x0C, got \(bridge.state)")
            return
        }
        #expect(keyEdges() == [true, false])

        // An unexpected 0x0C outside any close/cancel race still transitions to .failed.
        clock.advance(to: 5_000)
        bridge.simulateControlPacketForTesting(Data([0x0C, 0x0F, 0x80]))
        guard case .failed = bridge.state else {
            Issue.record("Expected unexpected 0x0C to fail the bridge, got \(bridge.state)")
            return
        }
    }

    /// #435-2: In tap mode, aborting an in-flight smart-toggle reopen via second press,
    /// reopen timeout, or disconnect must emit exactly one start tap paired with one stop tap.
    @Test func tapModeSmartToggleAbortsAndDisconnectMaintainStartStopTapParity() async throws {
        // 1. Second press while MIC_OPEN is in flight, followed by benign 0x0C race.
        do {
            let fixture = try makeSmartToggleFixture(
                voiceButtonMode: .smartToggle,
                tapModeEnabled: true
            )
            let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
            defer {
                model.started = false
                bridge.stop()
            }

            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
            await flushAudio()
            clock.advance(to: 1_300)
            #expect(keyEdges() == [true, false])

            bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
            await flushAudio()
            clock.advance(to: 1_420) // MIC_OPEN sent
            clock.advance(to: 1_585) // second press arrives while MIC_OPEN is in flight
            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
            await flushAudio()
            clock.advance(to: 1_610) // benign 0x0C race arrives
            bridge.simulateControlPacketForTesting(Data([0x0C, 0x0F, 0x80]))
            await flushAudio()
            clock.advance(to: 2_200)

            #expect(!model.smartToggle.isActive)
            #expect(!model.isStreaming)
            #expect(keyEdges() == [true, false, true, false])
        }

        // 2. Reopen timeout in tap mode emits exactly one stop tap.
        do {
            let fixture = try makeSmartToggleFixture(
                voiceButtonMode: .smartToggle,
                tapModeEnabled: true
            )
            let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
            defer {
                model.started = false
                bridge.stop()
            }

            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
            await flushAudio()
            clock.advance(to: 1_300)
            #expect(keyEdges() == [true, false])

            bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
            await flushAudio()
            clock.advance(to: 1_420) // MIC_OPEN sent
            clock.advance(to: 6_420) // 5s reopen timeout fires
            await flushAudio()
            clock.advance(to: 7_000)

            #expect(!model.smartToggle.isActive)
            #expect(!model.isStreaming)
            #expect(keyEdges() == [true, false, true, false])
        }

        // 3. Disconnect during awaitingReopen in tap mode emits exactly one stop tap (not 0 or 2).
        do {
            let fixture = try makeSmartToggleFixture(
                voiceButtonMode: .smartToggle,
                tapModeEnabled: true
            )
            let (model, bridge, clock, flushAudio, _, _, keyEdges) = fixture
            defer {
                model.started = false
                bridge.stop()
            }

            bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
            await flushAudio()
            clock.advance(to: 1_300)
            #expect(keyEdges() == [true, false])

            bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
            await flushAudio()
            #expect(model.smartToggle.isAwaitingReopen)

            model.bluetoothBridge(bridge, didChange: .reconnecting)
            await flushAudio()
            clock.advance(to: 2_000)

            #expect(!model.smartToggle.isActive)
            #expect(!model.isStreaming)
            #expect(keyEdges() == [true, false, true, false])
        }
    }

    /// #435: Manual Reset Voice State must close the remote mic and clear local smart-toggle
    /// and tap-session state without sending a stop tap to the host dictation app.
    @Test func manualResetVoiceStateStopsRemoteMicAndClearsTapSessionWithoutStopTap() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // Start a hands-free smart-toggle session in tap mode.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_300)
        #expect(keyEdges() == [true, false])

        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_420)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)

        // User triggers "Reset Voice State" from the status menu.
        model.resetVoiceState()
        await flushAudio()
        clock.advance(to: 2_000)

        #expect(!model.smartToggle.isActive)
        #expect(!model.voiceSession.isActive)
        #expect(!model.isStreaming)
        #expect(model.voiceTapSession.phase == .idle)
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
        // Crucial: no stop tap sent to the host (only the original start tap exists).
        #expect(keyEdges() == [true, false])

        // Remote's subsequent 0x00 confirmation must also not emit a stop tap.
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        clock.advance(to: 2_500)
        #expect(keyEdges() == [true, false])
    }

    /// PR #437 review: Manual Reset Voice State during deferred MIC_CLOSE must keep
    /// suppressing a delayed `04 00 02` reply even if it arrives past the 2s window.
    @Test func manualResetDuringDeferredMicOpenSuppressesDelayedReplyOutsideSuppressionWindow() async throws {
        let fixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        // 1. Short tap -> quick release -> settle delay -> host writes MIC_OPEN (0C 00).
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_300)
        #expect(keyEdges() == [true, false])

        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_420)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // 2. Second press arrives while MIC_OPEN is in flight (enters deferral).
        clock.advance(to: 1_585)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        await flushAudio()
        clock.advance(to: 1_900)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])
        #expect(keyEdges() == [true, false, true, false])

        // 3. User triggers Reset Voice State while the bridge is in deferral.
        model.resetVoiceState()
        await flushAudio()
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // 4. Delayed 04 00 02 00 arrives 2.5s later (outside the 2s suppression window):
        //    must be closed with MIC_CLOSE(0x00) and never start a ghost session.
        clock.advance(to: 4_400)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])
        #expect(keyEdges() == [true, false, true, false])
    }

    /// PR #437 review: A benign `0x0C` received during deferred MIC_CLOSE must preserve the
    /// cancelled in-flight open state so a subsequent delayed `04 00 02` cannot start a ghost stream.
    @Test func benignMicRefusedDuringDeferredOpenStillSuppressesDelayedAudioStart() async throws {
        let fixture = try makeSmartToggleFixture(voiceButtonMode: .smartToggle)
        let (model, bridge, clock, flushAudio, _, writtenCommands, keyEdges) = fixture
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x5F]))
        await flushAudio()
        clock.advance(to: 1_250)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_370)
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Second press enters deferral while MIC_OPEN is in flight.
        clock.advance(to: 1_535)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x60]))
        await flushAudio()
        #expect(writtenCommands() == [Data([0x0C, 0x00])])

        // Benign 0x0C arrives during the cancelled-open window.
        clock.advance(to: 1_560)
        bridge.simulateControlPacketForTesting(Data([0x0C, 0x0F, 0x80]))
        await flushAudio()
        guard case .ready = bridge.state else {
            Issue.record("Expected bridge to remain ready on benign close-race 0x0C, got \(bridge.state)")
            return
        }

        // Delayed 04 00 02 00 arrives afterwards: must be closed cleanly, not start streaming.
        clock.advance(to: 1_620)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(writtenCommands() == [Data([0x0C, 0x00]), Data([0x0D, 0x00])])
        #expect(keyEdges() == [true, false])
    }
}
