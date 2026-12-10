import AppKit
import Foundation
import SwiftUI
import Testing
@testable import RemoteBuddy

@Suite("Common phrase storage transactions")
@MainActor
struct CommonPhraseStorageTests {
    private func phrase(_ id: String, text: String = "测试") -> CommonPhrase {
        CommonPhrase(id: id, text: text, label: "标签")
    }
    private var bundled: CommonPhraseArchive {
        CommonPhraseArchive(entries: [phrase("builtin-one"), phrase("builtin-two", text: "第二项")],
            bindings: ["ok": "builtin-one", "left": "builtin-one", "up": "builtin-two", "home": "builtin-two"])
    }
    private func run(_ body: (CommonPhraseStore, UserDefaults, Data) throws -> Void) throws {
        let defaults = EphemeralUserDefaults()
        let data = try JSONEncoder().encode(bundled)
        let store = CommonPhraseStore(defaults: defaults, builtInData: data)
        #expect(store.isAvailable)
        try body(store, defaults, data)
    }

    @Test func phraseTextPreservesAuthoredContentAndDetectsBoundaryInvisibleCharacters() {
        let phrase = CommonPhrase(id: "user-trailing", text: "/handoff Q1方案 ", label: "标签")
        #expect(phrase.insertionText == "/handoff Q1方案 ")
        #expect(CommonPhrase.boundaryWhitespaceState(for: phrase.text) == .trailingOnly)
        #expect(CommonPhrase.boundaryWhitespaceState(for: " /handoff") == .leadingOnly)
        #expect(CommonPhrase.boundaryWhitespaceState(for: " /handoff ") == .both)
        #expect(CommonPhrase.boundaryWhitespaceState(for: "常规文本") == .none)
        #expect(CommonPhrase.boundaryWhitespaceState(for: "") == .none)

        // Unicode whitespace variants: tab, ideographic full-width space, non-breaking space, newline
        #expect(CommonPhrase.boundaryWhitespaceState(for: "\t命令") == .leadingOnly)
        #expect(CommonPhrase.boundaryWhitespaceState(for: "命令\u{3000}") == .trailingOnly)
        #expect(CommonPhrase.boundaryWhitespaceState(for: "\u{00A0}命令\n") == .both)

        #expect(CommonPhrase.hasTrailingInvisibleCharacters(phrase.text))
        #expect(CommonPhrase.hasLeadingInvisibleCharacters(" /handoff"))
        #expect(!CommonPhrase.hasLeadingInvisibleCharacters("命令"))
        #expect(!CommonPhrase.hasTrailingInvisibleCharacters("命令"))
    }

    @Test func phraseValidityEnforcesLengthBounds() {
        let exactMaxText = String(repeating: "a", count: CommonPhrase.maximumTextLength)
        let exactMaxLabel = String(repeating: "b", count: CommonPhrase.maximumLabelLength)
        let validPhrase = CommonPhrase(id: "user-limit", text: exactMaxText, label: exactMaxLabel)
        #expect(validPhrase.isValid)

        let overLimitText = CommonPhrase(id: "user-over-text", text: exactMaxText + "x", label: "标签")
        #expect(!overLimitText.isValid)

        let overLimitLabel = CommonPhrase(id: "user-over-label", text: "有效文本", label: exactMaxLabel + "y")
        #expect(!overLimitLabel.isValid)
    }

