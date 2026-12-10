import AppKit
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Voice shortcut physical keyboard selection")
struct VoiceShortcutKeyboardTests {
    private let v = StandardKeyboardKey("v", keyCode: 9, label: "V")

    @Test func unsupportedVisualVoiceSelectionsExplainWhyTheyCannotBeUsed() {
        var draft = ShortcutKeyboardSelection(shortcut: nil)
        #expect(draft.validationHintKey(for: .voice) == nil)
        draft.select(v)
        #expect(draft.validationHintKey(for: .voice) == "connection.voice_key.custom_unsupported")
        #expect(draft.validationHintKey(for: .mapping) == nil)
        draft = ShortcutKeyboardSelection(shortcut: StandaloneKeyboardModifier.leftControl.shortcut)
        #expect(draft.validationHintKey(for: .voice) != nil)
        draft.select(v)
        #expect(draft.validationHintKey(for: .voice) == nil)
        draft = ShortcutKeyboardSelection(shortcut: StandaloneKeyboardModifier.rightOption.shortcut)
        #expect(draft.validationHintKey(for: .voice) == nil)
    }

    @Test func mappingExplainsIncompleteModifierCombinationsUntilAMainKeyIsSelected() {
        var draft = ShortcutKeyboardSelection(shortcut: StandaloneKeyboardModifier.leftCommand.shortcut)
        draft.toggle(.leftOption, purpose: .mapping)
        #expect(!draft.canUse(for: .mapping))
        #expect(draft.validationHintKey(for: .mapping) == "shortcut.keyboard.main_key_required")
        draft.select(v, purpose: .mapping)
        #expect(draft.canUse(for: .mapping))
        #expect(draft.validationHintKey(for: .mapping) == nil)
    }

    @Test func mappingAcceptsPlainKeysAndStandaloneModifiersWithoutWeakeningVoiceValidation() throws {
        var draft = ShortcutKeyboardSelection(shortcut: nil)
        #expect(!draft.canUse(for: .mapping))
        #expect(!draft.canUse(for: .voice))
        draft.select(v)
        #expect(draft.canUse(for: .mapping))
        #expect(!draft.canUse(for: .voice))
        let original = try #require(draft.shortcut)
        var edited = ShortcutKeyboardSelection(shortcut: original)
        edited.toggle(.leftControl)
        #expect(edited.canUse(for: .mapping))
        #expect(edited.canUse(for: .voice))
        #expect(original.modifierFlags.isEmpty)
        let standalone = ShortcutKeyboardSelection(shortcut: StandaloneKeyboardModifier.leftShift.shortcut)
        #expect(standalone.canUse(for: .mapping))
        #expect(!standalone.canUse(for: .voice))
    }

    @Test func mappingRetainsExplicitFnChordsAndCapsLockKeys() throws {
        var draft = ShortcutKeyboardSelection(shortcut: nil)
        draft.toggle(.function, purpose: .mapping)
        draft.select(v, purpose: .mapping)
        let shortcut = try #require(draft.shortcut)
        #expect(shortcut.modifierFlags.contains(.function))
        #expect(shortcut.keyCode == 9)
        #expect(draft.canUse(for: .mapping))
        draft = ShortcutKeyboardSelection(shortcut: nil)
        draft.select(.init("caps_lock", keyCode: 57, label: "Caps Lock"), purpose: .mapping)
        #expect(draft.canUse(for: .mapping))
        #expect(!draft.canUse(for: .voice))
    }

    @Test func selectingLeftControlAndRightOptionKeepsTheirSidesThroughPersistenceAndInjection() throws {
        var selection = ShortcutKeyboardSelection(shortcut: StandaloneKeyboardModifier.function.shortcut)
        selection.toggle(.leftControl)
        selection.toggle(.rightOption)
        selection.select(v)
        #expect(selection.canUse(for: .voice))
        let shortcut = try #require(selection.shortcut)
        #expect(ShortcutEventSequence.selectedModifiers(for: shortcut.cgEventFlags).map(\.key) == [59, 61])
        let mode = VoiceKeyMode.shortcut(shortcut)
        let restored = try #require(VoiceKeyMode(rawValue: mode.rawValue))
        #expect(ShortcutEventSequence.selectedModifiers(for: restored.eventFlags).map(\.key) == [59, 61])
    }

    @Test func changingModifierSideReplacesTheEarlierSideInsteadOfHoldingBoth() throws {
        var selection = ShortcutKeyboardSelection(shortcut: StandaloneKeyboardModifier.leftOption.shortcut)
        selection.toggle(.rightOption)
        selection.select(v)
        let shortcut = try #require(selection.shortcut)
        #expect(ShortcutEventSequence.selectedModifiers(for: shortcut.cgEventFlags).map(\.key) == [61])
        selection.toggle(.rightOption)
        #expect(!selection.canUse(for: .voice))
    }

