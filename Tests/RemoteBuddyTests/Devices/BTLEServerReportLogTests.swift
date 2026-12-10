import Foundation
import os
import Testing
@testable import RemoteBuddy

@Suite("BTLEServer report log")
struct BTLEServerReportLogTests {
    private let remote = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let secondRemote = UUID(uuidString: "22222222-3333-4444-5555-666666666666")!
    private let keyboard = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!

    private func indication(_ id: UUID, at time: TimeInterval, kind: String = "indication") -> BTLEServerReportLog.Line {
        BTLEServerReportLog.parse(
            message: "Dispatching GATT \(kind) for device \"\(id.uuidString)\" to session \"com.apple.BTLEServer-central-634-17\"",
            timestamp: time
        )!
    }

    private func report(_ text: String, at time: TimeInterval) -> BTLEServerReportLog.Line {
        BTLEServerReportLog.parse(message: "Updated input report for ID #\(text)", timestamp: time)!
    }

    @Test func parsesTwoByteConsumerAndOneByteIndexedReports() {
        let twoByte = BTLEServerReportLog.parse(
            message: "Updated input report for ID #2: {length = 2, bytes = 0x4200}", timestamp: 1
        )
        #expect(twoByte == .report(.init(reportID: 2, data: Data([0x42, 0x00])), timestamp: 1))

        let oneByte = BTLEServerReportLog.parse(
            message: "Updated input report for ID #1: {length = 1, bytes = 0x03}", timestamp: 2
        )
        #expect(oneByte == .report(.init(reportID: 1, data: Data([0x03])), timestamp: 2))
    }

