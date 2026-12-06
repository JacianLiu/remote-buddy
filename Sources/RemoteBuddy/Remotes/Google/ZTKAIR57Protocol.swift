import Foundation

/// Compact BLE HID report protocol observed on ZTKA-IR57 G9N9N-shell compatibles
/// (`18D1:9451`, Telink firmware). Ordinary keys use 2-byte codes (`0x01`–`0x0D`)
/// on Report ID 2 and 6-byte volume reports (`0x01`/`0x02`) on Report ID 1.
enum ZTKAIR57Protocol {
    static let disModelNumber = "ZTKA-IR57"

    static func isMatchingModelNumber(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let normalized = raw
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.caseInsensitiveCompare(disModelNumber) == .orderedSame
    }

    static let report2Buttons: [UInt16: RemoteButton] = [
        0x0001: .up,
        0x0002: .down,
        0x0003: .left,
        0x0004: .right,
        0x0005: .ok,
        0x0006: .back,
        0x0007: .home,
        0x0009: .mute,
        0x000A: .youtube,
        0x000B: .netflix,
        0x000C: .power,
        0x000D: .input,
    ]

    static let report1VolumeButtons: [UInt8: RemoteButton] = [
        0x01: .volumeUp,
        0x02: .volumeDown,
    ]

    /// Decodes a ZTKA-IR57 Report ID 1 (6-byte volume) or Report ID 2 (2-byte key) payload.
    /// Returns `nil` when the shape or key code does not match ZTKA-IR57 so callers can fall
    /// back to standard G9N9N/GY3LE Consumer Control decoding.
    static func usages(
        reportID: UInt32,
        data: Data,
        payloadOnly: Bool = false
    ) -> Set<UInt16>? {
        var bytes = Array(data)
        switch reportID {
        case 1:
            if !payloadOnly, bytes.count == 7, bytes.first == 1 {
                bytes.removeFirst()
            }
            guard bytes.count == 6,
                  bytes.allSatisfy({ $0 == 0 || report1VolumeButtons[$0] != nil })
            else { return nil }
            return Set(bytes.compactMap { report1VolumeButtons[$0]?.hidUsage })
        case 2:
            if !payloadOnly, bytes.count == 3, bytes.first == 2 {
                bytes.removeFirst()
            }
            guard bytes.count == 2 else { return nil }
            let code = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
            if code == 0 {
                return []
            }
            guard let button = report2Buttons[code] else { return nil }
            return [button.hidUsage]
        default:
            return nil
        }
    }

    static func isValidShortReport(_ report: BTLEServerReportLog.Report) -> Bool {
        usages(reportID: report.reportID, data: report.data, payloadOnly: true) != nil
    }
}
