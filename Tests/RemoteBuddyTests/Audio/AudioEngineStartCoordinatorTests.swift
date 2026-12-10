import Foundation
import Testing
@testable import RemoteBuddy

@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import RemoteBuddy

private enum AudioEngineStartTestError: Error {
    case expectedFailure
}

private final class LockedLogBox: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func append(_ entry: String) {
        lock.lock()
        entries.append(entry)
        lock.unlock()
    }

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

private final class LockedIntBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    var current: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

@Suite("Audio engine start coordinator")
struct AudioEngineStartCoordinatorTests {
    @Test func coordinatorReturnsReadyWhenWorkCompletesBeforeTimeout() {
        let coordinator = AudioEngineStartCoordinator(timeout: 0.5)
        let cleanupCount = LockedIntBox()
        let outcome = coordinator.run(
            operationID: 1,
            attempt: 1,
            work: { token in
                #expect(!token.isCancelled)
                return 42
            },
            cleanup: {
                cleanupCount.increment()
            }
        )
        guard case .ready(let value) = outcome else {
            Issue.record("Expected ready outcome")
            return
        }
        #expect(value == 42)
        #expect(cleanupCount.current == 0)
    }

    @Test func coordinatorCancelsTokenRunsCleanupAndUnblocksOnTimeout() {
        let gate = DispatchSemaphore(value: 0)
        let cleanupDone = DispatchSemaphore(value: 0)
        let workDone = DispatchSemaphore(value: 0)
        let tokenCancelledAfterUnblock = LockedIntBox()
        defer { gate.signal() }

        let coordinator = AudioEngineStartCoordinator(timeout: 0.05)
        let outcome: AudioEngineStartOutcome<Int> = coordinator.run(
            operationID: 2,
            attempt: 1,
            work: { token in
                _ = gate.wait(timeout: .now() + 2)
                if token.isCancelled {
                    tokenCancelledAfterUnblock.increment()
                }
                workDone.signal()
                return 99
            },
            cleanup: {
                cleanupDone.signal()
            }
        )

        guard case .timedOut = outcome else {
            Issue.record("Expected timedOut outcome")
            return
        }
        gate.signal()
        #expect(cleanupDone.wait(timeout: .now() + 1) == .success)
        #expect(workDone.wait(timeout: .now() + 1) == .success)
        #expect(tokenCancelledAfterUnblock.current == 1)
    }

    @Test func coordinatorCleansUpExactlyOnceAfterBlockedWorkReturns() {
        let queue = DispatchQueue(label: "test.audio.start.cleanup")
        let workStarted = DispatchSemaphore(value: 0)
        let allowWorkToFinish = DispatchSemaphore(value: 0)
        let cleanupCount = LockedIntBox()
        let stages = LockedLogBox()
        let coordinator = AudioEngineStartCoordinator(timeout: 0.05, queueFactory: { _, _ in queue })
        let outcome: AudioEngineStartOutcome<Int> = coordinator.run(
            operationID: 3,
            attempt: 1,
            work: { token in
                workStarted.signal()
                _ = allowWorkToFinish.wait(timeout: .now() + 5)
                #expect(token.isCancelled)
                stages.append("work finished")
                return 7
            },
            cleanup: {
                cleanupCount.increment()
                stages.append("cleanup")
            }
        )
        #expect(workStarted.wait(timeout: .now() + 1) == .success)
        if case .timedOut = outcome {} else { Issue.record("Expected timedOut outcome") }
        #expect(cleanupCount.current == 0)
        allowWorkToFinish.signal()
        queue.sync {}
        #expect(cleanupCount.current == 1)
        #expect(stages.values == ["work finished", "cleanup"])
    }

    @Test func blockedAudioGraphBuildTimesOutBoundedlyAndKeepsQueueMoving() async {
        guard let device = CoreAudioDeviceCatalog.outputDevices().first else { return }
        let logs = LockedLogBox()
        let gate = DispatchSemaphore(value: 0)
        defer { for _ in 0..<4 { gate.signal() } }

        let attempts = LockedIntBox()
        let output = VirtualAudioOutput(
            logger: logs.append,
            engineStartCoordinator: AudioEngineStartCoordinator(timeout: 0.05),
            audioGraphFactory: {
                let attempt = attempts.increment()
                if attempt <= 2 {
                    _ = gate.wait(timeout: .now() + 5)
                }
                throw AudioEngineStartTestError.expectedFailure
            }
        )

        let first = AsyncStream<Bool>.makeStream()
        let startedAt = ProcessInfo.processInfo.systemUptime
        output.configureAsync(deviceUID: device.uid) { ok in
            first.continuation.yield(ok)
            first.continuation.finish()
        }
        var firstResults: [Bool] = []
        for await value in first.stream { firstResults.append(value) }
        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt

        #expect(firstResults == [false])
        #expect(elapsed < 2.0)
        #expect(attempts.current == 2)
        #expect(logs.values.contains {
            $0.contains("phase=timed_out") && $0.contains("last_stage=build_graph")
        })

        let second = AsyncStream<Bool>.makeStream()
        output.configureAsync(deviceUID: device.uid) { ok in
            second.continuation.yield(ok)
            second.continuation.finish()
        }
        var secondResults: [Bool] = []
        for await value in second.stream { secondResults.append(value) }

        #expect(secondResults == [false])
        #expect(logs.values.contains { $0.contains("operation_id=2 phase=started") })
    }
}

