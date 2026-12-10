import AppKit
import CoreGraphics
import Foundation
import IOKit.hidsystem
import Testing
@testable import RemoteBuddy

@Suite("Direction keys direct passthrough") @MainActor
struct DirectionKeysPassthroughTests {
    @Test func directionalAndOKDirectPassthroughIdentificationAndKeyCodes() {
        #expect(RemoteButton.up.isDirectional)
        #expect(RemoteButton.down.isDirectional)
        #expect(RemoteButton.left.isDirectional)
        #expect(RemoteButton.right.isDirectional)
        #expect(!RemoteButton.ok.isDirectional)
        #expect(!RemoteButton.power.isDirectional)
        #expect(!RemoteButton.back.isDirectional)

        for button in [RemoteButton.up, .down, .left, .right, .ok] {
            #expect(button.supportsDirectPassthrough)
        }
        for button in [RemoteButton.power, .back, .volumeUp, .home, .menu, .tv] {
            #expect(!button.supportsDirectPassthrough)
        }

        #expect(RemoteButton.up.directionKeyCode == 126)
        #expect(RemoteButton.down.directionKeyCode == 125)
        #expect(RemoteButton.left.directionKeyCode == 123)
        #expect(RemoteButton.right.directionKeyCode == 124)
        #expect(RemoteButton.ok.directionKeyCode == nil)

        #expect(RemoteButton.up.directPassthroughKeyCode == 126)
        #expect(RemoteButton.down.directPassthroughKeyCode == 125)
        #expect(RemoteButton.left.directPassthroughKeyCode == 123)
        #expect(RemoteButton.right.directPassthroughKeyCode == 124)
        #expect(RemoteButton.ok.directPassthroughKeyCode == 49)
        #expect(RemoteButton.back.directPassthroughKeyCode == nil)
        #expect(RemoteButton.power.directPassthroughKeyCode == nil)
    }

    @Test func pickerActionsRestrictsDirectPassthroughToDirectionAndOKSingleClick() {
        // Supported buttons (direction keys + OK) on singleClick: MUST include directPassthrough
        for button in RemoteButton.directPassthroughButtons {
            let actions = ButtonAction.pickerActions(
                installedBundleIdentifiers: [],
                current: .disabled,
                button: button,
                trigger: .singleClick
            )
            #expect(actions.contains(.directPassthrough))

            // On doubleClick or longPress: MUST NOT include directPassthrough
            let doubleClickActions = ButtonAction.pickerActions(
                installedBundleIdentifiers: [],
                current: .disabled,
                button: button,
                trigger: .doubleClick
            )
            #expect(!doubleClickActions.contains(.directPassthrough))

            let longPressActions = ButtonAction.pickerActions(
                installedBundleIdentifiers: [],
                current: .disabled,
                button: button,
                trigger: .longPress
            )
            #expect(!longPressActions.contains(.directPassthrough))
        }

        // Other buttons on singleClick: MUST NOT include directPassthrough
        let unsupportedButtons: [RemoteButton] = [.back, .power, .volumeUp, .volumeDown, .home, .menu, .tv]
        for button in unsupportedButtons {
            let actions = ButtonAction.pickerActions(
                installedBundleIdentifiers: [],
                current: .disabled,
                button: button,
                trigger: .singleClick
            )
            #expect(!actions.contains(.directPassthrough))
        }
    }

    @Test func directPassthroughCategoryAndFilterVisibility() {
        #expect(ButtonAction.directPassthrough.category == .directPassthrough)
        #expect(ButtonActionCategory.directPassthrough.id == "directPassthrough")

        // For direction buttons and OK on singleClick: directPassthrough is the first category filter
        for button in RemoteButton.directPassthroughButtons {
            let filters = MappingActionFilter.visibleCases(for: button, trigger: .singleClick)
            #expect(filters.first == .directPassthrough)
            #expect(filters.contains(.directPassthrough))

            // On doubleClick / longPress: directPassthrough filter MUST NOT be visible
            #expect(!MappingActionFilter.visibleCases(for: button, trigger: .doubleClick).contains(.directPassthrough))
            #expect(!MappingActionFilter.visibleCases(for: button, trigger: .longPress).contains(.directPassthrough))
        }

        // For unsupported buttons: directPassthrough filter MUST NOT be visible
        for button in [RemoteButton.back, .power, .volumeUp, .home, .menu, .tv] {
            #expect(!MappingActionFilter.visibleCases(for: button, trigger: .singleClick).contains(.directPassthrough))
        }
    }

