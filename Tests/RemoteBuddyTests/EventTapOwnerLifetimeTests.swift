import CoreGraphics
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("EventTap owner lifetime")
struct EventTapOwnerLifetimeTests {
    @Test func releaseNilPortAndSourceDrainsImmediately() {
        #expect(EventTapPort.release(port: nil, source: nil))
    }

    @Test func suppressorReleasesRetainedOwnerWhenPortDrains() {
        weak var weakSuppressor: KeyboardEventSuppressor?
        do {
            let suppressor = KeyboardEventSuppressor(uptime: { 0 }, releasePort: { _, _ in true })
            weakSuppressor = suppressor
            suppressor.installSimulatedRetainedOwnerForTesting()
            #expect(weakSuppressor != nil)
            suppressor.stop()
        }
        #expect(weakSuppressor == nil)
    }

    @Test func suppressorRetainsOwnerOnFallbackWhenPortReleaseTimesOut() {
        var fallbackRetainedObject: AnyObject?
        weak var weakSuppressor: KeyboardEventSuppressor?
        do {
            let suppressor = KeyboardEventSuppressor(uptime: { 0 }, releasePort: { _, _ in false })
            weakSuppressor = suppressor
            suppressor.installSimulatedRetainedOwnerForTesting()
            suppressor.stop()
            // Keep a strong handle in test scope only long enough to clean up the intentional
            // fallback retain after asserting it survived scope exit.
            fallbackRetainedObject = weakSuppressor
        }
        #expect(weakSuppressor != nil)
        if let leakedOwner = fallbackRetainedObject as? KeyboardEventSuppressor {
            Unmanaged.passUnretained(leakedOwner).release()
            fallbackRetainedObject = nil
        }
        #expect(weakSuppressor == nil)
    }

    @Test func captureMonitorReleasesRetainedOwnerWhenPortDrains() {
        weak var weakMonitor: ShortcutCaptureMonitor?
        do {
            let monitor = ShortcutCaptureMonitor(
                onCapture: { _ in },
                releasePort: { _, _ in true }
            )
            weakMonitor = monitor
            monitor.installSimulatedRetainedOwnerForTesting()
            #expect(weakMonitor != nil)
            monitor.stop()
        }
        #expect(weakMonitor == nil)
    }

    @Test func captureMonitorRetainsOwnerOnFallbackWhenPortReleaseTimesOut() {
        var fallbackRetainedObject: AnyObject?
        weak var weakMonitor: ShortcutCaptureMonitor?
        do {
            let monitor = ShortcutCaptureMonitor(
                onCapture: { _ in },
                releasePort: { _, _ in false }
            )
            weakMonitor = monitor
            monitor.installSimulatedRetainedOwnerForTesting()
            monitor.stop()
            fallbackRetainedObject = weakMonitor
        }
        #expect(weakMonitor != nil)
        if let leakedOwner = fallbackRetainedObject as? ShortcutCaptureMonitor {
            Unmanaged.passUnretained(leakedOwner).release()
            fallbackRetainedObject = nil
        }
        #expect(weakMonitor == nil)
    }

    @Test func suppressorUsesInMemoryRunningStateInTestProcess() {
        var granted = false
        var releasedNonNilPort = false
        let suppressor = KeyboardEventSuppressor(
            uptime: { 0 },
            permissionsGranted: { granted },
            releasePort: { port, source in
                if port != nil || source != nil { releasedNonNilPort = true }
                return true
            }
        )

        #expect(!suppressor.start())
        #expect(!suppressor.isRunning)
        #expect(!suppressor.didTapCreationFailDespitePermissions)

        granted = true
        #expect(suppressor.start())
        #expect(suppressor.isRunning)
        #expect(!suppressor.didTapCreationFailDespitePermissions)

        suppressor.stop()
        #expect(!suppressor.isRunning)
        #expect(!releasedNonNilPort)
    }

    @Test @MainActor func captureMonitorStartsWithoutSystemTapAndResetsStateOnRestart() throws {
        var trusted = false
        var releasedNonNilPort = false
        var captures = 0
        let monitor = ShortcutCaptureMonitor(
            onCapture: { _ in captures += 1 },
            accessibilityTrusted: { trusted },
            modifierIsPressed: { _ in false },
            dispatchCallback: { $0() },
            releasePort: { port, source in
                if port != nil || source != nil { releasedNonNilPort = true }
                return true
            }
        )

        if case .failure(.accessibilityPermissionRequired) = monitor.start() {
        } else {
            Issue.record("Expected accessibilityPermissionRequired when untrusted")
        }

        trusted = true
        if case .success = monitor.start() {
        } else {
            Issue.record("Expected start() to succeed in test process")
        }
        let key = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 7, keyDown: true))
        #expect(monitor.handle(type: .keyDown, event: key))
        #expect(captures == 1)

        // Restarting must reset capture state so a subsequent session can capture again.
        monitor.stop()
        if case .success = monitor.start() {
        } else {
            Issue.record("Expected restarted start() to succeed in test process")
        }
        #expect(monitor.handle(type: .keyDown, event: key))
        #expect(captures == 2)

        monitor.stop()
        #expect(!releasedNonNilPort)
    }
}
