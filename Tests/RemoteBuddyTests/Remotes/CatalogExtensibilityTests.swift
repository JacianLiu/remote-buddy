import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Catalog extensibility invariants")
struct CatalogExtensibilityTests {
    @Test func voiceToolRegistryCoversAllCasesAndDerivesCapabilitiesConsistently() {
        let nonUnselected = OnboardingVoiceTool.allCases.filter { $0 != .unselected }
        #expect(VoiceToolRegistry.visibleTools == nonUnselected)
        #expect(Set(VoiceToolRegistry.visibleTools).count == nonUnselected.count)
        #expect(VoiceToolRegistry.descriptor(for: .unselected).tool == .unselected)

        for tool in VoiceToolRegistry.visibleTools {
            let descriptor = VoiceToolRegistry.descriptor(for: tool)
            #expect(descriptor.tool == tool)
            #expect(descriptor.supportsHoldVoiceRecording == descriptor.supportedModes.contains(.hold))
            #expect(!descriptor.iconSystemName.isEmpty)
            #expect(!descriptor.guideSteps.isEmpty)
            for step in descriptor.guideSteps {
                if case let .screenshot(shot) = step.content {
                    #expect(VoiceToolRegistry.screenshotMetadata(for: shot.resourceName) == shot)
                }
            }
        }
    }

    @Test func remoteCatalogCoversAllModelsSetupDevicesAndAssets() {
        #expect(Set(RemoteCatalog.allDescriptors.map(\.model)) == Set(RemoteModel.allCases))
        #expect(RemoteCatalog.allDescriptors.count == RemoteModel.allCases.count)

        let bundle = RemoteBuddyResourceBundle.mainOrDevelopment
        for model in RemoteModel.allCases {
            let descriptor = RemoteCatalog.descriptor(for: model)
            #expect(descriptor.model == model)

            if let layout = descriptor.mappingLayout {
                #expect(bundle.url(forResource: layout.illustrationResource, withExtension: "png") != nil)
                let placedButtons = layout.placements.map(\.button)
                #expect(Set(placedButtons).count == placedButtons.count)
                #expect(Set(placedButtons) == Set(descriptor.customizableButtons))
            }

            if let photo = descriptor.photoResource {
                #expect(bundle.url(forResource: photo, withExtension: "png") != nil)
            }

            for row in descriptor.commonPhraseExtraRows {
                for case let button? in row {
                    #expect(CommonPhraseStore.buttons.contains(button))
                }
            }
        }

        for device in RemoteSetupDevice.allCases {
            let descriptor = RemoteCatalog.descriptor(for: device)
            #expect(descriptor.setupDevice == device)
            if let setupImage = descriptor.setupIllustrationResource {
                #expect(bundle.url(forResource: setupImage, withExtension: "png") != nil)
            }
        }

        #expect(RemoteCatalog.model(matchingDISModelNumber: "RC001") == .rc001)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "RC003") == .rc003)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "G9N9N") == nil)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "GY3LE") == nil)
        #expect(RemoteCatalog.model(matchingDISModelNumber: "") == nil)
    }

