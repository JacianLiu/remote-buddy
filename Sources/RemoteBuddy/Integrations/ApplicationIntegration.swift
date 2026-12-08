import AppKit
import Combine
import Foundation

/// Foreground integrations default to enabled (opt-out) and are independent of application-launch button mappings.
enum ApplicationIntegration: String, CaseIterable, Identifiable, Sendable {
    case weChat, antigravity, chatGPT, claude, deepSeek, workBuddy, hermes

    var id: String { rawValue }

    /// All metadata lives in the catalog; the case is only a stable persisted identifier.
    private var definition: AppIntegrationDefinition { AppIntegrationCatalog.definition(for: self) }

    var bundleIdentifier: String { definition.bundleIdentifier }
    var title: String { definition.title }
    var detailKey: String { definition.detailKey }

    func displayName(using localize: (String) -> String) -> String {
        definition.displayName(using: localize)
    }

    @MainActor
    func displayName(using localization: LocalizationStore) -> String {
        definition.displayName(using: localization)
    }

    static func matching(_ bundleIdentifier: String?) -> Self? {
        AppIntegrationCatalog.matching(bundleIdentifier)
    }
}

enum ApplicationFocusResult: Equatable {
    case focused, preserved, unavailable, aborted
}

enum ApplicationIntegrationPreparationState: Equatable {
    case waiting, ready, preserved, unavailable, focusTimedOut, voiceTriggered, voiceTriggeredPreserved, voiceTriggeredWithoutFocus
    case cancelled(VoiceInputDestinationCancellation)

    var isPreparingVoiceInput: Bool {
        switch self {
        case .waiting, .ready, .preserved, .unavailable, .focusTimedOut: return true
        default: return false
        }
    }
}

@MainActor
final class ApplicationIntegrationController {
    typealias Focuser = (ApplicationIntegration, pid_t, @escaping (ApplicationFocusResult) -> Void) -> ScheduledOperation
    typealias DetailedFocuser = (ApplicationIntegration, pid_t, Bool, @escaping (ApplicationFocusResult) -> Void) -> ScheduledOperation
    struct VoiceInputTarget {
        let bundleIdentifier: String?
        let pid: pid_t
    }
    private let settings: AppSettings
    private let notifications: NotificationCenter
    private let frontmost: () -> (bundleIdentifier: String?, pid: pid_t)?
    private let focus: DetailedFocuser
    private let onStateChange: (ApplicationIntegrationPreparationState) -> Void
    private var observers: [NSObjectProtocol] = []
    private var settingsSubscription: AnyCancellable?
    private var pendingFocus: ScheduledOperation?
    private var started = false
    private let schedule: OperationScheduler
    private var generation: UInt64 = 0
    private var pendingCompletion: ((VoiceInputDestinationWaitResult) -> Void)?
    private var deadline: ScheduledOperation?
    private var pendingBundleIdentifier: String?

    init(settings: AppSettings,
         notifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
         frontmost: @escaping () -> (bundleIdentifier: String?, pid: pid_t)? = {
             NSWorkspace.shared.frontmostApplication.map { ($0.bundleIdentifier, $0.processIdentifier) }
         },
         focus: Focuser? = nil,
         focusWithResync: DetailedFocuser? = nil,
         schedule: @escaping OperationScheduler = ScheduledOperation.mainQueue,
         onStateChange: @escaping (ApplicationIntegrationPreparationState) -> Void = { _ in }) {
        self.settings = settings
        self.notifications = notifications
        self.frontmost = frontmost
        if let focusWithResync {
            self.focus = focusWithResync
        } else if let focus {
            self.focus = { integration, pid, _, done in focus(integration, pid, done) }
        } else {
            self.focus = { integration, pid, resync, done in
                KeyboardInjector.focusIntegratedApplication(
                    integration,
                    processIdentifier: pid,
                    resyncFocusedComposer: resync,
                    completion: done
                )
            }
        }
        self.schedule = schedule
        self.onStateChange = onStateChange
    }