    @Test func configuredActionDisablesSecondaryTriggersWhenDirectPassthroughIsActive() throws {
        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)

            // Configure .right and .ok to directPassthrough on singleClick
            for button in [RemoteButton.right, .ok] {
                settings.setAction(.directPassthrough, for: button, trigger: .singleClick)
                // Even if doubleClick and longPress had values, configuredAction returns .disabled
                settings.setAction(.escape, for: button, trigger: .doubleClick)
                settings.setAction(.repeatSingleClick, for: button, trigger: .longPress)

                #expect(settings.configuredAction(for: button, trigger: .singleClick).action == .directPassthrough)
                #expect(settings.configuredAction(for: button, trigger: .doubleClick).action == .disabled)
                #expect(settings.configuredAction(for: button, trigger: .longPress).action == .disabled)
            }

            // If configured on an unsupported button, configuredAction treats it as disabled
            settings.setAction(.directPassthrough, for: .back, trigger: .singleClick)
            #expect(settings.configuredAction(for: .back, trigger: .singleClick).action == .disabled)
        }
    }

    @Test(arguments: [false, true])
    func okDirectPassthroughMapsToSpaceKeyDownWithAutorepeatAndSingleKeyUp(isSeized: Bool) throws {
        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.setAction(.directPassthrough, for: .ok, trigger: .singleClick)

            let clock = ControlledTestScheduler()
            var events: [(code: CGKeyCode, down: Bool, isAutorepeat: Bool)] = []
            var actionPerformerCalled = false

            let monitor = HIDRemoteMonitor(
                settings: settings,
                profileID: profile,
                scheduler: clock,
                runtimePermissions: { true },
                nativeSuppressionAvailable: { true },
                actionPerformer: { _, _, _ in
                    actionPerformerCalled = true
                    return true
                },
                frontmostBundleIdentifier: { "test.browser" },
                diagnosticLogger: { _ in },
                directPassthroughKeyStatePoster: { code, down, _, isAutorepeat in
                    events.append((code, down, isAutorepeat))
                    return true
                },
                directPassthroughRepeatTiming: {
                    DirectPassthroughRepeatTiming(initialDelayMilliseconds: 500, repeatIntervalMilliseconds: 100)
                },
                appSwitcherHardwareFlags: { [] }
            )
            monitor.connectSimulatedDevice(fingerprint: "sim-ok-space", profileID: profile, isSeized: isSeized)

            let usage = RemoteButton.ok.hidUsage
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
            #expect(events.count == 1)
            #expect(events[0].code == 49 && events[0].down && !events[0].isAutorepeat)
            #expect(!actionPerformerCalled)

            // Before initial repeat delay: still just the initial KeyDown
            clock.advance(to: 499)
            #expect(events.count == 1)

            // Past initial delay (500ms) + two intervals (600ms, 700ms): repeated KeyDown with autorepeat=true, zero KeyUps
            clock.advance(to: 750)
            #expect(events.count == 4)
            #expect(events.allSatisfy { $0.code == 49 && $0.down })
            #expect(events.dropFirst().allSatisfy { $0.isAutorepeat })
            #expect(!actionPerformerCalled)

            monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
            #expect(events.count == 5)
            #expect(events.last?.code == 49 && events.last?.down == false && events.last?.isAutorepeat == false)

            // Advance further after release: repeat must stay stopped
            clock.advance(to: 1200)
            #expect(events.count == 5)

            monitor.disconnectSimulatedDevice()
        }
    }

    @Test func directPassthroughLabelsAndHelpSpecifyTargetKeyAndKeyCode() {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))

        store.select(.simplifiedChinese)
        #expect(RemoteButton.up.directPassthroughBadgeLabel(using: store) == "↑ · key code 126")
        #expect(RemoteButton.down.directPassthroughBadgeLabel(using: store) == "↓ · key code 125")
        #expect(RemoteButton.left.directPassthroughBadgeLabel(using: store) == "← · key code 123")
        #expect(RemoteButton.right.directPassthroughBadgeLabel(using: store) == "→ · key code 124")
        #expect(RemoteButton.ok.directPassthroughBadgeLabel(using: store) == "空格 · key code 49")
        #expect(RemoteButton.back.directPassthroughBadgeLabel(using: store) == nil)
        #expect(RemoteButton.ok.directPassthroughSummary(using: store, detailed: false) == "空格 直通")
        #expect(RemoteButton.ok.directPassthroughSummary(using: store, detailed: true) == "按键直通 (空格 · key code 49)")
        #expect(RemoteButton.up.directPassthroughSummary(using: store, detailed: true) == "按键直通 (↑ · key code 126)")
        #expect(RemoteButton.ok.directPassthroughHelpText(using: store).contains("空格"))
        #expect(RemoteButton.ok.directPassthroughHelpText(using: store).contains("key code 49"))
        #expect(RemoteButton.right.directPassthroughHelpText(using: store).contains("key code 124"))
        #expect(RemoteButton.ok.directPassthroughActiveNote(using: store).contains("（空格，key code 49）"))

        store.select(.english)
        #expect(RemoteButton.ok.directPassthroughBadgeLabel(using: store) == "Space · key code 49")
        #expect(RemoteButton.ok.directPassthroughSummary(using: store, detailed: false) == "Space Passthrough")
        #expect(RemoteButton.ok.directPassthroughSummary(using: store, detailed: true) == "Direct Passthrough (Space · key code 49)")
        #expect(RemoteButton.left.directPassthroughSummary(using: store, detailed: true) == "Direct Passthrough (← · key code 123)")
        #expect(RemoteButton.ok.directPassthroughHelpText(using: store).contains("Space (key code 49)"))
        #expect(RemoteButton.down.directPassthroughHelpText(using: store).contains("key code 125"))
        #expect(RemoteButton.ok.directPassthroughActiveNote(using: store).contains("(Space, key code 49)"))
    }

    @Test(arguments: [false, true])
    func directPassthroughDispatchesAutorepeatKeyDownsWithoutIntermediateKeyUps(isSeized: Bool) throws {
        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.setAction(.directPassthrough, for: .right, trigger: .singleClick)

            let clock = ControlledTestScheduler()
            var events: [(code: CGKeyCode, down: Bool, isAutorepeat: Bool)] = []
            var actionPerformerCalled = false

            let monitor = HIDRemoteMonitor(
                settings: settings,
                profileID: profile,
                scheduler: clock,
                runtimePermissions: { true },
                nativeSuppressionAvailable: { true },
                actionPerformer: { _, _, _ in
                    actionPerformerCalled = true
                    return true
                },
                frontmostBundleIdentifier: { "test.player" },
                diagnosticLogger: { _ in },
                directPassthroughKeyStatePoster: { code, down, _, isAutorepeat in
                    events.append((code, down, isAutorepeat))
                    return true
                },
                directPassthroughRepeatTiming: {
                    DirectPassthroughRepeatTiming(initialDelayMilliseconds: 500, repeatIntervalMilliseconds: 100)
                },
                appSwitcherHardwareFlags: { [] }
            )
            monitor.connectSimulatedDevice(fingerprint: "sim-passthrough", profileID: profile, isSeized: isSeized)

            let usage = RemoteButton.right.hidUsage
            // 1. Press Right
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
            #expect(events.count == 1)
            #expect(events[0].code == 124 && events[0].down && !events[0].isAutorepeat)
            #expect(!actionPerformerCalled)

            // 2. Advance clock past initial delay (500ms) + 5 intervals (1000ms)
            clock.advance(to: 1000)
            // Must emit autorepeat KeyDowns without any intermediate KeyUps!
            #expect(events.count == 7)
            #expect(events.allSatisfy { $0.code == 124 && $0.down })
            #expect(events.dropFirst().allSatisfy { $0.isAutorepeat })
            #expect(!actionPerformerCalled)

            // 3. Release Right -> exactly one final KeyUp with isAutorepeat=false
            monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
            #expect(events.count == 8)
            #expect(events.last?.code == 124 && events.last?.down == false && events.last?.isAutorepeat == false)

            clock.advance(to: 1500)
            #expect(events.count == 8)

            monitor.disconnectSimulatedDevice()
        }
    }

    @Test func directPassthroughRespectsDisabledSystemKeyRepeatAndAutorepeatEventField() throws {
        #expect(DirectPassthroughRepeatTiming.system(delaySeconds: 0.5, intervalSeconds: 0.083) ==
            DirectPassthroughRepeatTiming(initialDelayMilliseconds: 500, repeatIntervalMilliseconds: 83))
        #expect(DirectPassthroughRepeatTiming.system(delaySeconds: 0.5, intervalSeconds: 0) == nil)
        #expect(DirectPassthroughRepeatTiming.system(delaySeconds: 0.5, intervalSeconds: 10) == nil)
        #expect(DirectPassthroughRepeatTiming.system(delaySeconds: .infinity, intervalSeconds: 0.08) == nil)

        let initial = try #require(KeyboardInjector.makeMappedKeyEvent(
            code: 124,
            isDown: true,
            flags: [],
            isAutorepeat: false,
            hardwareFlags: { [] }
        ))
        #expect(initial.getIntegerValueField(.keyboardEventAutorepeat) == 0)

        let repeated = try #require(KeyboardInjector.makeMappedKeyEvent(
            code: 124,
            isDown: true,
            flags: [],
            isAutorepeat: true,
            hardwareFlags: { [] }
        ))
        #expect(repeated.getIntegerValueField(.keyboardEventAutorepeat) == 1)

        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.setAction(.directPassthrough, for: .right, trigger: .singleClick)

            let clock = ControlledTestScheduler()
            var events: [(code: CGKeyCode, down: Bool, isAutorepeat: Bool)] = []
            let monitor = HIDRemoteMonitor(
                settings: settings,
                profileID: profile,
                scheduler: clock,
                runtimePermissions: { true },
                nativeSuppressionAvailable: { true },
                actionPerformer: { _, _, _ in true },
                frontmostBundleIdentifier: { "test.player" },
                diagnosticLogger: { _ in },
                directPassthroughKeyStatePoster: { code, down, _, isAutorepeat in
                    events.append((code, down, isAutorepeat))
                    return true
                },
                directPassthroughRepeatTiming: { nil },
                appSwitcherHardwareFlags: { [] }
            )
            monitor.connectSimulatedDevice(fingerprint: "sim-no-repeat", profileID: profile, isSeized: true)

            let usage = RemoteButton.right.hidUsage
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
            clock.advance(to: 1200)
            #expect(events.count == 1)

            monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
            #expect(events.count == 2)
            #expect(events[1].down == false)
            monitor.disconnectSimulatedDevice()
        }
    }

    @Test(arguments: [RemoteButton.right, .ok])
    func directPassthroughDoesNotAutorepeatWhileRemoteBuddyIsFrontmost(button: RemoteButton) throws {
        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.setAction(.directPassthrough, for: button, trigger: .singleClick)

            let clock = ControlledTestScheduler()
            var events: [(code: CGKeyCode, down: Bool, isAutorepeat: Bool)] = []
            let monitor = HIDRemoteMonitor(
                settings: settings,
                profileID: profile,
                scheduler: clock,
                runtimePermissions: { true },
                nativeSuppressionAvailable: { true },
                actionPerformer: { _, _, _ in true },
                frontmostBundleIdentifier: { PresetApplication.remoteBuddy.bundleIdentifier },
                diagnosticLogger: { _ in },
                directPassthroughKeyStatePoster: { code, down, _, isAutorepeat in
                    events.append((code, down, isAutorepeat))
                    return true
                },
                directPassthroughRepeatTiming: {
                    DirectPassthroughRepeatTiming(initialDelayMilliseconds: 500, repeatIntervalMilliseconds: 100)
                },
                appSwitcherHardwareFlags: { [] }
            )
            monitor.connectSimulatedDevice(fingerprint: "sim-self-front", profileID: profile, isSeized: true)

            let usage = button.hidUsage
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
            clock.advance(to: 1200)
            #expect(events.count == 1)
            #expect(events[0].code == button.directPassthroughKeyCode && events[0].down && !events[0].isAutorepeat)

            monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
            #expect(events.count == 2)
            #expect(events[1].code == button.directPassthroughKeyCode && !events[1].down)
            monitor.disconnectSimulatedDevice()
        }
    }

    @Test func directPassthroughReleasesHeldKeyIfFrontmostApplicationLeavesAppOverrideDuringRepeat() throws {
        try withSettings { settings in
            var frontmostBundle = "com.test.browser"
            settings.frontmostApplicationBundleIdentifier = { frontmostBundle }
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.addApplicationButtonProfile(bundleID: "com.test.browser", name: "Browser")
            settings.setApplicationScopedAction(
                ConfiguredButtonAction(action: .directPassthrough, shortcut: nil),
                bundleID: "com.test.browser",
                button: .ok,
                trigger: .singleClick
            )

            let clock = ControlledTestScheduler()
            var events: [(code: CGKeyCode, down: Bool, isAutorepeat: Bool)] = []
            let monitor = HIDRemoteMonitor(
                settings: settings,
                profileID: profile,
                scheduler: clock,
                runtimePermissions: { true },
                nativeSuppressionAvailable: { true },
                actionPerformer: { _, _, _ in true },
                frontmostBundleIdentifier: { frontmostBundle },
                diagnosticLogger: { _ in },
                directPassthroughKeyStatePoster: { code, down, _, isAutorepeat in
                    events.append((code, down, isAutorepeat))
                    return true
                },
                directPassthroughRepeatTiming: {
                    DirectPassthroughRepeatTiming(initialDelayMilliseconds: 500, repeatIntervalMilliseconds: 100)
                },
                appSwitcherHardwareFlags: { [] }
            )
            monitor.connectSimulatedDevice(fingerprint: "sim-app-switch", profileID: profile, isSeized: true)

            let usage = RemoteButton.ok.hidUsage
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
            clock.advance(to: 550)
            #expect(events.count == 2)
            #expect(events[1].code == 49 && events[1].down && events[1].isAutorepeat)

            // Switch away from Browser while OK is still held -> next tick must release KeyUp and stop repeating.
            frontmostBundle = "com.apple.Finder"
            clock.advance(to: 800)
            #expect(events.count == 3)
            #expect(events.last?.code == 49 && events.last?.down == false)

            monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
            #expect(events.count == 3)
            monitor.disconnectSimulatedDevice()
        }
    }

    @Test(arguments: [
        ("disconnect", RemoteButton.left, CGKeyCode(123)),
        ("cancelPending", RemoteButton.left, CGKeyCode(123)),
        ("reset", RemoteButton.left, CGKeyCode(123)),
        ("disconnect", RemoteButton.ok, CGKeyCode(49)),
        ("cancelPending", RemoteButton.ok, CGKeyCode(49)),
        ("reset", RemoteButton.ok, CGKeyCode(49)),
    ])
    func watchdogReleasesHeldDirectPassthroughOnInterrupt(
        reason: String,
        button: RemoteButton,
        expectedKeyCode: CGKeyCode
    ) throws {
        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.setAction(.directPassthrough, for: button, trigger: .singleClick)

            let clock = ControlledTestScheduler()
            var events: [(code: CGKeyCode, down: Bool)] = []

            let monitor = HIDRemoteMonitor(
                settings: settings,
                profileID: profile,
                scheduler: clock,
                runtimePermissions: { true },
                nativeSuppressionAvailable: { true },
                actionPerformer: { _, _, _ in true },
                frontmostBundleIdentifier: { "test.app" },
                diagnosticLogger: { _ in },
                appSwitcherKeyStatePoster: { code, down, _ in
                    events.append((code, down))
                    return true
                },
                appSwitcherHardwareFlags: { [] }
            )
            monitor.connectSimulatedDevice(fingerprint: "sim-\(button.rawValue)", profileID: profile, isSeized: true)

            let usage = button.hidUsage
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
            #expect(events.count == 1)
            #expect(events.first?.code == expectedKeyCode && events.first?.down == true)

            // Interrupt while held
            switch reason {
            case "disconnect":
                monitor.disconnectSimulatedDevice()
            case "cancelPending":
                monitor.cancelPendingButtonActions()
            default:
                monitor.clearTransientInputState(emitEmptyActiveButtons: true)
            }

            #expect(events.count == 2)
            #expect(events.last?.code == expectedKeyCode && events.last?.down == false, "Interruption must emit KeyUp to prevent stuck key")

            monitor.disconnectSimulatedDevice()
        }
    }

    @Test func commonPhrasesCapturesDirectionKeysInsteadOfDirectPassthrough() throws {
        try withSettings { settings in
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.setAction(.directPassthrough, for: .up, trigger: .singleClick)

            let clock = ControlledTestScheduler()
            var keyStateEvents: [(code: CGKeyCode, down: Bool)] = []
            var commonPhrasesHandled: [(button: RemoteButton, phase: RemoteButtonPhase)] = []

            let monitor = HIDRemoteMonitor(
                settings: settings,
                profileID: profile,
                scheduler: clock,
                runtimePermissions: { true },
                nativeSuppressionAvailable: { true },
                actionPerformer: { _, _, _ in true },
                frontmostBundleIdentifier: { "test.app" },
                diagnosticLogger: { _ in },
                appSwitcherKeyStatePoster: { code, down, _ in
                    keyStateEvents.append((code, down))
                    return true
                },
                appSwitcherHardwareFlags: { [] }
            )
            // Hook runtime button (Common Phrases simulation)
            var commonPhrasesOpen = true
            monitor.claimsRuntimeButton = { _, button in
                commonPhrasesOpen && button.isDirectional
            }
            monitor.onRuntimeButton = { _, button, phase in
                if commonPhrasesOpen && button.isDirectional {
                    commonPhrasesHandled.append((button, phase))
                    return true
                }
                return false
            }

            monitor.connectSimulatedDevice(fingerprint: "sim-common-phrase", profileID: profile, isSeized: true)

            let usage = RemoteButton.up.hidUsage
            // Press Up while Common Phrases is open
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))

            // Must NOT emit KeyDown to system
            #expect(keyStateEvents.isEmpty, "Common Phrases must intercept direction keys without emitting direct passthrough KeyDown")
            #expect(commonPhrasesHandled.count == 1)
            #expect(commonPhrasesHandled.first?.button == .up && commonPhrasesHandled.first?.phase == .press)

            // Release Up while Common Phrases is open
            monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
            #expect(keyStateEvents.isEmpty)
            #expect(commonPhrasesHandled.count == 2)
            #expect(commonPhrasesHandled.last?.button == .up && commonPhrasesHandled.last?.phase == .release)

            // Now close Common Phrases and press again
            commonPhrasesOpen = false
            monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
            #expect(keyStateEvents.count == 1)
            #expect(keyStateEvents.first?.code == 126 && keyStateEvents.first?.down == true)

            monitor.handleSimulatedReport(reportID: 1, data: Data([0, 0]))
            #expect(keyStateEvents.count == 2)
            #expect(keyStateEvents.last?.code == 126 && keyStateEvents.last?.down == false)

            monitor.disconnectSimulatedDevice()
        }
    }

    private func withSettings(_ body: (AppSettings) throws -> Void) throws {
        let defaults = EphemeralUserDefaults()
        try body(AppSettings(defaults: defaults))
    }
}

