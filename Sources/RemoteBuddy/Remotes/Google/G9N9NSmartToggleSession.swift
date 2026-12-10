import Foundation

/// State machine for Chromecast G9N9N physical voice button smart-toggle mode:
/// - Short press & release (`< holdThreshold`, or within the `0x011B` delayed
///   `ATVV STREAM STOP` window `1.0s...1.5s` when no audio frames were decoded) keeps the
///   voice session alive and triggers an ATVV `MIC_OPEN` (`0x0C`) reopen so the user can speak
///   hands-free until the next press.
/// - Long press (`>= holdThreshold`) behaves as standard hold-to-talk and stops on release.
struct G9N9NSmartToggleState: Equatable {
    static let holdThreshold: TimeInterval = 0.7
    // Observed 0x011B compatible firmwares withhold audio on a quick tap and emit
    // ATVV STREAM STOP around 1.28s–1.30s; match 1.0s...1.5s with zero decoded audio.
    static let delayedZeroAudioShortTapRange: ClosedRange<TimeInterval> = 1.0...1.5
    // Observed 0x011B compatible firmwares ignore MIC_EXTEND and silently stop streaming
    // at ~60s without AUDIO_STOP while ignoring subsequent voice presses until MIC_CLOSE.
    // Proactively roll over the host-opened stream before the 60s wall.
    static let segmentRolloverInterval: TimeInterval = 55
    // Give G9N9N firmware (e.g. A3 / fw 26.0) time to tear down audio DMA
    // after ATVV STREAM STOP before issuing a back-to-back host MIC_OPEN.
    static let reopenSettleDelay: TimeInterval = 0.12
    static let reopenTimeout: TimeInterval = 5
    static let maximumHandsFreeDuration: TimeInterval = VoiceAutoStopDuration.fiveMinutes.timeInterval

    static func remainingReopenSettleDelay(
        lastStreamStopAt: TimeInterval?,
        now: TimeInterval
    ) -> TimeInterval {
        guard let lastStreamStopAt else { return 0 }
        let elapsed = max(0, now - lastStreamStopAt)
        let remaining = reopenSettleDelay - elapsed
        return remaining > 0.000_001 ? remaining : 0
    }

    enum Phase: Equatable {
        case idle
        case physicalPressed(bridgeID: UUID, startedAt: TimeInterval, physicalReleasedAt: TimeInterval?)
        case awaitingReopen(bridgeID: UUID, isRollover: Bool)
        case handsFreeActive(bridgeID: UUID)
        case rollingOverSegment(bridgeID: UUID)
        case closing(bridgeID: UUID)
    }

    private(set) var phase: Phase = .idle
    private(set) var generation: UInt64 = 0
    /// Monotonic token for the overall smart-toggle session, preserved across
    /// proactive segment rollovers so the total deadline and silence monitor stay anchored.
    private(set) var sessionGeneration: UInt64 = 0

    var ownerBridgeID: UUID? {
        switch phase {
        case .idle:
            return nil
        case let .physicalPressed(id, _, _),
             let .awaitingReopen(id, _),
             let .handsFreeActive(id),
             let .rollingOverSegment(id),
             let .closing(id):
            return id
        }
    }

    var isActive: Bool {
        phase != .idle
    }

    var isAwaitingReopen: Bool {
        if case .awaitingReopen = phase { return true }
        return false
    }

    var isRollingOverSegment: Bool {
        if case .rollingOverSegment = phase { return true }
        return false
    }

    var isAwaitingReopenWithPendingPreparationRelease: Bool {
        if case let .physicalPressed(_, _, releasedAt) = phase {
            return releasedAt != nil
        }
        return false
    }

    mutating func beginPhysicalPress(bridgeID: UUID, at uptime: TimeInterval) {
        sessionGeneration &+= 1
        generation &+= 1
        phase = .physicalPressed(bridgeID: bridgeID, startedAt: uptime, physicalReleasedAt: nil)
    }

    private func isShortTapRelease(
        startedAt: TimeInterval,
        releaseTime: TimeInterval,
        hasReceivedAudio: Bool,
        allowsDelayedZeroAudioShortTap: Bool
    ) -> Bool {
        let elapsed = releaseTime - startedAt
        if elapsed < Self.holdThreshold {
            return true
        }
        guard allowsDelayedZeroAudioShortTap, !hasReceivedAudio else { return false }
        return Self.delayedZeroAudioShortTapRange.contains(elapsed)
    }

