import Foundation

/// Checks the system connection snapshot without restarting scans or making offline connection attempts.
final class BluetoothReconnectWakeMonitor {
    private let scheduler: HIDRemoteScheduling
    private var task: HIDRemoteScheduledTask?
    private var generation: UInt64 = 0

    init(scheduler: HIDRemoteScheduling = DispatchHIDRemoteScheduler()) {
        self.scheduler = scheduler
    }

    func arm(isCurrent: @escaping () -> Bool, checkConnected: @escaping () -> Void) {
        cancel()
        let token = generation
        task = scheduler.schedule(afterMilliseconds: 2_000, repeatingEveryMilliseconds: 2_000) { [weak self] in
            guard let self, self.generation == token else { return }
            guard isCurrent() else { self.cancel(); return }
            checkConnected()
        }
    }

    func cancel() {
        generation &+= 1
        task?.cancel()
        task = nil
    }

    deinit { cancel() }
}

enum BluetoothReconnectWakePolicy {
    /// Short settle delay after spotting a newly system-connected remote before attaching our own
    /// CoreBluetooth session, giving macOS `BTLEServer` time to finish SMP encryption on the ACL link.
    static let systemConnectedSettleDelay: TimeInterval = 0.5

    static func canRecover(phase: BluetoothLifecyclePhase, shouldRun: Bool, suspended: Bool) -> Bool {
        guard shouldRun, !suspended else { return false }
        switch phase {
        case .scanning, .waitingReconnect: return true
        default: return false
        }
    }

    /// Ordinary reconnect passes (`discoverOrScan` via `cachedTarget` or `connectedCandidates`)
    /// also wait `systemConnectedSettleDelay` before attaching to a system-connected peripheral
    /// unless this cycle already settled via `scheduleSystemConnectedWakeRecovery` or has no prior failure.
    static func shouldSettleSystemConnectedAttempt(
        isSystemConnected: Bool,
        consecutiveFailureCount: Int,
        alreadySettled: Bool
    ) -> Bool {
        isSystemConnected && consecutiveFailureCount > 0 && !alreadySettled
    }
}

/// Edge-trigger gate for system-connected wake recovery.
///
/// After an unready connection or GATT initialization failure, `BTLEServer` may continue holding
/// the same broken or unencrypted ACL link. Suppressing level-triggered `system_connected_poll`
/// resets until the remote disappears from the system-connected list (or real HID activity /
/// manual reconnect / ready state resets the gate) preserves exponential backoff and
/// `bypassCachedTarget` instead of hammering `central.connect` every 2 seconds.
struct BluetoothSystemConnectedWakeGate: Equatable {
    private(set) var awaitingDisappearance = false

    mutating func recordUnreadyFailure() {
        awaitingDisappearance = true
    }

    /// Returns `true` only when a system-connected observation should trigger immediate wake recovery.
    @discardableResult
    mutating func observeSystemConnected(_ isConnected: Bool) -> Bool {
        guard isConnected else {
            awaitingDisappearance = false
            return false
        }
        return !awaitingDisappearance
    }

    mutating func reset() {
        awaitingDisappearance = false
    }
}