    @Test func recordedSideSpecificChordsAndStandaloneModifiersRoundTripInTheEditor() throws {
        // Device bits from a physical left-Control + right-Shift key event.
        let flags = NSEvent.ModifierFlags.control.union(.shift).union(.init(rawValue: 0x0005))
        let captured = CustomKeyboardShortcut(keyCode: 9, modifierFlags: flags, keyLabel: "V")
        let selection = ShortcutKeyboardSelection(shortcut: captured)
        #expect(selection.shortcut == captured)
        #expect(selection.modifiers.contains(.leftControl))
        #expect(selection.modifiers.contains(.rightShift))
        for modifier in [StandaloneKeyboardModifier.function, .leftOption, .rightOption, .leftCommand, .rightCommand] {
            let standalone = ShortcutKeyboardSelection(shortcut: modifier.shortcut)
            #expect(standalone.canUse(for: .voice))
            #expect(standalone.shortcut == modifier.shortcut)
        }
    }

    @Test func fnIsStandaloneAndIncompleteSelectionsCannotBeUsed() {
        var selection = ShortcutKeyboardSelection(shortcut: StandaloneKeyboardModifier.function.shortcut)
        selection.toggle(.leftControl)
        #expect(!selection.canUse(for: .voice))
        selection.toggle(.leftShift)
        #expect(selection.shortcut == nil)
        selection.select(v)
        #expect(selection.canUse(for: .voice))
        selection.toggle(.function)
        #expect(selection.shortcut == StandaloneKeyboardModifier.function.shortcut)
        #expect(selection.key == nil)
    }

    @Test func temporarySwitchHintFlagsOnlyShortcutsMatchingTheBaseVoiceMode() throws {
        // Standalone modifier base: matching side is a no-op switch.
        let rightOptionBase = VoiceKeyMode.rightOption
        #expect(shortcutMatchesBaseVoiceMode(
            StandaloneKeyboardModifier.rightOption.shortcut, rightOptionBase))
        #expect(!shortcutMatchesBaseVoiceMode(
            StandaloneKeyboardModifier.leftOption.shortcut, rightOptionBase))
        #expect(!shortcutMatchesBaseVoiceMode(nil, rightOptionBase))

        // Chord base: the exact same chord matches, a different one does not.
        let chordBase = VoiceKeyMode.suggestedShortcut
        guard case let .shortcut(chord) = chordBase else {
            Issue.record("Expected a chord base mode")
            return
        }
        #expect(shortcutMatchesBaseVoiceMode(chord, chordBase))
        var different = ShortcutKeyboardSelection(shortcut: chord)
        different.toggle(.leftShift)
        #expect(!shortcutMatchesBaseVoiceMode(different.shortcut, chordBase))

        // A base mode that is not configured must never produce a hint.
        #expect(!shortcutMatchesBaseVoiceMode(chord, nil))
    }

    @Test func rawValueShortcutParsingResolvesLabelsOffMainThreadWithoutEventLookup() async {
        let restored = await Task.detached {
            (
                v: VoiceKeyMode(rawValue: "shortcut:9:\(NSEvent.ModifierFlags([.control, .shift]).rawValue)"),
                fallback: VoiceKeyMode(rawValue: "shortcut:10:\(NSEvent.ModifierFlags([.control]).rawValue)")
            )
        }.value
        if case let .shortcut(vShortcut) = restored.v {
            #expect(vShortcut.keyLabel == "V")
        } else {
            Issue.record("Expected shortcut for V")
        }
        if case let .shortcut(isoShortcut) = restored.fallback {
            #expect(isoShortcut.keyLabel == "Key Code 10")
        } else {
            Issue.record("Expected shortcut for fallback key code")
        }
    }
}

@Suite("Secure input and voice modifier boundaries")
@MainActor
struct SecureInputVoiceModifierBoundaryTests {
    private func field(secure: Bool) -> VoiceInputDestinationSnapshot {
        VoiceInputDestinationSnapshot(bundleIdentifier: "editor", role: "AXTextArea", subrole: "",
            enabled: true, editable: true, protectedContent: false, semanticText: "Composer",
            secureInputEnabled: secure)
    }

