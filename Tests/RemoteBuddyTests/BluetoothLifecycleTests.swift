import CoreBluetooth
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Bluetooth lifecycle")
struct BluetoothLifecycleTests {
    @Test func pendingCloseRejectsBothExplicitAndImplicitMicrophoneStarts() {
        #expect(ATVVSessionGate.canOpenMicrophone(phase: .ready(1), generation: 1,
            capabilitiesConfirmed: true, sampleRate: 16_000, microphoneClosePending: false))
        #expect(!ATVVSessionGate.canOpenMicrophone(phase: .ready(1), generation: 1,
            capabilitiesConfirmed: true, sampleRate: 16_000, microphoneClosePending: true))
    }

    @Test func systemSuspensionOnlyRestartsAnInterruptedConnectionCycle() {
        var readyState = BluetoothSystemSuspensionState()
        let didSuspendReady = readyState.suspend(phase: .ready(1))
        #expect(didSuspendReady)
        #expect(readyState.isSuspended)
        let didResumeReady = readyState.resume()
        let readyNeedsConnectionCycle = readyState.consumeConnectionCycleNeeded()
        #expect(didResumeReady)
        #expect(!readyNeedsConnectionCycle)
        #expect(!readyState.isSuspended)

        var scanningState = BluetoothSystemSuspensionState()
        let didSuspendScanning = scanningState.suspend(phase: .scanning(2))
        let didResumeScanning = scanningState.resume()
        let scanningNeedsConnectionCycle = scanningState.consumeConnectionCycleNeeded()
        #expect(didSuspendScanning)
        #expect(didResumeScanning)
        #expect(scanningNeedsConnectionCycle)

        var disconnectedWhileSleeping = BluetoothSystemSuspensionState()
        let didSuspendBeforeDisconnect = disconnectedWhileSleeping.suspend(phase: .ready(3))
        disconnectedWhileSleeping.markConnectionCycleNeeded()
        let didResumeAfterDisconnect = disconnectedWhileSleeping.resume()
        let disconnectNeedsConnectionCycle = disconnectedWhileSleeping.consumeConnectionCycleNeeded()
        #expect(didSuspendBeforeDisconnect)
        #expect(didResumeAfterDisconnect)
        #expect(disconnectNeedsConnectionCycle)
    }

    @Test func systemSuspensionTransitionsAreIdempotent() {
        var state = BluetoothSystemSuspensionState()

        let firstSuspend = state.suspend(phase: .waitingReconnect(4))
        let duplicateSuspend = state.suspend(phase: .ready(4))
        let firstResume = state.resume()
        let duplicateResume = state.resume()
        let firstConsume = state.consumeConnectionCycleNeeded()
        let duplicateConsume = state.consumeConnectionCycleNeeded()

        #expect(firstSuspend)
        #expect(!duplicateSuspend)
        #expect(firstResume)
        #expect(!duplicateResume)
        #expect(firstConsume)
        #expect(!duplicateConsume)
    }

    @Test func batteryPollingOnlyRunsWithoutAnActiveNotificationSubscription() {
        #expect(BluetoothBatteryPollingPolicy.interval == 1_800)
        #expect(BluetoothBatteryPollingPolicy.shouldPoll(
            supportsNotifications: false,
            isNotifying: false
        ))
        #expect(BluetoothBatteryPollingPolicy.shouldPoll(
            supportsNotifications: true,
            isNotifying: false
        ))
        #expect(!BluetoothBatteryPollingPolicy.shouldPoll(
            supportsNotifications: true,
            isNotifying: true
        ))
    }

    @Test @MainActor func batteryPollingDoesNotRestartWhileSystemSuspended() throws {
        let defaults = EphemeralUserDefaults()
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
        let bridge = BluetoothRemoteBridge(settings: AppSettings(defaults: defaults), delegate: DummyDelegate())
        bridge.simulateBatteryPollingScheduleDuringSuspensionForTesting()
        #expect(!bridge.isBatteryPollingActiveForTesting)
    }

    @Test func onlySystemWakeForcesBluetoothRecovery() {
        #expect(BluetoothWakeRecoveryPolicy.shouldForceReconnect(
            event: .systemDidWake,
            pendingSystemWake: false,
            started: true
        ))
        #expect(BluetoothWakeRecoveryPolicy.shouldForceReconnect(
            event: .screenDidWake,
            pendingSystemWake: true,
            started: true
        ))
        #expect(BluetoothWakeRecoveryPolicy.shouldForceReconnect(
            event: .sessionDidBecomeActive,
            pendingSystemWake: true,
            started: true
        ))
        #expect(!BluetoothWakeRecoveryPolicy.shouldForceReconnect(
            event: .screenDidWake,
            pendingSystemWake: false,
            started: true
        ))
        #expect(!BluetoothWakeRecoveryPolicy.shouldForceReconnect(
            event: .systemDidWake,
            pendingSystemWake: true,
            started: false
        ))
        #expect(!BluetoothWakeRecoveryPolicy.shouldForceReconnect(
            event: .screenDidWake,
            pendingSystemWake: true,
            started: false
        ))
    }

    @Test func sessionResumeRecoversVoiceLinkOnlyWhenNoBridgeIsReady() {
        // 同机多账户切回：有已配置的桥、一台都没就绪、没有活跃语音 → 需要主动恢复。
        #expect(BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: true,
            configuredBridgeCount: 2,
            readyBridgeCount: 0,
            voiceLinkActive: false
        ))

        // 任一桥已就绪 → 完全空操作，不打断健康连接。
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: true,
            configuredBridgeCount: 2,
            readyBridgeCount: 1,
            voiceLinkActive: false
        ))

        // 正在进行的语音会话 → 不介入。
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: true,
            configuredBridgeCount: 2,
            readyBridgeCount: 0,
            voiceLinkActive: true
        ))

        // 没有已配置的桥 → 不凭空启动连接。
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: true,
            configuredBridgeCount: 0,
            readyBridgeCount: 0,
            voiceLinkActive: false
        ))

        // 未启动 → 不恢复。
        #expect(!BluetoothWakeRecoveryPolicy.shouldRecoverVoiceLinkAfterResume(
            started: false,
            configuredBridgeCount: 2,
            readyBridgeCount: 0,
            voiceLinkActive: false
        ))
    }

    @Test func wakeRecoveryFailureLatchesAcrossRepeatedSleepCyclesUntilManualOrActivityRecovery() {
        var latch = BluetoothWakeRecoveryPolicy.WakeRecoveryLatch()
        #expect(latch.shouldAllowRecovery(reason: "system_wake"))

        latch.noteRecoveryStarted(reason: "system_wake")
        let didLatch = latch.noteAttemptFailedIfWakeInFlight()
        #expect(didLatch)
        #expect(latch.wakeRecoveryFailed)
        #expect(!latch.shouldAllowRecovery(reason: "system_wake"))
        #expect(latch.shouldAllowRecovery(reason: "manual"))

        latch.clearFailureLatch()
        #expect(!latch.wakeRecoveryFailed)
        #expect(latch.shouldAllowRecovery(reason: "system_wake"))
    }

    @Test @MainActor func bridgeSkipsRepeatedSystemWakeHandshakesAfterFailedWakeRecovery() throws {
        let values = EphemeralUserDefaults()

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

        let delegate = DummyDelegate()
        var reconnectSchedules = 0
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: values),
            delegate: delegate,
            targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in reconnectSchedules += 1 }
        )
        bridge.shouldRun = true

        bridge.recoverVoiceLink(reason: "system_wake")
        #expect(reconnectSchedules == 1)
        #expect(bridge.wakeRecoveryLatch.wakeRecoveryInFlight)

        _ = bridge.nextAutomaticReconnectDelay(bypassCachedTarget: true, failedCachedTargetAttempt: false)
        #expect(bridge.wakeRecoveryLatch.wakeRecoveryFailed)

        bridge.recoverVoiceLink(reason: "system_wake")
        #expect(reconnectSchedules == 1)

        bridge.reconnectNow()
        #expect(!bridge.wakeRecoveryLatch.wakeRecoveryFailed)
        #expect(reconnectSchedules == 2)
    }

    @Test @MainActor func cachedTargetHitPreservesWakeRecoveryUntilReadySoHandshakeFailureLatches() throws {
        let values = EphemeralUserDefaults()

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

        let targetID = UUID()
        let delegate = DummyDelegate()
        var reconnectSchedules = 0
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: values),
            delegate: delegate,
            targetIdentifier: targetID,
            scheduleReconnect: { _, _ in reconnectSchedules += 1 }
        )
        bridge.shouldRun = true

        // 1. Wake triggers recovery and marks wakeRecoveryInFlight.
        bridge.recoverVoiceLink(reason: "system_wake")
        #expect(reconnectSchedules == 1)
        #expect(bridge.wakeRecoveryLatch.wakeRecoveryInFlight)

        // 2. Adopting a cached CoreBluetooth peripheral must NOT clear wakeRecoveryInFlight.
        let decision = bridge.admitCandidate(
            identifier: targetID,
            advertisesVoiceService: true,
            name: "MI RC",
            advertisedName: nil
        )
        #expect(decision.isAdopted)
        #expect(bridge.wakeRecoveryLatch.wakeRecoveryInFlight)
        #expect(!bridge.wakeRecoveryLatch.wakeRecoveryFailed)

        // 3. Subsequent initialization/handshake failure schedules a reconnect and latches the wake failure.
        bridge.failInitialization(LocalizedMessage("connection.error.voice_service_timeout"))
        #expect(reconnectSchedules == 2)
        #expect(!bridge.wakeRecoveryLatch.wakeRecoveryInFlight)
        #expect(bridge.wakeRecoveryLatch.wakeRecoveryFailed)

        // 4. Next wake must NOT initiate another handshake while latched.
        bridge.recoverVoiceLink(reason: "system_wake")
        #expect(reconnectSchedules == 2)
    }

    @Test func discoveryScanPreFilterRejectsUnrelatedPeripheralsAndAdmitsSupportedRemotes() {
        let target = UUID()
        let other = UUID()

        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: target,
            targetIdentifier: target,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: nil,
            peripheralName: nil
        ))
        #expect(!BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: target,
            knownIdentifiers: [],
            advertisesVoiceService: true,
            advertisedName: "Xiaomi Bluetooth Remote 2",
            peripheralName: "Xiaomi Bluetooth Remote 2"
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [other],
            advertisesVoiceService: false,
            advertisedName: nil,
            peripheralName: nil
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: true,
            advertisedName: nil,
            peripheralName: nil
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "G9N9N",
            peripheralName: nil
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "T1-Remote",
            peripheralName: nil
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: nil,
            peripheralName: "小米蓝牙语音遥控器"
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "Chromecast Remote",
            peripheralName: nil
        ))
        #expect(!BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "AirPods Pro",
            peripheralName: "AirPods Pro"
        ))
        #expect(!BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: other,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "Apple Watch",
            peripheralName: nil
        ))
    }

    @Test func everyBridgeFirstReadyReappliesHIDMappingsButDuplicateReadyDoesNot() {
        #expect(BridgeAppModel.shouldReapplyHIDSettings(
            previousState: nil,
            currentState: .ready("first")
        ))
        #expect(BridgeAppModel.shouldReapplyHIDSettings(
            previousState: .connecting,
            currentState: .ready("first")
        ))
        #expect(!BridgeAppModel.shouldReapplyHIDSettings(
            previousState: .ready("first"),
            currentState: .ready("duplicate")
        ))
        #expect(!BridgeAppModel.shouldReapplyHIDSettings(
            previousState: .ready("first"),
            currentState: .reconnecting
        ))
        #expect(BridgeAppModel.shouldReapplyHIDSettings(
            previousState: .reconnecting,
            currentState: .ready("reconnected")
        ))

        let secondBridgePreviousState: BluetoothBridgeState? = nil
        #expect(BridgeAppModel.shouldReapplyHIDSettings(
            previousState: secondBridgePreviousState,
            currentState: .ready("second")
        ))
    }

    @Test func missingHIDServiceUsesFiniteReadyOnlyRecoveryDelays() {
        let delays = (0 ... 5).map {
            HIDMappingRecoveryPolicy.retryDelay(
                forAttempt: $0,
                started: true,
                readyBridgeCount: 1,
                hasMatchingServices: false
            )
        }

        #expect(delays == [0.5, 1, 2, 4, 8, nil])
        #expect(HIDMappingRecoveryPolicy.retryDelay(
            forAttempt: 0,
            started: false,
            readyBridgeCount: 1,
            hasMatchingServices: false
        ) == nil)
        #expect(HIDMappingRecoveryPolicy.retryDelay(
            forAttempt: 0,
            started: true,
            readyBridgeCount: 0,
            hasMatchingServices: false
        ) == nil)
        #expect(HIDMappingRecoveryPolicy.retryDelay(
            forAttempt: 0,
            started: true,
            readyBridgeCount: 1,
            hasMatchingServices: true
        ) == nil)
    }

    @Test func verificationFailureRetriesWithBoundedBackoffEvenWhenServicesExist() {
        let delays = (0 ... 5).map {
            HIDMappingRecoveryPolicy.verificationFailedRetryDelay(
                forAttempt: $0,
                started: true
            )
        }
        #expect(delays == [0.5, 1, 2, 4, 8, nil])
        #expect(HIDMappingRecoveryPolicy.verificationFailedRetryDelay(
            forAttempt: 0,
            started: false
        ) == nil)
        #expect(HIDMappingRecoveryPolicy.verificationFailedRetryDelay(
            forAttempt: -1,
            started: true
        ) == nil)
    }

    @Test func readbackMismatchTriggersRollbackAndVerificationFailureFlag() {
        let defaults = EphemeralUserDefaults()

        var realMappings: [HIDUsageMapping] = []
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 1,
                        locationID: 10,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { realMappings },
                        setMappings: { realMappings = $0; return true }
                    ),
                    RemoteHIDMappingService(
                        registryID: 2,
                        locationID: nil,
                        hasVirtualNamePrefix: true,
                        family: .xiaomi,
                        readMappings: { [] },
                        setMappings: { _ in true }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "readback-mismatch"
        )

        #expect(!mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(mapper.lastApplyFailedVerification)
        #expect(mapper.hasMatchingServices)
        #expect(realMappings.isEmpty)
    }

    @Test func generationAndPhaseRejectStaleCallbacks() {
        let phase = BluetoothLifecyclePhase.connecting(1)
        #expect(phase.acceptsDidConnect(generation: 1))
        #expect(phase.acceptsDidFailToConnect(generation: 1))
        #expect(phase.acceptsDisconnect(generation: 1))
        #expect(!phase.acceptsDisconnect(generation: 2))
        #expect(!phase.acceptsDidConnect(generation: 2))
        #expect(BluetoothLifecyclePhase.disconnecting(1)
            .acceptsDidFailToConnect(generation: 1))
    }

    @Test func initializationCapabilitiesAndReadyAreDistinct() {
        #expect(BluetoothLifecyclePhase.discovering(1)
            .acceptsInitializationCallback(generation: 1))
        #expect(!BluetoothLifecyclePhase.discovering(1)
            .acceptsCapabilities(generation: 1))
        #expect(BluetoothLifecyclePhase.awaitingCapabilities(1)
            .acceptsCapabilities(generation: 1))
        #expect(!BluetoothLifecyclePhase.awaitingCapabilities(1)
            .acceptsProtocolData(generation: 1))
        #expect(BluetoothLifecyclePhase.ready(1)
            .acceptsProtocolData(generation: 1))
    }

    @Test func automaticReconnectBackoffDoublesAndCapsAtSixtySeconds() {
        var policy = BluetoothReconnectPolicy()

        let delays = (0 ..< 7).map { _ in
            policy.nextAutomaticDelay(
                bypassCachedTarget: false,
                jitterUnit: 0.5
            )
        }

        #expect(delays == [3, 6, 12, 24, 48, 60, 60])
        #expect(policy.consecutiveFailureCount == 7)
    }

    @Test func automaticReconnectJitterIsBoundedAndDeterministicForTests() {
        var firstLowJitterPolicy = BluetoothReconnectPolicy()
        var firstHighJitterPolicy = BluetoothReconnectPolicy()
        var lowJitterPolicy = BluetoothReconnectPolicy()
        var highJitterPolicy = BluetoothReconnectPolicy()
        var cappedLowJitterPolicy = BluetoothReconnectPolicy()
        var cappedHighJitterPolicy = BluetoothReconnectPolicy()

        let firstLowDelay = firstLowJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 0
        )
        let firstHighDelay = firstHighJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 1
        )
        _ = lowJitterPolicy.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5)
        _ = highJitterPolicy.nextAutomaticDelay(bypassCachedTarget: false, jitterUnit: 0.5)

        let lowDelay = lowJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 0
        )
        let highDelay = highJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 1
        )
        for _ in 0 ..< 5 {
            _ = cappedLowJitterPolicy.nextAutomaticDelay(
                bypassCachedTarget: false,
                jitterUnit: 0.5
            )
            _ = cappedHighJitterPolicy.nextAutomaticDelay(
                bypassCachedTarget: false,
                jitterUnit: 0.5
            )
        }
        let cappedLowDelay = cappedLowJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 0
        )
        let cappedHighDelay = cappedHighJitterPolicy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 1
        )

        #expect(abs(firstLowDelay - 2.7) < 0.000_001)
        #expect(abs(firstHighDelay - 3.3) < 0.000_001)
        #expect(abs(lowDelay - 5.4) < 0.000_001)
        #expect(abs(highDelay - 6.6) < 0.000_001)
        #expect(abs(cappedLowDelay - 54) < 0.000_001)
        #expect(abs(cappedHighDelay - 60) < 0.000_001)
    }

    @Test func failedCachedTargetStopsRetryingAfterThresholdUntilReset() {
        var policy = BluetoothReconnectPolicy()
        #expect(policy.allowsCachedTargetRetrieval)

        // First two cached failures bypass one discovery pass, then allow watchdog retry.
        for expectedDelay in [3.0, 6.0] {
            let delay = policy.nextAutomaticDelay(
                bypassCachedTarget: true,
                failedCachedTargetAttempt: true,
                jitterUnit: 0.5
            )
            #expect(delay == expectedDelay)
            #expect(!policy.allowsCachedTargetRetrieval)
            let bypassedPass = policy.nextCachedTargetRetrievalPermission()
            #expect(!bypassedPass)
            #expect(policy.allowsCachedTargetRetrieval)
            let retryPass = policy.nextCachedTargetRetrievalPermission()
            #expect(retryPass)
        }

        // Non-cached initialization/discovery failure bypasses one pass without consuming cached-pause budget.
        #expect(policy.nextAutomaticDelay(
            bypassCachedTarget: true,
            failedCachedTargetAttempt: false,
            jitterUnit: 0.5
        ) == 12)
        #expect(policy.cachedTargetFailureCount == 2)
        #expect(!policy.allowsCachedTargetRetrieval)
        let bypassedAfterNonCachedFailure = policy.nextCachedTargetRetrievalPermission()
        #expect(!bypassedAfterNonCachedFailure)
        #expect(policy.allowsCachedTargetRetrieval)

        // Third cached failure pauses blind cached retrieval across all subsequent passes.
        #expect(policy.nextAutomaticDelay(
            bypassCachedTarget: true,
            failedCachedTargetAttempt: true,
            jitterUnit: 0.5
        ) == 24)
        #expect(policy.cachedTargetFailureCount == 3)
        #expect(!policy.allowsCachedTargetRetrieval)
        let firstPausedPass = policy.nextCachedTargetRetrievalPermission()
        #expect(!firstPausedPass)
        let secondPausedPass = policy.nextCachedTargetRetrievalPermission()
        #expect(!secondPausedPass)
        #expect(!policy.allowsCachedTargetRetrieval)

        policy.reset()

        #expect(policy.consecutiveFailureCount == 0)
        #expect(policy.cachedTargetFailureCount == 0)
        #expect(policy.allowsCachedTargetRetrieval)
        #expect(policy.nextAutomaticDelay(
            bypassCachedTarget: false,
            jitterUnit: 0.5
        ) == 3)
    }

    @Test func poweredOffCancelsWaitingReconnectUntilBluetoothReturns() {
        let generation: UInt64 = 7
        let poweredOff = BluetoothCentralRecoveryPolicy.transition(
            from: .waitingReconnect(generation),
            generation: generation,
            event: .poweredOff,
            shouldRun: true
        )

        #expect(poweredOff == BluetoothCentralRecoveryTransition(
            phase: .waitingBluetoothPower(generation),
            shouldCancelScheduledReconnect: true,
            shouldDiscover: false,
            shouldStartFreshConnectionCycle: false,
            shouldReleaseCentral: false,
            shouldResetReconnectPolicy: false
        ))

        let poweredOn = BluetoothCentralRecoveryPolicy.transition(
            from: poweredOff.phase,
            generation: generation,
            event: .poweredOn,
            shouldRun: true
        )

        #expect(poweredOn == BluetoothCentralRecoveryTransition(
            phase: .stopped,
            shouldCancelScheduledReconnect: true,
            shouldDiscover: false,
            shouldStartFreshConnectionCycle: true,
            shouldReleaseCentral: false,
            shouldResetReconnectPolicy: true
        ))
    }

    @Test func resettingOrDirectPowerRecoveryClearsTheCapturedWait() {
        let generation: UInt64 = 9
        let resetting = BluetoothCentralRecoveryPolicy.transition(
            from: .waitingReconnect(generation),
            generation: generation,
            event: .resetting,
            shouldRun: true
        )
        let poweredOn = BluetoothCentralRecoveryPolicy.transition(
            from: .waitingReconnect(generation),
            generation: generation,
            event: .poweredOn,
            shouldRun: true
        )

        #expect(resetting == BluetoothCentralRecoveryTransition(
            phase: .waitingBluetoothPower(generation),
            shouldCancelScheduledReconnect: true,
            shouldDiscover: false,
            shouldStartFreshConnectionCycle: false,
            shouldReleaseCentral: false,
            shouldResetReconnectPolicy: false
        ))
        #expect(poweredOn == BluetoothCentralRecoveryTransition(
            phase: .stopped,
            shouldCancelScheduledReconnect: true,
            shouldDiscover: false,
            shouldStartFreshConnectionCycle: true,
            shouldReleaseCentral: false,
            shouldResetReconnectPolicy: true
        ))
    }

    @Test func stoppedBridgeReleasesTheRetainedManagerAcrossPowerChanges() {
        let generation: UInt64 = 10

        for event in [BluetoothCentralRecoveryEvent.poweredOff, .resetting, .poweredOn] {
            let transition = BluetoothCentralRecoveryPolicy.transition(
                from: .disconnecting(generation),
                generation: generation,
                event: event,
                shouldRun: false
            )

            #expect(transition == BluetoothCentralRecoveryTransition(
                phase: .stopped,
                shouldCancelScheduledReconnect: true,
                shouldDiscover: false,
                shouldStartFreshConnectionCycle: false,
                shouldReleaseCentral: true,
                shouldResetReconnectPolicy: false
            ))
        }
    }

    @Test(arguments: [BluetoothLifecyclePhase.waitingReconnect(12), .ready(12), .connecting(12), .awaitingCapabilities(12)])
    func unavailableBluetoothCancelsReconnectAndReleasesTheManager(phase: BluetoothLifecyclePhase) {
        let generation: UInt64 = 12

        for event in [BluetoothCentralRecoveryEvent.unauthorized, .unsupported] {
            let transition = BluetoothCentralRecoveryPolicy.transition(
                from: phase,
                generation: generation,
                event: event,
                shouldRun: true
            )

            #expect(transition == BluetoothCentralRecoveryTransition(
                phase: .stopped,
                shouldCancelScheduledReconnect: true,
                shouldDiscover: false,
                shouldStartFreshConnectionCycle: false,
                shouldReleaseCentral: true,
                shouldResetReconnectPolicy: false
            ))
        }
    }

    @Test func freshCycleBoundaryRejectsCallbacksFromTheFinishedAttempt() {
        let finishedGeneration: UInt64 = 11
        let recovery = BluetoothCentralRecoveryPolicy.transition(
            from: .waitingReconnect(finishedGeneration),
            generation: finishedGeneration,
            event: .poweredOn,
            shouldRun: true
        )

        #expect(recovery.shouldStartFreshConnectionCycle)
        #expect(recovery.shouldResetReconnectPolicy)
        #expect(!recovery.shouldDiscover)

        let freshPhase = BluetoothLifecyclePhase.scanning(finishedGeneration + 1)
        #expect(!freshPhase.acceptsDidConnect(generation: finishedGeneration))
        #expect(!freshPhase.acceptsDidFailToConnect(generation: finishedGeneration))
        #expect(!freshPhase.acceptsDisconnect(generation: finishedGeneration))
    }

    @Test func readyTransitionGatesOnGoogleOrDisModelResolution() {
        // Capabilities not confirmed -> never ready
        #expect(!ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: false,
            isGoogleCandidate: false,
            googleReady: false,
            modelFormatResolved: false
        ))
        #expect(!ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: false,
            isGoogleCandidate: false,
            googleReady: true,
            modelFormatResolved: true
        ))

        // Non-Google candidate requires modelFormatResolved before ready
        #expect(!ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: true,
            isGoogleCandidate: false,
            googleReady: false,
            modelFormatResolved: false
        ))
        #expect(!ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: true,
            isGoogleCandidate: false,
            googleReady: true,
            modelFormatResolved: false
        ))
        #expect(ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: true,
            isGoogleCandidate: false,
            googleReady: false,
            modelFormatResolved: true
        ))

        // Google candidate requires googleReady, regardless of modelFormatResolved
        #expect(!ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: true,
            isGoogleCandidate: true,
            googleReady: false,
            modelFormatResolved: true
        ))
        #expect(ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: true,
            isGoogleCandidate: true,
            googleReady: true,
            modelFormatResolved: false
        ))

        // T1 candidate requires both t1Ready (capabilities + validated PnP identity) and modelFormatResolved
        #expect(!ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: true,
            isGoogleCandidate: false,
            googleReady: false,
            isT1Candidate: true,
            t1Ready: false,
            modelFormatResolved: true
        ))
        #expect(!ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: true,
            isGoogleCandidate: false,
            googleReady: false,
            isT1Candidate: true,
            t1Ready: true,
            modelFormatResolved: false
        ))
        #expect(ATVVSessionGate.canTransitionToReady(
            capabilitiesConfirmed: true,
            isGoogleCandidate: false,
            googleReady: false,
            isT1Candidate: true,
            t1Ready: true,
            modelFormatResolved: true
        ))
    }

    @Test func microphoneRequiresConfirmed16kReadySession() {
        #expect(!ATVVSessionGate.canOpenMicrophone(
            phase: .awaitingCapabilities(1),
            generation: 1,
            capabilitiesConfirmed: true,
            sampleRate: 16_000
        ))
        #expect(!ATVVSessionGate.canOpenMicrophone(
            phase: .ready(1),
            generation: 1,
            capabilitiesConfirmed: false,
            sampleRate: 16_000
        ))
        #expect(ATVVSessionGate.canOpenMicrophone(
            phase: .ready(1),
            generation: 1,
            capabilitiesConfirmed: true,
            sampleRate: 8_000
        ))
        #expect(!ATVVSessionGate.canOpenMicrophone(
            phase: .ready(1),
            generation: 1,
            capabilitiesConfirmed: true,
            sampleRate: 44_100
        ))
        #expect(ATVVSessionGate.canOpenMicrophone(
            phase: .ready(1),
            generation: 1,
            capabilitiesConfirmed: true,
            sampleRate: 16_000
        ))
    }

    @Test func stoppedStreamSuppressionUsesElapsedUptime() {
        #expect(ATVVSessionGate.shouldIgnoreAudioAfterStop(stoppedAt: 1_000, now: 1_000.29))
        #expect(!ATVVSessionGate.shouldIgnoreAudioAfterStop(stoppedAt: 1_000, now: 1_000.31))
        #expect(!ATVVSessionGate.shouldIgnoreAudioAfterStop(stoppedAt: nil, now: 1_000))

        let t1Cooldown = ATVVSessionGate.audioAfterStopCooldown(isT1Candidate: true)
        #expect(t1Cooldown == 0.8)
        #expect(ATVVSessionGate.audioAfterStopCooldown(isT1Candidate: false) == 0.3)
        #expect(ATVVSessionGate.shouldIgnoreAudioAfterStop(stoppedAt: 1_000, now: 1_000.309, cooldown: t1Cooldown))
        #expect(!ATVVSessionGate.shouldIgnoreAudioAfterStop(stoppedAt: 1_000, now: 1_000.81, cooldown: t1Cooldown))
    }

    @Test func t1SecondPressOpenRequestClosesOnlyWhileStreaming() {
        #expect(ATVVSessionGate.shouldCloseStreamingOnRemoteOpenRequest(isT1Candidate: true, isStreaming: true))
        #expect(!ATVVSessionGate.shouldCloseStreamingOnRemoteOpenRequest(isT1Candidate: true, isStreaming: false))
        #expect(!ATVVSessionGate.shouldCloseStreamingOnRemoteOpenRequest(isT1Candidate: false, isStreaming: true))
    }

    @Test func directRemoteStreamIsAllowedUnlessAHostOpenWasJustCancelled() {
        let now = TimeInterval(1_000)

        #expect(ATVVSessionGate.cancelledOpenUptime(
            microphoneOpened: false,
            streaming: false,
            now: now
        ) == nil)
        #expect(ATVVSessionGate.cancelledOpenUptime(
            microphoneOpened: true,
            streaming: true,
            now: now
        ) == nil)

        let cancelledAt = ATVVSessionGate.cancelledOpenUptime(
            microphoneOpened: true,
            streaming: false,
            now: now
        )
        #expect(cancelledAt == now)
        #expect(ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
            cancelledAt: cancelledAt,
            now: now + 1
        ))
        #expect(!ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
            cancelledAt: nil,
            now: now
        ))
        #expect(!ATVVSessionGate.shouldIgnoreStreamAfterCancelledOpen(
            cancelledAt: cancelledAt,
            now: now + 2
        ))
    }

    @Test func nameMatcherAcceptsApprovedCandidateNames() {
        #expect(XiaomiVoiceRemoteNameMatcher.matches("MI RC"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("mi rc"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("  MI RC  "))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("Xiaomi Bluetooth Remote 2"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("xiaomi bluetooth remote 2"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("Xiaomi Bluetooth Remote 2 Pro"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("xiaomi bluetooth remote 2 pro"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches("小米蓝牙语音遥控器"))
        #expect(XiaomiVoiceRemoteNameMatcher.matches(" 小米蓝牙语音遥控器 "))
    }

    @Test func nameMatcherRejectsBlankNilAndSimilarNonTargetNames() {
        #expect(!XiaomiVoiceRemoteNameMatcher.matches(nil))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches(""))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("   "))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("Mi Mouse"))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("小米蓝牙遥控器"))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("MI RC2"))
        #expect(!XiaomiVoiceRemoteNameMatcher.matches("小米"))
    }

    @MainActor
    private final class NoopBridgeDelegate: BluetoothRemoteBridgeDelegate {
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didChange state: BluetoothBridgeState) {}
        func bluetoothBridgeDidStartVoice(_ bridge: BluetoothRemoteBridge) {}
        func bluetoothBridgeDidStopVoice(_ bridge: BluetoothRemoteBridge) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didDecode samples: [Int16]) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdateBatteryLevel level: Int?) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didIdentifyRemoteModel model: RemoteModel) {}
        func bluetoothBridge(_ bridge: BluetoothRemoteBridge, didUpdatePowerState state: RemotePowerState?) {}
        func bluetoothBridgeDeviceNameDidChange(_ bridge: BluetoothRemoteBridge) {}
    }

    @Test @MainActor func unacknowledgedWriteQueueCanSendReturnsFalseWithoutTransmitCharacteristic() throws {
        let defaults = EphemeralUserDefaults()
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: defaults),
            delegate: NoopBridgeDelegate()
        )
        defer { bridge.stop() }
        bridge.simulateReadyStateForTesting()

        #expect(bridge.enqueueUnacknowledgedWriteForTesting(Data([0x0D, 0x01])))
        #expect(bridge.hasPendingWriteWorkForTesting)
    }

    @Test @MainActor func bridgeIsolatesCachedFailureBudgetAndResetsOnPowerOnRecovery() throws {
        let defaults = EphemeralUserDefaults()
        let bridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: defaults),
            delegate: NoopBridgeDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in }
        )
        defer { bridge.stop() }

        // A non-cached failure bypasses one discovery pass without incrementing cachedTargetFailureCount.
        bridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: true,
            currentAttemptUsesCachedTarget: false
        )
        #expect(bridge.reconnectFailureCountForTesting == 1)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        #expect(!bridge.advanceCachedTargetRetrievalPermissionForTesting())
        #expect(bridge.allowsCachedTargetRetrievalForTesting)

        // Three genuine cached-target failures pause blind cached retrieval on the bridge.
        for expectedCachedFailures in 1 ... BluetoothReconnectPolicy.maximumCachedTargetFailures {
            bridge.simulateDiscoveryFailureReconnectForTesting(
                bypassCachedTarget: true,
                currentAttemptUsesCachedTarget: true
            )
            #expect(bridge.cachedTargetFailureCountForTesting == expectedCachedFailures)
        }
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)
        #expect(!bridge.advanceCachedTargetRetrievalPermissionForTesting())
        #expect(!bridge.allowsCachedTargetRetrievalForTesting)

        // Real Bluetooth power-on recovery resets both failure counters and resumes cached retrieval.
        bridge.simulatePowerOnRecoveryTransitionForTesting()
        #expect(bridge.reconnectFailureCountForTesting == 0)
        #expect(bridge.cachedTargetFailureCountForTesting == 0)
        #expect(bridge.allowsCachedTargetRetrievalForTesting)
    }

    @Test @MainActor func t1VerificationFailureSchedulesRetryAndSuccessfulApplyResetsCounter() throws {
        let defaults = EphemeralUserDefaults()

        let settings = AppSettings(defaults: defaults)
        let t1ID = settings.registerBluetoothRemote(identifier: UUID(), model: .t1Remote)
        settings.selectRemoteProfile(t1ID)

        var shouldFailVerification = true
        var appliedMappings: [HIDUsageMapping] = []
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 101,
                        locationID: 202,
                        hasVirtualNamePrefix: false,
                        family: .t1Remote,
                        readMappings: { shouldFailVerification ? [] : appliedMappings },
                        setMappings: {
                            appliedMappings = $0
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "t1-verification-recovery"
        )
        var tapEnabled = false
        let suppressor = KeyboardEventSuppressor(
            tapOperations: .init(
                start: { tapEnabled = true; return true },
                stop: { tapEnabled = false },
                isEnabled: { tapEnabled }
            )
        )
        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            voiceFunctionMapper: mapper,
            hidEventSuppressor: suppressor,
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
            }
        )
        model.preferredInputSourceMonitor = PreferredInputSourceMonitor(
            voiceTool: { .unselected },
            installMonitor: { _ in NSObject() },
            removeMonitor: { _ in }
        )
        model.started = true
        defer {
            model.stopHIDMonitors()
            model.preferredInputSourceMonitor.stop()
            model.cancelHIDMappingRecovery(reason: "test_cleanup")
            model.started = false
        }

        // First apply fails readback verification on the T1 service -> must schedule verification retry.
        model.applyHIDSettings()
        #expect(mapper.lastApplyFailedVerification)
        #expect(mapper.hasMatchingServices)
        #expect(model.hidVerificationRecoveryAttempt == 1)
        #expect(model.hidMappingRecoveryWorkItem != nil)

        // Next apply succeeds -> must cancel recovery work item and reset verification attempt counter.
        shouldFailVerification = false
        model.applyHIDSettings()
        #expect(!mapper.lastApplyFailedVerification)
        #expect(model.hidVerificationRecoveryAttempt == 0)
        #expect(model.hidMappingRecoveryWorkItem == nil)
    }

    @Test func failedRollbackPreservesRecoveryJournalAndRestoresAfterRestart() throws {
        let defaults = EphemeralUserDefaults()

        let originalUserMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0040
        )
        var backingMappings: [HIDUsageMapping] = [originalUserMapping]
        var writeAttempt = 0
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 55,
                        locationID: 77,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { desired in
                            writeAttempt += 1
                            if writeAttempt == 1 {
                                // Partial write accepted, but readback omits power suppression.
                                backingMappings = [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey]
                                return true
                            }
                            // Snapshot rollback write fails: backingMappings stays overwritten.
                            return false
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "rollback-failure-journal"
        )

        #expect(!mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(mapper.lastApplyFailedVerification)
        #expect(writeAttempt == 2)
        #expect(backingMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // Simulate app restart with a fresh mapper reading the same journal: restore() must recover original mapping.
        let restartedMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 55,
                        locationID: 77,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { restored in
                            backingMappings = restored
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "rollback-failure-journal"
        )

        restartedMapper.restore()
        #expect(backingMappings == [originalUserMapping])
    }

    @Test func readbackRejectsLingeringRemovedManagedMappingsWhenExpectedVoiceMappingExists() throws {
        let defaults = EphemeralUserDefaults()

        let staleMappings = [
            RemoteHIDKeyMappingPolicy.remoteVoiceKey,
            RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey,
        ]
        var appliedResult = staleMappings
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 88,
                        locationID: 99,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { appliedResult },
                        setMappings: { _ in
                            // System acknowledges write while leaving stale Power -> F20 intact.
                            appliedResult = staleMappings
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "lingering-power-mapping"
        )

        #expect(!mapper.apply(suppressPowerKey: false, neutralizeVoiceKey: false))
        #expect(mapper.lastApplyFailedVerification)
        #expect(!mapper.isPowerKeySuppressed)

        // T1 managed-source readback check also rejects lingering suppressedT1PowerKey when suppression is off.
        let t1Desired = RemoteHIDKeyMappingPolicy.applyingT1(
            to: [],
            neutralizeVoiceKeys: true,
            powerMapping: nil
        )
        let t1StaleReadback = t1Desired + [RemoteHIDKeyMappingPolicy.suppressedT1PowerKey]
        #expect(!RemoteHIDKeyMappingPolicy.readbackMatchesManagedSources(
            desired: t1Desired,
            readback: t1StaleReadback,
            family: .t1Remote
        ))

        // Preserved user mappings missing from readback must also fail verification.
        let existingUserMapping = HIDUsageMapping(
            source: 0x0000_0007_0000_0039,
            destination: 0x0000_0007_0000_00E0
        )
        var droppedUserResult: [HIDUsageMapping] = [existingUserMapping]
        let userMappingMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 89,
                        locationID: 100,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { droppedUserResult },
                        setMappings: { _ in
                            // System returns success while silently dropping existing user custom mapping.
                            droppedUserResult = [RemoteHIDKeyMappingPolicy.remoteVoiceKey]
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "dropped-user-mapping"
        )
        #expect(!userMappingMapper.apply(suppressPowerKey: false, neutralizeVoiceKey: false))
        #expect(userMappingMapper.lastApplyFailedVerification)
    }

    @Test func rollbackReturningTrueWithoutRestoringPreservesJournalForRestart() throws {
        let defaults = EphemeralUserDefaults()

        let originalUserMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0040
        )
        var backingMappings: [HIDUsageMapping] = [originalUserMapping]
        var writeAttempt = 0
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 56,
                        locationID: 78,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { _ in
                            writeAttempt += 1
                            if writeAttempt == 1 {
                                // Partial write leaves neutral voice key without power suppression.
                                backingMappings = [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey]
                                return true
                            }
                            // Rollback lies and returns true without actually restoring backingMappings.
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "rollback-true-unrestored"
        )

        #expect(!mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(mapper.lastApplyFailedVerification)
        #expect(writeAttempt == 2)
        #expect(backingMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // Restarting with a fresh mapper must still find the journal and restore the user's original mapping.
        let restartedMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 56,
                        locationID: 78,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { restored in
                            backingMappings = restored
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "rollback-true-unrestored"
        )

        restartedMapper.restore()
        #expect(backingMappings == [originalUserMapping])
    }

    @Test func restoreReturningTrueWithoutRestoringRetainsJournalUntilReadbackMatches() throws {
        let defaults = EphemeralUserDefaults()

        let originalUserMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0040
        )
        var backingMappings: [HIDUsageMapping] = [originalUserMapping]
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 57,
                        locationID: 79,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { updated in
                            backingMappings = updated
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "restore-true-unrestored"
        )
        #expect(mapper.apply(suppressPowerKey: false, neutralizeVoiceKey: true))
        #expect(backingMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // First restart: restore write returns true without actually restoring hardware state -> journal kept.
        let lyingRestoreMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 57,
                        locationID: 79,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { _ in true }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "restore-true-unrestored"
        )
        lyingRestoreMapper.restore()
        #expect(backingMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // Second restart: journal is still intact, and a functioning write restores original mapping.
        let workingRestoreMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 57,
                        locationID: 79,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { restored in
                            backingMappings = restored
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "restore-true-unrestored"
        )
        workingRestoreMapper.restore()
        #expect(backingMappings == [originalUserMapping])
    }

    @Test func nonCompleteMappingRollbackVerifiesReadbackAndRetainsJournalWhenUnrestored() throws {
        let defaults = EphemeralUserDefaults()

        let originalUserMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0040
        )
        var backingMappings: [HIDUsageMapping] = [originalUserMapping]
        var writeAttempt = 0
        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 58,
                        locationID: 80,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { _ in
                            writeAttempt += 1
                            if writeAttempt == 1 {
                                // Write leaves stale power suppression -> readback fails even with neutralizeVoiceKey=false.
                                backingMappings = [
                                    RemoteHIDKeyMappingPolicy.remoteVoiceKey,
                                    RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey,
                                ]
                                return true
                            }
                            // Single-service rollback lies and returns true without restoring originalUserMapping.
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "non-complete-rollback"
        )

        #expect(!mapper.apply(suppressPowerKey: false, neutralizeVoiceKey: false))
        #expect(mapper.lastApplyFailedVerification)
        #expect(writeAttempt == 2)

        // Fresh mapper must still find the preserved journal entry and restore originalUserMapping.
        let restartedMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 58,
                        locationID: 80,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { backingMappings },
                        setMappings: { restored in
                            backingMappings = restored
                            return true
                        }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "non-complete-rollback"
        )
        restartedMapper.restore()
        #expect(backingMappings == [originalUserMapping])
    }

    @Test func restoreExpiresJournalAfterMaximumOnlineFailuresWhilePreservingOfflineEntries() throws {
        let defaults = EphemeralUserDefaults()

        let originalOnlineMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0041
        )
        let originalOfflineMapping = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source,
            destination: 0x0000_0007_0000_0042
        )
        var onlineMappings: [HIDUsageMapping] = [originalOnlineMapping]
        var offlineMappings: [HIDUsageMapping] = [originalOfflineMapping]
        var offlineServicePresent = true

        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                var list = [
                    RemoteHIDMappingService(
                        registryID: 61,
                        locationID: 91,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { onlineMappings },
                        setMappings: { onlineMappings = $0; return true }
                    ),
                ]
                if offlineServicePresent {
                    list.append(
                        RemoteHIDMappingService(
                            registryID: 62,
                            locationID: 92,
                            hasVirtualNamePrefix: false,
                            family: .xiaomi,
                            readMappings: { offlineMappings },
                            setMappings: { offlineMappings = $0; return true }
                        )
                    )
                }
                return list
            },
            recoveryDefaults: defaults,
            bootID: "restore-max-attempts"
        )
        #expect(mapper.apply(suppressPowerKey: false, neutralizeVoiceKey: true))
        #expect(onlineMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])
        #expect(offlineMappings == [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey])

        // Device 62 goes offline while Device 61 fails readback on `maximumRestoreFailureAttempts` online restores.
        offlineServicePresent = false
        for _ in 0 ..< RemoteHIDKeyMapper.maximumRestoreFailureAttempts {
            let failingMapper = RemoteHIDKeyMapper(
                serviceProvider: {
                    [
                        RemoteHIDMappingService(
                            registryID: 61,
                            locationID: 91,
                            hasVirtualNamePrefix: false,
                            family: .xiaomi,
                            readMappings: { onlineMappings },
                            setMappings: { _ in true }
                        ),
                    ]
                },
                recoveryDefaults: defaults,
                bootID: "restore-max-attempts"
            )
            failingMapper.restore()
        }

        // Device 61's journal entry is now exhausted & cleared, whereas Device 62 (offline) still restores once reconnected.
        var onlineSetCalls = 0
        var offlineSetCalls = 0
        let finalMapper = RemoteHIDKeyMapper(
            serviceProvider: {
                [
                    RemoteHIDMappingService(
                        registryID: 61,
                        locationID: 91,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { onlineMappings },
                        setMappings: { onlineSetCalls += 1; onlineMappings = $0; return true }
                    ),
                    RemoteHIDMappingService(
                        registryID: 62,
                        locationID: 92,
                        hasVirtualNamePrefix: false,
                        family: .xiaomi,
                        readMappings: { offlineMappings },
                        setMappings: { offlineSetCalls += 1; offlineMappings = $0; return true }
                    ),
                ]
            },
            recoveryDefaults: defaults,
            bootID: "restore-max-attempts"
        )
        finalMapper.restore()
        #expect(onlineSetCalls == 0)
        #expect(offlineSetCalls == 1)
        #expect(offlineMappings == [originalOfflineMapping])
    }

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
        bridge.wakeRecoveryLatch.noteRecoveryStarted(reason: "system_wake")

        // Four retries with short exponential backoff (~2.25s window), each leaving a
        // fresh central-creation work item pending.
        for expectedDelay in [0.15, 0.3, 0.6, 1.2] {
            bridge.scheduleTransientUnauthorizedRetry()
            #expect(bridge.lifecycle == .stopped)
            #expect(bridge.state == .reconnecting)
            #expect(!bridge.wakeRecoveryLatch.wakeRecoveryFailed)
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
        #expect(!bridge.wakeRecoveryLatch.wakeRecoveryFailed)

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

        // When a control write is already in flight, an attempt defers without double-queuing
        // while keeping the bounded retry schedule moving forward.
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
        #expect(deferredScheduler.tasks.map(\.delay) == [600, 1200])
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

    @Test @MainActor func resumeConnectionCyclePreservesLatchedWakeFailureAndPausedCachedTarget() {
        var pausedReconnectSchedules = 0
        let pausedBridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in pausedReconnectSchedules += 1 }
        )
        defer { pausedBridge.stop() }
        pausedBridge.shouldRun = true

        // Drive both wakeRecoveryFailed and cachedTargetFailureCount to their paused/latched states.
        pausedBridge.recoverVoiceLink(reason: "system_wake")
        #expect(pausedReconnectSchedules == 1)
        _ = pausedBridge.nextAutomaticReconnectDelay(
            bypassCachedTarget: true,
            failedCachedTargetAttempt: false
        )
        #expect(pausedBridge.wakeRecoveryLatch.wakeRecoveryFailed)

        for _ in 0 ..< BluetoothReconnectPolicy.maximumCachedTargetFailures {
            pausedBridge.simulateDiscoveryFailureReconnectForTesting(
                bypassCachedTarget: true,
                currentAttemptUsesCachedTarget: true
            )
        }
        #expect(pausedBridge.cachedTargetFailureCountForTesting == BluetoothReconnectPolicy.maximumCachedTargetFailures)
        #expect(!pausedBridge.allowsCachedTargetRetrievalForTesting)

        let baselineSchedules = pausedReconnectSchedules
        pausedBridge.lifecycle = .scanning(1)
        pausedBridge.setSystemSuspended(true, reason: "test_sleep")
        pausedBridge.setSystemSuspended(false, reason: "test_wake")
        pausedBridge.resumeConnectionCycleIfNeeded(reason: "system_did_wake")

        // Resume restarts passive discovery without clearing the latched failure or cached-target pause.
        #expect(pausedReconnectSchedules == baselineSchedules + 1)
        #expect(pausedBridge.wakeRecoveryLatch.wakeRecoveryFailed)
        #expect(pausedBridge.cachedTargetFailureCountForTesting == BluetoothReconnectPolicy.maximumCachedTargetFailures)
        #expect(!pausedBridge.allowsCachedTargetRetrievalForTesting)

        // Manual reconnect still clears both states immediately.
        pausedBridge.reconnectNow()
        #expect(!pausedBridge.wakeRecoveryLatch.wakeRecoveryFailed)
        #expect(pausedBridge.cachedTargetFailureCountForTesting == 0)
        #expect(pausedBridge.allowsCachedTargetRetrievalForTesting)

        // When not latched and not paused, resume still resets reconnect backoff as usual.
        var freshReconnectSchedules = 0
        let freshBridge = BluetoothRemoteBridge(
            settings: AppSettings(defaults: EphemeralUserDefaults()),
            delegate: NoopBridgeDelegate(),
            targetIdentifier: UUID(),
            scheduleReconnect: { _, _ in freshReconnectSchedules += 1 }
        )
        defer { freshBridge.stop() }
        freshBridge.simulateDiscoveryFailureReconnectForTesting(
            bypassCachedTarget: true,
            currentAttemptUsesCachedTarget: true
        )
        #expect(freshBridge.reconnectFailureCountForTesting == 1)
        #expect(freshBridge.cachedTargetFailureCountForTesting == 1)
        #expect(!freshBridge.allowsCachedTargetRetrievalForTesting)

        freshBridge.lifecycle = .scanning(1)
        freshBridge.setSystemSuspended(true, reason: "test_sleep")
        freshBridge.setSystemSuspended(false, reason: "test_wake")
        freshBridge.resumeConnectionCycleIfNeeded(reason: "system_did_wake")

        #expect(freshReconnectSchedules == 2)
        #expect(freshBridge.reconnectFailureCountForTesting == 0)
        #expect(freshBridge.cachedTargetFailureCountForTesting == 0)
        #expect(freshBridge.allowsCachedTargetRetrievalForTesting)
    }
}
