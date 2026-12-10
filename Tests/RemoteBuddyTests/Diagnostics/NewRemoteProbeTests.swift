// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("New remote diagnostic probe")
struct NewRemoteProbeTests {
    @Test func voiceAttemptTracksSessionIDsAndEvaluatesBasis() {
        var tap = NewRemoteProbeVoiceModeAttempt(mode: .tapMode, tested: true)
        tap.hostSentMicOpen = true
        tap.hostMicOpenTrigger = "on_0x08_start_search"
        tap.recordObservedControlFrame(Data([0x04, 0x03, 0x02, 0x48]))
        tap.recordObservedControlFrame(Data([0x04, 0x00, 0x02, 0x00]))
        tap.recordObservedControlFrame(Data([0x00, 0x02]))
        tap.audioStreamStats.recordPacket(characteristicUUID: "AB5E0003", data: Data(repeating: 0xAA, count: 160), elapsedMilliseconds: 100)
        tap.audioStreamStats.recordPacket(characteristicUUID: "AB5E0003", data: Data(repeating: 0xBB, count: 160), elapsedMilliseconds: 123)
        tap.evaluateResult()

        #expect(tap.observedSessionIDs == [0x48, 0x00])
        #expect(tap.latestObservedSessionID == 0x00)
        #expect(tap.deviceSentAudioStop)
        #expect(!tap.shouldSendMicrophoneClose)
        #expect(tap.result == .stopsImmediately)
        #expect(tap.evaluationReason == "tap_stream_lt_900ms_device_sent_audio_stop")

        var sustainedTap = NewRemoteProbeVoiceModeAttempt(mode: .tapMode, tested: true)
        sustainedTap.audioStreamStats.recordPacket(characteristicUUID: "AB5E0003", data: Data(repeating: 0x11, count: 160), elapsedMilliseconds: 100)
        sustainedTap.audioStreamStats.recordPacket(characteristicUUID: "AB5E0003", data: Data(repeating: 0x22, count: 160), elapsedMilliseconds: 1_200)
        sustainedTap.evaluateResult()
        #expect(sustainedTap.shouldSendMicrophoneClose)
        #expect(sustainedTap.result == .supported)
        #expect(sustainedTap.evaluationReason == "tap_stream_ge_900ms_no_device_audio_stop")

        var hold = NewRemoteProbeVoiceModeAttempt(mode: .holdMode, tested: true)
        hold.recordObservedControlFrame(Data([0x04, 0x03, 0x02, 0x2A]))
        hold.audioStreamStats.recordPacket(characteristicUUID: "AB5E0003", data: Data(repeating: 0x33, count: 160), elapsedMilliseconds: 200)
        hold.evaluateResult()
        #expect(hold.latestObservedSessionID == 0x2A)
        #expect(hold.shouldSendMicrophoneClose)
        #expect(hold.result == .supported)
        #expect(hold.evaluationReason == "hold_audio_received_no_device_audio_stop")

        var controlOnly = NewRemoteProbeVoiceModeAttempt(mode: .tapMode, tested: true)
        controlOnly.controlEvents.append(NewRemoteProbeVoicePacketEvent(
            elapsedMilliseconds: 50,
            direction: "rx",
            characteristicUUID: "AB5E0004",
            byteCount: 1,
            payloadHex: "08"
        ))
        controlOnly.evaluateResult()
        #expect(controlOnly.result == .controlOnlyNoAudio)
        #expect(controlOnly.evaluationReason == "inbound_control_or_hid_without_audio")

        var silent = NewRemoteProbeVoiceModeAttempt(mode: .holdMode, tested: true)
        silent.evaluateResult()
        #expect(!silent.shouldSendMicrophoneClose)
        #expect(silent.result == .noSignal)
        #expect(silent.evaluationReason == "no_inbound_signal")
    }