@Suite("Native media key suppression")
struct MediaKeySuppressionTests {
    private func event(type: Int32, down: Bool) throws -> CGEvent {
        let value = (Int(type) << 16) | ((down ? 0xA : 0xB) << 8)
        let native = try #require(NSEvent.otherEvent(with: .systemDefined, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            subtype: 8, data1: value, data2: -1))
        return try #require(native.cgEvent)
    }

    @Test(arguments: [
        (RemoteButton.volumeUp, Int32(NX_KEYTYPE_SOUND_UP)),
        (.volumeDown, Int32(NX_KEYTYPE_SOUND_DOWN)),
        (.mute, Int32(NX_KEYTYPE_MUTE)),
        (.playPause, Int32(NX_KEYTYPE_PLAY)),
    ])
    func mappedMediaKeyConsumesBothNativeEdges(pair: (RemoteButton, Int32)) throws {
        let filter = KeyboardEventSuppressor(uptime: { 0 })
        let systemDefined = try #require(CGEventType(rawValue: 14))
        filter.arm(button: pair.0, edge: .down)
        #expect(filter.handle(type: systemDefined, event: try event(type: pair.1, down: true)))
        filter.arm(button: pair.0, edge: .up)
        #expect(filter.handle(type: systemDefined, event: try event(type: pair.1, down: false)))
    }