    func start() {
        guard !started else { return }
        started = true
        // Application activation only cancels work; it never initiates focusing.
        for name in [NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification] {
            observers.append(notifications.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancelPending(reason: .targetChanged) }
            })
        }
        settingsSubscription = settings.$enabledApplicationIntegrations.dropFirst()
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.cancelPending() }
    }

    /// Focus is optional. A failed/expired attempt is reported and voice continues
    /// in the same application; release, app changes, and shutdown still cancel.
    func prepareForVoiceInput(
        expectedTarget: VoiceInputTarget? = nil,
        resyncFocusedComposer: Bool = false,
        onTarget: (VoiceInputTarget) -> Void = { _ in },
        completion: @escaping (VoiceInputDestinationWaitResult) -> Void
    ) -> VoiceInputDestinationWait {
        cancelPending()
        guard started else { return .immediate }
        if let expectedTarget, !isCurrentVoiceInputTarget(expectedTarget) {
            let bundle = expectedTarget.bundleIdentifier ?? "unknown"
            AppLogger.shared.write("APP INTEGRATION cancelled bundle=\(bundle) reason=\(VoiceInputDestinationCancellation.targetChanged.rawValue)")
            onStateChange(.cancelled(.targetChanged))
            return .cancelled(.targetChanged)
        }
        guard let target = currentVoiceInputTarget(),
              let integration = ApplicationIntegration.matching(target.bundleIdentifier),
              settings.isApplicationIntegrationEnabled(integration) else { return .immediate }
        onTarget(target)
        generation &+= 1
        let requestID = generation
        pendingCompletion = completion
        pendingBundleIdentifier = target.bundleIdentifier
        onStateChange(.waiting)
        let finishFocus: (ApplicationFocusResult, Bool) -> Void = { [weak self] focusResult, timedOut in
            guard let self, self.generation == requestID, self.pendingCompletion != nil else { return }
            if !self.isCurrentVoiceInputTarget(target) {
                self.finish(requestID: requestID, result: .cancelled(.targetChanged))
            } else if focusResult == .aborted {
                self.finish(requestID: requestID, result: .cancelled(.actionFailed))
            } else {
                self.finish(requestID: requestID, result: .ready,
                    focusStatus: focusResult == .focused ? .ready : (focusResult == .preserved ? .preserved : (timedOut ? .focusTimedOut : .unavailable)))
            }
        }
        deadline = schedule(VoiceInputPreparationSequence.maximumFocusWait) { finishFocus(.unavailable, true) }
        let task = focus(integration, target.pid, resyncFocusedComposer) { finishFocus($0, false) }
        if generation == requestID, pendingCompletion != nil { pendingFocus = task }
        else { task.cancel() }
        return .waiting(.mainQueueCancellation { [weak self] in
            guard self?.generation == requestID else { return }
            self?.cancelPending()
        })
    }

    func currentVoiceInputTarget() -> VoiceInputTarget? {
        frontmost().map { VoiceInputTarget(bundleIdentifier: $0.bundleIdentifier, pid: $0.pid) }
    }

    func isEnabledVoiceInputTarget(_ target: VoiceInputTarget) -> Bool {
        guard started,
              let integration = ApplicationIntegration.matching(target.bundleIdentifier),
              settings.isApplicationIntegrationEnabled(integration)
        else { return false }
        return true
    }

    func isCurrentVoiceInputTarget(_ target: VoiceInputTarget) -> Bool {
        let current = currentVoiceInputTarget()
        return current?.pid == target.pid && current?.bundleIdentifier == target.bundleIdentifier
    }

    private func finish(requestID: UInt64, result: VoiceInputDestinationWaitResult,
                        focusStatus: ApplicationIntegrationPreparationState? = nil) {
        guard generation == requestID else { return }
        generation &+= 1
        let completion = pendingCompletion
        pendingCompletion = nil
        let focus = pendingFocus
        pendingFocus = nil
        deadline?.cancel()
        deadline = nil
        focus?.cancel()
        guard let completion else { return }
        let bundle = pendingBundleIdentifier ?? "unknown"
        pendingBundleIdentifier = nil
        switch result {
        case .ready:
            let state = focusStatus ?? .ready
            if state == .unavailable || state == .focusTimedOut {
                let reason = state == .focusTimedOut ? "timed_out" : "unavailable"
                AppLogger.shared.write("APP INTEGRATION continuing bundle=\(bundle) focus=\(reason)")
            }
            onStateChange(state)
        case let .cancelled(reason):
            AppLogger.shared.write("APP INTEGRATION cancelled bundle=\(bundle) reason=\(reason.rawValue)")
            onStateChange(.cancelled(reason))
        }
        completion(result)
    }

    func stop() {
        started = false
        cancelPending()
        observers.forEach(notifications.removeObserver)
        observers.removeAll()
        settingsSubscription = nil
    }

    func cancelPending(reason: VoiceInputDestinationCancellation = .superseded) {
        finish(requestID: generation, result: .cancelled(reason))
    }
}

extension AppSettings {
    func isApplicationIntegrationEnabled(_ application: ApplicationIntegration) -> Bool {
        enabledApplicationIntegrations.contains(application.rawValue)
    }

    func setApplicationIntegration(_ application: ApplicationIntegration, enabled: Bool) {
        if enabled { enabledApplicationIntegrations.insert(application.rawValue) }
        else { enabledApplicationIntegrations.remove(application.rawValue) }
    }

    func setAllApplicationIntegrations(enabled: Bool) {
        enabledApplicationIntegrations = enabled ? Set(ApplicationIntegration.allCases.map(\.rawValue)) : []
    }
}

/// Per-attempt feedback shown in App Integrations; separate from shortcut configuration.
enum ApplicationIntegrationStatus {
    static func messageKey(_ state: ApplicationIntegrationPreparationState) -> String {
        switch state {
        case .waiting: return "application_integration.status.waiting"
        case .ready: return "application_integration.status.ready"
        case .preserved: return "application_integration.status.preserved"
        case .voiceTriggeredPreserved: return "application_integration.status.triggered_preserved"
        case .voiceTriggered: return "application_integration.status.triggered"
        case .voiceTriggeredWithoutFocus: return "application_integration.status.triggered_without_focus"
        case .unavailable: return "application_integration.status.failed"
        case .focusTimedOut: return "application_integration.status.focus_timed_out"
        case .cancelled(.timedOut): return "application_integration.status.timed_out"
        case .cancelled: return "application_integration.status.cancelled"
        }
    }
}