    @Test func hostInitiatedMicOpenNeverMarksSupportedWithoutHostSentCommand() {
        var withoutSend = NewRemoteProbeVoiceModeAttempt(mode: .hostInitiatedMicOpen, tested: true)
        withoutSend.hostSentMicOpen = false
        withoutSend.audioStreamStats.recordPacket(characteristicUUID: "AB5E0003", data: Data(repeating: 0x55, count: 160), elapsedMilliseconds: 200)
        withoutSend.evaluateResult()
        #expect(withoutSend.result == .noSignal)
        #expect(withoutSend.evaluationReason == "host_mic_open_sent=false_unexpected_audio_ignored")

        var withoutSendOrAudio = NewRemoteProbeVoiceModeAttempt(mode: .hostInitiatedMicOpen, tested: true)
        withoutSendOrAudio.hostSentMicOpen = false
        withoutSendOrAudio.evaluateResult()
        #expect(!withoutSendOrAudio.shouldSendMicrophoneClose)
        #expect(withoutSendOrAudio.result == .noSignal)
        #expect(withoutSendOrAudio.evaluationReason == "host_mic_open_sent=false")

        var withSend = NewRemoteProbeVoiceModeAttempt(mode: .hostInitiatedMicOpen, tested: true)
        withSend.hostSentMicOpen = true
        withSend.hostMicOpenTrigger = "host_initiated_directly"
        withSend.recordObservedControlFrame(Data([0x04, 0x00, 0x02, 0x07]))
        withSend.audioStreamStats.recordPacket(characteristicUUID: "AB5E0003", data: Data(repeating: 0x66, count: 160), elapsedMilliseconds: 250)
        withSend.evaluateResult()
        #expect(withSend.result == .supported)
        #expect(withSend.latestObservedSessionID == 0x07)
        #expect(withSend.shouldSendMicrophoneClose)
    }

    @Test func voiceNotificationClassifierRedactsUnknownCharacteristicsAndBoundsPrefixSamples() throws {
        #expect(NewRemoteProbeVoiceNotificationClassifier.classify(characteristicUUID: ATVVProtocol.controlUUID) == .atvvControl)
        #expect(NewRemoteProbeVoiceNotificationClassifier.classify(characteristicUUID: ATVVProtocol.audioUUID) == .atvvAudio)
        #expect(NewRemoteProbeVoiceNotificationClassifier.classify(characteristicUUID: "FF03") == .unknownCharacteristicNotify)

        var hold = NewRemoteProbeVoiceModeAttempt(mode: .holdMode, tested: true)
        hold.audioStreamStats.recordPacket(
            characteristicUUID: ATVVProtocol.audioUUID,
            data: Data([
                0xDE, 0xAD, 0xBE, 0xEF, 0x12, 0x34, 0x56, 0x78,
                0x9A, 0xBC, 0xDE, 0xF0, 0x01, 0x02, 0x03, 0x04,
                0xAA, 0xBB, 0xCC, 0xDD,
            ]),
            elapsedMilliseconds: 100
        )
        for index in 2...25 {
            let marker = UInt8(index)
            let payload: [UInt8] = index == 9
                ? [0x99, 0x88, 0x77, 0x66, 0x55]
                : [marker, 0x22, 0x33, 0x44, 0x55]
            hold.audioStreamStats.recordPacket(
                characteristicUUID: ATVVProtocol.audioUUID,
                data: Data(payload),
                elapsedMilliseconds: 100 + (index - 1) * 20
            )
        }
        hold.controlEvents.append(NewRemoteProbeVoicePacketEvent(
            elapsedMilliseconds: 120,
            direction: "rx",
            characteristicUUID: "FF03",
            byteCount: 12,
            payloadHex: nil,
            classification: NewRemoteProbeVoiceNotificationClassification.unknownCharacteristicNotify.rawValue
        ))
        hold.evaluateResult()

        let report = NewRemoteProbeReport(
            generatedAt: Date(timeIntervalSince1970: 1_764_926_400),
            appVersion: "v26-12-05.1120",
            appBuild: "1120",
            macOSVersion: "15.8.3",
            macOSBuild: "24H241",
            architecture: "arm64",
            userBrandName: "Unknown",
            userModelLabel: "X1",
            userNotes: "",
            bleMetadata: NewRemoteProbeDeviceMetadata(bleName: "Unknown Remote"),
            gattServices: [],
            atvv: NewRemoteProbeATVVSummary(),
            hidCandidate: nil,
            buttonRecords: [],
            tapVoiceAttempt: NewRemoteProbeVoiceModeAttempt(mode: .tapMode),
            holdVoiceAttempt: hold,
            hostInitiatedVoiceAttempt: NewRemoteProbeVoiceModeAttempt(mode: .hostInitiatedMicOpen),
            probeLogLines: []
        )

        let logText = report.renderedLogText()
        let lines = logText.components(separatedBy: .newlines)
        let headerLine = try #require(lines.first { $0.contains("audio_header_prefixes=") })
        #expect(hold.audioStreamStats.sampleHeaderPrefixesHex.count == 8)
        #expect(hold.audioStreamStats.samplePacketTimeline.count == 24)
        #expect(headerLine.contains("audio_header_prefixes=20B: DE AD BE EF 12 34 56 78 9A BC DE F0 01 02 03 04 | 5B: 02 22 33 44 55"))
        #expect(!headerLine.contains("AA BB CC DD"))
        #expect(!headerLine.contains("99 88 77 66"))
        #expect(logText.contains("audio_packet_timeline=+0ms:20B +20ms:5B"))
        #expect(!logText.contains("+480ms:5B"))
        #expect(logText.contains("audio_frame_sample_packets=25 audio_frame_sample_bytes=140"))
        #expect(logText.contains("AUDIO_SAMPLE #1 +0ms bytes=20 hex=DE AD BE EF 12 34 56 78 9A BC DE F0 01 02 03 04 AA BB CC DD"))
        #expect(logText.contains("GATT +120ms RX uuid=FF03 bytes=12 classification=unknown_characteristic_notify payload=redacted"))
    }

