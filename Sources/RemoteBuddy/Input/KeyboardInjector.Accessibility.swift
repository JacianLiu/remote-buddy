import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import os

extension KeyboardInjector {
    private static let manualAccessibilityLoggedProcesses = OSAllocatedUnfairLock<Set<pid_t>>(initialState: [])
    static func manualAccessibilityResultName(_ result: AXError) -> String {
        switch result {
        case .success: return "success"
        case .attributeUnsupported: return "attribute_unsupported"
        case .cannotComplete: return "cannot_complete"
        case .invalidUIElement: return "invalid_element"
        case .apiDisabled: return "api_disabled"
        case .notImplemented: return "not_implemented"
        default: return "error_\(result.rawValue)"
        }
    }

    /// The fallback only runs when the Chromium attribute is unsupported, so the
    /// log has to name which attribute actually answered.
    static func manualAccessibilityResultToken(primary: AXError, fallback: AXError?) -> String {
        guard let fallback else { return manualAccessibilityResultName(primary) }
        return "fallback_enhanced_\(manualAccessibilityResultName(fallback))"
    }

    /// The fallback answer wins whenever it was attempted, because the primary
    /// attribute was unsupported by that app.
    static func manualAccessibilityEffectiveResult(
        primary: AXError,
        fallback: AXError?
    ) -> AXError {
        if primary == .success { return .success }
        return fallback ?? primary
    }

    /// The attribute is set on every attempt because it is idempotent, but only
    /// the first attempt and the attempt that finally builds the tree carry new
    /// information; the retries in between would repeat the same reason.
    static func shouldLogManualAccessibility(
        result: AXError,
        attempt: Int,
        alreadyLoggedSuccess: Bool
    ) -> Bool {
        if attempt == 0 { return true }
        return result == .success && !alreadyLoggedSuccess
    }

    @discardableResult
    static func announceManualAccessibility(
        processIdentifier: pid_t,
        bundleIdentifier: String,
        attempt: Int
    ) -> Bool {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return false }
        AccessibilityMessaging.prepareQueries()
        let applicationElement = AXUIElementCreateApplication(processIdentifier)
        let primary = AXUIElementSetAttributeValue(
            applicationElement,
            manualAccessibilityAttribute as CFString,
            kCFBooleanTrue
        )
        var fallback: AXError?
        if primary == .attributeUnsupported {
            fallback = AXUIElementSetAttributeValue(
                applicationElement,
                enhancedUserInterfaceAttribute as CFString,
                kCFBooleanTrue
            )
        }
        let result = manualAccessibilityEffectiveResult(primary: primary, fallback: fallback)

        let shouldLog = manualAccessibilityLoggedProcesses.withLock { loggedProcesses in
            let alreadyLoggedSuccess = loggedProcesses.contains(processIdentifier)
            let shouldLog = shouldLogManualAccessibility(
                result: result,
                attempt: attempt,
                alreadyLoggedSuccess: alreadyLoggedSuccess
            )
            if result == .success {
                if loggedProcesses.count >= 64 {
                    loggedProcesses.removeAll()
                }
                loggedProcesses.insert(processIdentifier)
            }
            return shouldLog
        }

