import Foundation
import CoreBluetooth

/// Public G9N9N transport facts. Names and USB IDs identify candidates, not authenticity.
/// References: ATVVoice (ATVV v1.0), vibe-mote (Consumer Control reports).
enum G9N9NProtocol {
    static let vendorID = 0x18D1
    static let productID = 0x9450
    static let googleStreamerProductID = 0x9451

    /// Google vendor GATT service carrying TV-control button notifications when a G9N9N
    /// remote was previously configured on a TV for CEC/IR control (instead of HID 0x1812).
    static let vendorTVControlServiceUUID = "D343BFC0-5A21-4F05-BC7D-AF01F617B664"
    static let vendorTVControlNotifyUUID = "D343BFC5-5A21-4F05-BC7D-AF01F617B664"

    struct VendorTVControlEvent: Equatable {
        let button: RemoteButton
        let isDown: Bool
    }

    /// Parses 3-byte vendor GATT notifications from `D343BFC5`:
    /// `[state (0x00=down, 0x01=up), 0x00, androidKeyCode]`.
    static func parseVendorTVKeyNotification(_ data: Data) -> VendorTVControlEvent? {
        guard data.count >= 3 else { return nil }
        let bytes = Array(data)
        guard bytes[1] == 0x00 else { return nil }
        let isDown: Bool
        switch bytes[0] {
        case 0x00: isDown = true
        case 0x01: isDown = false
        default: return nil
        }
        let button: RemoteButton
        switch bytes[2] {
        case 0x18: button = .volumeUp
        case 0x19: button = .volumeDown
        case 0x1A: button = .power
        case 0xA4: button = .mute
        case 0xB2: button = .input
        default: return nil
        }
        return VendorTVControlEvent(button: button, isDown: isDown)
    }

    static func isGoogleStreamerCandidateName(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return [
            "google tv remote",
            "google tv streamer remote",
            "google tv streamer voice remote",
            "gy3le",
        ].contains(name)
    }

    static func isCandidateName(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        if ["chromecast", "chromecast remote", "chromecast voice remote", "chromecast 遥控器", "g9n9n"].contains(name) {
            return true
        }
        return isGoogleStreamerCandidateName(raw)
    }

    static let consumerButtons: [UInt16: RemoteButton] = [
        0x0042: .up, 0x0043: .down, 0x0044: .left, 0x0045: .right,
        0x0041: .ok, 0x0224: .back, 0x0223: .home,
        0x00E9: .volumeUp, 0x00EA: .volumeDown, 0x00E2: .mute,
        0x0077: .youtube, 0x0078: .netflix,
        // Captured G9N9N Consumer Control reports: vibe-mote/keys.py.
        0x0189: .input, 0x019E: .power,
        0x0089: .input,
    ]

    static func consumerButton(for usage: UInt16, model: RemoteModel? = nil) -> RemoteButton? {
        if model == .googleStreamerVoiceRemote {
            switch usage {
            case 0x0089, 0x0189, 0x0079, 0x022A:
                return .star
            default:
                break
            }
        }
        return consumerButtons[usage]
    }

    struct IndexedConsumerLayout: Equatable {
        let reportID: UInt32
        let usages: [UInt16]
        let reportCount: Int
    }

    // The validated G9N9N report 1 contains
    // two 8-bit indices into the descriptor's usage list, not 16-bit usages.
    static let indexedConsumerDescriptor = Data([
        0x05, 0x0c, 0x09, 0x01, 0xa1, 0x01, 0x85, 0x01,
        0x0a, 0x9e, 0x01, 0x09, 0xcd, 0x09, 0x42, 0x09, 0x43,
        0x09, 0x44, 0x09, 0x45, 0x09, 0x41, 0x09, 0xe2,
        0x0a, 0x21, 0x02, 0x0a, 0x23, 0x02, 0x0a, 0x24, 0x02,
        0x09, 0xe9, 0x09, 0xea, 0x09, 0x77, 0x09, 0x78,
        0x09, 0x79, 0x09, 0x89, 0x15, 0x01, 0x25, 0x11,
        0x95, 0x02, 0x75, 0x08, 0x81, 0x00, 0xc0,
    ])
    private static let indexedConsumerUsages: [UInt16] = [
        0x019e, 0x00cd, 0x0042, 0x0043, 0x0044, 0x0045,
        0x0041, 0x00e2, 0x0221, 0x0223, 0x0224, 0x00e9,
        0x00ea, 0x0077, 0x0078, 0x0079, 0x0089,
    ]
    private static let requiredDPadAndOKUsages: Set<UInt16> = [
        0x0041, 0x0042, 0x0043, 0x0044, 0x0045,
    ]

