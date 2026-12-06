import Foundation
import Testing
@testable import RemoteBuddy

@Suite("ZTKA-IR57 compatible G9N9N batch")
struct ZTKAIR57ProtocolTests {
    @Test func decodesAllFourteenCompactButtonsAndRejectsUnknownShapes() {
        let expectedReport2: [(UInt8, RemoteButton)] = [
            (0x01, .up),
            (0x02, .down),
            (0x03, .left),
            (0x04, .right),
            (0x05, .ok),
            (0x06, .back),
            (0x07, .home),
            (0x09, .mute),
            (0x0A, .youtube),
            (0x0B, .netflix),
            (0x0C, .power),
            (0x0D, .input),
        ]
        for (code, button) in expectedReport2 {
            #expect(ZTKAIR57Protocol.usages(reportID: 2, data: Data([code, 0x00]), payloadOnly: true) == [button.hidUsage])
            #expect(ZTKAIR57Protocol.usages(reportID: 2, data: Data([2, code, 0x00]), payloadOnly: false) == [button.hidUsage])
        }
        #expect(ZTKAIR57Protocol.usages(reportID: 2, data: Data([0x00, 0x00]), payloadOnly: true) == [])
        #expect(ZTKAIR57Protocol.usages(reportID: 2, data: Data([2, 0x00, 0x00]), payloadOnly: false) == [])

        let expectedReport1: [(UInt8, RemoteButton)] = [
            (0x01, .volumeUp),
            (0x02, .volumeDown),
        ]
        for (code, button) in expectedReport1 {
            let payload = Data([code, 0x00, 0x00, 0x00, 0x00, 0x00])
            #expect(ZTKAIR57Protocol.usages(reportID: 1, data: payload, payloadOnly: true) == [button.hidUsage])
            #expect(ZTKAIR57Protocol.usages(reportID: 1, data: Data([1]) + payload, payloadOnly: false) == [button.hidUsage])
        }
        let releaseReport1 = Data(repeating: 0x00, count: 6)
        #expect(ZTKAIR57Protocol.usages(reportID: 1, data: releaseReport1, payloadOnly: true) == [])

        // Reject unassigned gaps (0x08 / 0x0E), standard G9N9N consumer usages (0x0042), and non-volume 6-byte report 1.
        #expect(ZTKAIR57Protocol.usages(reportID: 2, data: Data([0x08, 0x00]), payloadOnly: true) == nil)
        #expect(ZTKAIR57Protocol.usages(reportID: 2, data: Data([0x0E, 0x00]), payloadOnly: true) == nil)
        #expect(ZTKAIR57Protocol.usages(reportID: 2, data: Data([0x42, 0x00]), payloadOnly: true) == nil)
        #expect(ZTKAIR57Protocol.usages(reportID: 1, data: Data([0x03, 0x00, 0x00, 0x00, 0x00, 0x00]), payloadOnly: true) == nil)
        #expect(ZTKAIR57Protocol.usages(reportID: 1, data: Data([0x03]), payloadOnly: true) == nil)
    }