    @Test func probeAudioSamplingPreservesFourCompleteFramesAndEnforcesByteCap() {
        var attempt = NewRemoteProbeVoiceModeAttempt(mode: .holdMode, tested: true)
        var elapsed = 100
        // 6 frames * 134 bytes (6 * 20B + 14B) = 804 bytes across 42 packets; cap is 640B / 32 packets.
        for frameIndex in 0..<6 {
            let marker: UInt8 = frameIndex == 5 ? 0xEE : UInt8(frameIndex + 1)
            let frame = Data(repeating: marker, count: 134)
            var offset = 0
            while offset < frame.count {
                let end = min(offset + 20, frame.count)
                attempt.audioStreamStats.recordPacket(
                    characteristicUUID: ATVVProtocol.audioUUID,
                    data: frame[offset..<end],
                    elapsedMilliseconds: elapsed
                )
                offset = end
                elapsed += 10
            }
        }
        attempt.evaluateResult()

        #expect(attempt.audioStreamStats.packetCount == 42)
        #expect(attempt.audioStreamStats.totalBytes == 804)
        #expect(attempt.audioStreamStats.sampleAudioPackets.count == 32)
        #expect(attempt.audioStreamStats.sampleAudioBytes == 616)

        let report = NewRemoteProbeReport(
            generatedAt: Date(timeIntervalSince1970: 1_764_926_400),
            appVersion: "v26-12-06.1119",
            appBuild: "1119",
            macOSVersion: "26.6.2",
            macOSBuild: "25G83",
            architecture: "arm64",
            userBrandName: "Google",
            userModelLabel: "G9N9N",
            userNotes: "",
            bleMetadata: NewRemoteProbeDeviceMetadata(bleName: "Google TV Remote"),
            gattServices: [],
            atvv: NewRemoteProbeATVVSummary(),
            hidCandidate: nil,
            buttonRecords: [],
            tapVoiceAttempt: NewRemoteProbeVoiceModeAttempt(mode: .tapMode),
            holdVoiceAttempt: attempt,
            hostInitiatedVoiceAttempt: NewRemoteProbeVoiceModeAttempt(mode: .hostInitiatedMicOpen),
            probeLogLines: []
        )
        let rendered = report.renderedLogText()
        #expect(rendered.contains("audio_frame_sample_packets=32 audio_frame_sample_bytes=616"))
        #expect(rendered.contains("AUDIO_SAMPLE #28 +270ms bytes=14"))
        #expect(!rendered.contains("AUDIO_SAMPLE #33"))
        #expect(!rendered.contains("EE EE EE"))
    }

