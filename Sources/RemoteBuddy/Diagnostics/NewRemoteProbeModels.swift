// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum NewRemoteProbeStep: Int, CaseIterable, Identifiable {
    case selectDevice = 0
    case probeBluetooth = 1
    case captureStandardButtons = 2
    case captureCustomButtons = 3
    case captureVoice = 4
    case reviewAndExport = 5

    var id: Int { rawValue }

    var titleKey: String {
        switch self {
        case .selectDevice: "new_remote_probe.step.select_device"
        case .probeBluetooth: "new_remote_probe.step.probe_bluetooth"
        case .captureStandardButtons: "new_remote_probe.step.standard_buttons"
        case .captureCustomButtons: "new_remote_probe.step.custom_buttons"
        case .captureVoice: "new_remote_probe.step.capture_voice"
        case .reviewAndExport: "new_remote_probe.step.review_export"
        }
    }
}

enum NewRemoteProbeButtonSlot: String, CaseIterable, Identifiable, Codable {
    case ok
    case up
    case down
    case left
    case right
    case back
    case home
    case menu
    case volumeUp
    case volumeDown
    case mute
    case power

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .ok: "remote.button.full.ok"
        case .up: "remote.button.full.up"
        case .down: "remote.button.full.down"
        case .left: "remote.button.full.left"
        case .right: "remote.button.full.right"
        case .back: "remote.button.full.back"
        case .home: "remote.button.full.home"
        case .menu: "remote.button.full.menu"
        case .volumeUp: "remote.button.full.volume_up"
        case .volumeDown: "remote.button.full.volume_down"
        case .mute: "remote.button.full.mute"
        case .power: "remote.button.full.power"
        }
    }
}

struct NewRemoteProbeBLECandidate: Identifiable, Equatable {
    let id: UUID
    let name: String
    let matchedServiceUUIDs: [String]
}

struct NewRemoteProbeHIDCandidate: Identifiable, Equatable {
    let id: String
    let name: String
    let identity: RemoteHIDIdentity
    let versionNumber: UInt16?
    let primaryUsagePage: Int?
    let primaryUsage: Int?
    let maxInputReportSize: Int?
    let reportDescriptorHex: String?
    let transport: String?

    var vidPidLabel: String {
        String(format: "%04X:%04X", identity.vendorID, identity.productID)
    }
}

struct NewRemoteProbeGATTCharacteristic: Equatable, Codable {
    let uuid: String
    let properties: [String]
    let readValueHex: String?
    let readValueUTF8: String?
}

struct NewRemoteProbeGATTService: Equatable, Codable {
    let uuid: String
    let characteristics: [NewRemoteProbeGATTCharacteristic]
}

struct NewRemoteProbeHIDEventSample: Equatable, Codable {
    let elapsedMilliseconds: Int
    let kind: String // "report" or "value"
    let reportID: Int
    let byteCount: Int?
    let rawHex: String?
    let usagePage: Int?
    let usage: Int?
    let integerValue: Int?

    var isAllZeroRelease: Bool {
        switch kind {
        case "value":
            return (integerValue ?? 0) == 0
        case "report":
            guard let rawHex, !rawHex.isEmpty else { return false }
            let parsedBytes = rawHex.split(separator: " ").compactMap { UInt8($0, radix: 16) }
            guard !parsedBytes.isEmpty else { return false }
            var payload = parsedBytes[...]
            if reportID > 0, payload.count > 1, payload.first == UInt8(truncatingIfNeeded: reportID) {
                payload = payload.dropFirst()
            }
            return !payload.isEmpty && payload.allSatisfy { $0 == 0 }
        default:
            return false
        }
    }

    var shouldMarkButtonCaptured: Bool {
        !isAllZeroRelease
    }
}

struct NewRemoteProbeMacOSKeyEvent: Equatable, Codable {
    let elapsedMilliseconds: Int
    let kind: String // "keyDown", "keyUp", "flagsChanged", "systemDefined"
    let keyCode: Int?
    let keyName: String?
    let characters: String?
    let modifiersHex: String?
    let nxKeyType: Int?
    let nxKeyState: String?

    var compactSummary: String {
        if kind == "systemDefined", let nxKeyType {
            let state = nxKeyState ?? "unknown"
            let name = keyName.map { "(\($0))" } ?? ""
            return "MediaKey nx=\(nxKeyType)\(name) \(state)"
        }
        let code = keyCode.map(String.init) ?? "?"
        let name = keyName.map { " (\($0))" } ?? ""
        return "\(kind) keyCode=\(code)\(name)"
    }
}

struct NewRemoteProbeBTLEServerEvent: Equatable, Codable {
    let elapsedMilliseconds: Int
    let reportID: Int
    let byteCount: Int?
    let rawHex: String?
    let isRedacted: Bool

    var isAllZeroRelease: Bool {
        guard !isRedacted, let rawHex, !rawHex.isEmpty else { return false }
        let tokens = rawHex.split(separator: " ")
        return !tokens.isEmpty && tokens.allSatisfy { $0 == "00" }
    }

