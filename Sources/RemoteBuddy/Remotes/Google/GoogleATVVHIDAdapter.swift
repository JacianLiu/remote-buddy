import Foundation

@MainActor
final class GoogleATVVHIDAdapter: RemoteHIDProtocolAdapter {
    let family: RemoteProtocolFamily = .googleATVV
    let allowsDeviceSeizure = true

    func shouldLogRawReport(reportID: UInt32, descriptor: Data?) -> Bool {
        let indexedReportID = G9N9NProtocol.parseIndexedConsumerLayout(descriptor)?.reportID
        return reportID == 1 || reportID == 2 || reportID == indexedReportID
    }

    func decodeReport(
        reportID: UInt32,
        data: Data,
        descriptor: Data?,
        origin: HIDReportOrigin,
        source: String,
        model: RemoteModel?,
        googleIndexedReportsIncludeID: Bool,
        now: TimeInterval
    ) -> RemoteHIDDecodedReport {
        // On IOHID device callbacks ("device"), report-ID-prefixed descriptors always
        // carry the ID byte, so a shortened [1, 0] release is never payload-only Power.
        let payloadOnly = origin == .btleServerLog
        let indexedLayout = G9N9NProtocol.parseIndexedConsumerLayout(descriptor)
        let normalizedData = !payloadOnly &&
            indexedLayout?.reportID == reportID &&
            indexedLayout?.reportCount == 2 &&
            (source == "device" || googleIndexedReportsIncludeID) &&
            data == Data([UInt8(reportID), 0])
            ? Data([UInt8(reportID), 0, 0]) : data
        if indexedLayout == nil,
           model == nil || model == .chromecastVoiceRemote,
           let compactUsages = ZTKAIR57Protocol.usages(
               reportID: reportID,
               data: normalizedData,
               payloadOnly: payloadOnly
           ) {
            return .mapped(
                HIDRemoteMonitor.ParsedHIDReport(mappedUsages: compactUsages, observedPassthroughUsages: []),
                voiceHoldChanged: nil
            )
        }
        guard let usages = G9N9NProtocol.usages(
            reportID: reportID,
            data: normalizedData,
            descriptor: descriptor,
            payloadOnly: payloadOnly,
            model: model
        ) else {
            return .invalid
        }
        return .mapped(
            HIDRemoteMonitor.ParsedHIDReport(mappedUsages: usages, observedPassthroughUsages: []),
            voiceHoldChanged: nil
        )
    }

    func resetTransientState() {}

    func resetState() {}
}