    @Test func secureInputWithoutAXMarkersRejectsSyncAndAsyncDestinations() {
        #expect(field(secure: true).isSensitiveDestination)
        let direct = VoiceInputDestinationCoordinator(snapshot: { field(secure: true) })
        let result = direct.waitUntilReady { _ in Issue.record("Direct validation should be synchronous in this test") }
        guard case .cancelled(.sensitiveDestination) = result else {
            Issue.record("Secure Input was accepted"); return
        }

        let clock = ControlledTestScheduler()
        var replies: [(VoiceInputDestinationSnapshot) -> Void] = []
        var asyncResults: [VoiceInputDestinationWaitResult] = []
        let asyncCoordinator = VoiceInputDestinationCoordinator(
            schedule: clock.voiceSchedule,
            querySnapshot: { replies.append($0) }
        )
        _ = asyncCoordinator.waitUntilReady { asyncResults.append($0) }
        replies[0](field(secure: true))
        #expect(asyncResults == [.cancelled(.sensitiveDestination)])
    }

    @Test func secureInputBlocksNewVoiceKeyDownButAllowsCleanup() {
        for mode in VoiceKeyMode.allCases {
            var edges: [Bool] = []
            let post: KeyboardInjector.KeyStatePoster = { _, down, _ in edges.append(down); return true }
            #expect(!KeyboardInjector.setVoiceKeyPressed(mode, isPressed: true,
                accessibilityTrusted: { true }, keyStatePoster: post, secureInputEnabled: { true }))
            #expect(edges.isEmpty)
            #expect(KeyboardInjector.setVoiceKeyPressed(mode, isPressed: false,
                accessibilityTrusted: { true }, keyStatePoster: post, secureInputEnabled: { true }))
            if case .shortcut = mode { #expect(edges.isEmpty) }
            else { #expect(edges == [false]) }
        }
    }

    @Test(arguments: [VoiceKeyMode.function, .leftCommand, .rightCommand, .leftOption, .rightOption])
    func voiceModifierReleaseDoesNotReinheritItsOwnHIDFlags(mode: VoiceKeyMode) throws {
        let own = ShortcutEventSequence.modifierFlags(for: mode.keyCode)
        let down = try #require(KeyboardInjector.makeMarkedKeyEvent(code: mode.keyCode, isDown: true,
            flags: mode.eventFlags, marker: KeyboardInjector.orderedVoiceEventMarker,
            hardwareFlags: { .maskShift }))
        let up = try #require(KeyboardInjector.makeMarkedKeyEvent(code: mode.keyCode, isDown: false,
            flags: [], marker: KeyboardInjector.orderedVoiceEventMarker,
            hardwareFlags: { own.union(.maskShift) }))
        #expect(down.flags.contains(mode.eventFlags))
        #expect(up.flags == .maskShift)
    }

    @Test func physicalModifiersSurviveSyntheticModifierRelease() throws {
        let down = try #require(KeyboardInjector.makeMarkedKeyEvent(code: 55, isDown: true,
            flags: .maskCommand, marker: KeyboardInjector.orderedVoiceEventMarker, hardwareFlags: { .maskShift }))
        #expect(down.type == .flagsChanged)
        #expect(down.flags.contains([.maskShift, .maskCommand]))
        let up = try #require(KeyboardInjector.makeMarkedKeyEvent(code: 55, isDown: false,
            flags: [], marker: KeyboardInjector.orderedVoiceEventMarker, hardwareFlags: { .maskShift }))
        #expect(up.type == .flagsChanged)
        #expect(up.flags == .maskShift)
        #expect(up.getIntegerValueField(.eventSourceUserData) == KeyboardInjector.orderedVoiceEventMarker)
        // A private source gets its own table ID rather than the enum's -1 sentinel.
        #expect(up.getIntegerValueField(.eventSourceStateID) != Int64(CGEventSourceStateID.hidSystemState.rawValue))
        #expect(up.getIntegerValueField(.eventSourceStateID) == down.getIntegerValueField(.eventSourceStateID))
    }

    @Test func functionKeyTapsReleaseEvenWhenHIDStillReportsThePostedFnFlag() throws {
        let inherited: CGEventFlags = [.maskSecondaryFn, .maskShift]
        var edges: [Bool] = []
        for _ in 0..<3 { // Double start followed by a single stop.
            for down in [true, false] {
                let event = try #require(KeyboardInjector.makeMarkedKeyEvent(
                    code: VoiceKeyMode.function.keyCode, isDown: down,
                    flags: down ? .maskSecondaryFn : [],
                    marker: KeyboardInjector.orderedVoiceEventMarker,
                    hardwareFlags: { inherited }
                ))
                #expect(event.type == .flagsChanged)
                #expect(event.flags.contains(.maskShift))
                edges.append(event.flags.contains(.maskSecondaryFn))
            }
        }
        #expect(edges == [true, false, true, false, true, false])
    }
}
