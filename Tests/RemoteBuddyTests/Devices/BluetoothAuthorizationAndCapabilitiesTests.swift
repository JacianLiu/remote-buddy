import CoreBluetooth
import Foundation
import Testing
@testable import RemoteBuddy

extension BluetoothLifecycleTests {
    @Test func transientUnauthorizedReleasesCentralWithoutLatchingRealPermissionDenial() {
        let generation: UInt64 = 21
        let transition = BluetoothCentralRecoveryPolicy.transition(
            from: .scanning(generation),
            generation: generation,
            event: .transientUnauthorized,
            shouldRun: true
        )

        #expect(transition == BluetoothCentralRecoveryTransition(
            phase: .stopped,
            shouldCancelScheduledReconnect: true,
            shouldDiscover: false,
            shouldStartFreshConnectionCycle: false,
            shouldReleaseCentral: true,
            shouldResetReconnectPolicy: false,
            shouldRetryTransientUnauthorized: true
        ))

        let stoppedTransition = BluetoothCentralRecoveryPolicy.transition(
            from: .scanning(generation),
            generation: generation,
            event: .transientUnauthorized,
            shouldRun: false
        )
        #expect(!stoppedTransition.shouldRetryTransientUnauthorized)
    }

    @Test func realUnauthorizedStillLatchesPermissionDenial() {
        let generation: UInt64 = 21
        let transition = BluetoothCentralRecoveryPolicy.transition(
            from: .ready(generation),
            generation: generation,
            event: .unauthorized,
            shouldRun: true
        )

        #expect(transition.shouldReleaseCentral)
        #expect(transition.phase == .stopped)
        #expect(!transition.shouldRetryTransientUnauthorized)
    }

    @Test func unauthorizedClassificationDependsOnCBManagerAuthorization() {
        #expect(
            BluetoothCentralRecoveryPolicy.unauthorizedEvent(for: .allowedAlways)
                == .transientUnauthorized
        )
        #expect(
            BluetoothCentralRecoveryPolicy.unauthorizedEvent(for: .denied)
                == .unauthorized
        )
        #expect(
            BluetoothCentralRecoveryPolicy.unauthorizedEvent(for: .restricted)
                == .unauthorized
        )
        #expect(
            BluetoothCentralRecoveryPolicy.unauthorizedEvent(for: .notDetermined)
                == .unauthorized
        )
    }

    @Test @MainActor func transientUnauthorizedSchedulesBoundedRetriesAndRestoresState() throws {
        final class DummyDelegate: BluetoothRemoteBridgeDelegate {
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
            func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) {}
            func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
            func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
        }

        var scheduledDelays: [TimeInterval] = []
        var executedWork: [DispatchWorkItem] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: DummyDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { delay, work in
                scheduledDelays.append(delay)
                executedWork.append(work)
            }
        )
        bridge.shouldRun = true

        // Four retries with short exponential backoff (~2.25s window), each leaving a
        // fresh central-creation work item pending without consuming the normal reconnect budget.
        for expectedDelay in [0.15, 0.3, 0.6, 1.2] {
            bridge.scheduleTransientUnauthorizedRetry()
            #expect(bridge.lifecycle == .stopped)
            #expect(bridge.state == .reconnecting)
            #expect(bridge.reconnectFailureCountForTesting == 0)
            #expect(scheduledDelays.last == expectedDelay)
            #expect(scheduledDelays.count == Int(bridge.transientUnauthorizedRetryCount))
        }
        #expect(scheduledDelays.count == 4)
        #expect(executedWork.count == 4)

        // After the budget is spent the bridge surfaces a real permission denial
        // instead of retrying forever.
        bridge.scheduleTransientUnauthorizedRetry()
        #expect(scheduledDelays.count == 4)
        #expect(bridge.transientUnauthorizedRetryCount == 4)
        #expect(bridge.state == .bluetoothUnavailable(LocalizedMessage(BluetoothStatusKeys.permissionDenied)))
        #expect(bridge.reconnectFailureCountForTesting == 0)

        // Reaching poweredOn confirms permission desync recovered even before didConnect.
        bridge.lifecycle = .scanning(1)
        _ = bridge.applyCentralRecoveryTransition(.poweredOn, generation: 1)
        #expect(bridge.transientUnauthorizedRetryCount == 0)

        // Superseded retry callback must be ignored even while lifecycle remains .stopped.
        bridge.lifecycle = .stopped
        bridge.scheduleTransientUnauthorizedRetry()
        #expect(bridge.transientUnauthorizedRetryCount == 1)
        let supersededWork = try #require(executedWork.last)
        let replacement = DispatchWorkItem {}
        bridge.reconnectWorkItem = replacement
        supersededWork.perform()
        #expect(bridge.lifecycle == .stopped)
        #expect(bridge.central == nil)
        #expect(bridge.reconnectWorkItem === replacement)

        // Stale retry callback must be ignored once lifecycle is no longer stopped.
        bridge.scheduleTransientUnauthorizedRetry()
        #expect(bridge.transientUnauthorizedRetryCount == 2)
        bridge.lifecycle = .scanning(2)
        executedWork.last?.perform()
        #expect(bridge.lifecycle == .scanning(2))
        #expect(bridge.central == nil)

        // A manual reconnect clears the budget so the next wake can retry again.
        bridge.reconnectNow()
        #expect(bridge.transientUnauthorizedRetryCount == 0)
    }

    @Test @MainActor func transientUnauthorizedSkipsRetryWhileSystemSuspended() throws {
        final class DummyDelegate: BluetoothRemoteBridgeDelegate {
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
            func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) {}
            func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
            func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
            func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
        }

        var scheduled = 0
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: DummyDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in scheduled += 1 }
        )
        bridge.shouldRun = true
        _ = bridge.systemSuspension.suspend(phase: .scanning(1))

        bridge.scheduleTransientUnauthorizedRetry()
        #expect(scheduled == 0)
        #expect(bridge.transientUnauthorizedRetryCount == 0)
        #expect(bridge.systemSuspension.connectionCycleNeeded)
    }

    @Test func capabilitiesRetryPolicyProvidesBoundedDelaysInsideInitializationTimeout() {
        #expect(BluetoothCapabilitiesRetryPolicy.nextDelay(afterAttempt: 0) == 0.6)
        #expect(BluetoothCapabilitiesRetryPolicy.nextDelay(afterAttempt: 1) == 1.2)
        #expect(BluetoothCapabilitiesRetryPolicy.nextDelay(afterAttempt: 2) == 2.4)
        #expect(BluetoothCapabilitiesRetryPolicy.nextDelay(afterAttempt: 3) == nil)
    }

    @Test @MainActor func capabilitiesRetryResendsGetCapsAndCancelsOnCapabilitiesResponse() throws {
        let scheduler = ControlledTestScheduler()
        var written: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            scheduleCapabilitiesRetry: scheduler.voiceSchedule
        )
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { data in
            written.append(data)
            return true
        }

        bridge.simulateAwaitingCapabilitiesForTesting(modelFormatResolved: false)
        #expect(scheduler.tasks.map(\.delay) == [600])
        #expect(bridge.hasPendingCapabilitiesRetryForTesting)

        scheduler.runNext()
        #expect(written == [ATVVProtocol.getCapabilitiesV10])
        #expect(scheduler.tasks.map(\.delay) == [600, 1200])

        let secondTask = try #require(scheduler.tasks.last)
        #expect(!secondTask.cancelled)

        // Valid ATVV v1.0 CAPS_RESP (0x0B): version=0x0100, codecs=0x03 (16kHz), interaction=0x03, frameSize=134.
        bridge.simulateControlPacketForTesting(Data([0x0B, 0x01, 0x00, 0x03, 0x03, 0x00, 0x86, 0x00, 0x14]))
        #expect(bridge.capabilitiesConfirmedForTesting)
        #expect(!bridge.hasPendingCapabilitiesRetryForTesting)
        #expect(secondTask.cancelled)

        // Even an already-dequeued timer firing after confirmation must not write again.
        secondTask.fire(includingCancelled: true)
        #expect(written == [ATVVProtocol.getCapabilitiesV10])
    }

    @Test @MainActor func capabilitiesRetryExhaustsAtThreeAttemptsAndDefersWhileWriteInFlight() throws {
        let scheduler = ControlledTestScheduler()
        var written: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            scheduleCapabilitiesRetry: scheduler.voiceSchedule
        )
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { data in
            written.append(data)
            return true
        }

        bridge.simulateAwaitingCapabilitiesForTesting()
        scheduler.runAll()
        #expect(scheduler.tasks.map(\.delay) == [600, 1200, 2400])
        #expect(written == Array(repeating: ATVVProtocol.getCapabilitiesV10, count: 3))
        #expect(!bridge.hasPendingCapabilitiesRetryForTesting)

        // When a control write is already in flight, an attempt defers without burning
        // retry quota; once pending writes clear, all 3 retries still execute.
        let deferredScheduler = ControlledTestScheduler()
        var deferredWrites: [Data] = []
        let deferredBridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            scheduleCapabilitiesRetry: deferredScheduler.voiceSchedule
        )
        defer { deferredBridge.stop() }
        deferredBridge.testingControlWriteHandler = { data in
            deferredWrites.append(data)
            return true
        }

        deferredBridge.simulateAwaitingCapabilitiesForTesting()
        #expect(deferredBridge.enqueueUnacknowledgedWriteForTesting(Data([0x0A])))
        #expect(deferredBridge.hasPendingWriteWorkForTesting)

        deferredScheduler.runNext()
        #expect(deferredWrites.isEmpty)
        #expect(deferredBridge.capabilitiesRetryAttempt == 0)
        #expect(deferredScheduler.tasks.map(\.delay) == [600, 500])

        deferredBridge.clearPendingWritesForTesting()
        #expect(!deferredBridge.hasPendingWriteWorkForTesting)
        deferredScheduler.runAll()
        #expect(deferredScheduler.tasks.map(\.delay) == [600, 500, 1200, 2400])
        #expect(deferredWrites == Array(repeating: ATVVProtocol.getCapabilitiesV10, count: 3))
        #expect(!deferredBridge.hasPendingCapabilitiesRetryForTesting)

        // Repeated deferrals while a write stays stuck remain bounded by maximumDeferrals.
        let stuckScheduler = ControlledTestScheduler()
        var stuckWrites: [Data] = []
        let stuckBridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            scheduleCapabilitiesRetry: stuckScheduler.voiceSchedule
        )
        defer { stuckBridge.stop() }
        stuckBridge.testingControlWriteHandler = { data in
            stuckWrites.append(data)
            return true
        }

        stuckBridge.simulateAwaitingCapabilitiesForTesting()
        #expect(stuckBridge.enqueueUnacknowledgedWriteForTesting(Data([0x0A])))
        stuckScheduler.runAll()
        #expect(stuckWrites.isEmpty)
        #expect(stuckScheduler.tasks.map(\.delay) == [600, 500, 500, 500])
        #expect(stuckBridge.capabilitiesRetryAttempt == 0)
        #expect(!stuckBridge.hasPendingCapabilitiesRetryForTesting)
    }

    @Test @MainActor func capabilitiesRetryCancelsOnSuspendAndPeripheralReset() throws {
        let scheduler = ControlledTestScheduler()
        var written: [Data] = []
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            scheduleCapabilitiesRetry: scheduler.voiceSchedule
        )
        defer { bridge.stop() }
        bridge.testingControlWriteHandler = { data in
            written.append(data)
            return true
        }

        bridge.simulateAwaitingCapabilitiesForTesting()
        let firstTask = try #require(scheduler.tasks.last)
        bridge.setSystemSuspended(true, reason: "test_suspend")
        #expect(firstTask.cancelled)
        #expect(!bridge.hasPendingCapabilitiesRetryForTesting)
        firstTask.fire(includingCancelled: true)
        #expect(written.isEmpty)

        bridge.setSystemSuspended(false, reason: "test_resume")
        bridge.simulateAwaitingCapabilitiesForTesting()
        let resetTask = try #require(scheduler.tasks.last)
        bridge.resetPeripheral()
        #expect(resetTask.cancelled)
        #expect(!bridge.hasPendingCapabilitiesRetryForTesting)
        #expect(bridge.capabilitiesRetryAttempt == 0)
        resetTask.fire(includingCancelled: true)
        #expect(written.isEmpty)
    }

    @Test @MainActor func systemWakeResetsPausedCachedTargetForFreshBoundedRecovery() {
        var reconnectSchedules = 0
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in reconnectSchedules += 1 }
        )
        defer { bridge.stop() }
        bridge.shouldRun = true

        // Exhaust cached-target retries so blind cached connects pause before sleep.
        for _ in 0 ..< BluetoothReconnectPolicy.maximumCachedTargetFailures {
            bridge.simulateDiscoveryFailureReconnectForTesting(
                bypassCachedTarget: true,
                currentAttemptUsesCachedTarget: true
            )
        }
        #expect(bridge.cachedTargetFailureCountForTesting == BluetoothReconnectPolicy.maximumCachedTargetFailures)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        #expect(!bridge.advanceCachedTargetRetrievalPermissionForTesting())
        let schedulesBeforeFirstWake = reconnectSchedules

        // A new system wake grants one fresh bounded recovery window.
        bridge.recoverVoiceLink(reason: "system_wake")
        #expect(reconnectSchedules == schedulesBeforeFirstWake + 1)
        #expect(bridge.reconnectFailureCountForTesting == 0)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(bridge.allowsCachedTargetRetrievalForTesting)

        // Failing the wake window again re-pauses blind cached connects after 3 attempts
        // rather than retrying unboundedly.
        for _ in 0 ..< BluetoothReconnectPolicy.maximumCachedTargetFailures {
            bridge.simulateDiscoveryFailureReconnectForTesting(
                bypassCachedTarget: true,
                currentAttemptUsesCachedTarget: true
            )
        }
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        #expect(!bridge.advanceCachedTargetRetrievalPermissionForTesting())
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        let schedulesBeforeSecondWake = reconnectSchedules

        // A subsequent wake resets the bounded budget again.
        bridge.recoverVoiceLink(reason: "system_wake")
        #expect(reconnectSchedules == schedulesBeforeSecondWake + 1)
        #expect(bridge.reconnectFailureCountForTesting == 0)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(bridge.allowsCachedTargetRetrievalForTesting)
    }

    @Test @MainActor func resumeConnectionCycleAfterSleepResetsPausedCachedTargetBudget() {
        var reconnectSchedules = 0
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in reconnectSchedules += 1 }
        )
        defer { bridge.stop() }
        bridge.shouldRun = true

        // Pause blind cached connects before sleep, then suspend during an unready scanning phase.
        for _ in 0 ..< BluetoothReconnectPolicy.maximumCachedTargetFailures {
            bridge.simulateDiscoveryFailureReconnectForTesting(
                bypassCachedTarget: true,
                currentAttemptUsesCachedTarget: true
            )
        }
        #expect(bridge.cachedTargetFailureCountForTesting == BluetoothReconnectPolicy.maximumCachedTargetFailures)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)

        let schedulesBeforeSleep = reconnectSchedules
        bridge.lifecycle = .scanning(1)
        bridge.setSystemSuspended(true, reason: "test_sleep")
        bridge.setSystemSuspended(false, reason: "test_wake")
        bridge.resumeConnectionCycleIfNeeded(reason: "system_did_wake")

        #expect(reconnectSchedules == schedulesBeforeSleep + 1)
        #expect(bridge.reconnectFailureCountForTesting == 0)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(bridge.allowsCachedTargetRetrievalForTesting)
    }

    @Test func idlePeripheralDisconnectPolicyOnlyPausesFromReadyPhase() {
        #expect(BluetoothReconnectPolicy.shouldPauseCachedTargetOnDisconnect(
            phase: .ready(1),
            isPeripheralInitiated: true
        ))
        #expect(!BluetoothReconnectPolicy.shouldPauseCachedTargetOnDisconnect(
            phase: .ready(1),
            isPeripheralInitiated: false
        ))
        for nonReadyPhase in [
            BluetoothLifecyclePhase.stopped,
            .scanning(1),
            .connecting(1),
            .discovering(1),
            .awaitingCapabilities(1),
            .disconnecting(1),
            .waitingReconnect(1),
            .waitingBluetoothPower(1),
        ] {
            #expect(!BluetoothReconnectPolicy.shouldPauseCachedTargetOnDisconnect(
                phase: nonReadyPhase,
                isPeripheralInitiated: true
            ))
        }

        var policy = BluetoothReconnectPolicy()
        policy.pauseCachedTargetRetrieval()
        #expect(policy.isCachedTargetPaused)
        #expect(!policy.allowsCachedTargetRetrieval)
        let firstPausedPass = policy.nextCachedTargetRetrievalPermission()
        #expect(!firstPausedPass)
        let secondPausedPass = policy.nextCachedTargetRetrievalPermission()
        #expect(!secondPausedPass)

        policy.reset()
        #expect(!policy.isCachedTargetPaused)
        #expect(policy.allowsCachedTargetRetrieval)
    }

    @Test @MainActor func readyPeripheralDisconnectedPausesCachedTargetRetrievalWhileUnexpectedDropsKeepRetrying() {
        var reconnectSchedules = 0
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in reconnectSchedules += 1 }
        )
        defer { bridge.stop() }
        bridge.shouldRun = true

        // 1. Ready remote disconnecting itself (CBError.peripheralDisconnected, code 7 / HCI 0x13 idle sleep)
        //    must pause blind cached connects immediately so subsequent discovery stays passive.
        bridge.simulateReadyStateForTesting()
        let idleDisconnectError = NSError(
            domain: CBErrorDomain,
            code: CBError.peripheralDisconnected.rawValue
        )
        bridge.handleDisconnect(error: idleDisconnectError)
        #expect(reconnectSchedules == 1)
        #expect(bridge.cachedTargetFailureCountForTesting == BluetoothReconnectPolicy.maximumCachedTargetFailures)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        #expect(!bridge.advanceCachedTargetRetrievalPermissionForTesting())
        #expect(!bridge.advanceCachedTargetRetrievalPermissionForTesting())

        // Manual reconnect or system wake still restores cached-target retrieval.
        bridge.recoverVoiceLink(reason: "system_wake")
        #expect(reconnectSchedules == 2)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(bridge.allowsCachedTargetRetrievalForTesting)

        // 2. Non-idle disconnect errors from .ready (e.g. connectionTimeout) still allow immediate cached reconnect.
        bridge.simulateReadyStateForTesting()
        let timeoutError = NSError(
            domain: CBErrorDomain,
            code: CBError.connectionTimeout.rawValue
        )
        bridge.handleDisconnect(error: timeoutError)
        #expect(reconnectSchedules == 3)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(bridge.allowsCachedTargetRetrievalForTesting)

        // 3. Disconnect during .discovering only bypasses a single discovery pass without exhausting cached budget.
        bridge.generationCounter &+= 1
        bridge.lifecycle = .discovering(bridge.generationCounter)
        bridge.handleDisconnect(error: idleDisconnectError)
        #expect(reconnectSchedules == 4)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        #expect(!bridge.advanceCachedTargetRetrievalPermissionForTesting())
        #expect(bridge.allowsCachedTargetRetrievalForTesting)
    }
}
