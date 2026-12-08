import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

extension KeyboardInjector {
    static func weChatComposerFocusPoint(windowFrame: CGRect) -> CGPoint? {
        guard let fallback = AppIntegrationCatalog.definition(for: .weChat).focus.coordinateFallback,
              windowFrame.width >= CGFloat(fallback.minimumWindowWidth),
              windowFrame.height >= CGFloat(fallback.minimumWindowHeight) else { return nil }
        // 输入区贴底：按比例定位在全屏时会点到消息列表。
        let bottomInset = min(windowFrame.height * (1 - CGFloat(fallback.verticalRatio)),
                              CGFloat(fallback.maximumBottomInset))
        return CGPoint(
            x: windowFrame.minX + windowFrame.width * CGFloat(fallback.horizontalRatio),
            y: windowFrame.maxY - bottomInset
        )
    }

    static func usesWeChatComposerFallback(bundleIdentifier: String?) -> Bool {
        bundleIdentifier == weChatBundleIdentifier
    }

    static func weChatComposerWindowFrame(
        _ windows: [(title: String, frame: CGRect)]
    ) -> CGRect? {
        let eligible = windows.filter { weChatComposerFocusPoint(windowFrame: $0.frame) != nil }
        // 主窗口标题优先；独立聊天窗口的标题是联系人名，也要能命中。
        let preferredTitles = AppIntegrationCatalog.definition(for: .weChat).focus.coordinateFallback?.preferredWindowTitles ?? []
        let titled = eligible.filter { preferredTitles.contains($0.title) }
        let pool = titled.isEmpty ? eligible : titled
        return pool.map(\.frame).max { $0.width * $0.height < $1.width * $1.height }
    }

    static func weChatComposerWindowFrame(
        focusedWindowFrame: CGRect?,
        windows: [(title: String, frame: CGRect)]
    ) -> CGRect? {
        if let focusedWindowFrame, weChatComposerFocusPoint(windowFrame: focusedWindowFrame) != nil {
            return focusedWindowFrame
        }
        return weChatComposerWindowFrame(windows)
    }

    private static let weChatUnreadableFocusedRoles: Set<String> = [
        "", "AXWindow", "AXApplication", "AXGroup", "AXUnknown",
    ]

