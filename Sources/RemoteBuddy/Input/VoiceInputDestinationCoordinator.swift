import AppKit
import ApplicationServices
import Foundation

enum VoiceInputDestinationCancellation: String, Equatable {
    case actionFailed = "action_failed"
    case superseded
    case targetChanged = "target_changed"
    case sensitiveDestination = "sensitive_destination"
    case timedOut = "timed_out"
}

enum VoiceInputDestinationWaitResult: Equatable {
    case ready
    case cancelled(VoiceInputDestinationCancellation)
}

enum VoiceInputDestinationWait {
    case immediate
    case cancelled(VoiceInputDestinationCancellation)
    case waiting(ScheduledOperation)
}

enum VoiceInputDestinationState: Equatable {
    case ready
    case cancelled(VoiceInputDestinationCancellation)
}

struct VoiceInputDestinationSnapshot: Equatable {
    let bundleIdentifier: String?
    let role: String
    let subrole: String
    let enabled: Bool
    let editable: Bool
    let protectedContent: Bool
    let secureInputEnabled: Bool
    let semanticText: String

    init(
        bundleIdentifier: String?,
        role: String,
        subrole: String,
        enabled: Bool,
        editable: Bool,
        protectedContent: Bool,
        semanticText: String,
        secureInputEnabled: Bool = false
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.role = role
        self.subrole = subrole
        self.enabled = enabled
        self.editable = editable
        self.protectedContent = protectedContent
        self.secureInputEnabled = secureInputEnabled
        self.semanticText = semanticText
    }

    private static let sensitiveTerms = [
        "password", "passcode", "secret", "api key", "apikey", "token", "credit card",
        "密码", "口令", "密钥", "令牌", "信用卡", "银行卡", "借记卡",
    ]

    var isSensitiveDestination: Bool {
        if secureInputEnabled || protectedContent || role == "AXSecureTextField" || subrole == "AXSecureTextField" { return true }
        let text = semanticText.lowercased()
        return Self.sensitiveTerms.contains(where: text.contains)
    }

    static func system() -> VoiceInputDestinationSnapshot {
        let secureInputEnabled = SecureInputMonitor.isEnabled()
        let frontmostBundleIdentifier = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard AXIsProcessTrusted(), !AXSelfTargetPolicy.isOwnFrontmostApplication() else {
            return empty(bundleIdentifier: frontmostBundleIdentifier, secureInputEnabled: secureInputEnabled)
        }
        let systemWideElement = AXUIElementCreateSystemWide()
        guard let focusedElement = axElement(
            systemWideElement,
            attribute: kAXFocusedUIElementAttribute as CFString
        ) else {
            return empty(bundleIdentifier: frontmostBundleIdentifier, secureInputEnabled: secureInputEnabled)
        }

        var processIdentifier: pid_t = 0
        let focusedBundleIdentifier: String?
        if AXUIElementGetPid(focusedElement, &processIdentifier) == .success {
            if AXSelfTargetPolicy.isOwnProcess(processIdentifier) {
                return empty(bundleIdentifier: frontmostBundleIdentifier, secureInputEnabled: secureInputEnabled)
            }
            focusedBundleIdentifier = NSRunningApplication(
                processIdentifier: processIdentifier
            )?.bundleIdentifier
        } else {
            focusedBundleIdentifier = nil
        }
        let attributes = AccessibilityMessaging.attributes(focusedElement, keys: [
            kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute, kAXTitleAttribute,
            kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute,
            kAXEnabledAttribute, "AXEditable", "AXProtectedContent",
        ])
        let role = attributes[kAXRoleAttribute] as? String ?? ""
        let subrole = attributes[kAXSubroleAttribute] as? String ?? ""
        let semanticText = [kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
            kAXHelpAttribute, kAXPlaceholderValueAttribute].compactMap { attributes[$0] as? String }.joined(separator: " ")
        let roleIsEditable = role == "AXTextArea" || role == "AXTextField" || role == "AXComboBox"
        return VoiceInputDestinationSnapshot(
            bundleIdentifier: focusedBundleIdentifier ?? frontmostBundleIdentifier,
            role: role, subrole: subrole,
            enabled: attributes[kAXEnabledAttribute] as? Bool ?? true,
            editable: attributes["AXEditable"] as? Bool ?? roleIsEditable,
            protectedContent: attributes["AXProtectedContent"] as? Bool ?? false,
            semanticText: semanticText,
            secureInputEnabled: secureInputEnabled || SecureInputMonitor.isEnabled()
        )
    }