    @Test func disambiguates18D19451BetweenZTKAIR57AndGY3LERegardlessOfCallbackOrder() throws {
        let capsData = Data([0x0B, 0x01, 0x00, 0x01, 0x03, 0x00, 0x86, 0x00, 0x00])
        let caps = try #require(ATVVCapabilities.parse(capsData, allowingLegacyLayout: false))
        #expect(caps.selectedCodec == 0x01)
        #expect(caps.sampleRate == 8_000)
        #expect(caps.frameSize == 134)
        #expect(caps.frameFormat == .inBandSixByteHeader)
        #expect(G9N9NProtocol.acceptsCapabilities(caps))

        // Order A: expectModelNumber -> PnP 18D1:9451 -> ModelNumber "ZTKA-IR57\0"
        var pnpFirst = G9N9NReadiness()
        pnpFirst.expectModelNumber()
        let pnpFirstCapsAccepted = pnpFirst.acceptCapabilities(caps)
        #expect(pnpFirstCapsAccepted)
        let pnpFirstIdentityAccepted = pnpFirst.acceptIdentity(.googleStreamer)
        #expect(pnpFirstIdentityAccepted)
        #expect(!pnpFirst.identityConfirmed)
        #expect(!pnpFirst.isReady)
        pnpFirst.resolveModelNumber("ZTKA-IR57\0")
        #expect(pnpFirst.identifiedModel == .chromecastVoiceRemote)
        #expect(pnpFirst.isReady)

        // Order B: expectModelNumber -> ModelNumber "ztka-ir57" -> PnP 18D1:9451
        var modelFirst = G9N9NReadiness()
        modelFirst.expectModelNumber()
        modelFirst.resolveModelNumber(" ztka-ir57 \n")
        #expect(!modelFirst.isReady)
        let modelFirstCapsAccepted = modelFirst.acceptCapabilities(caps)
        #expect(modelFirstCapsAccepted)
        let modelFirstIdentityAccepted = modelFirst.acceptIdentity(.googleStreamer)
        #expect(modelFirstIdentityAccepted)
        #expect(modelFirst.identifiedModel == .chromecastVoiceRemote)
        #expect(modelFirst.isReady)

        // Authentic or unlabelled 18D1:9451 keeps GY3LE identity.
        var gy3le = G9N9NReadiness()
        gy3le.expectModelNumber()
        let gy3leCapsAccepted = gy3le.acceptCapabilities(caps)
        #expect(gy3leCapsAccepted)
        let gy3leIdentityAccepted = gy3le.acceptIdentity(.googleStreamer)
        #expect(gy3leIdentityAccepted)
        gy3le.resolveModelNumber("GY3LE")
        #expect(gy3le.identifiedModel == .googleStreamerVoiceRemote)
        #expect(gy3le.isReady)

        var unavailableModel = G9N9NReadiness()
        unavailableModel.expectModelNumber()
        let unavailableCapsAccepted = unavailableModel.acceptCapabilities(caps)
        #expect(unavailableCapsAccepted)
        let unavailableIdentityAccepted = unavailableModel.acceptIdentity(.googleStreamer)
        #expect(unavailableIdentityAccepted)
        unavailableModel.resolveModelNumber(nil)
        #expect(unavailableModel.identifiedModel == .googleStreamerVoiceRemote)
        #expect(unavailableModel.isReady)

        // Standard 18D1:9450 does not block on 2A24 even if expectModelNumber() was called.
        var chromecast = G9N9NReadiness()
        chromecast.expectModelNumber()
        let chromecastCapsAccepted = chromecast.acceptCapabilities(caps)
        #expect(chromecastCapsAccepted)
        let chromecastIdentityAccepted = chromecast.acceptIdentity(.chromecast)
        #expect(chromecastIdentityAccepted)
        #expect(chromecast.identifiedModel == .chromecastVoiceRemote)
        #expect(chromecast.isReady)
    }