    var shouldMarkButtonCaptured: Bool {
        !isRedacted && !isAllZeroRelease
    }

    var compactSummary: String {
        if isRedacted {
            return "BTLE id=\(reportID) <private>"
        }
        return "BTLE id=\(reportID) \(rawHex ?? "")"
    }
}

enum NewRemoteProbeButtonStatus: String, Equatable, Codable {
    case pending
    case captured
    case noIOHIDEvent = "no_iohid_event"
    case notPresent = "not_present"
}

struct NewRemoteProbeButtonRecord: Identifiable, Equatable, Codable {
    let id: String
    let slot: NewRemoteProbeButtonSlot?
    var customLabel: String?
    var status: NewRemoteProbeButtonStatus
    var events: [NewRemoteProbeHIDEventSample]
    var macOSKeyEvents: [NewRemoteProbeMacOSKeyEvent]
    var btleServerEvents: [NewRemoteProbeBTLEServerEvent]
    var userNote: String

    init(
        slot: NewRemoteProbeButtonSlot,
        status: NewRemoteProbeButtonStatus = .pending,
        events: [NewRemoteProbeHIDEventSample] = [],
        macOSKeyEvents: [NewRemoteProbeMacOSKeyEvent] = [],
        btleServerEvents: [NewRemoteProbeBTLEServerEvent] = [],
        userNote: String = ""
    ) {
        self.id = slot.rawValue
        self.slot = slot
        self.customLabel = nil
        self.status = status
        self.events = events
        self.macOSKeyEvents = macOSKeyEvents
        self.btleServerEvents = btleServerEvents
        self.userNote = userNote
    }

    init(
        customID: String,
        customLabel: String,
        status: NewRemoteProbeButtonStatus = .pending,
        events: [NewRemoteProbeHIDEventSample] = [],
        macOSKeyEvents: [NewRemoteProbeMacOSKeyEvent] = [],
        btleServerEvents: [NewRemoteProbeBTLEServerEvent] = [],
        userNote: String = ""
    ) {
        self.id = customID
        self.slot = nil
        self.customLabel = customLabel
        self.status = status
        self.events = events
        self.macOSKeyEvents = macOSKeyEvents
        self.btleServerEvents = btleServerEvents
        self.userNote = userNote
    }

    var logIdentifier: String {
        if let slot { return slot.rawValue }
        let trimmed = (customLabel ?? id).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed.replacingOccurrences(of: " ", with: "_")
    }
}

enum NewRemoteProbeVoiceTestMode: String, CaseIterable, Identifiable, Codable {
    case tapMode = "tap_mode"
    case holdMode = "hold_mode"
    case hostInitiatedMicOpen = "host_initiated_mic_open"

    var id: String { rawValue }
}

enum NewRemoteProbeVoiceModeResult: String, Equatable, Codable {
    case notTested = "not_tested"
    case supported = "supported"
    case stopsImmediately = "stops_immediately_on_release"
    case controlOnlyNoAudio = "control_only_no_audio"
    case noSignal = "no_signal"
}

enum NewRemoteProbeVoiceNotificationClassification: String, Equatable, Codable {
    case atvvControl = "atvv_control"
    case atvvAudio = "atvv_audio"
    case unknownCharacteristicNotify = "unknown_characteristic_notify"
}

enum NewRemoteProbeVoiceNotificationClassifier {
    static func classify(
        characteristicUUID: String,
        atvvControlUUID: String = ATVVProtocol.controlUUID,
        atvvAudioUUID: String = ATVVProtocol.audioUUID
    ) -> NewRemoteProbeVoiceNotificationClassification {
        let normalized = characteristicUUID.uppercased()
        if normalized == atvvControlUUID.uppercased() {
            return .atvvControl
        }
        if normalized == atvvAudioUUID.uppercased() {
            return .atvvAudio
        }
        return .unknownCharacteristicNotify
    }
}

struct NewRemoteProbeMicOpenCandidate: Equatable, Sendable {
    let label: String
    let payload: Data
}

enum NewRemoteProbeVoiceMicOpenProbe {
    static func fallbackCandidates(
        version: UInt16,
        codec: UInt8,
        primaryPayload: Data
    ) -> [NewRemoteProbeMicOpenCandidate] {
        let raw: [NewRemoteProbeMicOpenCandidate] = [
            NewRemoteProbeMicOpenCandidate(label: "legacy_codec_explicit", payload: Data([0x0C, 0x00, codec])),
            NewRemoteProbeMicOpenCandidate(label: "v10_mode_htt", payload: Data([0x0C, 0x03])),
            NewRemoteProbeMicOpenCandidate(label: "v10_mode_ptt", payload: Data([0x0C, 0x01])),
        ]
        return raw.filter { $0.payload != primaryPayload }
    }
}

struct NewRemoteProbeVoicePacketEvent: Equatable, Codable {
    let elapsedMilliseconds: Int
    let direction: String // "tx" or "rx"
    let characteristicUUID: String
    let byteCount: Int
    let payloadHex: String?
    let classification: String?