    private static func empty(bundleIdentifier: String?, secureInputEnabled: Bool) -> VoiceInputDestinationSnapshot {
        VoiceInputDestinationSnapshot(
            bundleIdentifier: bundleIdentifier,
            role: "",
            subrole: "",
            enabled: false,
            editable: false,
            protectedContent: false,
            semanticText: "", secureInputEnabled: secureInputEnabled
        )
    }

    private static func axElement(
        _ element: AXUIElement,
        attribute: CFString
    ) -> AXUIElement? {
        AccessibilityMessaging.prepareQueries()
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success,
              let value,
              CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

}

/// Runtime state and snapshot completions are confined to the main queue.
final class VoiceInputDestinationCoordinator {
    typealias Scheduler = OperationScheduler
    typealias SnapshotProvider = () -> VoiceInputDestinationSnapshot
    typealias AsyncSnapshotProvider = (@escaping (VoiceInputDestinationSnapshot) -> Void) -> Void

    private let maximumWait: TimeInterval
    private let schedule: Scheduler
    private let snapshot: SnapshotProvider
    private let querySnapshot: AsyncSnapshotProvider
    private let usesAsyncSnapshots: Bool
    private var directValidationGeneration: UInt64 = 0
    private var activeDeadline: ScheduledOperation?
    private let onStateChange: (VoiceInputDestinationState) -> Void

    init(
        maximumWait: TimeInterval = 5,
        schedule: @escaping Scheduler = ScheduledOperation.mainQueue,
        snapshot: SnapshotProvider? = nil,
        querySnapshot: AsyncSnapshotProvider? = nil,
        onStateChange: @escaping (VoiceInputDestinationState) -> Void = { _ in }
    ) {
        self.maximumWait = maximumWait
        self.schedule = schedule
        self.snapshot = snapshot ?? VoiceInputDestinationSnapshot.system
        usesAsyncSnapshots = snapshot == nil || querySnapshot != nil
        if let querySnapshot {
            self.querySnapshot = querySnapshot
        } else if let snapshot {
            self.querySnapshot = { completion in completion(snapshot()) }
        } else {
            self.querySnapshot = { completion in
                nonisolated(unsafe) let completion = completion
                AccessibilityMessaging.queryQueue.async {
                    let value = VoiceInputDestinationSnapshot.system()
                    DispatchQueue.main.async { completion(value) }
                }
            }
        }
        self.onStateChange = onStateChange
    }

    func waitUntilReady(
        completion: @escaping (VoiceInputDestinationWaitResult) -> Void
    ) -> VoiceInputDestinationWait {
        if usesAsyncSnapshots { return waitForAsyncSnapshot(completion: completion) }
        // Allow search fields and custom/self-drawn editors while still refusing
        // protected or sensitive destinations.
        if snapshot().isSensitiveDestination {
            onStateChange(.cancelled(.sensitiveDestination))
            return .cancelled(.sensitiveDestination)
        }
        return .immediate
    }

    func shutdown() {
        directValidationGeneration &+= 1
        activeDeadline?.cancel()
        activeDeadline = nil
    }

    private func waitForAsyncSnapshot(completion: @escaping (VoiceInputDestinationWaitResult) -> Void) -> VoiceInputDestinationWait {
        activeDeadline?.cancel()
        activeDeadline = nil
        directValidationGeneration &+= 1
        let token = directValidationGeneration
        let deadline = schedule(maximumWait) { [weak self] in
            guard let self, self.directValidationGeneration == token else { return }
            self.directValidationGeneration &+= 1
            self.activeDeadline = nil
            self.onStateChange(.cancelled(.timedOut))
            completion(.cancelled(.timedOut))
        }
        activeDeadline = deadline
        querySnapshot { [weak self] value in
            guard let self, self.directValidationGeneration == token else { return }
            self.directValidationGeneration &+= 1
            self.activeDeadline = nil
            deadline.cancel()
            let result: VoiceInputDestinationWaitResult = value.isSensitiveDestination
                ? .cancelled(.sensitiveDestination) : .ready
            switch result {
            case .ready: self.onStateChange(.ready)
            case let .cancelled(reason): self.onStateChange(.cancelled(reason))
            }
            completion(result)
        }
        return .waiting(ScheduledOperation.mainQueueCancellation { [weak self] in
            deadline.cancel()
            guard let self, self.directValidationGeneration == token else { return }
            self.directValidationGeneration &+= 1
            self.activeDeadline = nil
        })
    }
}
