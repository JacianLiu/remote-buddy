import Foundation
import Testing
@testable import RemoteBuddy

extension G9N9NSmartToggleTests {
    @Test func handsFree011BAudioStallWatchdogSendsMicCloseAndEndsSessionWithoutRollover() async throws {
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle
        )
        bridge.deviceInformation.hidVersion = 0x011B
        defer {
            model.started = false
            bridge.stop()
        }

        // 1. Short tap on 0x011B -> delayed zero-audio stop -> hands-free reopen.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 2_440)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))

        // 2. Incoming audio packets keep resetting the 4s stall watchdog.
        let sampleAudioPacket = Data(repeating: 0x11, count: 20)
        clock.advance(to: 5_000)
        bridge.handleAudio(sampleAudioPacket)
        clock.advance(to: 8_500)
        bridge.handleAudio(sampleAudioPacket)
        #expect(bridge.streaming)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))

        // 3. Hardware silently stops sending audio (e.g. 0x011B 60s cutoff without AUDIO_STOP).
        // At 3.5s elapsed: still streaming.
        clock.advance(to: 12_000)
        #expect(bridge.streaming)
        #expect(!writtenCommands().contains(Data([0x0D, 0x00])))

        // At 4.0s elapsed (8_500 + 4_000 = 12_500): watchdog sends MIC_CLOSE and ends session.
        clock.advance(to: 12_500)
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(!model.smartToggle.isActive)
        #expect(bridge.lastVoiceStopReason == .audioStallTimeout)
        #expect(writtenCommands().contains(Data([0x0D, 0x00])))
        // Only the initial hands-free reopen MIC_OPEN was sent; no 55s rollover reopen.
        #expect(writtenCommands().filter { $0 == Data([0x0C, 0x00]) }.count == 1)
    }

    @Test func holdToTalkAudioStallWatchdogEndsSessionAfter4Seconds() async throws {
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = try makeSmartToggleFixture(
            voiceButtonMode: .holdToTalk
        )
        defer {
            model.started = false
            bridge.stop()
        }

        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x07]))
        await flushAudio()
        #expect(bridge.streaming)

        // Before 4s: still streaming.
        clock.advance(to: 4_500)
        #expect(bridge.streaming)

        // At 4s after start (1_000 + 4_000 = 5_000): watchdog sends MIC_CLOSE and stops streaming.
        clock.advance(to: 5_000)
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(bridge.lastVoiceStopReason == .audioStallTimeout)
        #expect(writtenCommands().contains(Data([0x0D, 0x07])))
    }

    @Test func longSessionWithContinuousAudioPacketsKeepsWatchdogAliveAcrossKeepalives() async throws {
        let (model, bridge, clock, flushAudio, _, writtenCommands, _) = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle
        )
        bridge.deviceInformation.hidVersion = 0x0110
        defer {
            model.started = false
            bridge.stop()
        }

        // Enter hands-free mode at t=1_450 with the default 4s audio-stall watchdog active.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 1_300)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        clock.advance(to: 1_450)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))

        // Feed audio packets every 2s across 24s (spanning two 10s MIC_EXTEND keepalives).
        let sampleAudioPacket = Data(repeating: 0x11, count: 20)
        for step in 1...12 {
            clock.advance(to: 1_450 + UInt64(step) * 2_000)
            bridge.handleAudio(sampleAudioPacket)
        }
        await flushAudio()

        #expect(bridge.streaming)
        #expect(model.isStreaming)
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(bridge.lastVoiceStopReason == nil)
        #expect(writtenCommands().filter { $0 == Data([0x0E, 0x00]) }.count == 2)
        #expect(!writtenCommands().contains(Data([0x0D, 0x00])))

        // User ends the session normally via second press (host sends MIC_CLOSE, remote confirms 0x00 0x00).
        bridge.simulateControlPacketForTesting(Data([0x08]))
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        #expect(!bridge.streaming)
        #expect(!model.isStreaming)
        #expect(!model.smartToggle.isActive)
        #expect(bridge.lastVoiceStopReason == .localStop)
    }

    @Test func tapModeSafeTimeoutSuppressesStopTapAfterSilenceNotice() async throws {
        // 1. After 60s silence notice in Tap mode: safe_timeout closes the mic WITHOUT emitting a toggle shortcut tap.
        let silentFixture = try makeSmartToggleFixture(
            voiceButtonMode: .smartToggle,
            tapModeEnabled: true
        )
        let (silentModel, silentBridge, silentClock, flushSilent, _, silentCommands, silentKeyEdges) = silentFixture
        silentBridge.deviceInformation.hidVersion = 0x0110
        silentBridge.audioStallTimeout = nil
        silentModel.settings.voiceAutoStopDuration = .threeMinutes
        silentModel.onVoiceSilenceNoticePresented = { _, _ in }
        defer {
            silentModel.started = false
            silentBridge.stop()
        }

        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushSilent()
        silentClock.advance(to: 1_300)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushSilent()
        silentClock.advance(to: 1_450)
        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSilent()
        #expect(silentKeyEdges() == [true, false])

        // Audio received at t=3.0s, then 60s silence notice fires at t=63.0s.
        silentModel.voiceSilenceNoticeTracker.audioReceived(at: 3.0)
        silentClock.advance(to: 63_000)
        #expect(silentModel.evaluateVoiceSilenceNotice(now: 63.0))
        #expect(silentModel.voiceSilenceNoticeTracker.didPresent)

        // 3-minute deadline fires at t=1_450 + 180_000 = 181_450.
        silentClock.advance(to: 181_450)
        guard case .closing = silentModel.smartToggle.phase else {
            Issue.record("Expected closing phase on 3-minute safe_timeout")
            return
        }
        #expect(silentCommands().last == Data([0x0D, 0x00]))
        silentClock.advance(to: 181_480)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushSilent()
        silentClock.advance(to: 182_120)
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
        activeBridge.audioStallTimeout = nil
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
        activeClock.advance(to: 1_450)
        activeBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushActive()
        #expect(activeKeyEdges() == [true, false])
        #expect(!activeModel.voiceSilenceNoticeTracker.didPresent)

        activeClock.advance(to: 181_450)
        activeBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushActive()
        activeClock.advance(to: 182_120)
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
        bridge.audioStallTimeout = nil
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
        clock.advance(to: 1_450)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(keyEdges() == [true, false])

        // Silence notice fires at t=63.0s after audio at t=3.0s.
        model.voiceSilenceNoticeTracker.audioReceived(at: 3.0)
        clock.advance(to: 63_000)
        #expect(model.evaluateVoiceSilenceNotice(now: 63.0))
        #expect(model.voiceSilenceNoticeTracker.didPresent)

        // User resumes speaking at t=150.0s (within 60s of the 181.45s safe_timeout).
        clock.advance(to: 150_000)
        model.bluetoothBridge(bridge, didDecode: [300, -280, 220])
        #expect(!model.voiceSilenceNoticeTracker.isCurrentlySilent(now: 181.45))

        // At safe_timeout, audio was recent so stop tap MUST still be emitted.
        clock.advance(to: 181_450)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        clock.advance(to: 182_120)
        #expect(!model.smartToggle.isActive)
        #expect(!model.isStreaming)
        #expect(keyEdges() == [true, false, true, false])
    }
}