    init(
        elapsedMilliseconds: Int,
        direction: String,
        characteristicUUID: String,
        byteCount: Int,
        payloadHex: String?,
        classification: String? = nil
    ) {
        self.elapsedMilliseconds = elapsedMilliseconds
        self.direction = direction
        self.characteristicUUID = characteristicUUID
        self.byteCount = byteCount
        self.payloadHex = payloadHex
        self.classification = classification
    }
}

struct NewRemoteProbeAudioPacketSummary: Equatable, Codable {
    let elapsedMilliseconds: Int
    let byteCount: Int
}

struct NewRemoteProbeAudioPacketSample: Equatable, Codable {
    let elapsedMilliseconds: Int
    let byteCount: Int
    let payloadHex: String
}

/// Protocol metadata and bounded raw voice frame sample summary of BLE audio stream packets.
/// Stores packet counts, byte lengths, relative packet timing for the first 24 packets,
/// leading protocol header prefixes (up to 16 hex bytes of the first 8 packets), and up to
/// 640 bytes / 32 packets of complete raw packet hex (first 3-5 frames) to verify framing
/// and codec endianness without decoding or saving full voice recordings or transcripts.
struct NewRemoteProbeAudioStreamStats: Equatable, Codable {
    var characteristicUUIDs: [String] = []
    var packetCount: Int = 0
    var totalBytes: Int = 0
    var minPacketBytes: Int? = nil
    var maxPacketBytes: Int? = nil
    var firstPacketElapsedMilliseconds: Int? = nil
    var lastPacketElapsedMilliseconds: Int? = nil
    var sampleHeaderPrefixesHex: [String] = []
    var samplePacketTimeline: [NewRemoteProbeAudioPacketSummary] = []
    var sampleAudioPackets: [NewRemoteProbeAudioPacketSample] = []
    var sampleAudioBytes: Int = 0

    static let maxSampleHeaderCount = 8
    static let maxHeaderPrefixBytes = 16
    static let maxSamplePacketTimelineCount = 24
    static let maxSampleAudioPackets = 32
    static let maxSampleAudioBytes = 640

    var streamDurationMilliseconds: Int {
        guard let first = firstPacketElapsedMilliseconds, let last = lastPacketElapsedMilliseconds else {
            return 0
        }
        return max(0, last - first)
    }

    mutating func recordPacket(
        characteristicUUID: String,
        byteCount: Int,
        elapsedMilliseconds: Int
    ) {
        if !characteristicUUIDs.contains(characteristicUUID) {
            characteristicUUIDs.append(characteristicUUID)
        }
        packetCount += 1
        totalBytes += byteCount
        minPacketBytes = min(minPacketBytes ?? byteCount, byteCount)
        maxPacketBytes = max(maxPacketBytes ?? byteCount, byteCount)
        if firstPacketElapsedMilliseconds == nil {
            firstPacketElapsedMilliseconds = elapsedMilliseconds
        }
        lastPacketElapsedMilliseconds = elapsedMilliseconds
        if samplePacketTimeline.count < Self.maxSamplePacketTimelineCount {
            samplePacketTimeline.append(
                NewRemoteProbeAudioPacketSummary(
                    elapsedMilliseconds: elapsedMilliseconds,
                    byteCount: byteCount
                )
            )
        }
    }

    mutating func recordPacket(
        characteristicUUID: String,
        data: Data,
        elapsedMilliseconds: Int
    ) {
        recordPacket(characteristicUUID: characteristicUUID, byteCount: data.count, elapsedMilliseconds: elapsedMilliseconds)
        if sampleHeaderPrefixesHex.count < Self.maxSampleHeaderCount {
            let prefix = data.prefix(Self.maxHeaderPrefixBytes)
            let hex = prefix.map { String(format: "%02X", $0) }.joined(separator: " ")
            sampleHeaderPrefixesHex.append("\(data.count)B: \(hex)")
        }
        if sampleAudioPackets.count < Self.maxSampleAudioPackets {
            if sampleAudioBytes + data.count <= Self.maxSampleAudioBytes {
                let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
                sampleAudioPackets.append(
                    NewRemoteProbeAudioPacketSample(
                        elapsedMilliseconds: elapsedMilliseconds,
                        byteCount: data.count,
                        payloadHex: hex
                    )
                )
                sampleAudioBytes += data.count
            } else if sampleAudioPackets.isEmpty, !data.isEmpty {
                let clipped = data.prefix(Self.maxSampleAudioBytes)
                let hex = clipped.map { String(format: "%02X", $0) }.joined(separator: " ")
                sampleAudioPackets.append(
                    NewRemoteProbeAudioPacketSample(
                        elapsedMilliseconds: elapsedMilliseconds,
                        byteCount: data.count,
                        payloadHex: hex
                    )
                )
                sampleAudioBytes = clipped.count
            }
        }
    }
}