    static func parseIndexedConsumerLayout(_ descriptor: Data?) -> IndexedConsumerLayout? {
        guard let descriptor, !descriptor.isEmpty else { return nil }
        if descriptor.starts(with: indexedConsumerDescriptor) {
            return IndexedConsumerLayout(reportID: 1, usages: indexedConsumerUsages, reportCount: 2)
        }
        let bytes = Array(descriptor)
        var index = 0
        var usagePage: UInt32 = 0
        var reportID: UInt32 = 0
        var reportSize = 0
        var reportCount = 0
        var logicalMinimum: Int32?
        var logicalMaximum: Int32?
        var localUsages: [UInt16] = []
        var collectionDepth = 0
        var inConsumerControlAppCollection = false
        var seenConsumerControlAppCollection = false
        var matchedLayout: IndexedConsumerLayout?

        func unsignedValue(offset: Int, size: Int) -> UInt32 {
            var value: UInt32 = 0
            for i in 0..<size {
                value |= UInt32(bytes[offset + i]) << (8 * i)
            }
            return value
        }

        func signedValue(offset: Int, size: Int) -> Int32 {
            switch size {
            case 1: return Int32(Int8(bitPattern: bytes[offset]))
            case 2:
                let raw = UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
                return Int32(Int16(bitPattern: raw))
            case 4:
                return Int32(bitPattern: unsignedValue(offset: offset, size: 4))
            default:
                return 0
            }
        }

        while index < bytes.count {
            let header = bytes[index]
            if header == 0xFE { return nil }
            let sizeCode = header & 0x03
            let size = sizeCode == 3 ? 4 : Int(sizeCode)
            let payloadOffset = index + 1
            guard payloadOffset + size <= bytes.count else { return nil }
            let itemTagAndType = header & 0xFC
            index = payloadOffset + size

            switch itemTagAndType {
            case 0x04: // Usage Page (Global)
                usagePage = unsignedValue(offset: payloadOffset, size: size)
            case 0x84: // Report ID (Global)
                reportID = unsignedValue(offset: payloadOffset, size: size)
            case 0x14: // Logical Minimum (Global)
                logicalMinimum = signedValue(offset: payloadOffset, size: size)
            case 0x24: // Logical Maximum (Global)
                logicalMaximum = signedValue(offset: payloadOffset, size: size)
            case 0x74: // Report Size (Global)
                reportSize = Int(unsignedValue(offset: payloadOffset, size: size))
            case 0x94: // Report Count (Global)
                reportCount = Int(unsignedValue(offset: payloadOffset, size: size))
            case 0x08: // Usage (Local)
                let usage = UInt16(truncatingIfNeeded: unsignedValue(offset: payloadOffset, size: size))
                if inConsumerControlAppCollection, usagePage == 0x0C {
                    localUsages.append(usage)
                } else if !inConsumerControlAppCollection {
                    localUsages = [usage]
                }
            case 0xA0: // Collection (Main)
                let collectionType = unsignedValue(offset: payloadOffset, size: size)
                if collectionDepth == 0 && !seenConsumerControlAppCollection &&
                    usagePage == 0x0C && collectionType == 0x01 && localUsages.last == 0x0001 {
                    inConsumerControlAppCollection = true
                    seenConsumerControlAppCollection = true
                    localUsages.removeAll()
                }
                collectionDepth += 1
            case 0xC0: // End Collection (Main)
                collectionDepth -= 1
                if collectionDepth <= 0 {
                    if inConsumerControlAppCollection {
                        return matchedLayout
                    }
                    collectionDepth = 0
                }
                localUsages.removeAll()
            case 0x80: // Input (Main)
                let flags = unsignedValue(offset: payloadOffset, size: size)
                if inConsumerControlAppCollection,
                   matchedLayout == nil,
                   (flags & 0x03) == 0,
                   reportSize == 8,
                   logicalMinimum == 1,
                   logicalMaximum == Int32(localUsages.count),
                   (1...4).contains(reportCount),
                   reportID > 0,
                   requiredDPadAndOKUsages.isSubset(of: Set(localUsages)) {
                    matchedLayout = IndexedConsumerLayout(
                        reportID: reportID,
                        usages: localUsages,
                        reportCount: reportCount
                    )
                }
                localUsages.removeAll()
            case 0x90, 0xB0: // Output / Feature (Main)
                localUsages.removeAll()
            default:
                break
            }
        }
        return nil
    }

    // The validated HID version 0x0110 unit appends a vendor collection with other
    // report IDs after this complete report 1 collection. Report 1 is unchanged.
    static func usesIndexedConsumerLayout(_ descriptor: Data?) -> Bool {
        parseIndexedConsumerLayout(descriptor) != nil
    }

