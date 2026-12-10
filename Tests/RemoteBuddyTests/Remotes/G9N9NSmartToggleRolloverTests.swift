import Foundation
import Testing
@testable import RemoteBuddy

extension G9N9NSmartToggleTests {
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

        // Short tap on 0x011B -> delayed zero-audio stop -> hands-free reopen at t=2_440.
        bridge.simulateControlPacketForTesting(Data([0x04, 0x03, 0x02, 0x01]))
        await flushAudio()
        clock.advance(to: 2_290)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(keyEdges() == [true, false])

        clock.advance(to: 2_440)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))

        // Just before 55s rollover (2_440 + 55_000 = 57_440): no MIC_CLOSE yet.
        clock.advance(to: 57_439)
        #expect(!model.smartToggle.state.isRollingOverSegment)
        #expect(!writtenCommands().contains(Data([0x0D, 0x00])))

        // At 55s: proactively sends MIC_CLOSE (0D 00) without sending a tap stop shortcut.
        clock.advance(to: 57_440)
        #expect(model.smartToggle.state.isRollingOverSegment)
        #expect(writtenCommands().last == Data([0x0D, 0x00]))
        #expect(keyEdges() == [true, false])

        // Hardware confirms AUDIO_STOP (00 00) -> reopens via MIC_OPEN (0C 00) after 120ms settle delay.
        clock.advance(to: 57_470)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.isAwaitingReopen)
        #expect(writtenCommands().last == Data([0x0D, 0x00]))

        clock.advance(to: 57_590)
        #expect(writtenCommands().last == Data([0x0C, 0x00]))
        #expect(keyEdges() == [true, false])

        // Hardware answers AUDIO_START (04 00 02 00) -> back to handsFreeActive without duplicate tap.
        clock.advance(to: 57_620)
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
        clock.advance(to: 2_440)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        // Trigger 55s rollover.
        clock.advance(to: 57_440)
        #expect(model.smartToggle.state.isRollingOverSegment)

        // User presses voice key before 00 00 arrives -> must transition to closing, not reopen.
        clock.advance(to: 57_455)
        bridge.simulateControlPacketForTesting(Data([0x08]))
        guard case .closing = model.smartToggle.phase else {
            Issue.record("Expected closing phase when second press arrives during rollover")
            return
        }

        let commandCountBeforeStop = writtenCommands().count
        clock.advance(to: 57_470)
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
        clock.advance(to: 1_350)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        clock.advance(to: 61_350)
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
        silentClock.advance(to: 2_440)
        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSilent()
        #expect(silentKeyEdges() == [true, false])

        // Audio received at t=3.0s, then 60s silence notice fires at t=63.0s.
        silentModel.voiceSilenceNoticeTracker.audioReceived(at: 3.0)

        // First rollover at t=57_440.
        silentClock.advance(to: 57_440)
        #expect(silentModel.smartToggle.state.isRollingOverSegment)
        silentClock.advance(to: 57_470)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushSilent()
        silentClock.advance(to: 57_620)
        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSilent()

        // Silence notice presents at t=63.0s.
        silentClock.advance(to: 63_000)
        #expect(silentModel.evaluateVoiceSilenceNotice(now: 63.0))
        #expect(silentModel.voiceSilenceNoticeTracker.didPresent)

        // Second rollover at t=57_620 + 55_000 = 112_620.
        silentClock.advance(to: 112_620)
        #expect(silentModel.smartToggle.state.isRollingOverSegment)
        silentClock.advance(to: 112_650)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushSilent()
        silentClock.advance(to: 112_800)
        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSilent()

        // Third rollover at t=112_800 + 55_000 = 167_800.
        silentClock.advance(to: 167_800)
        #expect(silentModel.smartToggle.state.isRollingOverSegment)
        silentClock.advance(to: 167_830)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushSilent()
        silentClock.advance(to: 167_980)
        silentBridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushSilent()

        // Original 3-minute deadline fires at t=2_440 + 180_000 = 182_440 (not extended by rollovers).
        silentClock.advance(to: 182_440)
        guard case .closing = silentModel.smartToggle.phase else {
            Issue.record("Expected closing phase on original 3-minute safe_timeout")
            return
        }
        #expect(silentCommands().last == Data([0x0D, 0x00]))
        silentClock.advance(to: 182_470)
        silentBridge.simulateControlPacketForTesting(Data([0x00, 0x00]))
        await flushSilent()
        silentClock.advance(to: 183_120)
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
        clock.advance(to: 2_440)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        // 55s rollover sends MIC_CLOSE; remote answers with 00 02 (remoteNotification).
        clock.advance(to: 57_440)
        #expect(model.smartToggle.state.isRollingOverSegment)
        #expect(writtenCommands().last == Data([0x0D, 0x00]))

        clock.advance(to: 57_470)
        bridge.simulateControlPacketForTesting(Data([0x00, 0x02]))
        await flushAudio()
        #expect(model.smartToggle.phase == .awaitingReopen(bridgeID: bridge.deviceIdentifier!, isRollover: true))
        #expect(writtenCommands().last == Data([0x0D, 0x00]))

        clock.advance(to: 57_590)
        #expect(writtenCommands().last == Data([0x0C, 0x00]))

        clock.advance(to: 57_620)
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
        clock.advance(to: 2_440)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()

        // Simulate bridge.streaming already false (mic already closed) before the 55s rollover timer fires.
        bridge.audioDecoder.reset()
        bridge.simulateMicrophoneOpenedForTesting(false)
        await flushAudio()
        #expect(!bridge.streaming)
        let commandsBeforeRollover = writtenCommands().count

        clock.advance(to: 57_440)
        #expect(model.smartToggle.phase == .awaitingReopen(bridgeID: bridge.deviceIdentifier!, isRollover: true))
        #expect(Array(writtenCommands().dropFirst(commandsBeforeRollover)) == [Data([0x0C, 0x00])])

        clock.advance(to: 57_470)
        bridge.simulateControlPacketForTesting(Data([0x04, 0x00, 0x02, 0x00]))
        await flushAudio()
        #expect(model.smartToggle.phase == .handsFreeActive(bridgeID: bridge.deviceIdentifier!))
        #expect(model.isStreaming)
        #expect(keyEdges() == [true, false])
    }
}