struct NewRemoteProbeVoiceModeAttempt: Equatable, Codable {
    let mode: NewRemoteProbeVoiceTestMode
    var tested: Bool = false
    var result: NewRemoteProbeVoiceModeResult = .notTested
    var evaluationReason: String = "not_tested"
    var hostSentMicOpen: Bool = false
    var hostMicOpenTrigger: String = "none"
    var observedSessionIDs: [UInt8] = []
    var deviceSentAudioStop: Bool = false
    var controlEvents: [NewRemoteProbeVoicePacketEvent] = []
    var hidEvents: [NewRemoteProbeHIDEventSample] = []
    var macOSKeyEvents: [NewRemoteProbeMacOSKeyEvent] = []
    var audioStreamStats = NewRemoteProbeAudioStreamStats()

    var latestObservedSessionID: UInt8? {
        observedSessionIDs.last
    }

    var shouldSendMicrophoneClose: Bool {
        (hostSentMicOpen || audioStreamStats.packetCount > 0 || !observedSessionIDs.isEmpty) && !deviceSentAudioStop
    }

    mutating func recordObservedControlFrame(_ data: Data) {
        let bytes = Array(data)
        guard let opcode = bytes.first else { return }
        switch opcode {
        case 0x04:
            if bytes.count >= 4 {
                let sessionID = bytes[3]
                if observedSessionIDs.last != sessionID {
                    observedSessionIDs.append(sessionID)
                }
            }
        case 0x00:
            deviceSentAudioStop = true
        default:
            break
        }
    }

    mutating func evaluateResult() {
        guard tested else {
            result = .notTested
            evaluationReason = "not_tested"
            return
        }
        let hasAudio = audioStreamStats.packetCount > 0
        let hasInboundControlOrHID = controlEvents.contains(where: { $0.direction == "rx" })
            || !hidEvents.isEmpty
            || !macOSKeyEvents.isEmpty

        if mode == .hostInitiatedMicOpen && !hostSentMicOpen {
            result = .noSignal
            evaluationReason = hasAudio
                ? "host_mic_open_sent=false_unexpected_audio_ignored"
                : "host_mic_open_sent=false"
            return
        }

        if !hasAudio {
            if hasInboundControlOrHID {
                result = .controlOnlyNoAudio
                evaluationReason = "inbound_control_or_hid_without_audio"
            } else {
                result = .noSignal
                evaluationReason = "no_inbound_signal"
            }
            return
        }
        switch mode {
        case .tapMode:
            if audioStreamStats.streamDurationMilliseconds >= 900 {
                result = .supported
                evaluationReason = deviceSentAudioStop
                    ? "tap_stream_ge_900ms_then_device_sent_audio_stop"
                    : "tap_stream_ge_900ms_no_device_audio_stop"
            } else {
                result = .stopsImmediately
                evaluationReason = deviceSentAudioStop
                    ? "tap_stream_lt_900ms_device_sent_audio_stop"
                    : "tap_stream_lt_900ms"
            }
        case .holdMode:
            result = .supported
            evaluationReason = deviceSentAudioStop
                ? "hold_audio_received_device_sent_audio_stop"
                : "hold_audio_received_no_device_audio_stop"
        case .hostInitiatedMicOpen:
            result = .supported
            evaluationReason = deviceSentAudioStop
                ? "host_mic_open_audio_received_device_sent_audio_stop"
                : "host_mic_open_audio_received_no_device_audio_stop"
        }
    }
}

struct NewRemoteProbeDeviceMetadata: Equatable, Codable {
    var bleName: String?
    var manufacturerName: String?
    var modelNumber: String?
    var firmwareRevision: String?
    var hardwareRevision: String?
    var softwareRevision: String?
    var pnpIDRawHex: String?
    var pnpVID: String?
    var pnpPID: String?
    var pnpProductVersion: String?
    var batteryLevelPercent: Int?
    var maxWriteWithoutResponseBytes: Int?
    var maxWriteWithResponseBytes: Int?
}

struct NewRemoteProbeATVVSummary: Equatable, Codable {
    var serviceDetected: Bool = false
    var transmitCharacteristicFound: Bool = false
    var audioCharacteristicFound: Bool = false
    var controlCharacteristicFound: Bool = false
    var getCapsRequestHex: String?
    var getCapsResponseHex: String?
    var parsedVersion: String?
    var parsedCodecsHex: String?
    var parsedInteractionHex: String?
    var parsedFrameSize: Int?
    var parsedSampleRateHz: Int?
    var errorDescription: String?
}