    @Test func characterCountAndBoundaryFeedbackLocalizationKeysResolveInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))

        for (lang, expectedCountSingular, expectedCountPlural, trailingKeySnippet, leadingKeySnippet, bothKeySnippet) in [
            (AppLanguage.simplifiedChinese, "1/4,000 个字符", "10/4,000 个字符", "末尾包含不可见字符", "开头包含不可见字符", "首尾均包含不可见字符"),
            (AppLanguage.english, "1/4,000 character", "10/4,000 characters", "Ends with invisible characters", "Starts with invisible characters", "Starts and ends with invisible characters")
        ] {
            store.select(lang)
            let locale = store.locale

            let countSingleFormat = store.text("common_phrases.character_count_single")
            let countPluralFormat = store.text("common_phrases.character_count")
            let trailingHint = store.text("common_phrases.trailing_invisible_hint")
            let leadingHint = store.text("common_phrases.leading_invisible_hint")
            let bothHint = store.text("common_phrases.both_invisible_hint")

            #expect(countSingleFormat != "common_phrases.character_count_single")
            #expect(countPluralFormat != "common_phrases.character_count")
            #expect(trailingHint.contains(trailingKeySnippet))
            #expect(leadingHint.contains(leadingKeySnippet))
            #expect(bothHint.contains(bothKeySnippet))

            let formattedSingle = String(format: countSingleFormat, locale: locale, 1, CommonPhrase.maximumTextLength)
            let formattedPlural = String(format: countPluralFormat, locale: locale, 10, CommonPhrase.maximumTextLength)
            #expect(formattedSingle == expectedCountSingular)
            #expect(formattedPlural == expectedCountPlural)
        }
    }

    @Test func savingPreservesAuthoredWhitespaceAndReloads() throws {
        try run { store, defaults, data in
            let phrase = CommonPhrase(id: "user-cmd", text: "/handoff Q1按默认方案 ",
                label: "标签")
            let id = try store.save(phrase, replacing: nil)
            try store.assign(.right, to: id)
            let reopened = CommonPhraseStore(defaults: defaults, builtInData: data)
            let saved = try #require(reopened.phrase(for: .right))
            #expect(saved.text == "/handoff Q1按默认方案 ")
            #expect(saved.insertionText == "/handoff Q1按默认方案 ")
            let builtinID = try store.save(phrase, replacing: "builtin-one")
            #expect(store.archive.entries.first { $0.id == builtinID }?.text == saved.text)
        }
    }

    @Test func languageChangesKeepMixedScriptContentAndBindings() throws {
        try run { store, defaults, data in
            let content = "请保留 API v2，继续输入 hello。"
            let phrase = CommonPhrase(id: "user-mixed", text: content, label: "混合 Mixed")
            let id = try store.save(phrase, replacing: nil)
            try store.assign(.ok, to: id)
            let settings = AppSettings(defaults: defaults)
            let localization = LocalizationStore(settings: settings)
            for language in [AppLanguage.english, .simplifiedChinese, .english] {
                localization.select(language)
                let reopened = CommonPhraseStore(defaults: defaults, builtInData: data)
                #expect(reopened.phrase(for: .ok)?.insertionText == content)
                #expect(reopened.phrase(for: .ok)?.label == "混合 Mixed")
                #expect(reopened.archive.bindings == store.archive.bindings)
            }
        }
    }

    @Test func singleContentArchiveRoundTripsEnglishOnlyAndMixedScriptPhrases() throws {
        try run { store, defaults, data in
            let id = try store.save(CommonPhrase(id: "user-english", text: "Continue with API v2", label: "Continue"), replacing: nil)
            try store.assign(.ok, to: id)
            let exported = try store.exportData()
            let decoded = try CommonPhraseStore.decodedImport(exported)
            #expect(decoded.schemaVersion == 2)
            #expect(decoded.entries.first { $0.id == id }?.text == "Continue with API v2")
            let json = try #require(JSONSerialization.jsonObject(with: exported) as? [String: Any])
            let entries = try #require(json["entries"] as? [[String: Any]])
            #expect(entries.allSatisfy { Set($0.keys) == ["id", "text", "label"] })
            #expect(json["website"] as? String == "https://remote.zfdang.com/")
            #expect(json["github"] as? String == "https://github.com/zfdang/remote-buddy")
            let imported = CommonPhraseStore(defaults: defaults, builtInData: data)
            try imported.importArchive(decoded)
            #expect(imported.phrase(for: .ok)?.insertionText == "Continue with API v2")
        }
    }

    @Test func editingBundledPhraseCreatesUserCopyAndRetargetsEveryBinding() throws {
        try run { store, defaults, data in
            let id = try store.save(phrase("builtin-one", text: "已修改"), replacing: "builtin-one")
            #expect(id.hasPrefix("user-"))
            #expect(store.phrase(for: .ok)?.id == id)
            #expect(store.phrase(for: .left)?.id == id)
            let reopened = CommonPhraseStore(defaults: defaults, builtInData: data)
            #expect(reopened.phrase(for: .ok)?.text == "已修改")
            #expect(reopened.phrase(for: .left)?.id == id)
            #expect(reopened.archive.entries.allSatisfy { $0.id != "builtin-one" })
        }
    }

    @Test func createAssignReorderDeleteRoundTripsWithoutDanglingBindings() throws {
        try run { store, defaults, data in
            let id = try store.save(phrase("user-new"), replacing: nil)
            try store.assign(.right, to: id)
            try store.assign(.down, to: id)
            try store.move(id, by: -1)
            let reopened = CommonPhraseStore(defaults: defaults, builtInData: data)
            #expect(reopened.archive.entries.map(\.id) == ["builtin-one", id, "builtin-two"])
            #expect(reopened.phrase(for: .right)?.id == id)
            try reopened.delete(id)
            let final = CommonPhraseStore(defaults: defaults, builtInData: data)
            #expect(final.phrase(for: .right) == nil)
            #expect(final.phrase(for: .down) == nil)
            #expect(final.phrase(for: .ok)?.id == "builtin-one")
        }
    }

    @Test func invalidEditsNeverReplacePersistedArchive() throws {
        try run { store, defaults, data in
            try store.assign(.right, to: "builtin-two")
            let original = store.archive
            var invalid = phrase("user-invalid")
            invalid.text = "  "
            #expect(throws: CommonPhraseStore.StoreError.self) { try store.save(invalid, replacing: nil) }
            #expect(throws: CommonPhraseStore.StoreError.self) { try store.assign(.back, to: "builtin-one") }
            #expect(throws: CommonPhraseStore.StoreError.self) { try store.assign(.ok, to: "missing") }
            #expect(throws: CommonPhraseStore.StoreError.self) { try store.save(phrase("builtin-one"), replacing: nil) }
            #expect(store.archive == original)
            #expect(CommonPhraseStore(defaults: defaults, builtInData: data).archive == original)
        }
    }

    @Test func invalidImportsAreAtomicAndValidImportPreservesEditedBundledContent() throws {
        try run { store, defaults, data in
            let original = store.archive
            var invalid = bundled
            invalid.bindings["ok"] = "missing"
            #expect(throws: CommonPhraseStore.StoreError.self) { try store.importData(JSONEncoder().encode(invalid)) }
            invalid = bundled
            invalid.entries.append(invalid.entries[0])
            #expect(throws: CommonPhraseStore.StoreError.self) { try store.importData(JSONEncoder().encode(invalid)) }
            #expect(store.archive == original)
            var edited = bundled
            edited.entries[0].text = "外部编辑"
            try store.importData(JSONEncoder().encode(edited))
            let id = try #require(store.phrase(for: .ok)?.id)
            #expect(id.hasPrefix("user-"))
            #expect(store.phrase(for: .left)?.id == id)
            #expect(CommonPhraseStore(defaults: defaults, builtInData: data).phrase(for: .ok)?.text == "外部编辑")
        }
    }

    @Test func importedBackupWithoutChromecastKeysLeavesThemUnassigned() throws {
        try run { store, _, _ in
            let backup = CommonPhraseArchive(entries: bundled.entries, bindings: ["ok": "builtin-one"])
            try store.importData(JSONEncoder().encode(backup))
            #expect(store.phrase(for: .ok)?.id == "builtin-one")
            #expect(store.phrase(for: .home) == nil)
        }
    }

    @Test func reopeningSavedArchiveWithOnlyBaseBindingsBackfillsNewlyIntroducedKeysWithoutRefillingClearedBaseKeys() throws {
        let defaults = EphemeralUserDefaults()
        let oldSaved = CommonPhraseArchive(
            entries: [phrase("builtin-one"), phrase("builtin-two", text: "第二项")],
            // Simulate a pre-upgrade user who cleared .left (e.g. reassigned then deleted that phrase)
            // while keeping .ok bound to "builtin-two".
            bindings: ["ok": "builtin-two"],
            builtInIDs: ["builtin-one", "builtin-two"]
        )
        defaults.set(try JSONEncoder().encode(oldSaved), forKey: "commonPhrases.archive.v2")
        let data = try JSONEncoder().encode(bundled)
        let upgraded = CommonPhraseStore(defaults: defaults, builtInData: data)
        // Existing user assignment on .ok stays intact, cleared base key .left stays nil,
        // and newly introduced extra key .home is backfilled.
        #expect(upgraded.phrase(for: .ok)?.id == "builtin-two")
        #expect(upgraded.phrase(for: .left) == nil)
        #expect(upgraded.phrase(for: .home)?.id == "builtin-two")

        // Deleting a phrase after upgrade removes its binding and keeps it unassigned on reload.
        try upgraded.delete("builtin-two")
        let reloaded = CommonPhraseStore(defaults: defaults, builtInData: data)
        #expect(reloaded.phrase(for: .home) == nil)
        #expect(reloaded.phrase(for: .ok) == nil)
    }

    @Test func reopeningSavedArchiveWithoutPowerBindingKeyBackfillsPowerDefaultOnce() throws {
        let defaults = EphemeralUserDefaults()
        let entries = [phrase("builtin-001"), phrase("builtin-011", text: "不对，再检查一下")]
        let builtIn = CommonPhraseArchive(
            entries: entries,
            bindings: ["ok": "builtin-001", "power": "builtin-011"],
            builtInIDs: ["builtin-001", "builtin-011"],
            builtInBindingKeys: ["ok", "power"]
        )
        let savedBeforeUpgrade = CommonPhraseArchive(
            entries: entries,
            bindings: ["ok": "builtin-001"],
            builtInIDs: ["builtin-001", "builtin-011"],
            builtInBindingKeys: ["ok"]
        )
        defaults.set(try JSONEncoder().encode(savedBeforeUpgrade), forKey: "commonPhrases.archive.v2")
        let data = try JSONEncoder().encode(builtIn)

        let upgraded = CommonPhraseStore(defaults: defaults, builtInData: data)
        #expect(upgraded.phrase(for: .ok)?.id == "builtin-001")
        #expect(upgraded.phrase(for: .power)?.id == "builtin-011")

        try upgraded.delete("builtin-011")
        let reloaded = CommonPhraseStore(defaults: defaults, builtInData: data)
        #expect(reloaded.phrase(for: .power) == nil)
    }

    @Test func switchingRemoteModelClearsUnsupportedEditorSelection() {
        #expect(CommonPhraseSettingsView.reconciledSelection(.youtube, for: .chromecastVoiceRemote) == .youtube)
        #expect(CommonPhraseSettingsView.reconciledSelection(.power, for: .chromecastVoiceRemote) == .power)
        #expect(CommonPhraseSettingsView.reconciledSelection(.youtube, for: .rc003) == nil)
        #expect(CommonPhraseSettingsView.reconciledSelection(.power, for: .rc003) == nil)
        #expect(CommonPhraseSettingsView.reconciledSelection(.home, for: .rc003) == .home)
        #expect(CommonPhraseSettingsView.reconciledSelection(.volumeUp, for: .t1Remote) == nil)
        #expect(CommonPhraseSettingsView.reconciledSelection(.power, for: .t1Remote) == nil)
        #expect(CommonPhraseSettingsView.reconciledSelection(.ok, for: nil) == .ok)
    }

    @Test func savedChromecastAssignmentIsNotOverwritten() throws {
        try run { store, defaults, data in
            try store.assign(.home, to: "builtin-one")
            let reopened = CommonPhraseStore(defaults: defaults, builtInData: data)
            #expect(reopened.phrase(for: .home)?.id == "builtin-one")
        }
    }

    @Test func archiveValidatesDeviceKeysAndRejectsNonPhraseKeys() throws {
        var archive = bundled
        for key in ["home", "mute", "menu", "tv", "volume_up", "volume_down", "youtube", "netflix", "power", "input"] {
            archive.bindings[key] = "builtin-one"
        }
        try archive.validate()
        for invalidKey in ["back", "play_pause"] {
            var bad = archive
            bad.bindings[invalidKey] = "builtin-one"
            #expect(throws: CommonPhraseStore.StoreError.self) { try bad.validate() }
        }
    }

    @Test func deviceButtonListsMatchEachRemoteLayout() {
        #expect(CommonPhraseStore.extraButtonRows(for: .chromecastVoiceRemote)
            == [[.home, .mute], [.youtube, .netflix], [.power, .input]])
        #expect(CommonPhraseStore.extraButtonRows(for: .googleStreamerVoiceRemote)
            == [[.mute, .home], [.youtube, .netflix], [.power, .star]])
        #expect(CommonPhraseStore.extraButtonRows(for: .rc001)
            == [[nil, .volumeUp], [.home, .volumeDown], [.menu, .tv]])
        #expect(CommonPhraseStore.extraButtonRows(for: .rc003)
            == [[nil, .volumeUp], [.home, .volumeDown], [.menu, .tv]])
        #expect(CommonPhraseStore.extraButtonRows(for: .t1Remote)
            == [[.mute, .home], [nil, .menu]])
        #expect(CommonPhraseStore.buttons(for: .chromecastVoiceRemote)
            == [.ok, .left, .up, .right, .down, .home, .mute, .youtube, .netflix, .power, .input])
        #expect(CommonPhraseStore.buttons(for: .googleStreamerVoiceRemote)
            == [.ok, .left, .up, .right, .down, .mute, .home, .youtube, .netflix, .power, .star])
        #expect(CommonPhraseStore.buttons(for: .rc003)
            == [.ok, .left, .up, .right, .down, .volumeUp, .home, .volumeDown, .menu, .tv])
        #expect(CommonPhraseStore.buttons(for: .t1Remote)
            == [.ok, .left, .up, .right, .down, .mute, .home, .menu])
        #expect(CommonPhraseStore.buttons(for: .appleSiriRemoteA2854) == CommonPhraseStore.baseButtons)
        #expect(CommonPhraseStore.buttons(for: nil) == CommonPhraseStore.baseButtons)
        #expect(CommonPhrasePanelView.size(forRows: CommonPhraseStore.extraButtonRows(for: nil)).height == 360)
        #expect(CommonPhrasePanelView.size(forRows: CommonPhraseStore.extraButtonRows(for: .t1Remote)).height == 550)
        #expect(CommonPhrasePanelView.size(forRows: CommonPhraseStore.extraButtonRows(for: .rc003)).height == 640)
        #expect(CommonPhrasePanelView.size(forRows: CommonPhraseStore.extraButtonRows(for: .chromecastVoiceRemote)).height == 640)
        #expect(CommonPhrasePanelView.size(forRows: CommonPhraseStore.extraButtonRows(for: .googleStreamerVoiceRemote)).height == 640)

        let gy3leMappings = AppSettings.defaultMappings(for: .googleStreamerVoiceRemote)
        #expect(gy3leMappings.parsedButtonBindings.count == 14)
        #expect(gy3leMappings.parsedButtonBindings[.star] == .playPause)
        #expect(gy3leMappings.parsedButtonBindings[.input] == nil)
        #expect(gy3leMappings.parsedApplicationButtonProfiles.keys.sorted()
            == [GoogleRemoteShared.defaultChromeBundleID, GoogleRemoteShared.defaultSafariBundleID].sorted())
        #expect(RemoteDeviceNamePolicy.isFactoryName("Google TV Remote", model: .googleStreamerVoiceRemote))
    }

    @Test func allPhraseButtonLocalizationKeysResolveInBothLanguages() throws {
        let defaults = EphemeralUserDefaults()
        let store = LocalizationStore(settings: AppSettings(defaults: defaults))
        for button in CommonPhraseStore.buttons {
            let key = "common_phrases.key.\(button.rawValue)"
            store.select(.english)
            #expect(store.text(key) != key)
            store.select(.simplifiedChinese)
            #expect(store.text(key) != key)
        }
    }

    @Test func deletingBundledPhraseStaysDeletedOnReload() throws {
        try run { store, defaults, data in
            try store.delete("builtin-one")
            let reopened = CommonPhraseStore(defaults: defaults, builtInData: data)
            #expect(reopened.archive.entries.map(\.id) == ["builtin-two"])
            #expect(reopened.phrase(for: .ok) == nil)
            #expect(reopened.phrase(for: .left) == nil)
        }
    }

    @Test func corruptedSavedArchiveFallsBackToBuiltInsAndKeepsBackup() throws {
        try run { _, defaults, data in
            defaults.set(Data("invalid-json".utf8), forKey: "commonPhrases.archive.v2")
            let broken = CommonPhraseStore(defaults: defaults, builtInData: data)
            #expect(broken.isAvailable && !broken.loadFailed)
            #expect(broken.phrase(for: .ok)?.id == "builtin-one")
            #expect(defaults.data(forKey: "commonPhrases.archive.v2") == nil)
            #expect(defaults.data(forKey: "commonPhrases.archive.v2.corrupt") == Data("invalid-json".utf8))
            let reopened = CommonPhraseStore(defaults: defaults, builtInData: data)
            #expect(reopened.isAvailable && !reopened.loadFailed)
            try broken.importData(data)
            #expect(broken.isAvailable && !broken.loadFailed)
            #expect(CommonPhraseStore(defaults: defaults, builtInData: data).phrase(for: .ok)?.id == "builtin-one")
        }
    }

    @Test func entryLimitRejectsAnAdditionalPhraseWithoutLosingExistingEntries() throws {
        try run { store, _, _ in
            let full = CommonPhraseArchive(entries: (0..<500).map { phrase("user-\($0)") }, bindings: [:])
            try store.importData(JSONEncoder().encode(full))
            let original = store.archive
            #expect(throws: CommonPhraseStore.StoreError.self) { try store.save(phrase("user-extra"), replacing: nil) }
            #expect(store.archive == original)
        }
    }
}