    @Test func decodes134ByteInBandHeaderFramesAndUpsamples8kHzTo16kHz() {
        let pipeline = ATVVAudioDecoder()
        let reference = IMAADPCMDecoder()
        let smoothing = PCMPostprocessor()

        // Frame 1: sequence 0x0001, reserved 0x00, predictor = 1000 (0x03E8), stepIndex = 10 (0x0A), 128B ADPCM (0x11)
        let frame1Header = Data([0x00, 0x01, 0x00, 0x03, 0xE8, 0x0A])
        let frame1Payload = Data(repeating: 0x11, count: 128)
        let frame1 = frame1Header + frame1Payload

        // Frame 2: sequence 0x0002, reserved 0x00, predictor = -1000 (0xFC18), stepIndex = 0 (0x00), 128B ADPCM (0x11)
        let frame2Header = Data([0x00, 0x02, 0x00, 0xFC, 0x18, 0x00])
        let frame2Payload = Data(repeating: 0x11, count: 128)
        let frame2 = frame2Header + frame2Payload

        let decodedBatches = pipeline.append(
            frame1 + frame2,
            frameSize: ATVVProtocol.inBandHeaderFrameSize,
            sampleRate: 8_000,
            frameFormat: .inBandSixByteHeader,
            gainDB: 0
        )
        #expect(decodedBatches.count == 2)
        #expect(decodedBatches[0].count == 512)
        #expect(decodedBatches[1].count == 512)

        reference.reset(predictor: 1000, stepIndex: 10)
        let pcm1 = reference.decode(frame1Payload)
        reference.reset(predictor: -1000, stepIndex: 0)
        let pcm2 = reference.decode(frame2Payload)

        var lastInput: Int?
        func upsample(_ samples: [Int16]) -> [Int16] {
            var out: [Int16] = []
            for s in samples {
                let current = Int(s)
                out.append(Int16(lastInput.map { ($0 + current) / 2 } ?? current))
                out.append(s)
                lastInput = current
            }
            return out
        }

        let expected1 = smoothing.process(upsample(pcm1), gainDB: 0)
        let expected2 = smoothing.process(upsample(pcm2), gainDB: 0)
        #expect(decodedBatches[0] == expected1)
        #expect(decodedBatches[1] == expected2)

        // Trailing partial frame <= 6 bytes (header only) is ignored by flush instead of emitting noise.
        pipeline.reset()
        #expect(
            pipeline.append(
                frame1Header,
                frameSize: ATVVProtocol.inBandHeaderFrameSize,
                sampleRate: 8_000,
                frameFormat: .inBandSixByteHeader,
                gainDB: 0
            ).isEmpty
        )
        #expect(
            pipeline.flush(
                frameSize: ATVVProtocol.inBandHeaderFrameSize,
                sampleRate: 8_000,
                frameFormat: .inBandSixByteHeader,
                gainDB: 0
            ) == nil
        )

        // Partial frame > 6 bytes decodes its remaining ADPCM nibbles cleanly on flush.
        pipeline.reset()
        #expect(
            pipeline.append(
                frame1Header + Data([0x11, 0x11]),
                frameSize: ATVVProtocol.inBandHeaderFrameSize,
                sampleRate: 8_000,
                frameFormat: .inBandSixByteHeader,
                gainDB: 0
            ).isEmpty
        )
        let tail = pipeline.flush(
            frameSize: ATVVProtocol.inBandHeaderFrameSize,
            sampleRate: 8_000,
            frameFormat: .inBandSixByteHeader,
            gainDB: 0
        )
        #expect(tail?.count == 8)
    }

    @Test func attributorValidatesZTKAIR57ShortAndSixByteReports() {
        let remote = UUID()
        var attributor = BTLEServerReportLog.Attributor()

        #expect(BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 2, data: Data([0x05, 0x00]))))
        #expect(BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 2, data: Data([0x0D, 0x00]))))
        #expect(BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 1, data: Data([0x01, 0x00, 0x00, 0x00, 0x00, 0x00]))))
        #expect(BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 1, data: Data([0x00, 0x00, 0x00, 0x00, 0x00, 0x00]))))
        #expect(!BTLEServerReportLog.isValidG9N9NShortReport(.init(reportID: 1, data: Data([0x03, 0x00, 0x00, 0x00, 0x00, 0x00]))))

        let press = attributor.accept(.indication(peripheral: remote, timestamp: 1.00), peripherals: [remote])
        #expect(press == nil)
        #expect(
            attributor.accept(
                .report(.init(reportID: 1, data: Data([0x01, 0x00, 0x00, 0x00, 0x00, 0x00])), timestamp: 1.01),
                peripherals: [remote]
            ) == .report(.init(peripheral: remote, reportID: 1, data: Data([0x01, 0x00, 0x00, 0x00, 0x00, 0x00])))
        )
        // Dispatch-less 6-byte all-zero release resolves back to the held peripheral.
        #expect(
            attributor.accept(
                .report(.init(reportID: 1, data: Data(repeating: 0x00, count: 6)), timestamp: 1.20),
                peripherals: [remote]
            ) == .report(.init(peripheral: remote, reportID: 1, data: Data(repeating: 0x00, count: 6)))
        )
    }

    @Test @MainActor func bleOnlyMonitorRoutesZTKAIR57LogReportsWithoutIOHIDDevice() {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let bleID = UUID()
        let profileID = settings.registerBluetoothRemote(identifier: bleID, model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(profileID)
        settings.setHIDInputMode(.bluetoothLogRecovery, for: profileID)
        settings.completeOnboarding()
        settings.setAction(.commandQuit, for: .youtube)

        var invoked: [RemoteButton] = []
        var observed: [Set<RemoteButton>] = []
        var active = Set<RemoteButton>()
        let monitor = HIDRemoteMonitor(
            settings: settings,
            enabledFamilies: .allSupported,
            profileID: profileID,
            targetFingerprint: nil,
            runtimePermissions: { true },
            nativeSuppressionAvailable: { true },
            actionPerformer: { button, _, _ in
                invoked.append(button)
                return true
            },
            diagnosticLogger: { _ in }
        )
        monitor.onButtonPressed = { id, fingerprint, _ in
            #expect(fingerprint == nil)
            guard let id else { return nil }
            return (id, true)
        }
        monitor.onObservedButtonReport = { _, buttons in
            observed.append(buttons)
        }
        monitor.onActiveButtons = { _, buttons in
            active = buttons
        }

        // YouTube press (0A 00) and release (00 00)
        monitor.handleBluetoothOnlyBTLEServerLogReport(reportID: 2, data: Data([0x0A, 0x00]), model: .chromecastVoiceRemote)
        #expect(active == [.youtube])
        #expect(invoked == [.youtube])
        #expect(observed.last == [.youtube])
        monitor.handleBluetoothOnlyBTLEServerLogReport(reportID: 2, data: Data([0x00, 0x00]), model: .chromecastVoiceRemote)
        #expect(active.isEmpty)

        // Volume Up 6-byte Report ID 1 (01 00 00 00 00 00) and release
        monitor.handleBluetoothOnlyBTLEServerLogReport(
            reportID: 1,
            data: Data([0x01, 0x00, 0x00, 0x00, 0x00, 0x00]),
            model: .chromecastVoiceRemote
        )
        #expect(active == [.volumeUp])
        monitor.handleBluetoothOnlyBTLEServerLogReport(
            reportID: 1,
            data: Data(repeating: 0x00, count: 6),
            model: .chromecastVoiceRemote
        )
        #expect(active.isEmpty)

        monitor.stop()
    }

    @Test @MainActor func btleLogMonitorLifecycleIsGatedOnOptInAndInstalledProfile() async {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let bleID = UUID()
        let profileID = settings.registerBluetoothRemote(identifier: bleID, model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(profileID)
        settings.setHIDInputMode(.bluetoothLogRecovery, for: profileID)
        settings.completeOnboarding()

        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            permissionSnapshotProvider: {
                HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
            }
        )
        model.bluetoothLoggingProfileStatusProvider = { .installed }
        defer {
            model.setG9N9NBluetoothLogRecoveryEnabled(false)
            model.stop()
        }
        model.started = true
        model.synchronizeBTLEServerLogSource()
        #expect(model.btleLogMonitors.isEmpty)

        model.setG9N9NBluetoothLogRecoveryEnabled(true)
        await model.bluetoothLoggingProfileRefreshTask?.value
        #expect(model.btleLogMonitors[profileID] != nil)

        model.setG9N9NBluetoothLogRecoveryEnabled(false)
        #expect(model.btleLogMonitors.isEmpty)
    }
}
