import Foundation

@MainActor
final class G9N9NSmartToggleController {
    var state = G9N9NSmartToggleState()
    weak var bridge: BluetoothRemoteBridge?
    var reopenDelayTimer: ScheduledOperation?
    var reopenTimer: ScheduledOperation?
    var deadlineTimer: ScheduledOperation?
    var segmentRolloverTimer: ScheduledOperation?
    var silenceNoticeTimer: DispatchSourceTimer?
    var suppressNextTapStopOnClose = false

    var isActive: Bool { state.isActive }
    var isAwaitingReopen: Bool { state.isAwaitingReopen }
    var ownerBridgeID: UUID? { state.ownerBridgeID }
    var phase: G9N9NSmartToggleState.Phase { state.phase }
    var generation: UInt64 { state.generation }
    var sessionGeneration: UInt64 { state.sessionGeneration }

    func cancelSegmentTimers() {
        reopenDelayTimer?.cancel()
        reopenDelayTimer = nil
        reopenTimer?.cancel()
        reopenTimer = nil
        segmentRolloverTimer?.cancel()
        segmentRolloverTimer = nil
    }

    func cancelTimers() {
        cancelSegmentTimers()
        deadlineTimer?.cancel()
        deadlineTimer = nil
        silenceNoticeTimer?.cancel()
        silenceNoticeTimer = nil
    }

    func reset() {
        cancelTimers()
        suppressNextTapStopOnClose = false
        bridge = nil
        state.reset()
    }
}