    @Test func redactedPayloadAndNotificationLinesParseProperly() {
        #expect(
            BTLEServerReportLog.parse(message: "Updated input report for ID #2: <private>", timestamp: 1)
                == .redactedReport(reportID: 2, timestamp: 1)
        )
        #expect(
            BTLEServerReportLog.parse(
                message: "Dispatching GATT notification for device \"\(remote.uuidString)\" to session \"com.apple.BTLEServer-central-1\"",
                timestamp: 3
            ) == .indication(peripheral: remote, timestamp: 3)
        )
    }

    @Test func abbreviatedPayloadIsIgnored() {
        #expect(
            BTLEServerReportLog.parse(
                message: "Updated input report for ID #1: {length = 20, bytes = 0x00000000 ... 00000000}",
                timestamp: 1
            ) == nil
        )
    }

    @Test func parsesNdjsonTimestampAndRequiresBluetoothSubsystem() {
        #expect(BTLEServerReportLog.predicate.contains(#"subsystem == "com.apple.bluetooth""#))
        let line = #"{"subsystem":"com.apple.bluetooth","timestamp":"2026-11-18 23:39:30.485000+0800","eventMessage":"Updated input report for ID #2: {length = 2, bytes = 0x2402}"}"#
        guard case let .report(parsed, time)? = BTLEServerReportLog.parse(ndjsonLine: line) else {
            Issue.record("not parsed")
            return
        }
        #expect(parsed == .init(reportID: 2, data: Data([0x24, 0x02])))
        #expect(abs(time - 1_795_016_370.485) < 0.001)

        let dispatchLine = #"{"subsystem":"com.apple.bluetooth","timestamp":"2026-11-18 23:39:30.480000+0800","eventMessage":"Dispatching GATT notification for device \"11111111-2222-3333-4444-555555555555\" to session \"com.apple.BTLEServer-central-634-17\""}"#
        #expect(
            BTLEServerReportLog.parse(ndjsonLine: dispatchLine)
                == .indication(peripheral: remote, timestamp: 1_795_016_370.480)
        )

        let otherSubsystemLine = #"{"subsystem":"com.apple.other","timestamp":"2026-11-18 23:39:30.485000+0800","eventMessage":"Updated input report for ID #2: {length = 2, bytes = 0x2402}"}"#
        let missingSubsystemLine = #"{"timestamp":"2026-11-18 23:39:30.485000+0800","eventMessage":"Updated input report for ID #2: {length = 2, bytes = 0x2402}"}"#
        #expect(BTLEServerReportLog.parse(ndjsonLine: otherSubsystemLine) == nil)
        #expect(BTLEServerReportLog.parse(ndjsonLine: missingSubsystemLine) == nil)
    }

    @Test func forwardsOnlyReportsAttributedToConfiguredRemotesAndIsolatesMultipleRemotes() {
        var attributor = BTLEServerReportLog.Attributor()
        #expect(attributor.accept(indication(remote, at: 10.000), peripherals: [remote, secondRemote]) == nil)
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4500}", at: 10.007), peripherals: [remote, secondRemote])
                == .report(.init(peripheral: remote, reportID: 2, data: Data([0x45, 0x00])))
        )

        _ = attributor.accept(indication(secondRemote, at: 10.500, kind: "notification"), peripherals: [remote, secondRemote])
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x03}", at: 10.508), peripherals: [remote, secondRemote])
                == .report(.init(peripheral: secondRemote, reportID: 1, data: Data([0x03])))
        )

        _ = attributor.accept(indication(keyboard, at: 11.000), peripherals: [remote, secondRemote])
        #expect(attributor.accept(report("2: {length = 2, bytes = 0xe900}", at: 11.004), peripherals: [remote, secondRemote]) == nil)
    }

    @Test func releaseWithoutItsOwnIndicationReachesRemoteForReport2AndShortenedReport1Chords() {
        var attributor = BTLEServerReportLog.Attributor()
        // Report 2 (0x011B): 2-byte press -> 2-byte zero release without dispatch.
        _ = attributor.accept(indication(remote, at: 44.844), peripherals: [remote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4200}", at: 44.890), peripherals: [remote])
                == .report(.init(peripheral: remote, reportID: 2, data: Data([0x42, 0x00])))
        )
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x0000}", at: 44.989), peripherals: [remote])
                == .report(.init(peripheral: remote, reportID: 2, data: Data([0x00, 0x00])))
        )
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x0000}", at: 45.5), peripherals: [remote]) == nil)

        // Report 1 (FW 26.7): 2-byte chord press -> 1-byte 0x00 release without dispatch.
        _ = attributor.accept(indication(remote, at: 50.000), peripherals: [remote])
        #expect(
            attributor.accept(report("1: {length = 2, bytes = 0x030b}", at: 50.010), peripherals: [remote])
                == .report(.init(peripheral: remote, reportID: 1, data: Data([0x03, 0x0B])))
        )
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x00}", at: 50.120), peripherals: [remote])
                == .report(.init(peripheral: remote, reportID: 1, data: Data([0x00])))
        )
        #expect(attributor.accept(report("1: {length = 1, bytes = 0x00}", at: 50.250), peripherals: [remote]) == nil)
    }

    @Test func keyboardZeroReportDoesNotReleaseTheRemoteAndTaintsDispatchlessFallback() {
        var attributor = BTLEServerReportLog.Attributor()
        _ = attributor.accept(indication(remote, at: 1.0), peripherals: [remote])
        _ = attributor.accept(report("2: {length = 2, bytes = 0x4300}", at: 1.01), peripherals: [remote])
        _ = attributor.accept(indication(keyboard, at: 1.5), peripherals: [remote])
        #expect(
            attributor.accept(report("1: {length = 8, bytes = 0x0000000000000000}", at: 1.51), peripherals: [remote])
                == nil
        )
        // A dispatch-less release after an intervening peripheral indication is ambiguous and must drop.
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x0000}", at: 1.6), peripherals: [remote])
                == nil
        )
        // A release accompanied by the remote's own dispatch line still succeeds.
        _ = attributor.accept(indication(remote, at: 1.9), peripherals: [remote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x0000}", at: 1.91), peripherals: [remote])
                == .report(.init(peripheral: remote, reportID: 2, data: Data([0x00, 0x00])))
        )
    }

    @Test func interleavedIndicationsAndMultipleHeldRemotesAreDroppedWhenAmbiguous() {
        var attributor = BTLEServerReportLog.Attributor()

        // Interleaved keyboard + remote indications within attributionWindow -> drop ambiguous report.
        _ = attributor.accept(indication(remote, at: 10.00), peripherals: [remote, secondRemote])
        _ = attributor.accept(indication(keyboard, at: 10.02), peripherals: [remote, secondRemote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4200}", at: 10.03), peripherals: [remote, secondRemote])
                == nil
        )

        // Interleaved indications from two configured G9N9N remotes -> drop instead of guessing.
        _ = attributor.accept(indication(remote, at: 11.00), peripherals: [remote, secondRemote])
        _ = attributor.accept(indication(secondRemote, at: 11.03), peripherals: [remote, secondRemote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4300}", at: 11.04), peripherals: [remote, secondRemote])
                == nil
        )

        // Two simultaneously held remotes -> dispatch-less zero release must never pick most recently held.
        _ = attributor.accept(indication(remote, at: 20.00), peripherals: [remote, secondRemote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4200}", at: 20.01), peripherals: [remote, secondRemote])
                == .report(.init(peripheral: remote, reportID: 2, data: Data([0x42, 0x00])))
        )
        _ = attributor.accept(indication(secondRemote, at: 20.50), peripherals: [remote, secondRemote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4300}", at: 20.51), peripherals: [remote, secondRemote])
                == .report(.init(peripheral: secondRemote, reportID: 2, data: Data([0x43, 0x00])))
        )
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x0000}", at: 20.60), peripherals: [remote, secondRemote])
                == nil
        )
    }

    @Test func expiredAndRemovedHeldRemotesAndNonG9N9NReportShapesAreCleanedAndRejected() {
        var attributor = BTLEServerReportLog.Attributor()

        // 1. Remote A holds without releasing; after 10s, Remote B presses and releases without dispatch.
        //    Remote A's expired hold is pruned, so Remote B's release is still attributed accurately.
        _ = attributor.accept(indication(remote, at: 1.00), peripherals: [remote, secondRemote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4200}", at: 1.01), peripherals: [remote, secondRemote])
                == .report(.init(peripheral: remote, reportID: 2, data: Data([0x42, 0x00])))
        )
        _ = attributor.accept(indication(secondRemote, at: 12.00), peripherals: [remote, secondRemote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4300}", at: 12.01), peripherals: [remote, secondRemote])
                == .report(.init(peripheral: secondRemote, reportID: 2, data: Data([0x43, 0x00])))
        )
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x0000}", at: 12.10), peripherals: [remote, secondRemote])
                == .report(.init(peripheral: secondRemote, reportID: 2, data: Data([0x00, 0x00])))
        )

        // 2. Remote A holds and is removed from `peripherals`; Remote B can then release without dispatch.
        _ = attributor.accept(indication(remote, at: 20.00), peripherals: [remote, secondRemote])
        _ = attributor.accept(report("2: {length = 2, bytes = 0x4200}", at: 20.01), peripherals: [remote, secondRemote])
        _ = attributor.accept(indication(secondRemote, at: 20.50), peripherals: [secondRemote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4300}", at: 20.51), peripherals: [secondRemote])
                == .report(.init(peripheral: secondRemote, reportID: 2, data: Data([0x43, 0x00])))
        )
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x0000}", at: 20.60), peripherals: [secondRemote])
                == .report(.init(peripheral: secondRemote, reportID: 2, data: Data([0x00, 0x00])))
        )

        // 3. Non-G9N9N report shape (e.g. 8-byte keyboard report with missing dispatch) is rejected
        //    and invalidates any pending target indication window.
        _ = attributor.accept(indication(remote, at: 30.00), peripherals: [remote])
        #expect(
            attributor.accept(
                report("1: {length = 8, bytes = 0x0000040000000000}", at: 30.01),
                peripherals: [remote]
            ) == nil
        )
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x03}", at: 30.02), peripherals: [remote])
                == nil
        )
    }

    @Test func staleIndicationAndSinglePressPerIndicationAreEnforced() {
        var attributor = BTLEServerReportLog.Attributor()
        _ = attributor.accept(indication(remote, at: 10.0), peripherals: [remote])
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x4200}", at: 10.5), peripherals: [remote]) == nil)

        _ = attributor.accept(indication(remote, at: 20.0), peripherals: [remote])
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x4200}", at: 20.005), peripherals: [remote]) != nil)
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x4300}", at: 20.010), peripherals: [remote]) == nil)
    }

    @Test func redactedReportsSignalMissingProfileWhenTargetPeripheralsExist() {
        var attributor = BTLEServerReportLog.Attributor()
        let line = BTLEServerReportLog.parse(message: "Updated input report for ID #2: <private>", timestamp: 1)!
        #expect(attributor.accept(line, peripherals: []) == nil)
        #expect(attributor.accept(line, peripherals: [remote]) == .redacted(.init(peripheral: nil, reportID: 2)))

        _ = attributor.accept(indication(keyboard, at: 2.0), peripherals: [remote])
        let keyboardRedacted = BTLEServerReportLog.parse(
            message: "Updated input report for ID #2: <private>", timestamp: 2.01
        )!
        #expect(attributor.accept(keyboardRedacted, peripherals: [remote]) == nil)
    }

    @Test func recoveredReportsDecodeAll14ButtonsForBothReport2AndShortenedReport1() {
        let report2Cases: [(UInt8, UInt8, RemoteButton)] = [
            (0x42, 0x00, .up), (0x43, 0x00, .down), (0x44, 0x00, .left), (0x45, 0x00, .right),
            (0x41, 0x00, .ok), (0x24, 0x02, .back), (0x23, 0x02, .home), (0xE2, 0x00, .mute),
            (0x77, 0x00, .youtube), (0x78, 0x00, .netflix), (0x9E, 0x01, .power), (0x89, 0x01, .input),
            (0xE9, 0x00, .volumeUp), (0xEA, 0x00, .volumeDown),
        ]
        for (low, high, button) in report2Cases {
            #expect(G9N9NProtocol.usages(reportID: 2, data: Data([low, high]), payloadOnly: true) == [button.hidUsage])
        }
        #expect(G9N9NProtocol.usages(reportID: 2, data: Data([0, 0]), payloadOnly: true) == [])

        let report1Cases: [(UInt8, RemoteButton)] = [
            (1, .power), (3, .up), (4, .down), (5, .left), (6, .right),
            (7, .ok), (8, .mute), (10, .home), (11, .back),
            (12, .volumeUp), (13, .volumeDown), (14, .youtube), (15, .netflix), (17, .input),
        ]
        let descriptor = G9N9NProtocol.indexedConsumerDescriptor
        for (index, button) in report1Cases {
            #expect(
                G9N9NProtocol.usages(reportID: 1, data: Data([index]), descriptor: descriptor, payloadOnly: true)
                    == [button.hidUsage]
            )
        }
        #expect(G9N9NProtocol.usages(reportID: 1, data: Data([0]), descriptor: descriptor, payloadOnly: true) == [])
        #expect(
            G9N9NProtocol.usages(reportID: 1, data: Data([0x03, 0x0B]), descriptor: descriptor, payloadOnly: true)
                == [RemoteButton.up.hidUsage, RemoteButton.back.hidUsage]
        )
    }

    @Test func profileServiceParsesBluetoothScopedAndUnrelatedProfiles() {
        let scopedXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>_computerlevel</key>
            <array>
                <dict>
                    <key>ProfileIdentifier</key>
                    <string>com.zfdang.remote-buddy.g9n9n-bluetooth-logging</string>
                    <key>ProfileItems</key>
                    <array>
                        <dict>
                            <key>PayloadType</key>
                            <string>com.apple.system.logging</string>
                            <key>PayloadContent</key>
                            <dict>
                                <key>Subsystems</key>
                                <dict>
                                    <key>com.apple.bluetooth</key>
                                    <dict>
                                        <key>DEFAULT-OPTIONS</key>
                                        <dict>
                                            <key>Enable-Private-Data</key>
                                            <true/>
                                            <key>Level</key>
                                            <dict>
                                                <key>Enable</key>
                                                <string>Debug</string>
                                            </dict>
                                        </dict>
                                    </dict>
                                </dict>
                            </dict>
                        </dict>
                    </array>
                </dict>
            </array>
        </dict>
        </plist>
        """.data(using: .utf8)!
        #expect(BluetoothLoggingProfileService.isBluetoothPrivateLoggingInstalled(profilesXMLData: scopedXML))

        let bluetoothWithoutDebugLevelXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>_computerlevel</key>
            <array>
                <dict>
                    <key>ProfileItems</key>
                    <array>
                        <dict>
                            <key>PayloadType</key>
                            <string>com.apple.system.logging</string>
                            <key>PayloadContent</key>
                            <dict>
                                <key>Subsystems</key>
                                <dict>
                                    <key>com.apple.bluetooth</key>
                                    <dict>
                                        <key>DEFAULT-OPTIONS</key>
                                        <dict>
                                            <key>Enable-Private-Data</key>
                                            <true/>
                                        </dict>
                                    </dict>
                                </dict>
                            </dict>
                        </dict>
                    </array>
                </dict>
            </array>
        </dict>
        </plist>
        """.data(using: .utf8)!

        let systemOnlyLoggingXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>_computerlevel</key>
            <array>
                <dict>
                    <key>ProfileItems</key>
                    <array>
                        <dict>
                            <key>PayloadType</key>
                            <string>com.apple.system.logging</string>
                            <key>PayloadContent</key>
                            <dict>
                                <key>System</key>
                                <dict>
                                    <key>Enable-Private-Data</key>
                                    <true/>
                                </dict>
                            </dict>
                        </dict>
                    </array>
                </dict>
            </array>
        </dict>
        </plist>
        """.data(using: .utf8)!

        let btServerDebugCaseInsensitiveXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>_computerlevel</key>
            <array>
                <dict>
                    <key>ProfileItems</key>
                    <array>
                        <dict>
                            <key>PayloadType</key>
                            <string>com.apple.system.logging</string>
                            <key>PayloadContent</key>
                            <dict>
                                <key>Subsystems</key>
                                <dict>
                                    <key>com.apple.bluetooth</key>
                                    <dict>
                                        <key>BTLEServer</key>
                                        <dict>
                                            <key>Enable-Private-Data</key>
                                            <true/>
                                            <key>Level</key>
                                            <dict>
                                                <key>Enable</key>
                                                <string>debug</string>
                                            </dict>
                                        </dict>
                                    </dict>
                                </dict>
                            </dict>
                        </dict>
                    </array>
                </dict>
            </array>
        </dict>
        </plist>
        """.data(using: .utf8)!
        #expect(!BluetoothLoggingProfileService.isBluetoothPrivateLoggingInstalled(profilesXMLData: bluetoothWithoutDebugLevelXML))
        #expect(BluetoothLoggingProfileService.status(fromProfilesXMLData: bluetoothWithoutDebugLevelXML) == .notInstalled)
        #expect(!BluetoothLoggingProfileService.isBluetoothPrivateLoggingInstalled(profilesXMLData: systemOnlyLoggingXML))
        #expect(BluetoothLoggingProfileService.status(fromProfilesXMLData: systemOnlyLoggingXML) == .notInstalled)
        #expect(BluetoothLoggingProfileService.status(fromProfilesXMLData: btServerDebugCaseInsensitiveXML) == .installed)

        let unrelatedComputerLevelXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>_computerlevel</key>
            <array>
                <dict>
                    <key>ProfileItems</key>
                    <array>
                        <dict>
                            <key>PayloadType</key>
                            <string>com.apple.applicationaccess</string>
                            <key>PayloadContent</key>
                            <dict/>
                        </dict>
                    </array>
                </dict>
            </array>
        </dict>
        </plist>
        """.data(using: .utf8)!
        let userOnlyXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>zfdang</key>
            <array/>
        </dict>
        </plist>
        """.data(using: .utf8)!
        #expect(BluetoothLoggingProfileService.status(fromProfilesXMLData: scopedXML) == .installed)
        #expect(BluetoothLoggingProfileService.status(fromProfilesXMLData: unrelatedComputerLevelXML) == .notInstalled)
        // Non-root `profiles list` omits `_computerlevel`; absence of a system profile from user scope stays `.unknown`.
        #expect(BluetoothLoggingProfileService.status(fromProfilesXMLData: userOnlyXML) == .unknown)
        #expect(BluetoothLoggingProfileService.status(fromProfilesXMLData: Data()) == .unknown)
        #expect(!BluetoothLoggingProfileService.isBluetoothPrivateLoggingInstalled(profilesXMLData: unrelatedComputerLevelXML))
        #expect(!BluetoothLoggingProfileService.isBluetoothPrivateLoggingInstalled(profilesXMLData: userOnlyXML))
        #expect(!BluetoothLoggingProfileService.isBluetoothPrivateLoggingInstalled(profilesXMLData: Data()))
    }

    @Test func stoppingLogSourceClosesThePipeAndReapsTheChild() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["15"]
        let started = DispatchSemaphore(value: 0)
        let source = BTLEServerReportLogSource(peripherals: [], diagnosticLogger: {
            if $0 == "HID BTLE_LOG started" { started.signal() }
        }, onReport: { _ in Issue.record("Unexpected report from the fixture process") },
            makeProcess: { child })
        defer { source.stop() }
        source.start()
        try #require(started.wait(timeout: .now() + 2) == .success)
        let output = try #require((child.standardOutput as? Pipe)?.fileHandleForReading)
        source.stop()
        try await waitForAsyncCondition(
            "child process reaped",
            timeout: .seconds(2),
            pollInterval: .milliseconds(10)
        ) {
            !child.isRunning
        }
        #expect(output.readabilityHandler == nil)
    }

    @Test @MainActor func openingProfileHandsOffTheBundledResource() throws {
        let expected = try #require(BluetoothLoggingProfileService.bundledProfileURL())
        var opened: [URL] = []
        #expect(BluetoothLoggingProfileService.openBundledProfileForInstallation(workspaceOpen: {
            opened.append($0)
            return true
        }))
        #expect(opened == [expected])
    }

    @Test func bundledMobileconfigResourceIsValidAndScopedOnlyToBluetooth() throws {
        let url = try #require(BluetoothLoggingProfileService.bundledProfileURL())
        #expect(url.lastPathComponent == "RemoteBuddy-BluetoothLogging.mobileconfig")
        let data = try Data(contentsOf: url)
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        )
        #expect((plist["PayloadType"] as? String) == "Configuration")
        #expect((plist["PayloadDisplayName"] as? String) == "Remote Buddy — Bluetooth Logging")
        #expect((plist["PayloadDescription"] as? String)?.contains("G9N9N") == false)
        #expect((plist["PayloadRemovalDisallowed"] as? Bool) == false)
        let items = try #require(plist["PayloadContent"] as? [[String: Any]])
        let logging = try #require(items.first { ($0["PayloadType"] as? String) == "com.apple.system.logging" })
        #expect((logging["System"] as? [String: Any])?["Enable-Private-Data"] as? Bool != true)
        let bluetooth = try #require((logging["Subsystems"] as? [String: Any])?["com.apple.bluetooth"] as? [String: Any])
        let defaults = try #require(bluetooth["DEFAULT-OPTIONS"] as? [String: Any])
        #expect((defaults["Enable-Private-Data"] as? Bool) == true)
    }

    @Test func missingDispatchTrafficTaintsWindowAndHeldRemotesAndValidatesG9N9NPayloads() {
        #expect(BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 1, data: Data([0x03]))))
        #expect(BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 2, data: Data([0x42, 0x00]))))
        #expect(BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 2, data: Data([0x00, 0x00]))))
        #expect(!BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 2, data: Data([0x99, 0x99]))))
        #expect(!BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 1, data: Data([0x12]))))

        var attributor = BTLEServerReportLog.Attributor()

        // Missing-dispatch unknown 2-byte report taints a currently held target and blocks dispatch-less release.
        _ = attributor.accept(indication(remote, at: 10.00), peripherals: [remote])
        #expect(
            attributor.accept(report("2: {length = 2, bytes = 0x4200}", at: 10.01), peripherals: [remote])
                == .report(.init(peripheral: remote, reportID: 2, data: Data([0x42, 0x00])))
        )
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x9999}", at: 10.20), peripherals: [remote]) == nil)
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x0000}", at: 10.25), peripherals: [remote]) == nil)

        // Missing-dispatch G9N9N-shaped non-zero press also taints the immediate 100 ms correlation window.
        _ = attributor.accept(indication(remote, at: 20.00), peripherals: [remote])
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x4200}", at: 20.01), peripherals: [remote]) != nil)
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x4300}", at: 20.05), peripherals: [remote]) == nil)
        _ = attributor.accept(indication(remote, at: 20.06), peripherals: [remote])
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x4100}", at: 20.07), peripherals: [remote]) == nil)
        // Dispatch-less release for remote held press is also blocked after unattributed press taint.
        #expect(attributor.accept(report("2: {length = 2, bytes = 0x0000}", at: 20.20), peripherals: [remote]) == nil)
    }

    @Test func profileServiceParsesSystemProfilerXMLNonRoot() {
        let installedXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <array>
            <dict>
                <key>_dataType</key>
                <string>SPConfigurationProfileDataType</string>
                <key>_items</key>
                <array>
                    <dict>
                        <key>_name</key>
                        <string>Device Configuration Profiles</string>
                        <key>_items</key>
                        <array>
                            <dict>
                                <key>spconfigprofile_profile_identifier</key>
                                <string>com.zfdang.remote-buddy.g9n9n-bluetooth-logging</string>
                                <key>_items</key>
                                <array>
                                    <dict>
                                        <key>_name</key>
                                        <string>com.apple.system.logging</string>
                                        <key>spconfigprofile_payload_data</key>
                                        <string>{
            Subsystems = {
                "com.apple.bluetooth" = {
                    "DEFAULT-OPTIONS" = {
                        "Enable-Private-Data" = 1;
                        Level = {
                            Enable = Debug;
                        };
                    };
                };
            };
        }</string>
                                    </dict>
                                </array>
                            </dict>
                        </array>
                    </dict>
                </array>
            </dict>
        </array>
        </plist>
        """.data(using: .utf8)!
        #expect(BluetoothLoggingProfileService.status(fromSystemProfilerXMLData: installedXML) == .installed)

        let missingDebugXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <array>
            <dict>
                <key>_dataType</key>
                <string>SPConfigurationProfileDataType</string>
                <key>_items</key>
                <array>
                    <dict>
                        <key>_items</key>
                        <array>
                            <dict>
                                <key>_items</key>
                                <array>
                                    <dict>
                                        <key>_name</key>
                                        <string>com.apple.system.logging</string>
                                        <key>spconfigprofile_payload_data</key>
                                        <string>{
            Subsystems = {
                "com.apple.bluetooth" = {
                    "DEFAULT-OPTIONS" = {
                        "Enable-Private-Data" = 1;
                    };
                };
            };
        }</string>
                                    </dict>
                                </array>
                            </dict>
                        </array>
                    </dict>
                </array>
            </dict>
        </array>
        </plist>
        """.data(using: .utf8)!
        #expect(BluetoothLoggingProfileService.status(fromSystemProfilerXMLData: missingDebugXML) == .notInstalled)

        let noLoggingProfilesXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <array>
            <dict>
                <key>_dataType</key>
                <string>SPConfigurationProfileDataType</string>
            </dict>
        </array>
        </plist>
        """.data(using: .utf8)!
        #expect(BluetoothLoggingProfileService.status(fromSystemProfilerXMLData: noLoggingProfilesXML) == .notInstalled)

        let unrelatedXML = "<plist version=\"1.0\"><array><dict><key>_dataType</key><string>SPHardwareDataType</string></dict></array></plist>"
            .data(using: .utf8)!
        #expect(BluetoothLoggingProfileService.status(fromSystemProfilerXMLData: unrelatedXML) == .unknown)
        #expect(BluetoothLoggingProfileService.status(fromSystemProfilerXMLData: Data()) == .unknown)
    }

    @Test func unparseableSystemProfilerLoggingPayloadStaysUnknownAndFallsBackToProfiles() {
        let unparseableLoggingXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <array>
            <dict>
                <key>_dataType</key>
                <string>SPConfigurationProfileDataType</string>
                <key>_items</key>
                <array>
                    <dict>
                        <key>_name</key>
                        <string>spconfigprofile_section_deviceconfigprofiles</string>
                        <key>_items</key>
                        <array>
                            <dict>
                                <key>_items</key>
                                <array>
                                    <dict>
                                        <key>_name</key>
                                        <string>com.apple.system.logging</string>
                                        <key>spconfigprofile_payload_data</key>
                                        <string>not a valid plist {</string>
                                    </dict>
                                </array>
                            </dict>
                        </array>
                    </dict>
                </array>
            </dict>
        </array>
        </plist>
        """.data(using: .utf8)!

        let malformedSubsystemsXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <array>
            <dict>
                <key>_dataType</key>
                <string>SPConfigurationProfileDataType</string>
                <key>_items</key>
                <array>
                    <dict>
                        <key>_items</key>
                        <array>
                            <dict>
                                <key>_items</key>
                                <array>
                                    <dict>
                                        <key>_name</key>
                                        <string>com.apple.system.logging</string>
                                        <key>spconfigprofile_payload_data</key>
                                        <dict>
                                            <key>Subsystems</key>
                                            <string>unexpected-format</string>
                                        </dict>
                                    </dict>
                                </array>
                            </dict>
                        </array>
                    </dict>
                </array>
            </dict>
        </array>
        </plist>
        """.data(using: .utf8)!

        let fallbackInstalledProfilesXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>_computerlevel</key>
            <array>
                <dict>
                    <key>ProfileItems</key>
                    <array>
                        <dict>
                            <key>PayloadType</key>
                            <string>com.apple.system.logging</string>
                            <key>PayloadContent</key>
                            <dict>
                                <key>Subsystems</key>
                                <dict>
                                    <key>com.apple.bluetooth</key>
                                    <dict>
                                        <key>DEFAULT-OPTIONS</key>
                                        <dict>
                                            <key>Enable-Private-Data</key>
                                            <true/>
                                            <key>Level</key>
                                            <dict>
                                                <key>Enable</key>
                                                <string>Debug</string>
                                            </dict>
                                        </dict>
                                    </dict>
                                </dict>
                            </dict>
                        </dict>
                    </array>
                </dict>
            </array>
        </dict>
        </plist>
        """.data(using: .utf8)!

        #expect(BluetoothLoggingProfileService.status(fromSystemProfilerXMLData: unparseableLoggingXML) == .unknown)
        #expect(BluetoothLoggingProfileService.status(fromSystemProfilerXMLData: malformedSubsystemsXML) == .unknown)

        var fallbackCalls = 0
        let resolved = BluetoothLoggingProfileService.resolveInstalledStatus(
            systemProfilerData: { unparseableLoggingXML },
            profilesData: {
                fallbackCalls += 1
                return fallbackInstalledProfilesXML
            }
        )
        #expect(fallbackCalls == 1)
        #expect(resolved == .installed)
    }


    @Test func lineBufferTruncatesOversizedLinesWithoutDroppingSubsequentReports() throws {
        let validLine = #"{"subsystem":"com.apple.bluetooth","process":"BTLEServer","timestamp":"2026-11-20 10:00:00.000000+0800","eventMessage":"Updated input report for ID #2: <private>"}"#
        var lineBuffer = BTLEServerReportLog.LineBuffer()
        var truncationCount = 0
        var emittedLines: [String] = []

        let oversizedChunk = Data(repeating: 0x78, count: 16 * 1_024)
        for _ in 0..<19 {
            lineBuffer.append(
                oversizedChunk,
                onTruncated: { truncationCount += 1 },
                onLine: { data in
                    if let line = String(data: data, encoding: .utf8) {
                        emittedLines.append(line)
                    }
                }
            )
        }
        lineBuffer.append(
            Data("\n\(validLine)\n".utf8),
            onTruncated: { truncationCount += 1 },
            onLine: { data in
                if let line = String(data: data, encoding: .utf8) {
                    emittedLines.append(line)
                }
            }
        )
        #expect(truncationCount == 1)
        #expect(emittedLines == [validLine])

        lineBuffer.reset()
        let singleChunkOversized = Data(repeating: 0x79, count: BTLEServerReportLog.LineBuffer.maxLineBytes + 64)
            + Data("\n\(validLine)\n".utf8)
        lineBuffer.append(
            singleChunkOversized,
            onTruncated: { truncationCount += 1 },
            onLine: { data in
                if let line = String(data: data, encoding: .utf8) {
                    emittedLines.append(line)
                }
            }
        )
        #expect(truncationCount == 2)
        #expect(emittedLines == [validLine, validLine])
    }

    @Test func oversizedLineIsTruncatedWithoutDroppingSubsequentReports() async throws {
        let validLine = #"{"subsystem":"com.apple.bluetooth","process":"BTLEServer","timestamp":"2026-11-20 10:00:00.000000+0800","eventMessage":"Updated input report for ID #2: <private>"}"#
        let inputPipe = Pipe()
        let started = OSAllocatedUnfairLock(initialState: false)
        let truncated = OSAllocatedUnfairLock(initialState: false)
        let capturedReportID = OSAllocatedUnfairLock<UInt32?>(initialState: nil)
        let source = BTLEServerReportLogSource(
            peripherals: [remote],
            diagnosticLogger: { message in
                if message == "HID BTLE_LOG started" {
                    started.withLock { $0 = true }
                } else if message == "HID BTLE_LOG line_truncated" {
                    truncated.withLock { $0 = true }
                }
            },
            onReport: { _ in },
            onRedactedReport: { observation in
                capturedReportID.withLock { $0 = observation.reportID }
            },
            makeProcess: {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/cat")
                process.standardInput = inputPipe
                return process
            }
        )
        defer {
            try? inputPipe.fileHandleForWriting.close()
            source.stop()
        }
        source.start()

        try await waitForAsyncCondition("BTLE log source started", timeout: .seconds(15), pollInterval: .milliseconds(10)) {
            started.withLock { $0 }
        }

        let writer = inputPipe.fileHandleForWriting
        let payload = Data(repeating: 0x78, count: 300 * 1_024) + Data("\n\(validLine)\n".utf8)
        DispatchQueue.global(qos: .userInitiated).async {
            try? writer.write(contentsOf: payload)
        }

        try await waitForAsyncCondition("oversized line truncated", timeout: .seconds(15), pollInterval: .milliseconds(10)) {
            truncated.withLock { $0 }
        }
        try await waitForAsyncCondition("subsequent redacted report", timeout: .seconds(15), pollInterval: .milliseconds(10)) {
            capturedReportID.withLock { $0 == 2 }
        }
    }

    @Test func circuitBreakerStopsRepeatedQuickFailuresAndResetsOnReconnectOrRestart() async throws {
        let launchCount = OSAllocatedUnfairLock(initialState: 0)
        let circuitOpenCount = OSAllocatedUnfairLock(initialState: 0)
        let logs = OSAllocatedUnfairLock(initialState: [String]())

        let source = BTLEServerReportLogSource(
            peripherals: [remote],
            diagnosticLogger: { message in
                logs.withLock { $0.append(message) }
                if message == "HID BTLE_LOG circuit_open failures=3" {
                    circuitOpenCount.withLock { $0 += 1 }
                }
            },
            onReport: { _ in },
            makeProcess: {
                launchCount.withLock { $0 += 1 }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/false")
                return process
            },
            maxConsecutiveQuickFailures: 3,
            quickFailureWindow: 10.0,
            restartDelay: { _ in 0.01 }
        )
        defer { source.stop() }
        source.start()

        try await waitForAsyncCondition("first circuit open", timeout: .seconds(15), pollInterval: .milliseconds(10)) {
            circuitOpenCount.withLock { $0 >= 1 }
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(launchCount.withLock { $0 } == 3)
        #expect(logs.withLock { $0.contains("HID BTLE_LOG circuit_open failures=3") })

        // Unchanged target synchronization and unrelated peripheral events keep the circuit open.
        source.updatePeripherals([remote])
        source.notifyPeripheralReconnected(UUID())
        try await Task.sleep(for: .milliseconds(100))
        #expect(launchCount.withLock { $0 } == 3)

        // Confirmed reconnect of a target peripheral resets the breaker and relaunches until tripping again.
        source.notifyPeripheralReconnected(remote)
        try await waitForAsyncCondition("relaunched after reconnect and second circuit open", timeout: .seconds(15), pollInterval: .milliseconds(10)) {
            circuitOpenCount.withLock { $0 >= 2 }
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(launchCount.withLock { $0 } == 6)

        // Adding a new target peripheral resets the breaker.
        source.updatePeripherals([remote, UUID()])
        try await waitForAsyncCondition("relaunched after adding target peripheral", timeout: .seconds(15), pollInterval: .milliseconds(10)) {
            launchCount.withLock { $0 >= 7 }
        }
    }

    @Test func releaseWithTargetIndicationSurvivesConcurrentNonTargetActivityAndLogsDrops() {
        var attributor = BTLEServerReportLog.Attributor()
        var drops: [(reason: String, reportID: UInt32, isRelease: Bool)] = []
        let recordDrop: (String, BTLEServerReportLog.Report) -> Void = { reason, report in
            drops.append((reason, report.reportID, report.data.allSatisfy { $0 == 0 }))
        }

        // 1. Held remote releases while an unrelated peripheral overlaps in pendingIndications.
        _ = attributor.accept(indication(remote, at: 10.000), peripherals: [remote], onDrop: recordDrop)
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x0d}", at: 10.010), peripherals: [remote], onDrop: recordDrop)
                == .report(.init(peripheral: remote, reportID: 1, data: Data([0x0D])))
        )
        _ = attributor.accept(indication(keyboard, at: 10.100), peripherals: [remote], onDrop: recordDrop)
        _ = attributor.accept(indication(remote, at: 10.120), peripherals: [remote], onDrop: recordDrop)
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x00}", at: 10.130), peripherals: [remote], onDrop: recordDrop)
                == .report(.init(peripheral: remote, reportID: 1, data: Data([0x00])))
        )
        #expect(drops.isEmpty)

        // 2. Held remote releases with its own indication while another peripheral was active within 100 ms.
        _ = attributor.accept(indication(remote, at: 20.000), peripherals: [remote], onDrop: recordDrop)
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x0d}", at: 20.010), peripherals: [remote], onDrop: recordDrop)
                == .report(.init(peripheral: remote, reportID: 1, data: Data([0x0D])))
        )
        _ = attributor.accept(indication(keyboard, at: 20.100), peripherals: [remote], onDrop: recordDrop)
        // Keyboard's own report consumes keyboard's pending indication, leaving lastActivityByPeripheral[keyboard] fresh.
        #expect(
            attributor.accept(report("1: {length = 8, bytes = 0x0000000000000000}", at: 20.105), peripherals: [remote], onDrop: recordDrop)
                == nil
        )
        _ = attributor.accept(indication(remote, at: 20.150), peripherals: [remote], onDrop: recordDrop)
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x00}", at: 20.160), peripherals: [remote], onDrop: recordDrop)
                == .report(.init(peripheral: remote, reportID: 1, data: Data([0x00])))
        )
        #expect(drops.isEmpty)

        // 3. Two simultaneously held targets with overlapping release indications still drop and emit drop diagnostics.
        _ = attributor.accept(indication(remote, at: 30.000), peripherals: [remote, secondRemote], onDrop: recordDrop)
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x0d}", at: 30.010), peripherals: [remote, secondRemote], onDrop: recordDrop)
                != nil
        )
        _ = attributor.accept(indication(secondRemote, at: 30.200), peripherals: [remote, secondRemote], onDrop: recordDrop)
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x0c}", at: 30.210), peripherals: [remote, secondRemote], onDrop: recordDrop)
                != nil
        )
        _ = attributor.accept(indication(remote, at: 30.400), peripherals: [remote, secondRemote], onDrop: recordDrop)
        _ = attributor.accept(indication(secondRemote, at: 30.410), peripherals: [remote, secondRemote], onDrop: recordDrop)
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x00}", at: 30.420), peripherals: [remote, secondRemote], onDrop: recordDrop)
                == nil
        )
        #expect(drops.last?.reason == "ambiguous_indications")
        #expect(drops.last?.reportID == 1)
        #expect(drops.last?.isRelease == true)

        // 4. Dispatch-less release after taint drops and reports reason=tainted_by_other_peripheral.
        _ = attributor.accept(indication(remote, at: 45.000), peripherals: [remote], onDrop: recordDrop)
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x0d}", at: 45.010), peripherals: [remote], onDrop: recordDrop)
                != nil
        )
        _ = attributor.accept(indication(keyboard, at: 45.200), peripherals: [remote], onDrop: recordDrop)
        #expect(
            attributor.accept(report("1: {length = 1, bytes = 0x00}", at: 45.350), peripherals: [remote], onDrop: recordDrop)
                == nil
        )
        #expect(drops.last?.reason == "tainted_by_other_peripheral")
        #expect(drops.last?.reportID == 1)
        #expect(drops.last?.isRelease == true)
    }
}
