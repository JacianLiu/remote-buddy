import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Voice destination asynchronous boundaries")
@MainActor
struct DestinationCoordinationTests {
    private func field(
        _ app: String = "editor",
        role: String = "AXTextArea",
        editable: Bool = true,
        secure: Bool = false
    ) -> VoiceInputDestinationSnapshot {
        VoiceInputDestinationSnapshot(
            bundleIdentifier: app,
            role: role,
            subrole: "",
            enabled: true,
            editable: editable,
            protectedContent: false,
            semanticText: "Composer",
            secureInputEnabled: secure
        )
    }

    @Test func directAsyncValidationPublishesResultBeforeCompletionAndIgnoresLateReplies() {
        for sensitive in [false, true] {
            let clock = ControlledTestScheduler()
            var replies: [(VoiceInputDestinationSnapshot) -> Void] = []
            var states: [VoiceInputDestinationState] = []
            var results: [VoiceInputDestinationWaitResult] = []
            let coordinator = VoiceInputDestinationCoordinator(
                schedule: clock.voiceSchedule,
                querySnapshot: { replies.append($0) },
                onStateChange: { states.append($0) }
            )
            _ = coordinator.waitUntilReady {
                #expect(states.count == 1)
                results.append($0)
            }
            let snapshot = VoiceInputDestinationSnapshot(
                bundleIdentifier: "editor",
                role: "AXTextArea",
                subrole: "",
                enabled: true,
                editable: true,
                protectedContent: sensitive,
                semanticText: "Composer"
            )
            replies[0](snapshot)
            #expect(states == [sensitive ? .cancelled(.sensitiveDestination) : .ready])
            #expect(results == [sensitive ? .cancelled(.sensitiveDestination) : .ready])
            replies[0](snapshot)
            for task in clock.tasks { task.fire(includingCancelled: true) }
            #expect(states.count == 1 && results.count == 1)
        }
    }

    @Test func directAsyncTimeoutPublishesOnceAndCancellationStaysSilent() {
        for cancelled in [false, true] {
            let clock = ControlledTestScheduler()
            var replies: [(VoiceInputDestinationSnapshot) -> Void] = []
            var states: [VoiceInputDestinationState] = []
            var results: [VoiceInputDestinationWaitResult] = []
            let coordinator = VoiceInputDestinationCoordinator(
                schedule: clock.voiceSchedule,
                querySnapshot: { replies.append($0) },
                onStateChange: { states.append($0) }
            )
            let waiting = coordinator.waitUntilReady { results.append($0) }
            if cancelled, case let .waiting(task) = waiting { task.cancel() }
            clock.fire(afterMilliseconds: 5000)
            replies[0](field())
            for task in clock.tasks { task.fire(includingCancelled: true) }
            #expect(states == (cancelled ? [] : [.cancelled(.timedOut)]))
            #expect(results == (cancelled ? [] : [.cancelled(.timedOut)]))
        }
    }

    @Test func shutdownCancelsInFlightDirectValidationSilently() {
        let clock = ControlledTestScheduler()
        var replies: [(VoiceInputDestinationSnapshot) -> Void] = []
        var states: [VoiceInputDestinationState] = []
        var results: [VoiceInputDestinationWaitResult] = []
        let coordinator = VoiceInputDestinationCoordinator(
            schedule: clock.voiceSchedule,
            querySnapshot: { replies.append($0) },
            onStateChange: { states.append($0) }
        )
        _ = coordinator.waitUntilReady { results.append($0) }
        #expect(clock.activeCount == 1)
        coordinator.shutdown()
        #expect(clock.activeCount == 0)
        clock.fire(afterMilliseconds: 5000)
        replies[0](field())
        #expect(states.isEmpty)
        #expect(results.isEmpty)
    }