    @Test func mediaMappingDoesNotSwallowBrightnessKeys() throws {
        let filter = KeyboardEventSuppressor(uptime: { 0 })
        let systemDefined = try #require(CGEventType(rawValue: 14))
        filter.arm(button: .mute, edge: .down)
        filter.arm(button: .playPause, edge: .down)
        for type in [Int32(NX_KEYTYPE_BRIGHTNESS_UP), Int32(NX_KEYTYPE_BRIGHTNESS_DOWN)] {
            #expect(!filter.handle(type: systemDefined, event: try event(type: type, down: true)))
            #expect(!filter.handle(type: systemDefined, event: try event(type: type, down: false)))
        }
    }
}

@Suite("Native passthrough reset release") @MainActor
struct NativePassthroughResetTests {
    @Test(arguments: ["disconnect", "compatibilityReset", "stop"])
    func nativeArrowMustBeReleasedOnReset(path: String) throws {
        let values = EphemeralUserDefaults()
        let settings = AppSettings(defaults: values)
        let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(profile)
        let clock = ControlledTestScheduler()
        var keyUps = 0
        let monitor = HIDRemoteMonitor(settings: settings, profileID: profile,
            scheduler: clock, runtimePermissions: { true }, nativeSuppressionAvailable: { true },
            actionPerformer: { _, _, _ in Issue.record("Must use native passthrough"); return true },
            frontmostBundleIdentifier: { "test.editor" }, diagnosticLogger: { _ in },
            appSwitcherKeyStatePoster: { code, down, _ in
                if code == 124 && !down { keyUps += 1 }; return true
            }, appSwitcherHardwareFlags: { [] })
        monitor.connectSimulatedDevice(fingerprint: "review-ten", profileID: profile, isSeized: false)
        let usage = RemoteButton.right.hidUsage
        monitor.handleSimulatedReport(reportID: 1, data: Data([UInt8(usage & 255), UInt8(usage >> 8)]))
        #expect(keyUps == 0)
        switch path {
        case "disconnect": monitor.disconnectSimulatedDevice()
        case "compatibilityReset": monitor.clearTransientInputState(emitEmptyActiveButtons: false)
        default: monitor.stop()
        }
        clock.advance(to: HIDRemoteTiming.maximumContinuousHoldMilliseconds + 1000)
        #expect(keyUps == 1, "Reset must release native Right before cancelling its recovery timer")
        monitor.disconnectSimulatedDevice()
    }

}