struct NewRemoteProbeReport: Equatable {
    var generatedAt: Date = Date()
    var appVersion: String
    var appBuild: String
    var macOSVersion: String
    var macOSBuild: String
    var architecture: String
    var userBrandName: String = ""
    var userModelLabel: String
    var userNotes: String
    var bleMetadata: NewRemoteProbeDeviceMetadata
    var gattServices: [NewRemoteProbeGATTService]
    var atvv: NewRemoteProbeATVVSummary
    var hidCandidate: NewRemoteProbeHIDCandidate?
    var btleLogCaptureEnabled: Bool = false
    var btleLogProfileStatus: String = "unknown"
    var btleLogRedactedObserved: Bool = false
    var buttonRecords: [NewRemoteProbeButtonRecord]
    var tapVoiceAttempt: NewRemoteProbeVoiceModeAttempt
    var holdVoiceAttempt: NewRemoteProbeVoiceModeAttempt
    var hostInitiatedVoiceAttempt: NewRemoteProbeVoiceModeAttempt
    var probeLogLines: [String]

    var suggestedIssueTitle: String {
        let brand = userBrandName.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = userModelLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = [brand, model].filter { !$0.isEmpty }.joined(separator: " ")
        let fallbackName = bleMetadata.bleName ?? hidCandidate?.name ?? "Unknown Remote"
        let displayModel = combined.isEmpty ? fallbackName : combined
        let vidPid = resolvedVIDPID ?? "unknown"
        return "[New Remote]: \(displayModel) (\(vidPid))"
    }

    var resolvedVIDPID: String? {
        if let vid = bleMetadata.pnpVID, let pid = bleMetadata.pnpPID {
            return "\(vid):\(pid)"
        }
        return hidCandidate?.vidPidLabel
    }

