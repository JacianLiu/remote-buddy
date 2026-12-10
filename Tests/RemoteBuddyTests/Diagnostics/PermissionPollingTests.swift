import AppKit
import Foundation
import SwiftUI
import Testing
@testable import RemoteBuddy

@Suite("Shared permission polling")
struct PermissionPollingTests {
    @Test func settingsPollOnlyWhilePermissionOrRecoveryIsPending() {
        #expect(!SettingsPermissionPollingPolicy.needsPolling(bluetoothGranted: true,
            inputMonitoringGranted: true, accessibilityGranted: true, postEventAccessGranted: true,
            hasRuntimeIssue: false))
        #expect(SettingsPermissionPollingPolicy.needsPolling(bluetoothGranted: true,
            inputMonitoringGranted: true, accessibilityGranted: true, postEventAccessGranted: false,
            hasRuntimeIssue: false))
        #expect(SettingsPermissionPollingPolicy.needsPolling(bluetoothGranted: true,
            inputMonitoringGranted: true, accessibilityGranted: true, postEventAccessGranted: true,
            hasRuntimeIssue: true))
    }

    @Test func bluetoothPermissionRequestRetainsManagerOnlyWhileDecisionIsPending() {
        #expect(BluetoothPermissionPrompt.awaitsDecision(.notDetermined))
        #expect(!BluetoothPermissionPrompt.awaitsDecision(.allowedAlways))
        #expect(!BluetoothPermissionPrompt.awaitsDecision(.denied))
        #expect(!BluetoothPermissionPrompt.awaitsDecision(.restricted))
    }

    @Test func onboardingPollsOnlyForPendingPermissionsOrStepMonitoring() {
        #expect(OnboardingPermissionPollingPolicy.interval(step: .permissions, source: .unselected,
            permissionsReady: false) == 1)
        #expect(OnboardingPermissionPollingPolicy.interval(step: .permissions, source: .unselected,
            permissionsReady: true) == nil)
        #expect(OnboardingPermissionPollingPolicy.interval(step: .controls, source: .chromecastRemote,
            permissionsReady: true) == 5)
        #expect(OnboardingPermissionPollingPolicy.interval(step: .voiceTool, source: .unselected,
            permissionsReady: true) == 5)
        #expect(OnboardingPermissionPollingPolicy.interval(step: .voiceTest, source: .chromecastRemote,
            permissionsReady: true) == nil)
    }

    @Test func secureInputRecoveryIsScopedToTheStepDeviceAndAttempt() {
        let request = OnboardingSecureInputRecoveryRequest(step: .remote, source: .xiaomiRemote)
        #expect(request.matches(step: .remote, source: .xiaomiRemote))
        #expect(!request.matches(step: .controls, source: .xiaomiRemote))
        #expect(!request.matches(step: .remote, source: .t1Remote))
        #expect(request != OnboardingSecureInputRecoveryRequest(step: .remote, source: .xiaomiRemote))
    }

    @Test func subscribersShareOneTimerAndLastCancellationStopsIt() {
        let clock = ControlledTestScheduler()
        var granted = true
        var evaluations = 0
        var firstValues: [Bool] = []
        var secondValues: [Bool] = []
        let poll = HIDPermissionPoll(scheduler: clock,
            permissionEvaluator: { evaluations += 1; return granted }, logger: { _ in })
        let first = poll.subscribe { firstValues.append($0) }
        var second: HIDPermissionPoll.Subscription? = poll.subscribe { secondValues.append($0) }
        #expect(clock.activeCount == 1)
        clock.fire(afterMilliseconds: HIDRemoteTiming.permissionPollMilliseconds)
        #expect(evaluations == 1)
        #expect(firstValues == [true] && secondValues == [true])
        first.cancel()
        first.cancel()
        granted = false
        clock.fire(afterMilliseconds: HIDRemoteTiming.permissionPollMilliseconds)
        #expect(evaluations == 2)
        #expect(firstValues == [true] && secondValues == [true, false])
        #expect(second != nil)
        second = nil
        #expect(clock.activeCount == 0)
        clock.tasks[0].fire(includingCancelled: true)
        #expect(evaluations == 2)
        let restarted = poll.subscribe { firstValues.append($0) }
        #expect(clock.activeCount == 1)
        clock.fire(afterMilliseconds: HIDRemoteTiming.permissionPollMilliseconds)
        #expect(firstValues == [true, false])
        restarted.cancel()
    }

    @Test func subscriberCanCancelItselfWithoutLockReentry() {
        let clock = ControlledTestScheduler()
        let poll = HIDPermissionPoll(scheduler: clock, permissionEvaluator: { false }, logger: { _ in })
        var calls = 0
        var subscription: HIDPermissionPoll.Subscription?
        subscription = poll.subscribe { _ in calls += 1; subscription?.cancel() }
        clock.fire(afterMilliseconds: HIDRemoteTiming.permissionPollMilliseconds)
        #expect(calls == 1)
        #expect(clock.activeCount == 0)
        clock.tasks[0].fire(includingCancelled: true)
        #expect(calls == 1)
        subscription = nil
    }

    @Test func subscriptionKeepsOwnerAliveUntilCancelledThenReleasesIt() {
        let clock = ControlledTestScheduler()
        var poll: HIDPermissionPoll? = HIDPermissionPoll(scheduler: clock,
            permissionEvaluator: { true }, logger: { _ in })
        weak let owner = poll
        let subscription = poll!.subscribe { _ in }
        poll = nil
        #expect(owner != nil)
        subscription.cancel()
        #expect(owner == nil)
        #expect(clock.activeCount == 0)
    }

    @Test func acknowledgedWriteIgnoresStaleTimeoutFromPreviousCommand() {
        let clock = ControlledTestScheduler()
        var sent: [Data] = []
        var failures = 0
        let queue = AcknowledgedBluetoothWriteQueue(scheduler: clock,
            send: { sent.append($0) }, onFailure: { failures += 1 })
        #expect(queue.enqueue(Data([1])))
        #expect(queue.enqueue(Data([2])))
        let firstTimeout = clock.tasks[0]
        queue.acknowledge(success: true)
        #expect(sent == [Data([1]), Data([2])])
        firstTimeout.fire(includingCancelled: true)
        #expect(failures == 0)
        #expect(clock.activeCount == 1)
        clock.fire(afterMilliseconds: 5_000)
        #expect(failures == 1)
        firstTimeout.fire(includingCancelled: true)
        #expect(failures == 1)
        #expect(queue.enqueue(Data([3])))
        queue.acknowledge(success: true)
        #expect(clock.activeCount == 0)
    }

    @Test func permissionsGrantedRequiresInputMonitoringAccessibilityAndPostEventAccess() {
        #expect(HIDPermissionPoll.permissionsGranted(
            inputMonitoring: true, accessibility: true, postEventAccess: true
        ))
        #expect(!HIDPermissionPoll.permissionsGranted(
            inputMonitoring: true, accessibility: true, postEventAccess: false
        ))
        #expect(!HIDPermissionPoll.permissionsGranted(
            inputMonitoring: true, accessibility: false, postEventAccess: true
        ))
        #expect(!HIDPermissionPoll.permissionsGranted(
            inputMonitoring: false, accessibility: true, postEventAccess: true
        ))
    }

    @Test @MainActor func settingsPollingSkipsIntegrationAvailabilityWhileActivationAndSectionSwitchCheckIt() async throws {
        _ = NSApplication.shared
        let settings = AppSettings(defaults: EphemeralUserDefaults())
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        var availabilityChecks = 0
        model.voiceToolAvailabilityChecker = { _ in
            availabilityChecks += 1
            return .available
        }

        let localization = LocalizationStore(settings: settings)
        let settingsView = SettingsView(
            model: model,
            updateInformation: UpdateInformationStore(),
            initialSection: .general
        )
        #expect(availabilityChecks == 1)

        let controller = NSHostingController(rootView: settingsView.environmentObject(localization))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1020, height: 772),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        defer {
            window.contentViewController = nil
            window.close()
        }
        window.contentView?.layoutSubtreeIfNeeded()

        try await waitForTestCondition("initial appear and section task check integration availability") {
            availabilityChecks >= 2
        }

        let countBeforePolling = availabilityChecks
        settingsView.refreshPermissionStates(trigger: .polling)
        #expect(!SettingsPermissionRefreshTrigger.polling.includesIntegrationAvailability)
        #expect(availabilityChecks == countBeforePolling)

        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try await waitForTestCondition("applicationDidBecomeActiveNotification refreshes integration availability") {
            availabilityChecks > countBeforePolling
        }

        let countBeforeSectionSwitch = availabilityChecks
        model.requestedSettingsSection = .permissions
        try await waitForTestCondition("section switch refreshes integration availability") {
            availabilityChecks > countBeforeSectionSwitch
        }
    }
}