    mutating func recordShortReleaseDuringPreparation(
        bridgeID: UUID,
        stopReason: BluetoothVoiceStopReason?,
        localCloseRequested: Bool,
        hasReceivedAudio: Bool,
        allowsDelayedZeroAudioShortTap: Bool = false,
        at uptime: TimeInterval
    ) -> Bool {
        guard case let .physicalPressed(ownerID, startedAt, existingRelease) = phase,
              ownerID == bridgeID,
              stopReason == .remoteNotification,
              !localCloseRequested
        else { return false }
        let releaseTime = existingRelease ?? uptime
        guard isShortTapRelease(
            startedAt: startedAt,
            releaseTime: releaseTime,
            hasReceivedAudio: hasReceivedAudio,
            allowsDelayedZeroAudioShortTap: allowsDelayedZeroAudioShortTap
        ) else { return false }
        phase = .physicalPressed(bridgeID: ownerID, startedAt: startedAt, physicalReleasedAt: releaseTime)
        return true
    }

    func shouldReopenOnPhysicalStop(
        bridgeID: UUID,
        stopReason: BluetoothVoiceStopReason?,
        localCloseRequested: Bool,
        hasReceivedAudio: Bool,
        allowsDelayedZeroAudioShortTap: Bool = false,
        at uptime: TimeInterval
    ) -> Bool {
        guard case let .physicalPressed(ownerID, startedAt, physicalReleasedAt) = phase,
              ownerID == bridgeID,
              stopReason == .remoteNotification,
              !localCloseRequested
        else { return false }
        let releaseTime = physicalReleasedAt ?? uptime
        return isShortTapRelease(
            startedAt: startedAt,
            releaseTime: releaseTime,
            hasReceivedAudio: hasReceivedAudio,
            allowsDelayedZeroAudioShortTap: allowsDelayedZeroAudioShortTap
        )
    }

    @discardableResult
    mutating func enterAwaitingReopen(bridgeID: UUID, isRollover: Bool = false) -> UInt64 {
        generation &+= 1
        phase = .awaitingReopen(bridgeID: bridgeID, isRollover: isRollover)
        return generation
    }

    mutating func enterHandsFreeActive(bridgeID: UUID) -> (generation: UInt64, isRollover: Bool)? {
        guard case let .awaitingReopen(ownerID, isRollover) = phase, ownerID == bridgeID else { return nil }
        generation &+= 1
        phase = .handsFreeActive(bridgeID: bridgeID)
        return (generation, isRollover)
    }

    @discardableResult
    mutating func enterSegmentRollover(bridgeID: UUID) -> UInt64? {
        guard case .handsFreeActive(bridgeID) = phase else { return nil }
        generation &+= 1
        phase = .rollingOverSegment(bridgeID: bridgeID)
        return generation
    }

    func shouldReopenOnSegmentRolloverStop(
        bridgeID: UUID,
        stopReason: BluetoothVoiceStopReason?
    ) -> Bool {
        guard case .rollingOverSegment(bridgeID) = phase else { return false }
        return stopReason == .localStop || stopReason == .remoteNotification
    }

    func shouldStopOnRemoteOpenRequest(bridgeID: UUID) -> Bool {
        switch phase {
        case let .physicalPressed(id, _, releasedAt):
            return id == bridgeID && releasedAt != nil
        case let .awaitingReopen(id, _),
             let .handsFreeActive(id),
             let .rollingOverSegment(id),
             let .closing(id):
            return id == bridgeID
        case .idle:
            return false
        }
    }

    func shouldStopOnRemoteAudioStart(
        bridgeID: UUID,
        interaction: UInt8?,
        activeSessionID: UInt8?,
        incomingSessionID: UInt8?
    ) -> Bool {
        switch phase {
        case let .closing(id):
            return id == bridgeID
        case let .handsFreeActive(id):
            guard id == bridgeID else { return false }
            if interaction == 0x03 { return true }
            if let incomingSessionID, incomingSessionID != activeSessionID { return true }
            return false
        case let .awaitingReopen(id, _), let .rollingOverSegment(id):
            guard id == bridgeID else { return false }
            return interaction == 0x03
        case let .physicalPressed(id, _, releasedAt):
            return id == bridgeID && releasedAt != nil && interaction == 0x03
        case .idle:
            return false
        }
    }

    @discardableResult
    mutating func enterClosing(bridgeID: UUID) -> UInt64? {
        switch phase {
        case let .physicalPressed(id, _, releasedAt) where releasedAt != nil:
            guard id == bridgeID else { return nil }
            generation &+= 1
            phase = .closing(bridgeID: bridgeID)
            return generation
        case let .awaitingReopen(id, _), let .handsFreeActive(id), let .rollingOverSegment(id):
            guard id == bridgeID else { return nil }
            generation &+= 1
            phase = .closing(bridgeID: bridgeID)
            return generation
        case let .closing(id):
            return id == bridgeID ? generation : nil
        case .idle, .physicalPressed:
            return nil
        }
    }

    mutating func reset() {
        sessionGeneration &+= 1
        generation &+= 1
        phase = .idle
    }
}