    var suggestedFilename: String {
        let rawToken = (resolvedVIDPID ?? bleMetadata.bleName ?? "unknown")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: " ", with: "-")
        let allowed = rawToken.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        }
        let safeToken = allowed.isEmpty ? "unknown" : String(String.UnicodeScalarView(allowed))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "remote-buddy-probe-\(safeToken)-\(formatter.string(from: generatedAt)).log"
    }

    var suggestedIssueBody: String {
        let brand = userBrandName.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = userModelLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let brandModel = [brand, model].filter { !$0.isEmpty }.joined(separator: " ")
        let notes = userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        let capturedCount = buttonRecords.filter { $0.status == .captured }.count
        let noResponseCount = buttonRecords.filter { $0.status == .noIOHIDEvent }.count
        let notPresentCount = buttonRecords.filter { $0.status == .notPresent }.count
        let customCount = buttonRecords.filter { $0.slot == nil }.count
        let atvvLine: String = atvv.serviceDetected
            ? "detected (v\(atvv.parsedVersion ?? "?"), codecs=\(atvv.parsedCodecsHex ?? "?"), interaction=\(atvv.parsedInteractionHex ?? "?"))"
            : "not_detected"

        var lines: [String] = [
            "<!-- 请将复制的完整 .log 日志粘贴在下方代码块中，或直接拖入导出的 .log 文件 / Please paste the copied .log below or attach the exported .log file -->",
            "",
            "### Device Summary",
            "- Brand / Model: \(brandModel.isEmpty ? "not_provided" : brandModel)",
            "- BLE Name: \(bleMetadata.bleName ?? "none")",
            "- VID:PID: \(resolvedVIDPID ?? "unknown")",
            "- Firmware (2A26): \(bleMetadata.firmwareRevision ?? "unavailable")",
            "- ATVV: \(atvvLine)",
            "- Buttons: captured=\(capturedCount), no_response=\(noResponseCount), not_present=\(notPresentCount), extra=\(customCount)",
            "- Voice Tests: tap=\(tapVoiceAttempt.result.rawValue), hold=\(holdVoiceAttempt.result.rawValue), host_open=\(hostInitiatedVoiceAttempt.result.rawValue)",
            "- Remote Buddy: \(appVersion) (\(appBuild)) on macOS \(macOSVersion) (\(architecture))",
        ]
        if !notes.isEmpty {
            lines.append("- Notes: \(notes.replacingOccurrences(of: "\n", with: " "))")
        }
        lines.append("")
        lines.append("### Full Probe Log")
        lines.append("```text")
        lines.append("<Paste copied probe log here or attach \(suggestedFilename)>")
        lines.append("```")
        let body = lines.joined(separator: "\n")
        if body.count > 1_800 {
            return String(body.prefix(1_780)) + "\n...(truncated)"
        }
        return body
    }

    var githubNewIssueURL: URL {
        var components = URLComponents(string: "https://github.com/zfdang/remote-buddy/issues/new")!
        components.queryItems = [
            URLQueryItem(name: "title", value: suggestedIssueTitle),
            URLQueryItem(name: "body", value: suggestedIssueBody),
        ]
        return components.url ?? AppLinks.feedback
    }

    func renderedLogText() -> String {
        let timestampFormatter = ISO8601DateFormatter()
        timestampFormatter.formatOptions = [.withInternetDateTime]
        timestampFormatter.timeZone = TimeZone(secondsFromGMT: 0)

        var lines: [String] = []
        lines.append("RemoteBuddy New Remote Probe Log")
        lines.append("probe_schema=2")
        lines.append("privacy_note=gatt_hid_keycode_protocol_metadata_and_bounded_voice_frame_samples_no_full_audio_or_transcripts")
        lines.append("generated_at=\(timestampFormatter.string(from: generatedAt))")
        lines.append("app_version=\(appVersion)")
        lines.append("app_build=\(appBuild)")
        lines.append("macos_version=\(macOSVersion)")
        lines.append("macos_build=\(macOSBuild)")
        lines.append("architecture=\(architecture)")
        let trimmedBrand = userBrandName.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("user_brand_name=\(trimmedBrand.isEmpty ? "not_provided" : trimmedBrand)")
        let trimmedModel = userModelLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("user_model_label=\(trimmedModel.isEmpty ? "not_provided" : trimmedModel)")
        let trimmedNotes = userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        lines.append("user_notes=\(trimmedNotes.isEmpty ? "none" : trimmedNotes)")
        lines.append("")

        lines.append("[BLE_IDENTITY]")
        lines.append("ble_name=\(bleMetadata.bleName ?? "none")")
        lines.append("manufacturer_2A29=\(bleMetadata.manufacturerName ?? "unavailable")")
        lines.append("model_number_2A24=\(bleMetadata.modelNumber ?? "unavailable")")
        lines.append("firmware_revision_2A26=\(bleMetadata.firmwareRevision ?? "unavailable")")
        lines.append("hardware_revision_2A27=\(bleMetadata.hardwareRevision ?? "unavailable")")
        lines.append("software_revision_2A28=\(bleMetadata.softwareRevision ?? "unavailable")")
        if let vid = bleMetadata.pnpVID, let pid = bleMetadata.pnpPID {
            let ver = bleMetadata.pnpProductVersion ?? "none"
            lines.append("pnp_id_2A50=\(vid):\(pid) version=\(ver) raw=\(bleMetadata.pnpIDRawHex ?? "none")")
        } else {
            lines.append("pnp_id_2A50=\(bleMetadata.pnpIDRawHex ?? "unavailable")")
        }
        if let battery = bleMetadata.batteryLevelPercent {
            lines.append("battery_2A19=\(battery)%")
        }
        if let mtuNoResp = bleMetadata.maxWriteWithoutResponseBytes,
           let mtuResp = bleMetadata.maxWriteWithResponseBytes {
            lines.append("max_write_without_response_bytes=\(mtuNoResp)")
            lines.append("max_write_with_response_bytes=\(mtuResp)")
        }
        lines.append("")

        lines.append("[GATT_SERVICES]")
        if gattServices.isEmpty {
            lines.append("none")
        } else {
            for service in gattServices {
                lines.append("SERVICE uuid=\(service.uuid)")
                for characteristic in service.characteristics {
                    let props = characteristic.properties.joined(separator: ",")
                    var detail = "  CHAR uuid=\(characteristic.uuid) props=\(props)"
                    if let utf8 = characteristic.readValueUTF8, !utf8.isEmpty {
                        detail += " utf8=\(RemoteDeviceInformation.formatLogValue(utf8))"
                    }
                    if let hex = characteristic.readValueHex, !hex.isEmpty {
                        detail += " hex=\(hex)"
                    }
                    lines.append(detail)
                }
            }
        }
        lines.append("")

        lines.append("[ATVV_PROBE]")
        lines.append("service_uuid=\(ATVVProtocol.serviceUUID)")
        lines.append("service_detected=\(atvv.serviceDetected)")
        lines.append("tx_found=\(atvv.transmitCharacteristicFound) audio_found=\(atvv.audioCharacteristicFound) control_found=\(atvv.controlCharacteristicFound)")
        if let req = atvv.getCapsRequestHex {
            lines.append("get_caps_tx=\(req)")
        }
        if let resp = atvv.getCapsResponseHex {
            lines.append("get_caps_rx=\(resp)")
        }
        if let version = atvv.parsedVersion {
            lines.append("parsed_version=\(version) codecs=\(atvv.parsedCodecsHex ?? "unknown") interaction=\(atvv.parsedInteractionHex ?? "unknown") frame_size=\(atvv.parsedFrameSize.map(String.init) ?? "unknown") sample_rate_hz=\(atvv.parsedSampleRateHz.map(String.init) ?? "unknown")")
        }
        if let error = atvv.errorDescription {
            lines.append("error=\(error)")
        }
        lines.append("")

        lines.append("[IOHID_DEVICE]")
        lines.append("btle_log_capture_enabled=\(btleLogCaptureEnabled)")
        lines.append("btle_log_profile_status=\(btleLogProfileStatus)")
        lines.append("btle_log_redacted_observed=\(btleLogRedactedObserved)")
        if let hid = hidCandidate {
            lines.append("product_name=\(hid.name)")
            lines.append("vid_pid=\(hid.vidPidLabel)")
            lines.append("hid_version=\(hid.versionNumber.map { String(format: "0x%04X", $0) } ?? "unknown")")
            lines.append("transport=\(hid.transport ?? "unknown")")
            lines.append("primary_usage_page=\(hid.primaryUsagePage.map { String(format: "0x%02X", $0) } ?? "unknown")")
            lines.append("primary_usage=\(hid.primaryUsage.map { String(format: "0x%02X", $0) } ?? "unknown")")
            lines.append("max_input_report_bytes=\(hid.maxInputReportSize.map(String.init) ?? "unknown")")
            lines.append("report_descriptor_hex=\(hid.reportDescriptorHex ?? "unavailable")")
        } else {
            lines.append("none")
        }
        lines.append("")

        lines.append("[BUTTON_CAPTURE]")
        if buttonRecords.isEmpty {
            lines.append("none")
        } else {
            for record in buttonRecords {
                let noteText = record.userNote.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: " ")
                var header = "BUTTON id=\(record.logIdentifier) status=\(record.status.rawValue) hid_events=\(record.events.count) macos_key_events=\(record.macOSKeyEvents.count) btle_log_events=\(record.btleServerEvents.count)"
                if !noteText.isEmpty {
                    header += " note=\(RemoteDeviceInformation.formatLogValue(noteText))"
                }
                lines.append(header)
                for event in record.events.prefix(12) {
                    if event.kind == "report" {
                        lines.append("  HID +\(event.elapsedMilliseconds)ms REPORT id=\(event.reportID) bytes=\(event.byteCount ?? 0) hex=\(event.rawHex ?? "")")
                    } else {
                        let page = event.usagePage.map { String(format: "0x%02X", $0) } ?? "unknown"
                        let usage = event.usage.map { String(format: "0x%02X", $0) } ?? "unknown"
                        lines.append("  HID +\(event.elapsedMilliseconds)ms VALUE id=\(event.reportID) page=\(page) usage=\(usage) val=\(event.integerValue ?? 0)")
                    }
                }
                for btleEvent in record.btleServerEvents.prefix(12) {
                    if btleEvent.isRedacted {
                        lines.append("  BTLE_LOG +\(btleEvent.elapsedMilliseconds)ms REDACTED id=\(btleEvent.reportID)")
                    } else {
                        lines.append("  BTLE_LOG +\(btleEvent.elapsedMilliseconds)ms REPORT id=\(btleEvent.reportID) bytes=\(btleEvent.byteCount ?? 0) hex=\(btleEvent.rawHex ?? "")")
                    }
                }
                for keyEvent in record.macOSKeyEvents.prefix(12) {
                    if keyEvent.kind == "systemDefined" {
                        lines.append("  MACOS_KEY +\(keyEvent.elapsedMilliseconds)ms systemDefined nx_key_type=\(keyEvent.nxKeyType.map(String.init) ?? "unknown") name=\(keyEvent.keyName ?? "unknown") state=\(keyEvent.nxKeyState ?? "unknown")")
                    } else {
                        var line = "  MACOS_KEY +\(keyEvent.elapsedMilliseconds)ms \(keyEvent.kind) key_code=\(keyEvent.keyCode.map(String.init) ?? "unknown")"
                        if let name = keyEvent.keyName, !name.isEmpty {
                            line += " name=\(name)"
                        }
                        if let mods = keyEvent.modifiersHex, !mods.isEmpty {
                            line += " mods=\(mods)"
                        }
                        lines.append(line)
                    }
                }
            }
        }
        lines.append("")

        lines.append("[VOICE_MODE_DETECTION]")
        lines.append("atvv_interaction_capability=\(atvv.parsedInteractionHex ?? "unknown")")
        lines.append("tap_mode_result=\(tapVoiceAttempt.result.rawValue)")
        lines.append("hold_mode_result=\(holdVoiceAttempt.result.rawValue)")
        lines.append("host_initiated_mic_open_result=\(hostInitiatedVoiceAttempt.result.rawValue)")
        appendVoiceAttemptLines(tapVoiceAttempt, into: &lines)
        appendVoiceAttemptLines(holdVoiceAttempt, into: &lines)
        appendVoiceAttemptLines(hostInitiatedVoiceAttempt, into: &lines)
        lines.append("")

        if !probeLogLines.isEmpty {
            lines.append("[TIMELINE]")
            lines.append(contentsOf: probeLogLines.suffix(100))
        }

        return lines.joined(separator: "\n")
    }

    private func appendVoiceAttemptLines(_ attempt: NewRemoteProbeVoiceModeAttempt, into lines: inout [String]) {
        lines.append("VOICE_TEST mode=\(attempt.mode.rawValue) tested=\(attempt.tested) result=\(attempt.result.rawValue) result_basis=\(attempt.evaluationReason) audio_packets=\(attempt.audioStreamStats.packetCount) audio_bytes=\(attempt.audioStreamStats.totalBytes) audio_duration_ms=\(attempt.audioStreamStats.streamDurationMilliseconds)")
        guard attempt.tested else { return }
        lines.append("  host_sent_mic_open=\(attempt.hostSentMicOpen) host_mic_open_trigger=\(attempt.hostMicOpenTrigger) device_sent_audio_stop=\(attempt.deviceSentAudioStop)")
        if !attempt.observedSessionIDs.isEmpty {
            let sessions = attempt.observedSessionIDs.map { String(format: "0x%02X", $0) }.joined(separator: ",")
            lines.append("  observed_session_ids=\(sessions)")
        }
        if let minB = attempt.audioStreamStats.minPacketBytes, let maxB = attempt.audioStreamStats.maxPacketBytes {
            lines.append("  audio_packet_bytes_range=\(minB)..\(maxB)")
        }
        if !attempt.audioStreamStats.characteristicUUIDs.isEmpty {
            lines.append("  audio_characteristics=\(attempt.audioStreamStats.characteristicUUIDs.joined(separator: ","))")
        }
        if let firstMs = attempt.audioStreamStats.firstPacketElapsedMilliseconds,
           let lastMs = attempt.audioStreamStats.lastPacketElapsedMilliseconds {
            lines.append("  audio_stream_span_ms=\(firstMs)..\(lastMs)")
        }
        if !attempt.audioStreamStats.sampleHeaderPrefixesHex.isEmpty {
            lines.append("  audio_header_prefixes=\(attempt.audioStreamStats.sampleHeaderPrefixesHex.joined(separator: " | "))")
        }
        if !attempt.audioStreamStats.samplePacketTimeline.isEmpty {
            let baseMs = attempt.audioStreamStats.firstPacketElapsedMilliseconds
                ?? attempt.audioStreamStats.samplePacketTimeline[0].elapsedMilliseconds
            let timeline = attempt.audioStreamStats.samplePacketTimeline.map { entry in
                "+\(max(0, entry.elapsedMilliseconds - baseMs))ms:\(entry.byteCount)B"
            }
            lines.append("  audio_packet_timeline=\(timeline.joined(separator: " "))")
        }
        if !attempt.audioStreamStats.sampleAudioPackets.isEmpty {
            let baseMs = attempt.audioStreamStats.firstPacketElapsedMilliseconds
                ?? attempt.audioStreamStats.sampleAudioPackets[0].elapsedMilliseconds
            lines.append(
                "  audio_frame_sample_packets=\(attempt.audioStreamStats.sampleAudioPackets.count) " +
                    "audio_frame_sample_bytes=\(attempt.audioStreamStats.sampleAudioBytes)"
            )
            for (index, sample) in attempt.audioStreamStats.sampleAudioPackets.enumerated() {
                lines.append(
                    "  AUDIO_SAMPLE #\(index + 1) +\(max(0, sample.elapsedMilliseconds - baseMs))ms " +
                        "bytes=\(sample.byteCount) hex=\(sample.payloadHex)"
                )
            }
        }
        for event in attempt.controlEvents.prefix(40) {
            if let hex = event.payloadHex {
                lines.append("  GATT +\(event.elapsedMilliseconds)ms \(event.direction.uppercased()) uuid=\(event.characteristicUUID) bytes=\(event.byteCount) hex=\(hex)")
            } else {
                let label = event.classification ?? NewRemoteProbeVoiceNotificationClassification.unknownCharacteristicNotify.rawValue
                lines.append("  GATT +\(event.elapsedMilliseconds)ms \(event.direction.uppercased()) uuid=\(event.characteristicUUID) bytes=\(event.byteCount) classification=\(label) payload=redacted")
            }
        }
        for event in attempt.hidEvents.prefix(20) {
            if event.kind == "report" {
                lines.append("  HID +\(event.elapsedMilliseconds)ms REPORT id=\(event.reportID) bytes=\(event.byteCount ?? 0) hex=\(event.rawHex ?? "")")
            } else {
                let page = event.usagePage.map { String(format: "0x%02X", $0) } ?? "unknown"
                let usage = event.usage.map { String(format: "0x%02X", $0) } ?? "unknown"
                lines.append("  HID +\(event.elapsedMilliseconds)ms VALUE id=\(event.reportID) page=\(page) usage=\(usage) val=\(event.integerValue ?? 0)")
            }
        }
        for keyEvent in attempt.macOSKeyEvents.prefix(12) {
            lines.append("  MACOS_KEY +\(keyEvent.elapsedMilliseconds)ms \(keyEvent.compactSummary)")
        }
    }
}

enum NewRemoteProbeCandidateMatcher {
    static func bestHIDMatch(
        for bleCandidate: NewRemoteProbeBLECandidate,
        among hidCandidates: [NewRemoteProbeHIDCandidate]
    ) -> NewRemoteProbeHIDCandidate? {
        guard !hidCandidates.isEmpty else { return nil }
        let normalizedBLE = bleCandidate.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !normalizedBLE.isEmpty {
            if let exact = hidCandidates.first(where: {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normalizedBLE
            }) {
                return exact
            }
            if let partial = hidCandidates.first(where: {
                let hidName = $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return hidName.contains(normalizedBLE) || normalizedBLE.contains(hidName)
            }) {
                return partial
            }
        }
        return hidCandidates.count == 1 ? hidCandidates.first : nil
    }
}