    @Test func btleServerAllZeroReleaseDoesNotMarkButtonCaptured() {
        let zeroRelease = NewRemoteProbeBTLEServerEvent(
            elapsedMilliseconds: 100,
            reportID: 1,
            byteCount: 8,
            rawHex: "00 00 00 00 00 00 00 00",
            isRedacted: false
        )
        #expect(zeroRelease.isAllZeroRelease)
        #expect(!zeroRelease.shouldMarkButtonCaptured)

        let keyDown = NewRemoteProbeBTLEServerEvent(
            elapsedMilliseconds: 110,
            reportID: 1,
            byteCount: 8,
            rawHex: "0A 00 00 00 00 00 00 00",
            isRedacted: false
        )
        #expect(!keyDown.isAllZeroRelease)
        #expect(keyDown.shouldMarkButtonCaptured)

        let redacted = NewRemoteProbeBTLEServerEvent(
            elapsedMilliseconds: 120,
            reportID: 1,
            byteCount: nil,
            rawHex: nil,
            isRedacted: true
        )
        #expect(!redacted.shouldMarkButtonCaptured)
    }

    @Test func candidateMatcherPrefersExactThenPartialThenSingleFallback() {
        let ble = NewRemoteProbeBLECandidate(id: UUID(), name: "Google TV Remote", matchedServiceUUIDs: ["1812"])
        let other = NewRemoteProbeHIDCandidate(
            id: "other",
            name: "Magic Keyboard",
            identity: RemoteHIDIdentity(vendorID: 0x05AC, productID: 0x0267),
            versionNumber: nil,
            primaryUsagePage: 0x01,
            primaryUsage: 0x06,
            maxInputReportSize: 8,
            reportDescriptorHex: nil,
            transport: "Bluetooth Low Energy"
        )
        let partial = NewRemoteProbeHIDCandidate(
            id: "partial",
            name: "Google TV Remote (GY3LE)",
            identity: RemoteHIDIdentity(vendorID: 0x18D1, productID: 0x9451),
            versionNumber: 0x0110,
            primaryUsagePage: 0x0C,
            primaryUsage: 0x01,
            maxInputReportSize: 3,
            reportDescriptorHex: "050C",
            transport: "Bluetooth Low Energy"
        )
        let exact = NewRemoteProbeHIDCandidate(
            id: "exact",
            name: "google tv remote",
            identity: RemoteHIDIdentity(vendorID: 0x18D1, productID: 0x9451),
            versionNumber: 0x0110,
            primaryUsagePage: 0x0C,
            primaryUsage: 0x01,
            maxInputReportSize: 3,
            reportDescriptorHex: "050C",
            transport: "Bluetooth Low Energy"
        )

        #expect(NewRemoteProbeCandidateMatcher.bestHIDMatch(for: ble, among: [other, partial, exact])?.id == "exact")
        #expect(NewRemoteProbeCandidateMatcher.bestHIDMatch(for: ble, among: [other, partial])?.id == "partial")
        #expect(NewRemoteProbeCandidateMatcher.bestHIDMatch(for: ble, among: [other])?.id == "other")
        #expect(NewRemoteProbeCandidateMatcher.bestHIDMatch(for: ble, among: [other, NewRemoteProbeHIDCandidate(
            id: "other-2",
            name: "Trackpad",
            identity: RemoteHIDIdentity(vendorID: 0x05AC, productID: 0x0265),
            versionNumber: nil,
            primaryUsagePage: 0x01,
            primaryUsage: 0x02,
            maxInputReportSize: 8,
            reportDescriptorHex: nil,
            transport: "Bluetooth Low Energy"
        )]) == nil)
    }

    @Test func reportSanitizesFilenameAndPrefillsGitHubIssueTitleAndBody() throws {
        var tap = NewRemoteProbeVoiceModeAttempt(mode: .tapMode, tested: true)
        tap.hostSentMicOpen = true
        tap.hostMicOpenTrigger = "on_0x08_start_search"
        tap.recordObservedControlFrame(Data([0x04, 0x03, 0x02, 0x19]))
        tap.recordObservedControlFrame(Data([0x00, 0x02]))
        tap.audioStreamStats.recordPacket(characteristicUUID: "AB5E0003", data: Data([0x77, 0x77, 0x01, 0x02, 0x03]), elapsedMilliseconds: 100)
        tap.audioStreamStats.recordPacket(characteristicUUID: "AB5E0003", data: Data([0x88, 0x88, 0x04, 0x05, 0x06]), elapsedMilliseconds: 130)
        tap.evaluateResult()

        let report = NewRemoteProbeReport(
            generatedAt: Date(timeIntervalSince1970: 1_764_926_400),
            appVersion: "v26-12-05.1120",
            appBuild: "1120",
            macOSVersion: "15.8.3",
            macOSBuild: "24H241",
            architecture: "arm64",
            userBrandName: "Google TV",
            userModelLabel: "GY3LE",
            userNotes: "Testing streamer remote",
            bleMetadata: NewRemoteProbeDeviceMetadata(
                bleName: "Google/TV:Remote*?",
                manufacturerName: "Google Inc.",
                firmwareRevision: "V3.4.2.1",
                pnpVID: "18D1",
                pnpPID: "9451"
            ),
            gattServices: [],
            atvv: NewRemoteProbeATVVSummary(
                serviceDetected: true,
                transmitCharacteristicFound: true,
                audioCharacteristicFound: true,
                controlCharacteristicFound: true,
                parsedVersion: "1.0",
                parsedCodecsHex: "0x02",
                parsedInteractionHex: "0x03",
                parsedFrameSize: 160,
                parsedSampleRateHz: 16_000
            ),
            hidCandidate: nil,
            btleLogCaptureEnabled: true,
            btleLogProfileStatus: "installed",
            btleLogRedactedObserved: false,
            buttonRecords: [
                NewRemoteProbeButtonRecord(slot: .ok, status: .captured),
                NewRemoteProbeButtonRecord(slot: .menu, status: .notPresent),
                NewRemoteProbeButtonRecord(customID: "c1", customLabel: "YouTube", status: .captured),
            ],
            tapVoiceAttempt: tap,
            holdVoiceAttempt: NewRemoteProbeVoiceModeAttempt(mode: .holdMode),
            hostInitiatedVoiceAttempt: NewRemoteProbeVoiceModeAttempt(mode: .hostInitiatedMicOpen),
            probeLogLines: ["+10ms BLE connected"]
        )

        #expect(report.suggestedFilename == "remote-buddy-probe-18D1_9451-20251205-092000.log")
        #expect(report.suggestedIssueTitle == "[New Remote]: Google TV GY3LE (18D1:9451)")

        let url = report.githubNewIssueURL
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let queryItems = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(queryItems["title"] == "[New Remote]: Google TV GY3LE (18D1:9451)")
        let body = try #require(queryItems["body"])
        #expect(body.contains("Google TV GY3LE"))
        #expect(body.contains("18D1:9451"))
        #expect(body.contains("V3.4.2.1"))
        #expect(body.contains("tap=stops_immediately_on_release"))
        #expect(body.count <= 1_820)

        let logText = report.renderedLogText()
        #expect(logText.contains("probe_schema=2"))
        #expect(logText.contains("result_basis=tap_stream_lt_900ms_device_sent_audio_stop"))
        #expect(logText.contains("host_sent_mic_open=true host_mic_open_trigger=on_0x08_start_search device_sent_audio_stop=true"))
        #expect(logText.contains("observed_session_ids=0x19"))
        #expect(logText.contains("BUTTON id=YouTube status=captured"))
        #expect(logText.contains("audio_header_prefixes=5B: 77 77 01 02 03 | 5B: 88 88 04 05 06"))
        #expect(logText.contains("audio_packet_timeline=+0ms:5B +30ms:5B"))
    }

    @Test func btleServerAttributionMatchesTargetAndRejectsAmbiguousOrForeignIndications() {
        let target = UUID()
        let other = UUID()

        #expect(NewRemoteProbeBTLEServerReader.isAttributedToTarget(
            at: 10.050,
            targetPeripheral: target,
            pendingIndications: [(target, 10.020)],
            allowUnattributedWhenRedacted: false
        ))

        #expect(!NewRemoteProbeBTLEServerReader.isAttributedToTarget(
            at: 10.050,
            targetPeripheral: target,
            pendingIndications: [(other, 10.020)],
            allowUnattributedWhenRedacted: false
        ))

        #expect(!NewRemoteProbeBTLEServerReader.isAttributedToTarget(
            at: 10.050,
            targetPeripheral: target,
            pendingIndications: [(target, 10.020), (other, 10.030)],
            allowUnattributedWhenRedacted: false
        ))

        #expect(NewRemoteProbeBTLEServerReader.isAttributedToTarget(
            at: 10.500,
            targetPeripheral: target,
            pendingIndications: [],
            allowUnattributedWhenRedacted: true
        ))

        #expect(!NewRemoteProbeBTLEServerReader.isAttributedToTarget(
            at: 10.500,
            targetPeripheral: target,
            pendingIndications: [(target, 10.000)],
            allowUnattributedWhenRedacted: false
        ))
    }

    @Test func hidEventSampleFiltersAllZeroReleaseReportsAndValues() {
        let report2Press = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: 100,
            kind: "report",
            reportID: 2,
            byteCount: 3,
            rawHex: "02 05 00",
            usagePage: nil,
            usage: nil,
            integerValue: nil
        )
        #expect(!report2Press.isAllZeroRelease)
        #expect(report2Press.shouldMarkButtonCaptured)

        let report2Release = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: 200,
            kind: "report",
            reportID: 2,
            byteCount: 3,
            rawHex: "02 00 00",
            usagePage: nil,
            usage: nil,
            integerValue: nil
        )
        #expect(report2Release.isAllZeroRelease)
        #expect(!report2Release.shouldMarkButtonCaptured)

        let report1Release = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: 300,
            kind: "report",
            reportID: 1,
            byteCount: 7,
            rawHex: "01 00 00 00 00 00 00",
            usagePage: nil,
            usage: nil,
            integerValue: nil
        )
        #expect(report1Release.isAllZeroRelease)
        #expect(!report1Release.shouldMarkButtonCaptured)

        let report1Press = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: 310,
            kind: "report",
            reportID: 1,
            byteCount: 7,
            rawHex: "01 01 00 00 00 00 00",
            usagePage: nil,
            usage: nil,
            integerValue: nil
        )
        #expect(!report1Press.isAllZeroRelease)
        #expect(report1Press.shouldMarkButtonCaptured)

        let report0Release = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: 400,
            kind: "report",
            reportID: 0,
            byteCount: 8,
            rawHex: "00 00 00 00 00 00 00 00",
            usagePage: nil,
            usage: nil,
            integerValue: nil
        )
        #expect(report0Release.isAllZeroRelease)
        #expect(!report0Release.shouldMarkButtonCaptured)

        let report0Press = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: 410,
            kind: "report",
            reportID: 0,
            byteCount: 8,
            rawHex: "00 01 00 00 00 00 00 00",
            usagePage: nil,
            usage: nil,
            integerValue: nil
        )
        #expect(!report0Press.isAllZeroRelease)
        #expect(report0Press.shouldMarkButtonCaptured)

        let valuePress = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: 500,
            kind: "value",
            reportID: 2,
            byteCount: nil,
            rawHex: nil,
            usagePage: 0x0C,
            usage: 0x41,
            integerValue: 1
        )
        #expect(!valuePress.isAllZeroRelease)
        #expect(valuePress.shouldMarkButtonCaptured)

        let valueRelease = NewRemoteProbeHIDEventSample(
            elapsedMilliseconds: 550,
            kind: "value",
            reportID: 2,
            byteCount: nil,
            rawHex: nil,
            usagePage: 0x0C,
            usage: 0x41,
            integerValue: 0
        )
        #expect(valueRelease.isAllZeroRelease)
        #expect(!valueRelease.shouldMarkButtonCaptured)
    }

    @Test func micOpenProbeFallbackCandidatesExcludePrimaryCommand() {
        let v10Fallbacks = NewRemoteProbeVoiceMicOpenProbe.fallbackCandidates(
            version: 0x0100,
            codec: 0x02,
            primaryPayload: Data([0x0C, 0x00])
        )
        #expect(v10Fallbacks.map(\.payload) == [
            Data([0x0C, 0x00, 0x02]),
            Data([0x0C, 0x03]),
            Data([0x0C, 0x01]),
        ])

        let legacyFallbacks = NewRemoteProbeVoiceMicOpenProbe.fallbackCandidates(
            version: 0x0004,
            codec: 0x02,
            primaryPayload: Data([0x0C, 0x00, 0x02])
        )
        #expect(legacyFallbacks.map(\.payload) == [
            Data([0x0C, 0x03]),
            Data([0x0C, 0x01]),
        ])
    }

    @Test func btleServerConsumeAttributionPreventsCrosstalkAfterConsumingDispatch() {
        let target = UUID()
        let other = UUID()
        var pending: [(peripheral: UUID, timestamp: TimeInterval)] = [
            (target, 10.000),
        ]

        #expect(NewRemoteProbeBTLEServerReader.consumeAttribution(
            at: 10.016,
            targetPeripheral: target,
            pendingIndications: &pending,
            allowUnattributedWhenRedacted: false
        ))
        #expect(pending.isEmpty)

        // A second report 24ms later (e.g. mouse packet without its own dispatch) must not match target.
        #expect(!NewRemoteProbeBTLEServerReader.consumeAttribution(
            at: 10.040,
            targetPeripheral: target,
            pendingIndications: &pending,
            allowUnattributedWhenRedacted: false
        ))

        // Foreign indication is consumed when a foreign report arrives so later target dispatch isn't tainted.
        pending = [(other, 20.000)]
        #expect(!NewRemoteProbeBTLEServerReader.consumeAttribution(
            at: 20.010,
            targetPeripheral: target,
            pendingIndications: &pending,
            allowUnattributedWhenRedacted: false
        ))
        #expect(pending.isEmpty)
    }

    @Test func btleServerReaderDeinitTerminatesChildProcessWithoutCallingStop() async throws {
        var reader: NewRemoteProbeBTLEServerReader? = NewRemoteProbeBTLEServerReader(
            targetPeripheral: nil,
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["30"],
            onEvent: { _ in }
        )
        reader?.start()

        let pid = try #require(reader?.activeProcessIdentifierForTesting)
        #expect(pid > 0)
        #expect(Darwin.kill(pid, 0) == 0)

        defer {
            if Darwin.kill(pid, 0) == 0 {
                _ = Darwin.kill(pid, SIGKILL)
            }
        }
        reader = nil

        try await waitForAsyncCondition(
            "child process terminated",
            timeout: .seconds(3),
            pollInterval: .milliseconds(25)
        ) {
            Darwin.kill(pid, 0) != 0 && errno == ESRCH
        }
    }

    @MainActor
    @Test func btleServerLogCaptureIgnoresEventsWhenDisabledOrStaleGeneration() {
        let controller = NewRemoteProbeController()
        controller.step = .captureStandardButtons
        let okID = NewRemoteProbeButtonSlot.ok.rawValue
        controller.selectButtonID(okID)

        // Disabled capture ignores events even if generation matches.
        let initialGeneration = controller.btleLogCaptureGeneration
        controller.handleBTLEServerLogEvent(.report(reportID: 1, data: Data([0x0A, 0x00])), generation: initialGeneration)
        controller.handleBTLEServerLogEvent(.redacted(reportID: 1), generation: initialGeneration)
        #expect(controller.buttonRecords.first(where: { $0.id == okID })?.btleServerEvents.isEmpty == true)
        #expect(!controller.btleLogRedactedObserved)

        // Enabled capture accepts matching generation.
        controller.btleLogCaptureEnabled = true
        let activeGeneration = controller.btleLogCaptureGeneration
        controller.handleBTLEServerLogEvent(.report(reportID: 1, data: Data([0x0A, 0x00])), generation: activeGeneration)
        #expect(controller.buttonRecords.first(where: { $0.id == okID })?.btleServerEvents.count == 1)
        #expect(controller.buttonRecords.first(where: { $0.id == okID })?.status == .captured)

        // Stopping advances generation; late events from the old generation are ignored even if re-enabled.
        controller.stopBTLELogCapture()
        controller.handleBTLEServerLogEvent(.redacted(reportID: 1), generation: activeGeneration)
        #expect(controller.buttonRecords.first(where: { $0.id == okID })?.btleServerEvents.count == 1)
        #expect(!controller.btleLogRedactedObserved)
    }
}