    @Test @MainActor func runtimeProtocolAdaptersAdmissionRulesAndMappingSpecsAlignWithCatalog() {
        #expect(Set(RemoteCatalog.bluetoothAdmissionRules.map(\.family)) == RemoteProtocolFamily.allSupported)

        let id = UUID()
        #expect(VoiceRemoteAdmission.decide(
            identifier: id,
            targetIdentifier: nil,
            advertisesVoiceService: true,
            name: "Chromecast",
            advertisedName: nil,
            enabledFamilies: .xiaomiOnly
        ) == .rejectForeignProduct("chromecast"))
        #expect(VoiceRemoteAdmission.decide(
            identifier: id,
            targetIdentifier: nil,
            advertisesVoiceService: true,
            name: "Chromecast",
            advertisedName: nil,
            enabledFamilies: [.xiaomi, .googleATVV]
        ) == .adoptRecognizedName("Chromecast"))
        #expect(VoiceRemoteAdmission.decide(
            identifier: id,
            targetIdentifier: nil,
            advertisesVoiceService: true,
            name: "T1-Remote",
            advertisedName: nil,
            enabledFamilies: [.xiaomi, .t1Remote]
        ) == .adoptRecognizedName("T1-Remote"))

        #expect(RemoteCatalog.standardHIDIdentities(for: [.xiaomi]) == [.xiaomi])
        #expect(Set(RemoteCatalog.standardHIDIdentities(for: .allSupported)) == [
            .xiaomi, .chromecast, .googleStreamer, .t1Remote,
        ])
        #expect(RemoteCatalog.allowsHIDSeizure(for: .xiaomi))
        #expect(RemoteCatalog.allowsHIDSeizure(for: .googleATVV))
        #expect(!RemoteCatalog.allowsHIDSeizure(for: .t1Remote))

        let adapters = RemoteCatalog.makeHIDAdapters()
        #expect(Set(adapters.keys) == RemoteProtocolFamily.allSupported)
        #expect(adapters[.xiaomi]?.allowsDeviceSeizure == true)
        #expect(adapters[.googleATVV]?.allowsDeviceSeizure == true)
        #expect(adapters[.t1Remote]?.allowsDeviceSeizure == false)

        if case let .mapped(report, voiceHoldChanged) = adapters[.xiaomi]?.decodeReport(
            reportID: 1,
            data: Data([
                UInt8(RemoteButton.power.hidUsage & 0xFF),
                UInt8(RemoteButton.power.hidUsage >> 8),
            ]),
            descriptor: nil,
            origin: .iohid,
            source: "device",
            model: .rc003,
            googleIndexedReportsIncludeID: false,
            now: 0
        ) {
            #expect(report.mappedUsages == [RemoteButton.power.hidUsage])
            #expect(voiceHoldChanged == nil)
        } else {
            Issue.record("Expected XiaomiHIDAdapter to decode power press report")
        }

        if case let .mapped(report, voiceHoldChanged) = adapters[.googleATVV]?.decodeReport(
            reportID: 2,
            data: Data([0x42, 0x00, 0x00, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "device",
            model: .chromecastVoiceRemote,
            googleIndexedReportsIncludeID: false,
            now: 0
        ) {
            #expect(report.mappedUsages == [RemoteButton.up.hidUsage])
            #expect(voiceHoldChanged == nil)
        } else {
            Issue.record("Expected GoogleATVVHIDAdapter to decode up press report")
        }

        if case let .mapped(report, voiceHoldChanged) = adapters[.t1Remote]?.decodeReport(
            reportID: T1RemoteProtocol.keyboardReportID,
            data: Data([0x01, 0x00, 0x00, 0xAA, 0x00, 0x00, 0x00, 0x00, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "device",
            model: .t1Remote,
            googleIndexedReportsIncludeID: false,
            now: 0
        ) {
            #expect(report.mappedUsages.isEmpty)
            #expect(voiceHoldChanged == true)
            adapters[.t1Remote]?.resetState()
        } else {
            Issue.record("Expected T1RemoteHIDAdapter to decode voice hold key report")
        }

        let xiaomiSpec = RemoteCatalog.hidKeyMappingSpec(for: .xiaomi)
        let t1Spec = RemoteCatalog.hidKeyMappingSpec(for: .t1Remote)
        #expect(xiaomiSpec.standardIdentities == [.xiaomi])
        #expect(!xiaomiSpec.requiresCompleteMapping)
        #expect(t1Spec.standardIdentities == [.t1Remote])
        #expect(t1Spec.requiresCompleteMapping)
        #expect(Set(RemoteCatalog.allHIDKeyMappingSpecs.map(\.family)) == [.xiaomi, .t1Remote])

        for family in RemoteProtocolFamily.allCases {
            let matching = RemoteCatalog.allDescriptors.filter { $0.protocolFamily == family }
            #expect(!matching.isEmpty)
            #expect(Set(matching.map(\.allowsHIDSeizure)).count == 1)
            #expect(Set(matching.map(\.requiresPowerKeySuppressionForHIDMonitoring)).count == 1)
        }

        #expect(!T1RemoteDescriptor.descriptor.hasHardwareVoiceKey)
        for descriptor in RemoteCatalog.allDescriptors
        where descriptor.protocolFamily != nil || descriptor.model == .unknown {
            #expect(descriptor.hasHardwareVoiceKey == !descriptor.model.isATVVRemote)
        }

        let t1Adapter = T1RemoteHIDAdapter()
        _ = t1Adapter.decodeReport(
            reportID: T1RemoteProtocol.consumerReportID,
            data: Data([0x02, 0x24, 0x02]),
            descriptor: nil,
            origin: .iohid,
            source: "device",
            model: .t1Remote,
            googleIndexedReportsIncludeID: false,
            now: 0
        )
        _ = t1Adapter.decodeReport(
            reportID: T1RemoteProtocol.keyboardReportID,
            data: Data([0x01, 0x00, 0x00, 0xAA, 0x28, 0x00, 0x00, 0x00, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "device",
            model: .t1Remote,
            googleIndexedReportsIncludeID: false,
            now: 0
        )
        #expect(t1Adapter.voiceHoldActive)

        t1Adapter.resetTransientState()
        #expect(!t1Adapter.voiceHoldActive)

        if case let .mapped(report, _) = t1Adapter.decodeReport(
            reportID: T1RemoteProtocol.systemControlReportID,
            data: Data([0x03, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "device",
            model: .t1Remote,
            googleIndexedReportsIncludeID: false,
            now: 0
        ) {
            #expect(report.mappedUsages == [RemoteButton.back.hidUsage])
            #expect(report.observedPassthroughUsages == [RemoteButton.ok.hidUsage])
        } else {
            Issue.record("Expected T1RemoteHIDAdapter to preserve held usages across resetTransientState()")
        }

        t1Adapter.resetState()
        if case let .mapped(report, _) = t1Adapter.decodeReport(
            reportID: T1RemoteProtocol.systemControlReportID,
            data: Data([0x03, 0x00]),
            descriptor: nil,
            origin: .iohid,
            source: "device",
            model: .t1Remote,
            googleIndexedReportsIncludeID: false,
            now: 0
        ) {
            #expect(report.mappedUsages.isEmpty)
            #expect(report.observedPassthroughUsages.isEmpty)
        } else {
            Issue.record("Expected T1RemoteHIDAdapter to clear usages after resetState()")
        }
    }

    @Test @MainActor func legacyPersistedProfileKeysDecodeAndMigrateToNewKeys() throws {
        let profileID = UUID()
        let legacyJSON = """
        [
          {
            "id": "\(profileID.uuidString)",
            "model": "chromecast_voice_remote",
            "customName": "Living Room Chromecast",
            "g9n9nInputMode": "bluetooth_log_recovery",
            "g9n9nVoiceButtonMode": "hold_to_talk",
            "mappings": {
              "buttonBindings": {},
              "buttonShortcuts": {},
              "secondaryButtonBindings": {}
            }
          }
        ]
        """
        let data = try #require(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode([RemoteDeviceProfile].self, from: data)
        #expect(decoded.count == 1)
        #expect(decoded[0].hidInputMode == .bluetoothLogRecovery)
        #expect(decoded[0].effectiveHIDInputMode == .bluetoothLogRecovery)
        #expect(decoded[0].voiceButtonMode == .holdToTalk)
        #expect(decoded[0].effectiveVoiceButtonMode == .holdToTalk)

        let defaults = EphemeralUserDefaults()
        defaults.set(data, forKey: "remoteDeviceProfiles")
        defaults.set(profileID.uuidString, forKey: "selectedRemoteProfileID")
        let settings = AppSettings(defaults: defaults)
        #expect(settings.hidInputMode(for: profileID) == .bluetoothLogRecovery)
        #expect(settings.voiceButtonMode(for: profileID) == .holdToTalk)

        let reencoded = try JSONEncoder().encode(decoded)
        let jsonObject = try #require(JSONSerialization.jsonObject(with: reencoded) as? [[String: Any]])
        #expect(jsonObject.first?["hidInputMode"] as? String == "bluetooth_log_recovery")
        #expect(jsonObject.first?["voiceButtonMode"] as? String == "hold_to_talk")
        #expect(jsonObject.first?["g9n9nInputMode"] == nil)
        #expect(jsonObject.first?["g9n9nVoiceButtonMode"] == nil)

        let mixedJSON = """
        {
          "id": "\(profileID.uuidString)",
          "model": "chromecast_voice_remote",
          "customName": "Living Room Chromecast",
          "hidInputMode": "full",
          "g9n9nInputMode": "bluetooth_log_recovery",
          "voiceButtonMode": "smart_toggle",
          "g9n9nVoiceButtonMode": "hold_to_talk",
          "mappings": {
            "buttonBindings": {},
            "buttonShortcuts": {},
            "secondaryButtonBindings": {}
          }
        }
        """
        let mixedProfile = try JSONDecoder().decode(
            RemoteDeviceProfile.self,
            from: try #require(mixedJSON.data(using: .utf8))
        )
        #expect(mixedProfile.hidInputMode == .full)
        #expect(mixedProfile.voiceButtonMode == .smartToggle)
    }
}
