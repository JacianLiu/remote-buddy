import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Bluetooth discovery paths")
@MainActor
struct BluetoothDiscoverySequenceTests {
    @Test func failedCachedConnectionFindsItsAlreadyConnectedTarget() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)
        let target = UUID(), other = UUID()
        let bridge = BluetoothRemoteBridge(settings: settings, delegate: model,
            targetIdentifier: target, excludedIdentifiers: { [target, other] })
        var policy = BluetoothReconnectPolicy()
        _ = policy.nextAutomaticDelay(bypassCachedTarget: true, jitterUnit: 0.5)
        var paths: [String] = []
        BluetoothDiscoverySequence.run(
            cachedTarget: {
                paths.append("cache")
                return policy.allowsCachedTargetRetrieval ? target : nil
            },
            connectedCandidates: { paths.append("connected"); return [other, target] },
            adopt: { candidate, source in
                guard bridge.acceptsCandidateIdentifier(candidate) else { return false }
                paths.append(source.rawValue)
                return VoiceRemoteAdmission.decide(identifier: candidate,
                    targetIdentifier: bridge.targetIdentifier, advertisesVoiceService: true,
                    name: "Renamed remote", advertisedName: nil).isAdopted
            },
            scan: { paths.append("scan") }
        )
        #expect(paths == ["cache", "connected", "connected_peripheral"])
    }

    @Test func cachedTargetStopsFurtherQueries() {
        var paths: [String] = []
        BluetoothDiscoverySequence.run(
            cachedTarget: { paths.append("cache"); return 1 },
            connectedCandidates: { paths.append("connected"); return [2] },
            adopt: { _, source in paths.append(source.rawValue); return true },
            scan: { paths.append("scan") }
        )
        #expect(paths == ["cache", "target_identifier"])
    }

    @Test func rejectedCandidatesReachScanning() {
        var paths: [String] = []
        BluetoothDiscoverySequence.run(
            cachedTarget: { paths.append("cache"); return 1 },
            connectedCandidates: { paths.append("connected"); return [2, 3] },
            adopt: { candidate, source in paths.append("\(source.rawValue):\(candidate)"); return false },
            scan: { paths.append("scan") }
        )
        #expect(paths == ["cache", "target_identifier:1", "connected",
                          "connected_peripheral:2", "connected_peripheral:3", "scan"])
    }
}

@Suite("Bluetooth write queue and scan watchdog")
@MainActor
struct BluetoothQueueAndWatchdogTests {
    @Test func progressRefreshesWriteTimeoutWhileRepeatedPumpsDoNot() throws {
        let clock = ControlledTestScheduler()
        var budget = 0
        var sent: [Data] = []
        var failures = 0
        let queue = FlowControlledBluetoothWriteQueue(scheduler: clock, canSend: { budget > 0 },
            send: { sent.append($0); budget -= 1 }, onFailure: { failures += 1 })
        for value: UInt8 in [1, 2, 3] { #expect(queue.enqueue(Data([value]))) }
        let old = try #require(clock.tasks.first)
        budget = 1
        queue.pump()
        #expect(sent == [Data([1])])
        #expect(old.cancelled)
        #expect(clock.tasks.count == 2)
        old.fire(includingCancelled: true)
        #expect(failures == 0)
        queue.pump()
        #expect(clock.tasks.count == 2)
        clock.tasks[1].fire()
        #expect(failures == 1)
    }

    @Test func scanningWatchdogRechecksConnectedDevicesAndIgnoresStaleCycles() throws {
        let clock = ControlledTestScheduler()
        let watchdog = BluetoothScanWatchdog(scheduler: clock)
        var rediscoveries = 0
        watchdog.arm(isCurrent: { true }, rediscover: { rediscoveries += 1 })
        let old = try #require(clock.tasks.first)
        watchdog.arm(isCurrent: { true }, rediscover: { rediscoveries += 1 })
        old.fire(includingCancelled: true)
        #expect(rediscoveries == 0)
        clock.fire(afterMilliseconds: 20_000)
        #expect(rediscoveries == 1)
        watchdog.arm(isCurrent: { true }, rediscover: { rediscoveries += 1 })
        watchdog.cancel()
        clock.tasks.last?.fire(includingCancelled: true)
        #expect(rediscoveries == 1)
    }
}