    /// Known Consumer Control layouts, with or without their report-ID byte.
    /// Malformed or unrelated reports are ignored; unknown usages in a valid
    /// Consumer Control snapshot do not discard known key edges.
    static func usages(
        reportID: UInt32,
        data: Data,
        descriptor: Data? = nil,
        payloadOnly: Bool = false,
        model: RemoteModel? = nil
    ) -> Set<UInt16>? {
        if let layout = parseIndexedConsumerLayout(descriptor) {
            guard reportID == layout.reportID else { return nil }
            let bytes: [UInt8]
            if payloadOnly {
                bytes = Array(data)
                guard (1...layout.reportCount).contains(bytes.count) else { return nil }
            } else {
                // A zero-only shortened snapshot can only release keys.
                if data == Data([0]) { return [] }
                var parsed = Array(data)
                if parsed.count == layout.reportCount + 1, parsed.first == UInt8(layout.reportID) {
                    parsed.removeFirst()
                }
                guard parsed.count == layout.reportCount else { return nil }
                bytes = parsed
            }
            guard bytes.allSatisfy({ Int($0) <= layout.usages.count }) else { return nil }
            return Set(bytes.compactMap { index -> UInt16? in
                guard index != 0,
                      let button = consumerButton(for: layout.usages[Int(index) - 1], model: model) else { return nil }
                return button.hidUsage
            })
        }
        guard reportID == 2 else { return nil }
        var bytes = Array(data)
        if !payloadOnly, bytes.count % 2 == 1, bytes.first == 2 { bytes.removeFirst() }
        guard !bytes.isEmpty, bytes.count % 2 == 0 else { return nil }
        var usages = Set<UInt16>()
        for offset in stride(from: 0, to: bytes.count, by: 2) {
            let usage = UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
            if usage == 0 { continue }
            guard let button = consumerButton(for: usage, model: model) else { continue }
            usages.insert(button.hidUsage)
        }
        return usages
    }

    static func requiresPairing(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == CBATTErrorDomain && [
            CBATTError.insufficientAuthentication.rawValue,
            CBATTError.insufficientEncryption.rawValue,
        ].contains(value.code)
    }

    static func acceptsCapabilities(_ caps: ATVVCapabilities) -> Bool {
        let supportedCodec = (caps.codecs & 0x02 != 0 && caps.selectedCodec == 0x02) ||
            (caps.codecs & 0x01 != 0 && caps.selectedCodec == 0x01)
        return caps.version == 0x0100 &&
            supportedCodec &&
            ATVVProtocol.supportsAudio(sampleRate: caps.sampleRate) &&
            ATVVProtocol.supportsFrameSize(caps.frameSize)
    }
}

/// Both asynchronous discovery results are mandatory; neither alone grants audio readiness.
struct G9N9NReadiness {
    private(set) var identityConfirmed = false
    private(set) var audioConfirmed = false
    private(set) var identifiedModel: RemoteModel?
    private var reportedIdentity: RemoteHIDIdentity?
    private var expectsModelNumber = false
    private var modelNumberResolved = false
    private var modelNumber: String?
    var isReady: Bool { identityConfirmed && audioConfirmed }

    mutating func expectModelNumber() {
        expectsModelNumber = true
        if !modelNumberResolved, reportedIdentity == .googleStreamer {
            identifiedModel = nil
            identityConfirmed = false
        }
    }

    // Retail model and DIS model strings can differ across compatible versions,
    // except 18D1:9451 batches where DIS 2A24 separates G9N9N ZTKA-IR57 from GY3LE.
    @discardableResult mutating func acceptIdentity(_ identity: RemoteHIDIdentity?) -> Bool {
        switch identity {
        case .chromecast:
            reportedIdentity = identity
            identifiedModel = .chromecastVoiceRemote
            identityConfirmed = true
            return true
        case .googleStreamer:
            reportedIdentity = identity
            if expectsModelNumber && !modelNumberResolved {
                identifiedModel = nil
                identityConfirmed = false
                return true
            }
            identifiedModel = Self.resolveGoogleStreamerModel(modelNumber: modelNumber)
            identityConfirmed = true
            return true
        default:
            reportedIdentity = nil
            identifiedModel = nil
            identityConfirmed = false
            return false
        }
    }

    mutating func resolveModelNumber(_ raw: String?) {
        modelNumber = raw
        modelNumberResolved = true
        if reportedIdentity == .googleStreamer {
            identifiedModel = Self.resolveGoogleStreamerModel(modelNumber: raw)
            identityConfirmed = true
        }
    }

    private static func resolveGoogleStreamerModel(modelNumber: String?) -> RemoteModel {
        ZTKAIR57Protocol.isMatchingModelNumber(modelNumber)
            ? .chromecastVoiceRemote
            : .googleStreamerVoiceRemote
    }

    @discardableResult mutating func acceptCapabilities(_ caps: ATVVCapabilities) -> Bool {
        audioConfirmed = G9N9NProtocol.acceptsCapabilities(caps)
        return audioConfirmed
    }
}