    static func confirmWeChatComposerAfterClick(
        focusedElementRole: String?,
        isComposerFocused: Bool,
        canContinue: Bool
    ) -> Bool {
        guard canContinue else { return false }
        if isComposerFocused {
            return true
        }
        let normalizedRole = (focusedElementRole ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if weChatUnreadableFocusedRoles.contains(normalizedRole) {
            let roleToken = normalizedRole.isEmpty ? "none" : normalizedRole
            // 自绘界面读不到细粒度输入框焦点，窗口/容器级焦点点击后按已聚焦处理。
            AppLogger.shared.write("APP INTEGRATION wechat confirm=skipped_ax_unreadable focused_role=\(roleToken)")
            return true
        }
        return false
    }

    private static func isEligibleWeChatWindow(_ window: AXUIElement) -> Bool {
        axString(window, attribute: kAXSubroleAttribute) != "AXDialog" &&
            axString(window, attribute: kAXSubroleAttribute) != "AXSystemDialog" &&
            axBool(window, attribute: "AXModal") != true &&
            axElements(window, attribute: "AXSheets").isEmpty
    }

    static func focusWeChatComposer(
        processIdentifier: pid_t,
        preferredWindowFrame: CGRect? = nil,
        canContinue: @escaping () -> Bool = { true }
    ) -> Bool {
        guard !AXSelfTargetPolicy.isOwnProcess(processIdentifier) else { return false }
        let applicationElement = AXUIElementCreateApplication(processIdentifier)
        let effectiveCanContinue = {
            canContinue() &&
                applicationIsFrontmost(processIdentifier) &&
                isAccessibilityTrusted &&
                !SecureInputMonitor.isEnabled() &&
                !VoiceInputDestinationSnapshot.system().isSensitiveDestination
        }
        return focusWeChatComposerFlow(
            isAlreadyFocused: {
                isWeChatComposerFocused(applicationElement: applicationElement)
            },
            performWindowClick: {
                guard effectiveCanContinue() else {
                    AppLogger.shared.write("APP INTEGRATION wechat fallback=window_click result=skipped reason=cannot_continue")
                    return false
                }
                let focusedWindow = axElement(applicationElement, attribute: kAXFocusedWindowAttribute)
                if let focusedWindow, !isEligibleWeChatWindow(focusedWindow) {
                    AppLogger.shared.write("APP INTEGRATION wechat fallback=window_click result=skipped reason=ineligible_window")
                    return false
                }
                let focusedWindowFrame = preferredWindowFrame ?? focusedWindow.flatMap { axFrame($0) }
                let windows = applicationWindows(applicationElement).compactMap { window -> (title: String, frame: CGRect)? in
                    guard isEligibleWeChatWindow(window), let frame = axFrame(window) else { return nil }
                    return (title: axString(window, attribute: kAXTitleAttribute), frame: frame)
                }
                guard let frame = weChatComposerWindowFrame(focusedWindowFrame: focusedWindowFrame, windows: windows),
                      let point = weChatComposerFocusPoint(windowFrame: frame) else {
                    AppLogger.shared.write("APP INTEGRATION wechat fallback=window_click result=skipped reason=window_frame_unavailable")
                    return false
                }
                guard accessibilityHitTestMatchesProcess(processIdentifier, point: point) else {
                    AppLogger.shared.write("APP INTEGRATION wechat fallback=window_click result=skipped reason=hit_test_mismatch")
                    return false
                }
                guard effectiveCanContinue() else {
                    AppLogger.shared.write("APP INTEGRATION wechat fallback=window_click result=skipped reason=cannot_continue")
                    return false
                }
                guard postAccessibilityFocusClick(point) else {
                    AppLogger.shared.write("APP INTEGRATION wechat fallback=window_click result=skipped reason=click_failed")
                    return false
                }
                return true
            },
            pauseAfterClick: { usleep(30_000) },
            confirmFocused: {
                let focusedElement = axElement(applicationElement, attribute: kAXFocusedUIElementAttribute)
                let focusedRole = focusedElement.map { axString($0, attribute: kAXRoleAttribute) }
                let isComposerFocused = focusedElement != nil ? isWeChatComposerFocused(applicationElement: applicationElement) : false
                let confirmed = confirmWeChatComposerAfterClick(
                    focusedElementRole: focusedRole,
                    isComposerFocused: isComposerFocused,
                    canContinue: effectiveCanContinue()
                )
                if !confirmed {
                    let roleToken = focusedRole.flatMap { $0.isEmpty ? nil : $0 } ?? "none"
                    AppLogger.shared.write(
                        "APP INTEGRATION wechat fallback=window_click result=skipped reason=confirm_failed focused_role=\(roleToken)"
                    )
                }
                return confirmed
            },
            moveCaretToEnd: {
                if let focusedElement = axElement(applicationElement, attribute: kAXFocusedUIElementAttribute) {
                    _ = moveAccessibilityCaretToEnd(
                        of: focusedElement,
                        canContinue: {
                            effectiveCanContinue() &&
                                isWeChatComposerFocused(applicationElement: applicationElement)
                        }
                    )
                }
            }
        )
    }

    static func focusWeChatComposerFlow(
        isAlreadyFocused: () -> Bool,
        performWindowClick: () -> Bool,
        pauseAfterClick: () -> Void = { usleep(30_000) },
        confirmFocused: () -> Bool,
        moveCaretToEnd: () -> Void
    ) -> Bool {
        if isAlreadyFocused() {
            return true
        }
        guard performWindowClick() else { return false }
        pauseAfterClick()
        guard confirmFocused() else { return false }
        moveCaretToEnd()
        return true
    }

    static func isWeChatComposerFocused(applicationElement: AXUIElement) -> Bool {
        guard let focusedElement = axElement(applicationElement, attribute: kAXFocusedUIElementAttribute) else {
            return false
        }
        let attributes = AccessibilityMessaging.attributes(
            focusedElement,
            keys: [
                kAXRoleAttribute,
                kAXSubroleAttribute,
                kAXIdentifierAttribute,
                kAXTitleAttribute,
                kAXDescriptionAttribute,
                kAXHelpAttribute,
                kAXPlaceholderValueAttribute,
                kAXFocusedAttribute
            ]
        )
        let semanticText = [
            attributes[kAXIdentifierAttribute] as? String,
            attributes[kAXTitleAttribute] as? String,
            attributes[kAXDescriptionAttribute] as? String,
            attributes[kAXHelpAttribute] as? String,
            attributes[kAXPlaceholderValueAttribute] as? String
        ]
        .compactMap { $0 }
        .joined(separator: " ")
        return isWeChatComposerElementFocused(
            role: attributes[kAXRoleAttribute] as? String,
            subrole: attributes[kAXSubroleAttribute] as? String,
            identifier: attributes[kAXIdentifierAttribute] as? String,
            semanticText: semanticText,
            isFocused: attributes[kAXFocusedAttribute] as? Bool
        )
    }

    static func isWeChatComposerElementFocused(
        role: String?,
        subrole: String?,
        identifier: String?,
        semanticText: String,
        isFocused: Bool?
    ) -> Bool {
        guard role == "AXTextArea" || role == "AXTextField" else {
            return false
        }
        if subrole == "AXSearchField" || subrole == kAXSecureTextFieldSubrole {
            return false
        }
        let composerIdentifier = AppIntegrationCatalog.definition(for: .weChat).focus.exactComposerIdentifier ?? ""
        let normalizedIdentifier = (identifier ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedIdentifier.isEmpty && normalizedIdentifier != composerIdentifier {
            return false
        }
        let normalizedSemantic = semanticText.lowercased()
        if containsSensitiveAccessibilityTerms(normalizedSemantic) ||
            ["search", "find", "filter", "搜索", "查找", "筛选"].contains(where: normalizedSemantic.contains) {
            return false
        }
        return isFocused ?? true
    }

    static func normalizedComposerLabel(_ value: String) -> String {
        AppIntegrationCatalog.normalizedLabel(value)
    }

    static func workBuddyComposerControlsMatch(_ labels: [String]) -> Bool {
        let labels = labels.map(normalizedComposerLabel)
        let send = ["发送", "send", "send message", "envoyer", "送信", "kirim", "send-message"]
        let stop = ["停止", "停止生成", "stop", "stop generating", "stop generation"]
        let more = ["更多操作", "more actions", "plus d'actions", "その他の操作", "その他のアクション", "tindakan lainnya", "aksi lainnya", "more-actions"]
        let voice = ["语音输入", "voice input", "saisie vocale", "音声入力", "input suara", "masukan suara", "voice-input"]
        // WorkBuddy replaces Send with Stop while a reply is being generated.
        // Both states still require the same local editor, More and Voice controls.
        return labels.contains(where: { send.contains($0) || stop.contains($0) }) && labels.contains(where: more.contains) &&
            labels.contains { label in voice.contains { label == $0 || label.hasPrefix($0 + " ") } }
    }

    /// Do not depend on WorkBuddy's placeholder being field metadata;
    /// it can be exposed only as editor content. Verify the same composer's surrounding controls instead;
    /// never read the text area's value or the conversation's static text.
    static func workBuddyComposerControlsSurround(_ input: AXUIElement) -> Bool {
        workBuddyComposerAncestorsMatch(input,
            parent: { axElement($0, attribute: kAXParentAttribute) },
            role: { axString($0, attribute: kAXRoleAttribute) },
            equal: { CFEqual($0, $1) },
            matches: { group in workBuddyComposerGroupMatches(group,
                role: { axString($0, attribute: kAXRoleAttribute) },
                children: { axElements($0, attribute: kAXChildrenAttribute) },
                controlLabels: { element in
                    [axString(element, attribute: kAXIdentifierAttribute),
                     axString(element, attribute: kAXTitleAttribute),
                     axString(element, attribute: kAXDescriptionAttribute),
                     axString(element, attribute: kAXHelpAttribute)]
                }) })
    }

    /// The editor is nested inside an inner layout group; its action bar is a
    /// sibling of that group. Stay within a small chain of layout ancestors.
    static func workBuddyComposerAncestorsMatch<Element>(_ input: Element,
        parent: (Element) -> Element?, role: (Element) -> String,
        equal: (Element, Element) -> Bool, matches: (Element) -> Bool) -> Bool {
        var current = input
        var visited = [input]
        var budget = AccessibilityTraversalBudget(maximumNodes: 3, maximumDuration: 0.15)
        while budget.admitNode(), let ancestor = parent(current) {
            guard role(ancestor) == "AXGroup", !visited.contains(where: { equal($0, ancestor) }) else { return false }
            if matches(ancestor) { return true }
            visited.append(ancestor)
            current = ancestor
        }
        return false
    }

    static func workBuddyComposerGroupMatches<Element>(_ root: Element,
        role: (Element) -> String, children: (Element) -> [Element],
        controlLabels: (Element) -> [String]) -> Bool {
        var pending: [(Element, Int)] = [(root, 0)]
        var labels: [String] = []
        var budget = AccessibilityTraversalBudget(maximumNodes: 96, maximumDuration: 0.15)
        var editors = 0
        while let (element, depth) = pending.popLast() {
            guard budget.admitNode() else { return false }
            let currentRole = role(element)
            if currentRole == "AXTextArea" { editors += 1 }
            if currentRole == "AXButton" || currentRole == "AXPopUpButton" {
                labels += controlLabels(element)
            }
            // Only descend through layout groups, not message/editor content.
            if depth == 0 || ["AXGroup", "AXToolbar"].contains(currentRole) {
                let nested = children(element)
                guard depth < 5 || nested.isEmpty else { return false }
                pending += nested.map { ($0, depth + 1) }
            }
        }
        return editors == 1 && workBuddyComposerControlsMatch(labels)
    }
}