@Suite("ATVV stream start ordering")
struct AudioStreamStartTests {
    @Test func onlyDistinctExplicitIdentifiersReplaceAnActiveStream() {
        #expect(!ATVVStreamStartPolicy.shouldReplaceStream(isStreaming: true, activeSessionID: nil, incomingSessionID: 7))
        #expect(!ATVVStreamStartPolicy.shouldReplaceStream(isStreaming: true, activeSessionID: 7, incomingSessionID: 7))
        #expect(!ATVVStreamStartPolicy.shouldReplaceStream(isStreaming: true, activeSessionID: 7, incomingSessionID: nil))
        #expect(!ATVVStreamStartPolicy.shouldReplaceStream(isStreaming: false, activeSessionID: 7, incomingSessionID: 8))
        #expect(ATVVStreamStartPolicy.shouldReplaceStream(isStreaming: true, activeSessionID: 7, incomingSessionID: 8))
    }

    @Test func lateControlStartPreservesPartialFramesPredictorAndFilterHistory() {
        let decoder = ATVVAudioDecoder()
        let reference = ATVVAudioDecoder()
        #expect(decoder.beginStream())
        #expect(reference.beginStream())
        let first = Data(repeating: 0x37, count: 120)
        #expect(decoder.append(first, frameSize: 120, gainDB: 0) == reference.append(first, frameSize: 120, gainDB: 0))
        let partial = Data(repeating: 0x24, count: 37)
        #expect(decoder.append(partial, frameSize: 120, gainDB: 0).isEmpty)
        _ = reference.append(partial, frameSize: 120, gainDB: 0)
        #expect(!decoder.beginStream()) // late or duplicate 0x04
        #expect(decoder.pendingByteCount == 37)
        let tail = Data(repeating: 0x56, count: 83)
        #expect(decoder.append(tail, frameSize: 120, gainDB: 0) == reference.append(tail, frameSize: 120, gainDB: 0))
        decoder.reset()
        #expect(decoder.beginStream())
        let clean = ATVVAudioDecoder()
        #expect(clean.beginStream())
        #expect(decoder.append(first, frameSize: 120, gainDB: 0) == clean.append(first, frameSize: 120, gainDB: 0))
    }
}

@Suite("Audio startup generation lifecycle")
@MainActor
struct AudioStartupGenerationLifecycleTests {
    @Test func staleAudioStartupCannotStopNewSession() async throws {
        let values = EphemeralUserDefaults()
        let model = BridgeAppModel(settings: AppSettings(defaults: values))
        model.started = true
        defer { model.started = false }
        model.audio.startupGeneration = 2
        model.audio.output.registerPendingVoiceBuffer()
        model.finishAudioStartup(generation: 1, configurationGeneration: 1, configured: false, devices: [])
        // Wait for the actual production cleanup queue; no live HAL device is allocated.
        await withCheckedContinuation { continuation in
            model.audio.preparationQueue.async { continuation.resume() }
        }
        #expect(model.audio.output.pendingVoiceBufferCountForDiagnostics == 1)
    }

    @Test func startupAlwaysTargetsOwnedMicrophoneAndRejectsStaleEnumeration() throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        let model = BridgeAppModel(settings: settings)
        model.started = true
        defer { model.started = false }
        model.audio.startupGeneration = 2
        // Represents the main-actor handoff after a slow background enumeration.
        var requests: [String] = []
        model.prepareAudioStartup(generation: 1, devices: [], configureOutput: { uid, _ in requests.append(uid) })
        #expect(requests.isEmpty)
        model.prepareAudioStartup(generation: 2, devices: [], configureOutput: { uid, _ in requests.append(uid) })
        #expect(requests == [BuddyMicrophoneDevicePolicy.deviceUID])
        #expect(settings.selectedAudioDeviceUID == BuddyMicrophoneDevicePolicy.deviceUID)
        #expect(model.audio.output.pendingVoiceBufferCountForDiagnostics == 0)
    }
}