    @Test func directValidationAllowsNonEditableWindowsWhileBlockingSensitiveFields() {
        let clock = ControlledTestScheduler()
        let windowCoordinator = VoiceInputDestinationCoordinator(
            schedule: clock.voiceSchedule,
            snapshot: { field("com.tencent.xinWeChat", role: "AXWindow", editable: false) }
        )
        let windowResult = windowCoordinator.waitUntilReady { _ in
            Issue.record("Synchronous snapshot validation should return immediately")
        }
        guard case .immediate = windowResult else {
            Issue.record("Expected immediate readiness for non-sensitive AXWindow, got \(windowResult)")
            return
        }

        for sensitiveSnapshot in [
            field("com.tencent.xinWeChat", role: "AXWindow", editable: false, secure: true),
            VoiceInputDestinationSnapshot(
                bundleIdentifier: "com.tencent.xinWeChat",
                role: "AXSecureTextField",
                subrole: "AXSecureTextField",
                enabled: true,
                editable: false,
                protectedContent: true,
                semanticText: ""
            ),
        ] {
            var states: [VoiceInputDestinationState] = []
            let coordinator = VoiceInputDestinationCoordinator(
                schedule: clock.voiceSchedule,
                snapshot: { sensitiveSnapshot },
                onStateChange: { states.append($0) }
            )
            let result = coordinator.waitUntilReady { _ in
                Issue.record("Synchronous sensitive rejection should return immediately")
            }
            guard case .cancelled(.sensitiveDestination) = result else {
                Issue.record("Expected sensitiveDestination cancellation, got \(result)")
                continue
            }
            #expect(states == [.cancelled(.sensitiveDestination)])
        }
    }

    @Test func openingWeChatDoesNotBlockSubsequentVoiceDestinationValidationInTapMode() {
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        settings.voiceTapModeEnabled = true
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let clock = ControlledTestScheduler()
        model.voiceInputDestinationCoordinator = VoiceInputDestinationCoordinator(
            schedule: clock.voiceSchedule,
            snapshot: {
                VoiceInputDestinationSnapshot(
                    bundleIdentifier: PresetApplication.weChat.bundleIdentifier,
                    role: "AXWindow",
                    subrole: "",
                    enabled: true,
                    editable: false,
                    protectedContent: false,
                    semanticText: ""
                )
            }
        )

        var openedURLs: [URL] = []
        let handled = model.performExternalConfiguredAction(
            ConfiguredButtonAction(action: .openWeChat, shortcut: nil),
            presetApplicationURL: { bundleID in
                bundleID == PresetApplication.weChat.bundleIdentifier
                    ? URL(fileURLWithPath: "/Applications/WeChat.app")
                    : nil
            },
            presetApplicationOpener: { url, _, completion in
                openedURLs.append(url)
                completion(4242, nil)
            }
        )
        #expect(handled)
        #expect(openedURLs == [URL(fileURLWithPath: "/Applications/WeChat.app")])

        let waitResult = model.voiceInputDestinationCoordinator.waitUntilReady { _ in
            Issue.record("Voice readiness should not wait on prior app-launch actions")
        }
        guard case .immediate = waitResult else {
            Issue.record("Expected immediate readiness after opening WeChat, got \(waitResult)")
            return
        }
        #expect(clock.activeCount == 0)
    }
}

@Suite("Sensitive bank card destination filtering")
@MainActor
struct SensitiveDestinationFilterTests {
    @Test func bankCardMetadataIsSensitiveAcrossInsertionAndVoiceDestinations() {
        for text in ["银行卡号码", "借记卡", "信用卡"] {
            #expect(!CommonPhraseInserter.permitsInsertion(role: "AXTextField", subrole: "",
                enabled: true, protectedContent: false, identifier: text))
            #expect(VoiceInputDestinationSnapshot(bundleIdentifier: "editor", role: "AXTextField", subrole: "",
                enabled: true, editable: true, protectedContent: false, semanticText: text).isSensitiveDestination)
        }
    }
}
