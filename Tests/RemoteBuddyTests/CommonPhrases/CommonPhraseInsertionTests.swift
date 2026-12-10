import AppKit
import Testing
@testable import RemoteBuddy

@Suite("Common phrase accessible insertion")
@MainActor
struct CommonPhraseInsertionTests {
    @Test func successfulInsertionNeverTouchesClipboard() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("original secret", forType: .string)
        let change = board.changeCount
        var calls: [(String, pid_t)] = []
        var reply: ((CommonPhraseInserter.WriteResult) -> Void)?
        var result: String?
        let inserter = CommonPhraseInserter(write: { text, pid, completion in
            calls.append((text, pid)); reply = completion
        }, logger: { _ in })
        inserter.insert("phrase", into: 100) { result = $0 }
        #expect(calls.count == 1)
        #expect(calls[0].0 == "phrase")
        #expect(calls[0].1 == 100)
        #expect(result == nil)
        reply?(.inserted)
        #expect(result == "common_phrases.inserted")
        #expect(board.changeCount == change)
        #expect(board.string(forType: .string) == "original secret")
    }

    @Test func pasteSubmissionIsNotReportedAsConfirmedTextInsertion() {
        var result: String?
        let inserter = CommonPhraseInserter(write: { _, _, done in done(.pasteSubmitted) }, logger: { _ in })
        inserter.insert("phrase", into: 100) { result = $0 }
        #expect(result == "common_phrases.paste_submitted")
    }

    @Test func unavailableTargetReportsFailureWithoutSendingPaste() {
        var result: String?
        let inserter = CommonPhraseInserter(write: { _, _, completion in
            completion(.failed("input_unavailable"))
        }, logger: { _ in })
        inserter.insert("phrase", into: 100) { result = $0 }
        #expect(result == "common_phrases.error.input_unavailable")
    }

    @Test func cancellationDropsQueuedRequestsAndLetsActiveInsertionFinish() {
        var replies: [(CommonPhraseInserter.WriteResult) -> Void] = []
        var texts: [String] = []
        var results: [String: String] = [:]
        let inserter = CommonPhraseInserter(write: { text, _, completion in
            texts.append(text); replies.append(completion)
        }, logger: { _ in })
        inserter.insert("first", into: 100) { results["first"] = $0 }
        inserter.insert("second", into: 100) { results["second"] = $0 }
        inserter.cancelPending()
        #expect(results["second"] == "common_phrases.error.cancelled")
        #expect(texts == ["first"])
        replies[0](.inserted)
        #expect(results["first"] == "common_phrases.inserted")
    }

    @Test func consecutiveInsertionsCompleteInOrder() {
        var replies: [(CommonPhraseInserter.WriteResult) -> Void] = []
        var texts: [String] = []
        var results: [String] = []
        let inserter = CommonPhraseInserter(write: { text, _, completion in
            texts.append(text); replies.append(completion)
        }, logger: { _ in })
        inserter.insert("first", into: 100) { results.append($0) }
        inserter.insert("second", into: 100) { results.append($0) }
        #expect(texts == ["first"])
        replies[0](.inserted)
        #expect(texts == ["first", "second"])
        replies[1](.failed("target_changed"))
        #expect(results == ["common_phrases.inserted", "common_phrases.error.target_changed"])
    }

    @Test func codexComposerUsesPasteEvenWithoutWebOrElectronMetadata() {
        // Its AX selected-text write can return success without updating the
        // composer. Use the application's normal paste handler instead.
        #expect(CommonPhraseInserter.prefersPaste(bundleIdentifier: "com.openai.codex",
            electron: false, webContent: false))
        #expect(!CommonPhraseInserter.prefersPaste(bundleIdentifier: "com.apple.TextEdit",
            electron: false, webContent: false))
    }

    @Test func sublimeCustomBufferUsesPasteWithoutAllowingArbitraryWindows() {
        #expect(CommonPhraseInserter.permitsWindowEditor(bundleIdentifier: "com.sublimetext.4",
            role: kAXWindowRole, subrole: kAXStandardWindowSubrole))
        for (bundle, role, subrole) in [
            ("com.google.Chrome", kAXWindowRole, kAXStandardWindowSubrole),
            ("com.sublimetext.4", kAXWindowRole, kAXDialogSubrole),
            ("com.sublimetext.4", kAXTextFieldRole, kAXSecureTextFieldSubrole)
        ] {
            #expect(!CommonPhraseInserter.permitsWindowEditor(bundleIdentifier: bundle, role: role, subrole: subrole))
        }
        #expect(CommonPhraseInserter.prefersPaste(bundleIdentifier: "com.sublimetext.4", electron: false, webContent: false))
    }

    @Test func secureFieldMetadataBlocksInsertionButOrdinaryFieldsRemainAvailable() {
        func permits(subrole: String = "", enabled: Bool = true, protected: Bool = false,
                     identifier: String = "") -> Bool {
            CommonPhraseInserter.permitsInsertion(role: kAXTextFieldRole, subrole: subrole,
                enabled: enabled, protectedContent: protected, identifier: identifier)
        }
        #expect(permits())
        #expect(!permits(subrole: kAXSecureTextFieldSubrole))
        #expect(!permits(protected: true))
        #expect(!permits(enabled: false))
        #expect(!permits(identifier: "api_key"))
        for semanticText in ["密码", "输入口令", "信用卡号码", "Credit Card", "Passcode", "API Key"] {
            #expect(!permits(identifier: semanticText))
        }
        #expect(!CommonPhraseInserter.permitsInsertion(role: kAXTextFieldRole, subrole: "",
            enabled: true, protectedContent: false, identifier: "Composer", secureInputEnabled: true))
    }

    @Test func directTextInsertionSkipsPanelClosesOpenPanelAndChecksTargetPID() throws {
        let defaults = EphemeralUserDefaults()
        let bundled = CommonPhraseArchive(
            entries: [CommonPhrase(id: "builtin-one", text: "测试", label: "标签")],
            bindings: ["ok": "builtin-one"]
        )
        let store = CommonPhraseStore(defaults: defaults, builtInData: try JSONEncoder().encode(bundled))
        var writes: [(String, pid_t)] = []
        var pendingReply: ((CommonPhraseInserter.WriteResult) -> Void)?
        let inserter = CommonPhraseInserter(write: { text, pid, completion in
            writes.append((text, pid))
            pendingReply = completion
        }, logger: { _ in })

        var frontPID: pid_t? = 4242
        let controller = CommonPhraseController(
            store: store,
            inserter: inserter,
            frontmostProcessID: { frontPID }
        )
        defer { controller.close(reason: "test_cleanup") }

        var directResults: [String] = []
        #expect(controller.insertDirectText("直出短语") { directResults.append($0) })
        #expect(!controller.isVisible)
        #expect(writes.count == 1)
        #expect(writes[0].0 == "直出短语")
        #expect(writes[0].1 == 4242)
        pendingReply?(.inserted)
        #expect(directResults == ["common_phrases.inserted"])

        // Opening the panel first and then invoking direct insertion closes the panel before inserting.
        let settings = AppSettings(defaults: defaults)
        let localization = LocalizationStore(settings: settings)
        #expect(controller.open(source: "hid:test", model: .rc003, localization: localization))
        #expect(controller.isVisible)
        #expect(controller.insertDirectText("第二条") { directResults.append($0) })
        #expect(!controller.isVisible)
        pendingReply?(.pasteSubmitted)
        #expect(directResults == ["common_phrases.inserted", "common_phrases.paste_submitted"])

        // Missing frontmost target process fails immediately without writing.
        frontPID = nil
        #expect(!controller.insertDirectText("第三条") { directResults.append($0) })
        #expect(writes.count == 2)
    }

    @Test func directTextInsertionDeliversCompletionAndCancellationAcrossPanelGenerationChanges() throws {
        let defaults = EphemeralUserDefaults()
        let bundled = CommonPhraseArchive(
            entries: [CommonPhrase(id: "builtin-one", text: "测试", label: "标签")],
            bindings: ["ok": "builtin-one"]
        )
        let store = CommonPhraseStore(defaults: defaults, builtInData: try JSONEncoder().encode(bundled))
        var replies: [(CommonPhraseInserter.WriteResult) -> Void] = []
        let inserter = CommonPhraseInserter(write: { _, _, completion in
            replies.append(completion)
        }, logger: { _ in })

        let controller = CommonPhraseController(
            store: store,
            inserter: inserter,
            frontmostProcessID: { 4242 }
        )
        defer { controller.close(reason: "test_cleanup") }

        var firstResult: String?
        var secondResult: String?
        #expect(controller.insertDirectText("进行中短语") { firstResult = $0 })
        #expect(controller.insertDirectText("排队中短语") { secondResult = $0 })

        // Opening and closing the panel from another source increments generation and cancels queued items,
        // yet both the cancelled item and the in-flight item must still deliver their completions.
        let localization = LocalizationStore(settings: AppSettings(defaults: defaults))
        #expect(controller.open(source: "hid:other-remote", model: .rc003, localization: localization))
        controller.close(reason: "back")

        #expect(secondResult == "common_phrases.error.cancelled")
        #expect(replies.count == 1)
        replies[0](.inserted)
        #expect(firstResult == "common_phrases.inserted")
    }
}