        if shouldLog {
            AppLogger.shared.write(
                "APP FOCUS manual_accessibility bundle=\(bundleIdentifier) " +
                    "attempt=\(attempt) " +
                    "result=\(manualAccessibilityResultToken(primary: primary, fallback: fallback))"
            )
        }
        return result == .success
    }

    static func applicationIsFrontmost(_ processIdentifier: pid_t) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier
    }

    static func focusComposer(
        processIdentifier: pid_t,
        emitDiagnostics: Bool = false
    ) -> Bool {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return false }
        let applicationElement = AXUIElementCreateApplication(processIdentifier)
        var windowCount = 0
        var candidateCount = 0
        var eligibleCount = 0
        var excludedSensitiveCount = 0
        for window in applicationWindows(applicationElement) {
            windowCount += 1
            let candidates = accessibilityTextCandidates(in: window)
            candidateCount += candidates.count
            for candidate in candidates.map(\.snapshot) {
                let semanticText = [
                    candidate.identifier,
                    candidate.title,
                    candidate.description,
                    candidate.help,
                    candidate.placeholder,
                    candidate.context,
                ].joined(separator: " ").lowercased()
                if composerCandidateScore(candidate, windowFrame: axFrame(window)) != nil {
                    eligibleCount += 1
                } else if containsSensitiveAccessibilityTerms(semanticText) {
                    excludedSensitiveCount += 1
                }
            }
            guard let candidateIndex = bestComposerCandidateIndex(
                candidates.map(\.snapshot),
                windowFrame: axFrame(window)
            ) else { continue }
            let targetElement = candidates[candidateIndex].element
            if focusElementPreservingExistingCaret(
                isAlreadyFocused: {
                    accessibilityElementIsFocused(
                        targetElement,
                        applicationElement: applicationElement,
                        requiresApplicationFocusedElement: false
                    )
                },
                focusElement: {
                    focusAccessibilityElement(
                        targetElement,
                        applicationElement: applicationElement
                    )
                },
                moveCaretToEnd: {
                    _ = moveAccessibilityCaretToEnd(
                        of: targetElement,
                        canContinue: {
                            applicationIsFrontmost(processIdentifier) &&
                                isAccessibilityTrusted &&
                                !SecureInputMonitor.isEnabled() &&
                                accessibilityElementIsFocused(
                                    targetElement,
                                    applicationElement: applicationElement,
                                    requiresApplicationFocusedElement: false
                                )
                        }
                    )
                }
            ) {
                return true
            }
        }
        if emitDiagnostics {
            AppLogger.shared.write(
                "APP FOCUS scan bundle=\(NSRunningApplication(processIdentifier: processIdentifier)?.bundleIdentifier ?? "unknown") " +
                    "windows=\(windowCount) candidates=\(candidateCount) eligible=\(eligibleCount) " +
                    "excluded_sensitive=\(excludedSensitiveCount)"
            )
        }
        return false
    }

    /// Only invoked by an accepted voice start. A separate gate keeps this from
    /// cancelling explicit application-launch/focus button actions.
    static func focusIntegratedApplication(_ integration: ApplicationIntegration,
                                           processIdentifier: pid_t,
                                           resyncFocusedComposer: Bool = false,
                                           completion: @escaping (ApplicationFocusResult) -> Void) -> ScheduledOperation {
        let gate = ApplicationFocusRequestGate()
        let requestID = gate.begin()
        let bundleIdentifier = NSRunningApplication(processIdentifier: processIdentifier)?.bundleIdentifier
            ?? "unknown"
        nonisolated(unsafe) let completion = completion
        @Sendable func finish(_ result: ApplicationFocusResult) {
            DispatchQueue.main.async {
                guard gate.isCurrent(requestID) else { return }
                if result == .unavailable {
                    AppLogger.shared.write("APP INTEGRATION failed bundle=\(bundleIdentifier) reason=focus_not_confirmed")
                } else if result == .aborted {
                    AppLogger.shared.write("APP INTEGRATION failed bundle=\(bundleIdentifier) reason=selection_restore_failed")
                }
                completion(result)
            }
        }
        @Sendable func attempt(_ number: Int, clickAttempted: Bool) {
            focusQueue.asyncAfter(deadline: .now() + (number == 0 ? 0 : 0.15)) {
                let canContinue = {
                    gate.isCurrent(requestID) && applicationIsFrontmost(processIdentifier) &&
                        isAccessibilityTrusted && !SecureInputMonitor.isEnabled()
                }
                guard canContinue(), ApplicationIntegration.matching(bundleIdentifier) == integration else {
                    finish(.unavailable)
                    return
                }
                var nextClickAttempted = clickAttempted
                var didResync = false
                let result = focusIntegratedComposer(integration, processIdentifier: processIdentifier,
                    bundleIdentifier: bundleIdentifier, resyncFocusedComposer: resyncFocusedComposer,
                    clickAttempted: &nextClickAttempted, resynced: &didResync, canContinue: canContinue)
                if result == .aborted {
                    finish(.aborted)
                } else if result != .unavailable {
                    let outcome = result == .preserved ? (didResync ? "resynced" : "preserved") : "focused"
                    AppLogger.shared.write("APP INTEGRATION \(outcome) bundle=\(bundleIdentifier)")
                    finish(result)
                } else if number < 2, canContinue() {
                    attempt(number + 1, clickAttempted: nextClickAttempted)
                } else {
                    finish(.unavailable)
                }
            }
        }
        attempt(0, clickAttempted: false)
        return ScheduledOperation { _ = gate.begin() }
    }

    private static func focusIntegratedComposer(_ integration: ApplicationIntegration,
                                                processIdentifier: pid_t,
                                                bundleIdentifier: String,
                                                resyncFocusedComposer: Bool = false,
                                                clickAttempted: inout Bool,
                                                resynced: inout Bool,
                                                canContinue: @escaping () -> Bool) -> ApplicationFocusResult {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return .unavailable }
        let app = AXUIElementCreateApplication(processIdentifier)
        // Reading the application's standard role is the public AT handshake.
        // Electron's accessibilityRole getter enables native AX APIs on demand;
        // querying only its window can otherwise return the native shell tree.
        // https://github.com/electron/electron/blob/main/shell/browser/mac/electron_application.mm
        guard canContinue(), axString(app, attribute: kAXRoleAttribute) == "AXApplication",
              canContinue() else { return .unavailable }
        var preservedElement: AXUIElement?
        var preservedCandidate: AccessibilityTextCandidate?
        func preserveInput(excluding target: AXUIElement? = nil) -> Bool {
            preservedElement = nil
            preservedCandidate = nil
            guard canContinue(), let input = axElement(app, attribute: kAXFocusedUIElementAttribute),
                  mayPreserveFocusedElement(input, excluding: target, equal: { CFEqual($0, $1) }) else { return false }
            var owner: pid_t = 0
            guard AXUIElementGetPid(input, &owner) == .success, owner == processIdentifier,
                  ["AXTextArea", "AXTextField", "AXComboBox"].contains(axString(input, attribute: kAXRoleAttribute)) else { return false }
            let keys = [kAXRoleAttribute, kAXSubroleAttribute, kAXEnabledAttribute, "AXEditable", "AXProtectedContent",
                        kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute]
            let attributes = AccessibilityMessaging.attributes(input, keys: keys)
            let destination = integratedPreservationSnapshot(bundleIdentifier: bundleIdentifier,
                secureInputEnabled: SecureInputMonitor.isEnabled(), read: { attributes[$0] }, valueIsSettable: {
                    var settable = DarwinBoolean(false)
                    return AXUIElementIsAttributeSettable(input, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
                })
            guard shouldPreserveIntegratedInput(destination, integration: integration), canContinue(),
                  let current = axElement(app, attribute: kAXFocusedUIElementAttribute), CFEqual(input, current) else { return false }
            preservedElement = input
            preservedCandidate = AccessibilityTextCandidate(
                role: destination.role,
                subrole: destination.subrole,
                protectedContent: destination.protectedContent,
                identifier: attributes[kAXIdentifierAttribute] as? String ?? "",
                title: attributes[kAXTitleAttribute] as? String ?? "",
                description: attributes[kAXDescriptionAttribute] as? String ?? "",
                help: attributes[kAXHelpAttribute] as? String ?? "",
                placeholder: attributes[kAXPlaceholderValueAttribute] as? String ?? "",
                context: "",
                frame: nil,
                enabled: destination.enabled,
                focused: true,
                selectedContext: false,
                hasWorkBuddyComposerControls: false
            )
            return true
        }
        let preserveCurrentFocus = { preserveInput() }
        if preserveCurrentFocus() {
            if resyncFocusedComposer,
               !clickAttempted,
               let input = preservedElement,
               let baseCandidate = preservedCandidate,
               let window = axElement(app, attribute: kAXFocusedWindowAttribute),
               axString(window, attribute: kAXSubroleAttribute) != "AXDialog",
               axString(window, attribute: kAXSubroleAttribute) != "AXSystemDialog",
               axBool(window, attribute: "AXModal") != true,
               axElements(window, attribute: "AXSheets").isEmpty {
                let candidate = AccessibilityTextCandidate(
                    role: baseCandidate.role,
                    subrole: baseCandidate.subrole,
                    protectedContent: baseCandidate.protectedContent,
                    identifier: baseCandidate.identifier,
                    title: baseCandidate.title,
                    description: baseCandidate.description,
                    help: baseCandidate.help,
                    placeholder: baseCandidate.placeholder,
                    context: baseCandidate.context,
                    frame: axFrame(input),
                    enabled: baseCandidate.enabled,
                    focused: baseCandidate.focused,
                    selectedContext: baseCandidate.selectedContext,
                    hasWorkBuddyComposerControls: integration == .workBuddy && baseCandidate.role == "AXTextArea" &&
                        workBuddyComposerControlsSurround(input)
                )
                let windowFrame = axFrame(window)
                var postedClick = false
                let resyncOutcome = resyncFocusedIntegratedComposer(
                    candidate,
                    integration: integration,
                    windowFrame: windowFrame,
                    canContinue: canContinue,
                    preserveOtherFocus: { preserveInput(excluding: input) },
                    hitTest: { accessibilityHitTestMatchesTarget(input, processIdentifier: processIdentifier, point: $0) },
                    postClick: { point in
                        postedClick = true
                        return postAccessibilityFocusClick(point)
                    },
                    isFocused: {
                        accessibilityElementIsFocused(input, applicationElement: app, requiresApplicationFocusedElement: true)
                    },
                    readSelectedRange: { axSelectedTextRange(input) },
                    isSelectedRangeSettable: { axSelectedTextRangeIsSettable(input) },
                    writeSelectedRange: { axWriteSelectedTextRange($0, to: input) }
                )
                if postedClick {
                    clickAttempted = true
                }
                switch resyncOutcome {
                case .resynced:
                    resynced = true
                case .skipped:
                    break
                case .failed:
                    return .aborted
                }
            }
            return .preserved
        }
        guard canContinue(),
              !VoiceInputDestinationSnapshot.system().isSensitiveDestination,
              let window = axElement(app, attribute: kAXFocusedWindowAttribute),
              axString(window, attribute: kAXSubroleAttribute) != "AXDialog",
              axString(window, attribute: kAXSubroleAttribute) != "AXSystemDialog",
              axBool(window, attribute: "AXModal") != true,
              axElements(window, attribute: "AXSheets").isEmpty else { return .unavailable }
        let frame = axFrame(window)
        let scanStarted = ProcessInfo.processInfo.systemUptime
        var scannedNodes = 0
        var scanTruncated = false
        let candidates = accessibilityTextCandidates(in: window, integration: integration,
            didScan: { scannedNodes = $0; scanTruncated = $1 })
        AppLogger.shared.write("APP INTEGRATION scan bundle=\(bundleIdentifier) candidates=\(candidates.count) " +
            "matches=\(candidates.filter { integratedComposerScore($0.snapshot, integration: integration, windowFrame: frame) != nil }.count) " +
            "nodes=\(scannedNodes) truncated=\(scanTruncated) " +
            "elapsed_ms=\(Int((ProcessInfo.processInfo.systemUptime - scanStarted) * 1_000))")
        let targetIsCurrent = {
            guard canContinue(), !VoiceInputDestinationSnapshot.system().isSensitiveDestination,
                  let current = axElement(app, attribute: kAXFocusedWindowAttribute),
                  CFEqual(window, current), axElements(window, attribute: "AXSheets").isEmpty else { return false }
            return true
        }
        let focusOutcome = focusIntegratedComposerCandidates(
            candidates,
            integration: integration,
            windowFrame: frame,
            canContinue: targetIsCurrent,
            preserveFocus: { preserveInput(excluding: $0) },
            isElementAlreadyFocused: { element in
                accessibilityElementIsFocused(
                    element,
                    applicationElement: app,
                    requiresApplicationFocusedElement: false
                )
            },
            focus: { element in
                if focusAccessibilityElement(element, applicationElement: app,
                    requiresApplicationFocusedElement: true, allowPress: integration == .antigravity,
                    canWriteFocus: { targetIsCurrent() && !preserveInput(excluding: element) }) {
                    return true
                }
                // Electron and Chromium renderers update AXFocusedUIElement asynchronously a few ms after AXFocused writes.
                for _ in 0..<4 {
                    guard targetIsCurrent(), !preserveInput(excluding: element) else { return false }
                    usleep(5_000)
                    guard targetIsCurrent(), !preserveInput(excluding: element) else { return false }
                    if accessibilityElementIsFocused(element, applicationElement: app,
                                                     requiresApplicationFocusedElement: true) {
                        return true
                    }
                }
                return false
            },
            click: { element, snapshot in
                if accessibilityElementIsFocused(element, applicationElement: app,
                                                 requiresApplicationFocusedElement: true) {
                    return true
                }
                guard !clickAttempted else { return false }
                clickAttempted = true
                return clickIntegratedComposer(snapshot, integration: integration, windowFrame: frame,
                    canContinue: targetIsCurrent,
                    preserveFocus: { preserveInput(excluding: element) },
                    hitTest: { accessibilityHitTestMatchesTarget(element, processIdentifier: processIdentifier, point: $0) },
                    isFocused: { accessibilityElementIsFocused(element, applicationElement: app,
                        requiresApplicationFocusedElement: true) })
            }
        )
        guard focusOutcome.resolved, canContinue() else {
            // 微信自绘界面拿不到 AX 候选，回退到窗口坐标点击。
            if integration == .weChat,
               !clickAttempted,
               candidates.allSatisfy({ integratedComposerScore($0.snapshot, integration: integration, windowFrame: frame) == nil }),
               targetIsCurrent(),
               !preserveInput() {
                clickAttempted = true
                if focusWeChatComposer(
                    processIdentifier: processIdentifier,
                    preferredWindowFrame: frame,
                    canContinue: targetIsCurrent
                ) {
                    AppLogger.shared.write("APP INTEGRATION wechat fallback=window_click result=focused")
                    return .focused
                }
            }
            return .unavailable
        }
        if let preservedElement {
            guard let current = axElement(app, attribute: kAXFocusedUIElementAttribute),
                  CFEqual(current, preservedElement) else { return .unavailable }
            return .preserved
        }
        // Electron hosts (e.g. WorkBuddy) drop their freshly established keyboard focus
        // when a synthetic navigation key (Command+Down) is injected right after the composer
        // is focused, so the input method falls back to the clipboard. The composer is already
        // focused here; skip the caret move for those integrations.
        if let newlyFocusedElement = focusOutcome.newlyFocusedElement, integration != .workBuddy {
            _ = moveAccessibilityCaretToEnd(
                of: newlyFocusedElement,
                canContinue: {
                    targetIsCurrent() &&
                        !preserveInput(excluding: newlyFocusedElement) &&
                        accessibilityElementIsFocused(
                            newlyFocusedElement,
                            applicationElement: app,
                            requiresApplicationFocusedElement: true
                        )
                }
            )
        }
        return .focused
    }

    static func focusElementPreservingExistingCaret(
        isAlreadyFocused: () -> Bool,
        focusElement: () -> Bool,
        moveCaretToEnd: () -> Void
    ) -> Bool {
        let wasAlreadyFocused = isAlreadyFocused()
        guard focusElement() else { return false }
        if !wasAlreadyFocused {
            moveCaretToEnd()
        }
        return true
    }

    static func focusIntegratedComposerCandidates<Element>(
        _ candidates: [(element: Element, snapshot: AccessibilityTextCandidate)],
        integration: ApplicationIntegration,
        windowFrame: CGRect?,
        canContinue: () -> Bool,
        preserveFocus: (Element?) -> Bool,
        isElementAlreadyFocused: (Element) -> Bool,
        focus: (Element) -> Bool,
        click: (Element, AccessibilityTextCandidate) -> Bool
    ) -> (resolved: Bool, newlyFocusedElement: Element?) {
        var newlyFocusedElement: Element?
        var alreadyFocusedBeforeAttempt: Bool?
        let resolved = focusIntegratedCandidates(
            candidates,
            integration: integration,
            windowFrame: windowFrame,
            canContinue: canContinue,
            preserveFocus: preserveFocus,
            focus: { element in
                let wasAlreadyFocused = isElementAlreadyFocused(element)
                alreadyFocusedBeforeAttempt = wasAlreadyFocused
                guard focus(element) else { return false }
                newlyFocusedElement = wasAlreadyFocused ? nil : element
                return true
            },
            click: { element, snapshot in
                let wasAlreadyFocused = alreadyFocusedBeforeAttempt ?? isElementAlreadyFocused(element)
                guard click(element, snapshot) else { return false }
                newlyFocusedElement = wasAlreadyFocused ? nil : element
                return true
            }
        )
        return (resolved, newlyFocusedElement)
    }

    static func focusIntegratedComposerCandidates<Element>(
        _ candidates: [(element: Element, snapshot: AccessibilityTextCandidate)],
        integration: ApplicationIntegration,
        windowFrame: CGRect?,
        canContinue: () -> Bool,
        preserveFocus: @escaping () -> Bool,
        isElementAlreadyFocused: @escaping (Element) -> Bool,
        focus: (Element) -> Bool,
        click: (Element, AccessibilityTextCandidate) -> Bool
    ) -> (resolved: Bool, newlyFocusedElement: Element?) {
        var didAttemptFocus = false
        return focusIntegratedComposerCandidates(
            candidates,
            integration: integration,
            windowFrame: windowFrame,
            canContinue: canContinue,
            preserveFocus: { target in
                if let target, didAttemptFocus, isElementAlreadyFocused(target) {
                    return false
                }
                return preserveFocus()
            },
            isElementAlreadyFocused: isElementAlreadyFocused,
            focus: { element in
                didAttemptFocus = !isElementAlreadyFocused(element)
                return focus(element)
            },
            click: click
        )
    }

    /// The same candidate-to-action pipeline runs against native AX elements and
    /// injected test elements. Its only actions are focus and a verified click.
    static func focusIntegratedCandidates<Element>(_ candidates: [(element: Element, snapshot: AccessibilityTextCandidate)],
                                                   integration: ApplicationIntegration, windowFrame: CGRect?,
                                                   canContinue: () -> Bool, preserveFocus: (Element?) -> Bool,
                                                   focus: (Element) -> Bool,
                                                   click: (Element, AccessibilityTextCandidate) -> Bool) -> Bool {
        guard canContinue() else { return false }
        if preserveFocus(nil) { return true }
        let ranked = candidates.indices.compactMap { index -> (Int, Int)? in
            integratedComposerScore(candidates[index].snapshot, integration: integration,
                                    windowFrame: windowFrame).map { (index, $0) }
        }.sorted { $0.1 > $1.1 }
        guard let best = ranked.first, ranked.count == 1 || best.1 > ranked[1].1, canContinue() else { return false }
        let candidate = candidates[best.0]
        if preserveFocus(nil) { return true }
        if focus(candidate.element) { return true }
        guard canContinue() else { return false }
        if preserveFocus(candidate.element) { return true }
        guard canContinue(),
              integratedComposerClickPoint(candidate.snapshot, integration: integration, windowFrame: windowFrame) != nil
        else { return false }
        return click(candidate.element, candidate.snapshot)
    }

    static func focusIntegratedCandidates<Element>(_ candidates: [(element: Element, snapshot: AccessibilityTextCandidate)],
                                                   integration: ApplicationIntegration, windowFrame: CGRect?,
                                                   canContinue: () -> Bool, preserveFocus: @escaping () -> Bool = { false },
                                                   focus: (Element) -> Bool,
                                                   click: (Element, AccessibilityTextCandidate) -> Bool) -> Bool {
        focusIntegratedCandidates(candidates, integration: integration, windowFrame: windowFrame,
            canContinue: canContinue, preserveFocus: { _ in preserveFocus() }, focus: focus, click: click)
    }

    static func integratedComposerClickPoint(_ candidate: AccessibilityTextCandidate,
                                             integration: ApplicationIntegration,
                                             windowFrame: CGRect?) -> CGPoint? {
        guard isVerifiedIntegratedComposer(candidate, integration: integration),
              integratedComposerScore(candidate, integration: integration, windowFrame: windowFrame) != nil,
              let frame = candidate.frame, let windowFrame else { return nil }
        let point = CGPoint(x: frame.minX + min(24, frame.width / 2),
                            y: frame.minY + min(16, frame.height / 2))
        guard point.x.isFinite, point.y.isFinite, windowFrame.contains(point) else { return nil }
        return point
    }

    static func clickIntegratedComposer(_ candidate: AccessibilityTextCandidate,
                                        integration: ApplicationIntegration,
                                        windowFrame: CGRect?,
                                        canContinue: () -> Bool,
                                        preserveFocus: () -> Bool = { false },
                                        hitTest: (CGPoint) -> Bool,
                                        postClick: (CGPoint) -> Bool = postAccessibilityFocusClick,
                                        isFocused: () -> Bool,
                                        pause: () -> Void = { usleep(50_000) }) -> Bool {
        guard canContinue() else { return false }
        if preserveFocus() { return true }
        guard let point = integratedComposerClickPoint(candidate, integration: integration, windowFrame: windowFrame),
              hitTest(point), canContinue() else { return false }
        if preserveFocus() { return true }
        guard postClick(point) else { return false }
        // The click is delivered asynchronously. Verify the actual focused input
        // before reporting completion or allowing the voice trigger through.
        for _ in 0..<5 {
            guard canContinue() else { return false }
            if isFocused() { return true }
            pause()
        }
        return canContinue() && isFocused()
    }

    enum FocusedComposerResyncResult: Equatable {
        case skipped
        case resynced
        case failed
    }

    static func resyncFocusedIntegratedComposer(
        _ candidate: AccessibilityTextCandidate,
        integration: ApplicationIntegration,
        windowFrame: CGRect?,
        canContinue: () -> Bool,
        preserveOtherFocus: () -> Bool = { false },
        hitTest: (CGPoint) -> Bool,
        postClick: (CGPoint) -> Bool = postAccessibilityFocusClick,
        isFocused: () -> Bool,
        readSelectedRange: () -> CFRange? = { nil },
        isSelectedRangeSettable: () -> Bool = { false },
        writeSelectedRange: (CFRange) -> Bool = { _ in false },
        pause: () -> Void = { usleep(40_000) }
    ) -> FocusedComposerResyncResult {
        guard canContinue(), !preserveOtherFocus() else { return .skipped }
        guard let point = integratedComposerClickPoint(candidate, integration: integration, windowFrame: windowFrame),
              hitTest(point), canContinue(), !preserveOtherFocus()
        else { return .skipped }
        guard let savedRange = readSelectedRange(), isSelectedRangeSettable(),
              canContinue(), !preserveOtherFocus()
        else { return .skipped }
        guard postClick(point) else { return .skipped }
        pause()
        guard canContinue(), !preserveOtherFocus(), isFocused() else { return .failed }
        let currentRange = readSelectedRange()
        if let currentRange, currentRange.location == savedRange.location, currentRange.length == savedRange.length {
            return .resynced
        }
        guard canContinue(), !preserveOtherFocus(), isFocused(), isSelectedRangeSettable(),
              writeSelectedRange(savedRange)
        else { return .failed }
        guard canContinue(), !preserveOtherFocus(), isFocused(),
              let updated = readSelectedRange(),
              updated.location == savedRange.location, updated.length == savedRange.length
        else { return .failed }
        return .resynced
    }

    static func postAccessibilityFocusClick(_ point: CGPoint) -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                                 mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                               mouseCursorPosition: point, mouseButton: .left) else { return false }
        let previousLocation = CGEvent(source: nil)?.location
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            event.post(tap: .cghidEventTap)
        }
        if let previousLocation,
           let restore = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                 mouseCursorPosition: previousLocation, mouseButton: .left) {
            restore.flags = []
            restore.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
            restore.post(tap: .cghidEventTap)
        }
        return true
    }

    static func accessibilityHitTestMatchesTarget(_ target: AXUIElement,
                                                  processIdentifier: pid_t, point: CGPoint) -> Bool {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return false }
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return false }
        var hitPID: pid_t = 0
        guard AXUIElementGetPid(hit, &hitPID) == .success, hitPID == processIdentifier else { return false }
        return accessibilityAncestorChainContains(hit: hit, target: target, equal: CFEqual,
            parent: { axElement($0, attribute: kAXParentAttribute) })
    }

    struct OnScreenWindowSummary: Equatable {
        let ownerPID: pid_t
        let layer: Int
        let alpha: Double
        let bounds: CGRect
    }

    /// Walks front-to-back on-screen windows (matching `CGWindowListCopyWindowInfo`'s
    /// documented front-to-back z-order) so `first(where:)` selects the topmost visible
    /// window at `point` and confirms it belongs to `processIdentifier` at `layer == 0`.
    static func topmostWindowMatchesProcess(
        _ windows: [OnScreenWindowSummary],
        processIdentifier: pid_t,
        point: CGPoint
    ) -> Bool {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return false }
        guard let topmost = windows.first(where: { window in
            window.alpha > 0 &&
                window.layer >= 0 &&
                window.bounds.width > 0 &&
                window.bounds.height > 0 &&
                window.bounds.contains(point)
        }) else { return false }
        return topmost.ownerPID == processIdentifier && topmost.layer == 0
    }

    static func onScreenWindowSummaries() -> [OnScreenWindowSummary] {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return [] }
        return rawList.compactMap { entry in
            guard let pidNumber = entry[kCGWindowOwnerPID as String] as? NSNumber,
                  let layerNumber = entry[kCGWindowLayer as String] as? NSNumber,
                  let boundsDict = entry[kCGWindowBounds as String] as? [String: Any]
            else { return nil }
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            var bounds = CGRect.zero
            guard CGRectMakeWithDictionaryRepresentation(boundsDict as CFDictionary, &bounds) else { return nil }
            return OnScreenWindowSummary(
                ownerPID: pidNumber.int32Value,
                layer: layerNumber.intValue,
                alpha: alpha,
                bounds: bounds
            )
        }
    }

    /// Uses AX hit-testing first and falls back to CoreGraphics window z-order
    /// whenever AX hit-testing fails or does not resolve a PID (`error != .success || pid == nil`).
    /// An explicit AX hit resolving another process's PID always fails closed.
    static func processHitTestMatches(
        processIdentifier: pid_t,
        axHitTest: () -> (error: AXError, pid: pid_t?),
        windowListFallback: () -> Bool
    ) -> Bool {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return false }
        let axResult = axHitTest()
        if axResult.error == .success, let hitPID = axResult.pid {
            return hitPID == processIdentifier
        }
        return windowListFallback()
    }

    static func accessibilityHitTestMatchesProcess(_ processIdentifier: pid_t, point: CGPoint) -> Bool {
        processHitTestMatches(
            processIdentifier: processIdentifier,
            axHitTest: {
                var hit: AXUIElement?
                let error = AXUIElementCopyElementAtPosition(
                    AXUIElementCreateSystemWide(),
                    Float(point.x),
                    Float(point.y),
                    &hit
                )
                guard error == .success, let hit else { return (error, nil) }
                var hitPID: pid_t = 0
                let pidError = AXUIElementGetPid(hit, &hitPID)
                return pidError == .success ? (.success, hitPID) : (pidError, nil)
            },
            windowListFallback: {
                topmostWindowMatchesProcess(
                    onScreenWindowSummaries(),
                    processIdentifier: processIdentifier,
                    point: point
                )
            }
        )
    }

    /// Hit testing must start at the system-wide element so overlapping windows
    /// from any application are considered. Only the target or a descendant is safe.
    static func accessibilityAncestorChainContains<Element>(hit: Element?, target: Element,
                                                           equal: (Element, Element) -> Bool,
                                                           parent: (Element) -> Element?) -> Bool {
        var current = hit
        var visited: [Element] = []
        for _ in 0..<32 {
            guard let element = current, !visited.contains(where: { equal($0, element) }) else { return false }
            if equal(element, target) { return true }
            visited.append(element)
            current = parent(element)
        }
        return false
    }

    static func integratedPreservationSnapshot(bundleIdentifier: String?, secureInputEnabled: Bool = false, read: (String) -> Any?,
                                               valueIsSettable: () -> Bool) -> VoiceInputDestinationSnapshot {
        let role = read(kAXRoleAttribute) as? String ?? ""
        let inputRole = ["AXTextArea", "AXTextField", "AXComboBox"].contains(role)
        let editable = inputRole && ((read("AXEditable") as? Bool) ?? valueIsSettable())
        let semantic = [kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute]
            .compactMap { read($0) as? String }.joined(separator: " ")
        return .init(bundleIdentifier: bundleIdentifier, role: role,
            subrole: read(kAXSubroleAttribute) as? String ?? "", enabled: read(kAXEnabledAttribute) as? Bool ?? true,
            editable: editable, protectedContent: read("AXProtectedContent") as? Bool ?? false,
            semanticText: semantic, secureInputEnabled: secureInputEnabled)
    }

    static func mayPreserveFocusedElement<Element>(_ input: Element, excluding target: Element?,
                                                    equal: (Element, Element) -> Bool) -> Bool {
        target.map { !equal(input, $0) } ?? true
    }

    static func shouldPreserveIntegratedInput(_ destination: VoiceInputDestinationSnapshot,
                                              integration: ApplicationIntegration) -> Bool {
        ApplicationIntegration.matching(destination.bundleIdentifier) == integration &&
            destination.enabled && destination.editable && !destination.isSensitiveDestination &&
            ["AXTextArea", "AXTextField", "AXComboBox"].contains(destination.role)
    }

    /// Labels observed in the applications' user-visible accessibility trees.
    /// Only these explicit composers may use the hit-tested click fallback.
    /// The evidence itself is declared in each app's `ComposerFocusProfile`.
    static func isVerifiedIntegratedComposer(_ candidate: AccessibilityTextCandidate,
                                            integration: ApplicationIntegration) -> Bool {
        let profile = AppIntegrationCatalog.definition(for: integration).focus
        let rawLabels = [candidate.title, candidate.description, candidate.help, candidate.placeholder]
            .map { $0.lowercased() }
        if !profile.verifiedExactRawLabels.isEmpty,
           rawLabels.contains(where: profile.verifiedExactRawLabels.contains) { return true }
        if !profile.verifiedExactIdentifiers.isEmpty,
           profile.verifiedExactIdentifiers.contains(candidate.identifier.lowercased()) { return true }
        let labels = [candidate.title, candidate.description, candidate.help, candidate.placeholder]
            .map(normalizedComposerLabel)
        if !profile.verifiedNormalizedLabels.isEmpty,
           labels.contains(where: profile.verifiedNormalizedLabels.contains) { return true }
        guard candidate.role == "AXTextArea" else { return false }
        if !profile.verifiedTextAreaLabels.isEmpty,
           labels.contains(where: profile.verifiedTextAreaLabels.contains) { return true }
        if profile.verifiedTextAreaLabelPrefixes.contains(where: { prefix in
            labels.contains { $0.hasPrefix(prefix) }
        }) { return true }
        if case .workBuddyComposer = profile.verifiedControl, candidate.hasWorkBuddyComposerControls { return true }
        return false
    }

    static func integratedComposerScore(_ candidate: AccessibilityTextCandidate,
                                        integration: ApplicationIntegration,
                                        windowFrame: CGRect?) -> Int? {
        guard candidate.enabled, !candidate.protectedContent,
              candidate.subrole != "AXSecureTextField",
              candidate.role == "AXTextArea" || candidate.role == "AXTextField",
              let frame = candidate.frame, frame.width > 0, frame.height > 0,
              let windowFrame, windowFrame.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return nil }
        // Ancestor/window titles are not evidence that a field is a composer.
        let ownText = [candidate.identifier, candidate.title, candidate.description,
                       candidate.help, candidate.placeholder].joined(separator: " ").lowercased()
        guard !containsSensitiveAccessibilityTerms(ownText),
              !AppIntegrationCatalog.isExcludedComposerText(ownText),
              !["monaco", "code editor", "terminal content area"].contains(where: candidate.context.lowercased().contains)
        else { return nil }
        let profile = AppIntegrationCatalog.definition(for: integration).focus
        if let exact = profile.exactComposerIdentifier, candidate.identifier == exact { return 400 }
        if isVerifiedIntegratedComposer(candidate, integration: integration) { return 400 }
        if profile.verifiedOnly { return nil }
        if AppIntegrationCatalog.containsHint(
            AppIntegrationCatalog.commonComposerHints + profile.specificHints, in: ownText
        ) {
            return 200 + (candidate.role == "AXTextArea" ? 20 : 0)
        }
        return nil
    }

    static func evaluateAppSwitcherHUDVisibility<Child>(
        children: [Child],
        subroleResult: (Child) -> (error: AXError, value: String?)
    ) -> Bool? {
        var sawReadError = false
        for child in children {
            let result = subroleResult(child)
            switch result.error {
            case .success:
                if result.value == "AXProcessSwitcherList" {
                    return true
                }
            case .attributeUnsupported, .noValue:
                continue
            default:
                sawReadError = true
            }
        }
        return sawReadError ? nil : false
    }

    /// Returns whether the macOS App Switcher HUD (`AXProcessSwitcherList` inside Dock)
    /// is currently visible (`true`), definitively absent (`false`), or unreadable (`nil`,
    /// e.g. missing Accessibility permission or AX lookup failure).
    static func isAppSwitcherHUDVisible() -> Bool? {
        guard isAccessibilityTrusted,
              let dock = NSRunningApplication.runningApplications(
                  withBundleIdentifier: "com.apple.dock"
              ).first,
              !AXSelfTargetPolicy.isOwnProcess(dock.processIdentifier)
        else { return nil }
        let dockElement = AXUIElementCreateApplication(dock.processIdentifier)
        guard let children = axAttribute(
            dockElement,
            attribute: kAXChildrenAttribute
        ) as? [AXUIElement] else { return nil }
        AccessibilityMessaging.prepareQueries()
        return evaluateAppSwitcherHUDVisibility(children: children) { child in
            var value: CFTypeRef?
            let error = AXUIElementCopyAttributeValue(
                child,
                kAXSubroleAttribute as CFString,
                &value
            )
            return (error, value as? String)
        }
    }
}