@Suite("Common phrase voice key")
@MainActor
struct CommonPhraseVoiceKeyTests {
    private func profile(_ model: RemoteModel) throws -> RemoteDeviceProfile {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let id = settings.registerBluetoothRemote(identifier: UUID(), model: model)
        return try #require(settings.remoteDeviceProfiles.first { $0.id == id })
    }

    @Test(arguments: [RemoteModel.chromecastVoiceRemote, .rc001, .rc003, .t1Remote])
    func supportedRemoteVoiceKeyTargetsItsOwnPanel(model: RemoteModel) throws {
        let remote = try profile(model)
        #expect(BridgeAppModel.commonPhraseVoiceKeySource(profile: remote, longRecordingRequested: false)
            == BridgeAppModel.commonPhraseHIDSource(remote.id))
        #expect(BridgeAppModel.commonPhraseVoiceKeySource(profile: remote, longRecordingRequested: true) == nil)
    }

    @Test(arguments: [RemoteModel.appleSiriRemoteA2854, .appleSiriRemoteA2540])
    func siriRemotesDoNotTargetVoiceKeyPanel(model: RemoteModel) throws {
        let other = try profile(model)
        #expect(BridgeAppModel.commonPhraseVoiceKeySource(profile: other, longRecordingRequested: false) == nil)
        #expect(BridgeAppModel.commonPhraseVoiceKeySource(profile: nil, longRecordingRequested: false) == nil)
    }

    @Test func sourceProfileResolvesModelButtonsEvenWhenAnotherRemoteIsSelected() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let xiaomiID = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let t1ID = settings.registerBluetoothRemote(identifier: UUID(), model: .t1Remote)
        settings.selectRemoteProfile(xiaomiID)

        #expect(BridgeAppModel.commonPhraseModel(
            forSource: BridgeAppModel.commonPhraseHIDSource(t1ID), settings: settings) == .t1Remote)
        #expect(BridgeAppModel.commonPhraseModel(
            forSource: BridgeAppModel.commonPhraseHIDSource(xiaomiID), settings: settings) == .rc003)
        #expect(BridgeAppModel.commonPhraseModel(forSource: "host_action", settings: settings) == .rc003)
    }

    @Test func hiddenPanelIgnoresVoiceKey() throws {
        let defaults = EphemeralUserDefaults()
        let data = try JSONEncoder().encode(CommonPhraseArchive(
            entries: [CommonPhrase(id: "builtin-one", text: "好的", label: "好的")], bindings: [:]))
        let controller = CommonPhraseController(store: CommonPhraseStore(defaults: defaults, builtInData: data))
        #expect(!controller.closeForVoiceKey(source: "hid:any"))
    }

    @Test(arguments: [RemoteModel.chromecastVoiceRemote, .rc003, .t1Remote])
    func openPanelClosesOnMatchingBluetoothVoiceKeyAndRejectsForeignSource(model: RemoteModel) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let bluetoothID = UUID()
        let profileID = settings.registerBluetoothRemote(identifier: bluetoothID, model: model)
        let resolvedProfileID = try #require(settings.profileID(forBluetoothIdentifier: bluetoothID))
        #expect(resolvedProfileID == profileID)
        let profile = try #require(settings.remoteDeviceProfiles.first { $0.id == resolvedProfileID })

        let data = try JSONEncoder().encode(CommonPhraseArchive(
            entries: [CommonPhrase(id: "builtin-one", text: "好的", label: "好的")], bindings: [:]))
        let controller = CommonPhraseController(
            store: CommonPhraseStore(defaults: defaults, builtInData: data),
            frontmostProcessID: { 12345 }
        )
        defer { controller.close(reason: "test_cleanup") }
        let hidSource = BridgeAppModel.commonPhraseHIDSource(profileID)
        #expect(controller.open(source: hidSource, model: model, localization: LocalizationStore(settings: settings)))
        #expect(controller.isVisible)
        #expect(!controller.closeForVoiceKey(source: "hid:\(UUID().uuidString)"))
        #expect(controller.isVisible)

        let voiceSource = try #require(BridgeAppModel.commonPhraseVoiceKeySource(
            profile: profile, longRecordingRequested: false))
        #expect(voiceSource == hidSource)
        #expect(controller.closeForVoiceKey(source: voiceSource))
        #expect(!controller.isVisible)
    }

    @Test(arguments: [RemoteModel.chromecastVoiceRemote, .rc003, .t1Remote])
    func bluetoothBridgeDidStartVoiceClosesOwningPanelWithoutStartingVoice(remoteModel: RemoteModel) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let ownerBluetoothID = UUID()
        let foreignBluetoothID = UUID()
        let ownerProfileID = settings.registerBluetoothRemote(identifier: ownerBluetoothID, model: remoteModel)
        _ = settings.registerBluetoothRemote(identifier: foreignBluetoothID, model: .rc001)
        let data = try JSONEncoder().encode(CommonPhraseArchive(
            entries: [CommonPhrase(id: "builtin-one", text: "好的", label: "好的")], bindings: [:]))
        let store = CommonPhraseStore(defaults: defaults, builtInData: data)
        let appModel = BridgeAppModel(settings: settings, commonPhraseStore: store)
        appModel.voiceKeyStateSetter = { _, _ in true }
        let ownerBridge = BluetoothRemoteBridge(settings: settings, delegate: appModel, targetIdentifier: ownerBluetoothID)
        let foreignBridge = BluetoothRemoteBridge(settings: settings, delegate: appModel, targetIdentifier: foreignBluetoothID)
        appModel.connections.bridges[ownerBluetoothID] = ownerBridge
        appModel.connections.bridges[foreignBluetoothID] = foreignBridge
        defer {
            appModel.commonPhrases.close(reason: "test_cleanup")
            ownerBridge.stop()
            foreignBridge.stop()
        }

        let ownerSource = BridgeAppModel.commonPhraseHIDSource(ownerProfileID)
        #expect(appModel.performInternalAction(.openCommonPhrases, source: ownerSource))
        #expect(appModel.commonPhrases.isVisible)

        // Long recording protects an active request instead of closing the panel.
        appModel.longRecordingRequested = true
        appModel.bluetoothBridgeDidStartVoice(ownerBridge)
        #expect(appModel.commonPhrases.isVisible)
        #expect(!appModel.voiceSession.isActive)
        #expect(appModel.voiceSession.pendingStart.identifier == nil)
        appModel.longRecordingRequested = false

        // Owning remote's ATVV voice start closes the panel without beginning a voice session.
        appModel.bluetoothBridgeDidStartVoice(ownerBridge)
        #expect(!appModel.commonPhrases.isVisible)
        #expect(!appModel.voiceSession.isActive)
        #expect(appModel.voiceSession.pendingStart.identifier == nil)

        // Foreign remote voice start must not close the owner's panel.
        #expect(appModel.performInternalAction(.openCommonPhrases, source: ownerSource))
        #expect(appModel.commonPhrases.isVisible)
        appModel.bluetoothBridgeDidStartVoice(foreignBridge)
        #expect(appModel.commonPhrases.isVisible)
        appModel.endVoiceSessionIfNeeded(flushAudio: false)
    }
}

