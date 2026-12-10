import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Voice presses during stop pulses")
struct VoiceTapStopPulseTests {
    @Test(arguments: [1, 2], [false, true])
    func queuedPressWaitsForReleaseAndPreservesItsAudio(startTaps: Int, quickRelease: Bool) {
        let clock = ControlledTestScheduler()
        var edges: [Bool] = []
        var audio: [[Int16]] = []
        let session = VoiceTapSessionController(startTapCount: { startTaps },
            maximumPreRollSampleCount: 4, schedule: clock.voiceSchedule,
            setTriggerPressed: { edges.append($0); return true },
            enqueueAudio: { audio.append($0) }, drainAudio: { _, done in done() },
            onFailure: { _ in Issue.record("Unexpected key failure") })
        session.setEnabled(true)
        #expect(session.startVoice())
        clock.advance(to: 500)
        #expect(session.stopVoice())
        guard case .stopping = session.phase else { Issue.record("Expected stop pulse"); return }
        let priorEdges = edges
        #expect(session.startVoice())
        #expect(session.receive([1, 2, 3]))
        #expect(session.receive([4, 5, 6]))
        if quickRelease { #expect(session.stopVoice()) }
        clock.advance(to: 619)
        #expect(edges == priorEdges)
        #expect(audio.isEmpty)
        clock.runAll()
        #expect(audio == [[3, 4, 5, 6]])
        if !quickRelease {
            guard case .active = session.phase else { Issue.record("Queued press was lost"); return }
            #expect(session.stopVoice())
            clock.runAll()
        }
        #expect(session.phase == .idle)
        #expect(edges == Array(repeating: [true, false], count: 2 * (startTaps + 1)).flatMap { $0 })
    }

    @Test func failedOldStopReleaseCannotStartQueuedVoice() {
        let clock = ControlledTestScheduler()
        var allowRelease = true
        var downs = 0
        var audio: [[Int16]] = []
        let session = VoiceTapSessionController(schedule: clock.voiceSchedule,
            setTriggerPressed: { down in
                if down { downs += 1 }
                return down || allowRelease
            }, enqueueAudio: { audio.append($0) }, drainAudio: { _, done in done() }, onFailure: { _ in })
        session.setEnabled(true)
        #expect(session.startVoice())
        clock.advance(to: 500)
        #expect(session.stopVoice())
        #expect(session.startVoice())
        #expect(session.receive([7, 8]))
        allowRelease = false
        clock.advance(to: 620)
        #expect(downs == 2)
        #expect(audio.isEmpty)
        #expect(session.requiresCleanupBeforeMapping)
        allowRelease = true
        clock.runAll()
        #expect(downs == 2)
        #expect(!session.requiresCleanupBeforeMapping)
    }
}

@Suite("Voice tap quick release")
struct VoiceTapQuickReleaseTests {
    @Test func releaseBeforeStartDelayCancelsBothPulsesAndStaleCallbacks() {
        let clock = ControlledTestScheduler()
        var edges: [Bool] = []
        var samples: [[Int16]] = []
        let session = VoiceTapSessionController(schedule: clock.voiceSchedule,
            setTriggerPressed: { edges.append($0); return true }, enqueueAudio: { samples.append($0) },
            drainAudio: { _, done in done() }, onFailure: { _ in Issue.record("Unexpected failure") })
        session.setEnabled(true)
        #expect(session.startVoice())
        #expect(session.receive([1, 2]))
        #expect(session.stopVoice())
        #expect(session.phase == .idle)
        clock.tasks.forEach { $0.fire(includingCancelled: true) }
        #expect(edges.isEmpty)
        #expect(samples.isEmpty)
        #expect(session.startVoice())
        clock.advance(to: 150)
        #expect(edges == [true])
        clock.advance(to: 270)
        #expect(edges == [true, false])
        #expect(session.stopVoice())
        clock.runAll()
        #expect(session.phase == .idle)
    }
}

@Suite("Scheduled voice task lifetime")
@MainActor
struct ScheduledVoiceTaskLifetimeTests {
    private final class Probe {}

    @Test func cancellationHandleCanCrossQueuesWithoutExecutingScheduledWork() async {
        var queued: DispatchWorkItem?
        var calls = 0
        let task = ScheduledOperation.scheduled(after: 1, enqueue: { _, item in queued = item }) { calls += 1 }
        await Task.detached { task.cancel() }.value
        queued?.perform()
        #expect(calls == 0)
    }

    @Test func mainQueueCleanupFromBackgroundCancellationRunsExactlyOnceOnMain() async {
        var calls = 0
        await withCheckedContinuation { continuation in
            let task = ScheduledOperation.mainQueueCancellation {
                #expect(Thread.isMainThread)
                calls += 1
                continuation.resume()
            }
            DispatchQueue.global().async { task.cancel(); task.cancel() }
        }
        #expect(calls == 1)
    }

    @Test func completedTaskReleasesCapturedObjects() {
        var probe: Probe? = Probe()
        weak let observed = probe
        var calls = 0
        var queued: DispatchWorkItem?
        let task = ScheduledOperation.scheduled(after: 0, enqueue: { _, item in queued = item }) { [retained = probe!] in
            withExtendedLifetime(retained) { calls += 1 }
        }
        probe = nil
        queued?.perform()
        #expect(calls == 1)
        #expect(observed == nil)
        withExtendedLifetime(task) {}
    }

    @Test func cancellationReleasesCapturedObjectsBeforeDeadline() {
        var probe: Probe? = Probe()
        weak let observed = probe
        var calls = 0
        var queued: DispatchWorkItem?
        let task = ScheduledOperation.scheduled(after: 0.05, enqueue: { _, item in queued = item }) { [retained = probe!] in
            withExtendedLifetime(retained) { calls += 1 }
        }
        probe = nil
        task.cancel()
        task.cancel()
        #expect(observed == nil)
        queued?.perform()
        #expect(calls == 0)
        #expect(observed == nil)
    }
}