@Suite("Common phrase input ownership")
struct CommonPhraseOwnershipTests {
    @Test func foreignRemoteCannotChooseOrReleaseOwnersPhrase() {
        var routing = CommonPhraseRouting()
        routing.open(source: "first", buttons: CommonPhraseStore.baseButtons)
        #expect(routing.handle(.up, phase: .press, source: "second") == .unhandled)
        #expect(routing.owner == "first")
        #expect(routing.handle(.up, phase: .press, source: "first") == .insert(.up))
        #expect(routing.handle(.up, phase: .press, source: "first") == .consumed)
        routing.close()
        #expect(routing.handle(.up, phase: .release, source: "second") == .unhandled)
        #expect(routing.handle(.up, phase: .release, source: "first") == .consumed)
        #expect(routing.handle(.up, phase: .release, source: "first") == .unhandled)
    }
    @Test func reopeningDoesNotLeakHeldReleaseFromPreviousOwner() {
        var routing = CommonPhraseRouting()
        routing.open(source: "first", buttons: CommonPhraseStore.baseButtons)
        #expect(routing.handle(.back, phase: .press, source: "first") == .close)
        routing.open(source: "second", buttons: CommonPhraseStore.baseButtons)
        routing.reset(source: "unrelated")
        #expect(routing.claims(.back, source: "first"))
        #expect(routing.handle(.back, phase: .release, source: "first") == .consumed)
        #expect(routing.owner == "second")
        #expect(routing.handle(.ok, phase: .press, source: "second") == .insert(.ok))
        routing.reset(source: "second")
        #expect(!routing.claims(.ok, source: "second"))
    }
    @Test(arguments: [RemoteButton.home, .tv, .volumeUp])
    func baseRemoteKeepsUnrelatedButtonsUnhandled(button: RemoteButton) {
        var routing = CommonPhraseRouting()
        routing.open(source: "first", buttons: CommonPhraseStore.baseButtons)
        #expect(!routing.claims(button, source: "first"))
        #expect(routing.handle(button, phase: .press, source: "first") == .unhandled)
        #expect(routing.owner == "first")
    }
    @Test func backButtonClosesPanelAcrossAllDevices() {
        for model in [RemoteModel.chromecastVoiceRemote, .rc003, .t1Remote] {
            var routing = CommonPhraseRouting()
            routing.open(source: "first", buttons: CommonPhraseStore.buttons(for: model))
            #expect(routing.claims(.back, source: "first"))
            #expect(routing.handle(.back, phase: .press, source: "first") == .close)
            #expect(routing.owner == nil)
            #expect(routing.handle(.back, phase: .release, source: "first") == .consumed)
        }
    }
    @Test func powerButtonClosesNonChromecastPanelsAndInsertsOnChromecast() {
        for model in [RemoteModel.rc001, .rc003, .t1Remote, .appleSiriRemoteA2854, nil] as [RemoteModel?] {
            var routing = CommonPhraseRouting()
            routing.open(source: "first", buttons: CommonPhraseStore.buttons(for: model))
            #expect(routing.claims(.power, source: "first"))
            #expect(routing.handle(.power, phase: .press, source: "first") == .close)
            #expect(routing.owner == nil)
            #expect(routing.handle(.power, phase: .release, source: "first") == .consumed)
        }
        var chromecastRouting = CommonPhraseRouting()
        chromecastRouting.open(source: "first", buttons: CommonPhraseStore.buttons(for: .chromecastVoiceRemote))
        #expect(chromecastRouting.claims(.power, source: "first"))
        #expect(chromecastRouting.handle(.power, phase: .press, source: "first") == .insert(.power))
        #expect(chromecastRouting.owner == nil)
        #expect(chromecastRouting.handle(.power, phase: .release, source: "first") == .consumed)
    }
    @Test @MainActor func openPanelHintReflectsWhetherPowerClosesOrInserts() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)
        let data = try JSONEncoder().encode(CommonPhraseArchive(
            entries: [CommonPhrase(id: "builtin-one", text: "好的", label: "好的")], bindings: [:]))
        let controller = CommonPhraseController(
            store: CommonPhraseStore(defaults: defaults, builtInData: data),
            frontmostProcessID: { 12345 }
        )
        defer { controller.close(reason: "test_cleanup") }

        #expect(controller.open(source: "test", model: .chromecastVoiceRemote, localization: localization))
        #expect(controller.messageKey == "common_phrases.panel_hint_back_voice")
        for model in [RemoteModel.rc003, .t1Remote, nil] as [RemoteModel?] {
            controller.close(reason: "test_reset")
            #expect(controller.open(source: "test", model: model, localization: localization))
            #expect(controller.messageKey == "common_phrases.panel_hint")
        }

        localization.select(.english)
        let english = localization.text("common_phrases.panel_hint_back_voice")
        #expect(english != "common_phrases.panel_hint_back_voice")
        #expect(!english.contains("Power"))

        localization.select(.simplifiedChinese)
        let chinese = localization.text("common_phrases.panel_hint_back_voice")
        #expect(chinese != "common_phrases.panel_hint_back_voice")
        #expect(!chinese.contains("电源"))
    }
    @Test(arguments: CommonPhraseStore.extraButtons(for: .chromecastVoiceRemote))
    func chromecastKeysInsertWhenPanelIsOpen(button: RemoteButton) {
        var routing = CommonPhraseRouting()
        routing.open(source: "first", buttons: CommonPhraseStore.buttons(for: .chromecastVoiceRemote))
        #expect(routing.claims(button, source: "first"))
        #expect(routing.handle(button, phase: .press, source: "first") == .insert(button))
        #expect(routing.handle(button, phase: .release, source: "first") == .consumed)
    }
    @Test(arguments: CommonPhraseStore.extraButtons(for: .rc003))
    func xiaomiKeysInsertWhenPanelIsOpen(button: RemoteButton) {
        var routing = CommonPhraseRouting()
        routing.open(source: "first", buttons: CommonPhraseStore.buttons(for: .rc003))
        #expect(routing.claims(button, source: "first"))
        #expect(routing.handle(button, phase: .press, source: "first") == .insert(button))
        #expect(routing.handle(button, phase: .release, source: "first") == .consumed)
    }
    @Test(arguments: CommonPhraseStore.extraButtons(for: .t1Remote))
    func t1KeysInsertWhenPanelIsOpen(button: RemoteButton) {
        var routing = CommonPhraseRouting()
        routing.open(source: "first", buttons: CommonPhraseStore.buttons(for: .t1Remote))
        #expect(routing.claims(button, source: "first"))
        #expect(routing.handle(button, phase: .press, source: "first") == .insert(button))
        #expect(routing.handle(button, phase: .release, source: "first") == .consumed)
    }
    @Test(arguments: [RemoteButton.volumeUp, .volumeDown])
    func chromecastAndT1VolumeKeysStayUnhandled(button: RemoteButton) {
        for model in [RemoteModel.chromecastVoiceRemote, .t1Remote] {
            var routing = CommonPhraseRouting()
            routing.open(source: "first", buttons: CommonPhraseStore.buttons(for: model))
            #expect(!routing.claims(button, source: "first"))
            #expect(routing.handle(button, phase: .press, source: "first") == .unhandled)
            #expect(routing.owner == "first")
        }
    }

    @Test @MainActor func commonPhraseMappingRowGroupsEditButtonWithOpenPanelAction() {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let localization = LocalizationStore(settings: settings)

        localization.select(.english)
        #expect(ButtonAction.openCommonPhrases.displayName(using: localization) == "Open Common Phrases Panel")
        #expect(localization.text("common_phrases.adjust") == "Edit Common Phrases")
        #expect(localization.text("common_phrases.settings_hint").contains("Open Common Phrases Panel"))
        #expect(localization.text("common_phrases.error.target_changed").contains("Open Common Phrases Panel"))

        localization.select(.simplifiedChinese)
        #expect(ButtonAction.openCommonPhrases.displayName(using: localization) == "打开常用语快捷面板")
        #expect(localization.text("common_phrases.adjust") == "编辑常用语")
        #expect(localization.text("common_phrases.settings_hint").contains("打开常用语快捷面板"))
        #expect(localization.text("common_phrases.error.target_changed").contains("打开常用语快捷面板"))

        #expect(
            CommonPhrasesActionRow.layoutGroups(for: [.openCommonPhrases, .textSnippet]) ==
                .init(showsOpenWithEdit: true, showsDirectSnippet: true)
        )
        #expect(
            CommonPhrasesActionRow.layoutGroups(for: [.openCommonPhrases]) ==
                .init(showsOpenWithEdit: true, showsDirectSnippet: false)
        )
        #expect(
            CommonPhrasesActionRow.layoutGroups(for: [.textSnippet]) ==
                .init(showsOpenWithEdit: false, showsDirectSnippet: true)
        )

        for language in [AppLanguage.simplifiedChinese, .english] {
            localization.select(language)
            let row = CommonPhrasesActionRow(
                actions: [.openCommonPhrases, .textSnippet],
                selectedAction: .openCommonPhrases,
                onSelect: { _ in },
                onEditCommonPhrases: {}
            )
            .padding(16)
            .environmentObject(localization)

            let controller = NSHostingController(rootView: row)
            controller.view.layoutSubtreeIfNeeded()
            #expect(controller.view.fittingSize.width > 0)
            #expect(controller.view.fittingSize.height >= 34)
        }
    }
}

@Suite("Common phrase file size limits")
struct CommonPhraseFileLimitTests {
    @Test func phraseFileReadEnforcesLimitBeforeDecoding() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 32, count: CommonPhraseStore.maximumImportBytes + 1).write(to: url)
        #expect(throws: CommonPhraseFileReader.ReadError.self) { try CommonPhraseStore.readImport(from: url) }
        let archive = CommonPhraseArchive(entries: [CommonPhrase(id: "test", text: "测试",
            label: "测试")], bindings: ["ok": "test"])
        try JSONEncoder().encode(archive).write(to: url)
        #expect(try CommonPhraseStore.readImport(from: url) == archive)
        try Data(repeating: 0, count: 12).write(to: url)
        #expect(throws: Error.self) { try CommonPhraseStore.readImport(from: url) }
    }

    @Test func boundedReaderAcceptsExactLimitAndRejectsOneExtraByte() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 7, count: 128).write(to: url)
        #expect(try CommonPhraseFileReader.read(from: url, maximumBytes: 128).count == 128)
        #expect(throws: CommonPhraseFileReader.ReadError.self) { try CommonPhraseFileReader.read(from: url, maximumBytes: 127) }
    }
}
