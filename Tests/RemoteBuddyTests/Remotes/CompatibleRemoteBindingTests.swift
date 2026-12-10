import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Compatible remote identities")
@MainActor
struct CompatibleRemoteBindingTests {
    private let alternate = RemoteHIDIdentity(vendorID: 0x1234, productID: 0x5678)
    private func withSettings(_ body: @MainActor (AppSettings) throws -> Void) throws {
        let defaults = EphemeralUserDefaults()
        try body(AppSettings(defaults: defaults))
    }

    @Test func pnpIdentityUsesLittleEndianAndRejectsMissingOrInvalidMetadata() {
        #expect(RemoteHIDIdentity.fromPnP(Data([2, 0x34, 0x12, 0x78, 0x56, 0, 0])) == alternate)
        #expect(RemoteHIDIdentity.fromPnP(Data([1, 0x34, 0x12, 0x78, 0x56, 1, 0])) == alternate)
        for bytes: [UInt8] in [[], [2, 1], [3, 0x34, 0x12, 1, 0, 0, 0], [2, 0, 0, 1, 0, 0, 0]] {
            #expect(RemoteHIDIdentity.fromPnP(Data(bytes)) == nil)
        }
    }

    @Test func physicalIdentityMustBeUnambiguousBeforeAutomaticLearning() {
        let first = RemoteHIDCandidate(binding: .init(identity: alternate, fingerprint: "first"), name: "Compatible remote")
        let second = RemoteHIDCandidate(binding: .init(identity: alternate, fingerprint: "second"), name: "Compatible remote")
        #expect(RemoteHIDCandidate.identified(identity: alternate, among: [first, first]) == first)
        #expect(RemoteHIDCandidate.identified(identity: alternate, among: [first, second]) == nil)
        let conflicting = RemoteHIDCandidate(binding: .init(identity: .xiaomi, fingerprint: "first"), name: "Other interface")
        #expect(RemoteHIDCandidate.unambiguous([first, conflicting]).isEmpty)
    }

    @Test func alternateIdentityPersistsWithoutChangingOtherDeviceMappings() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let first = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let original = try #require(settings.remoteDeviceProfiles.first { $0.id == first })
        let binding = RemoteHIDBinding(identity: alternate, fingerprint: "selected-compatible-remote")
        #expect(settings.bindCompatibleHID(binding, to: google))
        #expect(settings.compatibleHIDBindings == [binding])
        #expect(!settings.bindCompatibleHID(binding, to: google))
        #expect(settings.remoteDeviceProfiles.first { $0.id == first } == original)
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.compatibleHIDBindings == [binding])
        #expect(reloaded.profileID(forHIDFingerprint: binding.fingerprint) == google)
        reloaded.remoteDeviceProfiles.removeAll { $0.id == google }
        #expect(reloaded.compatibleHIDBindings.isEmpty)
    }

    @Test func standardIdentitiesDoNotCreateExtraWhitelistEntries() throws {
        for identity in [RemoteHIDIdentity.xiaomi, .chromecast] {
            try withSettings { settings in
                let profile = settings.registerBluetoothRemote(identifier: UUID(), model: identity == .xiaomi ? .rc003 : .chromecastVoiceRemote)
                #expect(settings.bindCompatibleHID(.init(identity: identity, fingerprint: "standard"), to: profile))
                #expect(settings.compatibleHIDBindings.isEmpty)
                #expect(settings.profileID(forHIDFingerprint: "standard") == profile)
            }
        }
    }

    @Test func onlySelectedSupportedFamiliesAndUniqueBindingsCanBeLearned() throws {
        #expect(BridgeAppModel.canLearnHIDIdentity(model: .chromecastVoiceRemote, source: .chromecastRemote))
        #expect(!BridgeAppModel.canLearnHIDIdentity(model: .chromecastVoiceRemote, source: .xiaomiRemote))
        #expect(!BridgeAppModel.canLearnHIDIdentity(model: .unknown, source: .xiaomiRemote))
        #expect(!BridgeAppModel.canLearnHIDIdentity(model: .appleSiriRemoteA2854, source: .siriRemote))
        #expect(!BridgeAppModel.showsManualCompatibleHIDPicker(model: .chromecastVoiceRemote, source: .chromecastRemote))
        #expect(BridgeAppModel.showsManualCompatibleHIDPicker(model: .rc003, source: .xiaomiRemote))
        #expect(BridgeAppModel.showsManualCompatibleHIDPicker(model: .t1Remote, source: .t1Remote))
        try withSettings { settings in
            let first = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
            let second = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
            let binding = RemoteHIDBinding(identity: alternate, fingerprint: "same-device")
            #expect(settings.bindCompatibleHID(binding, to: first))
            #expect(!settings.bindCompatibleHID(binding, to: second))
            #expect(settings.compatibleHIDBindings.count == 1)
            #expect(!settings.bindCompatibleHID(.init(identity: .init(vendorID: 0, productID: 1), fingerprint: "bad"), to: first))
        }
    }

    @Test func dynamicMatchingAddsExactDeduplicatedPairsOnly() throws {
        let criteria = HIDRemoteMonitor.deviceMatchingCriteria(enabledFamilies: [.xiaomi, .googleATVV],
            additionalIdentities: [alternate, alternate, .xiaomi, .chromecast, .googleStreamer, .init(vendorID: 0, productID: 0)])
        #expect(criteria.count == 4)
        #expect(criteria.allSatisfy { $0.count == 2 })
        #expect(criteria.last?["VendorID"] as? Int == 0x1234)
        #expect(criteria.last?["ProductID"] as? Int == 0x5678)
    }

    @Test func googleSupportDoesNotBypassXiaomiPowerSuppression() throws {
        try withSettings { settings in
            let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
            let other = RemoteHIDIdentity(vendorID: 0x2345, productID: 0x6789)
            #expect(settings.bindCompatibleHID(.init(identity: alternate, fingerprint: "xiaomi"), to: xiaomi))
            #expect(settings.bindCompatibleHID(.init(identity: other, fingerprint: "google"), to: google))
            let blocked = HIDRemoteMonitor.monitoredFamilies(
                targetModel: .rc003,
                powerKeySuppressed: false,
                enabledFamilies: [.xiaomi, .googleATVV]
            )
            #expect(blocked.isEmpty)
            let discovery = HIDRemoteMonitor.monitoredFamilies(
                targetModel: nil,
                powerKeySuppressed: false,
                enabledFamilies: [.xiaomi, .googleATVV]
            )
            #expect(discovery == [.googleATVV])
            let identities = settings.compatibleHIDIdentities(for: discovery)
            #expect(identities == [other])
            let matches = HIDRemoteMonitor.deviceMatchingCriteria(
                enabledFamilies: discovery,
                additionalIdentities: identities
            )
            #expect(matches.count == 3)
            #expect(!matches.contains { ($0["VendorID"] as? Int) == Int(alternate.vendorID) })
            let protected = HIDRemoteMonitor.monitoredFamilies(
                targetModel: .rc003,
                powerKeySuppressed: true,
                enabledFamilies: [.xiaomi, .googleATVV]
            )
            #expect(protected == [.xiaomi])
            let pendingXiaomi = HIDRemoteMonitor.monitoredFamilies(
                targetModel: .unknown,
                powerKeySuppressed: true,
                enabledFamilies: [.xiaomi, .googleATVV]
            )
            #expect(pendingXiaomi == [.xiaomi])
            let unsafePending = HIDRemoteMonitor.monitoredFamilies(
                targetModel: .unknown,
                powerKeySuppressed: false,
                enabledFamilies: [.xiaomi, .googleATVV]
            )
            #expect(unsafePending.isEmpty)
        }
    }

    @Test func googleProtocolRecognitionUsesStoredBindingsWithoutLiveBLEConfirmation() throws {
        try withSettings { settings in
            let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
            #expect(settings.bindCompatibleHID(.init(identity: .chromecast, fingerprint: "google"), to: google))
            @MainActor func recognized(_ identity: RemoteHIDIdentity, _ fingerprint: String) -> Bool {
                HIDRemoteMonitor.matchesProtocolFamily(.googleATVV, identity: identity, fingerprint: fingerprint,
                    profiles: settings.remoteDeviceProfiles)
            }
            #expect(recognized(.chromecast, "google"))
            #expect(recognized(.chromecast, "other-device"))
            #expect(!recognized(alternate, "google"))
            #expect(settings.bindCompatibleHID(.init(identity: alternate, fingerprint: "clone"), to: google))
            #expect(recognized(alternate, "clone"))
            #expect(!recognized(.chromecast, "clone"))
            let index = try #require(settings.remoteDeviceProfiles.firstIndex { $0.id == google })
            settings.remoteDeviceProfiles[index].compatibleHIDBinding = .init(identity: alternate, fingerprint: "another-fingerprint")
            #expect(!recognized(alternate, "clone"))
            #expect(!settings.bindCompatibleHID(.init(identity: .xiaomi, fingerprint: "wrong-family"), to: google))
        }
    }

    @Test func automaticBindingRequiresMatchingNameEvenWithUniqueVIDPID() {
        let candidate = RemoteHIDCandidate(binding: .init(identity: alternate, fingerprint: "remote"), name: "Chromecast 遥控器")
        #expect(G9N9NProtocol.isCandidateName(candidate.name))
        #expect(RemoteHIDCandidate.identified(identity: alternate, expectedName: "Chromecast 遥控器", among: [candidate]) == candidate)
        #expect(RemoteHIDCandidate.identified(identity: alternate, expectedName: "Other remote", among: [candidate]) == nil)
        #expect(RemoteHIDCandidate.identified(identity: alternate, expectedName: "", among: [candidate]) == nil)
    }

    @Test func sameModelRemotesAreDisambiguatedByNameBeforeCheckingUniqueness() {
        let first = RemoteHIDCandidate(binding: .init(identity: alternate, fingerprint: "first"), name: " Living Room ")
        let second = RemoteHIDCandidate(binding: .init(identity: alternate, fingerprint: "second"), name: "Bedroom")
        let candidates = [first, second]
        #expect(RemoteHIDCandidate.identified(identity: alternate, expectedName: "living room", among: candidates) == first)
        #expect(RemoteHIDCandidate.identified(identity: alternate, expectedName: " BEDROOM ", among: candidates) == second)
        #expect(RemoteHIDCandidate.identified(identity: alternate, among: candidates) == nil)
        #expect(RemoteHIDCandidate.identified(identity: alternate, expectedName: " ", among: candidates) == nil)
        #expect(RemoteHIDCandidate.identified(identity: alternate, expectedName: "missing", among: candidates) == nil)
        let duplicateName = RemoteHIDCandidate(binding: .init(identity: alternate, fingerprint: "third"), name: "Bedroom")
        #expect(RemoteHIDCandidate.identified(identity: alternate, expectedName: "Bedroom", among: candidates + [duplicateName]) == nil)
    }

    @Test func chromecastStandardIdentityFallsBackToSingleUnboundCandidateOnNameMismatch() {
        let renamedGoogle = RemoteHIDCandidate(
            binding: .init(identity: .chromecast, fingerprint: "fp-google-1"),
            name: "Chromecast Remote"
        )
        let otherGoogle = RemoteHIDCandidate(
            binding: .init(identity: .chromecast, fingerprint: "fp-google-2"),
            name: "Chromecast Remote"
        )
        let renamedXiaomi = RemoteHIDCandidate(
            binding: .init(identity: .xiaomi, fingerprint: "fp-xiaomi-1"),
            name: "Mi RC003"
        )

        // Single unbound standard 18D1:9450 G9N9N resolves even when system Bluetooth name was customized or nil.
        #expect(
            BridgeAppModel.resolveHIDCandidate(
                forModel: .chromecastVoiceRemote,
                identity: .chromecast,
                expectedName: "Living Room Renamed",
                availableCandidates: [renamedGoogle, renamedXiaomi],
                boundFingerprints: []
            ) == renamedGoogle
        )
        #expect(
            BridgeAppModel.resolveHIDCandidate(
                forModel: .chromecastVoiceRemote,
                identity: .chromecast,
                expectedName: nil,
                availableCandidates: [renamedGoogle],
                boundFingerprints: []
            ) == renamedGoogle
        )

        // When two 18D1:9450 candidates exist, binding one to another profile disambiguates the remaining unit.
        #expect(
            BridgeAppModel.resolveHIDCandidate(
                forModel: .chromecastVoiceRemote,
                identity: .chromecast,
                expectedName: "Renamed",
                availableCandidates: [renamedGoogle, otherGoogle],
                boundFingerprints: []
            ) == nil
        )
        #expect(
            BridgeAppModel.resolveHIDCandidate(
                forModel: .chromecastVoiceRemote,
                identity: .chromecast,
                expectedName: "Renamed",
                availableCandidates: [renamedGoogle, otherGoogle],
                boundFingerprints: [otherGoogle.id]
            ) == renamedGoogle
        )

        // Non-Chromecast models continue requiring explicit name match.
        #expect(
            BridgeAppModel.resolveHIDCandidate(
                forModel: .rc003,
                identity: .xiaomi,
                expectedName: "Renamed Xiaomi",
                availableCandidates: [renamedXiaomi],
                boundFingerprints: []
            ) == nil
        )
    }

    @Test func replacingWhitelistRestoresMappingsWhileOldServicesAreStillReachable() throws {
        let defaults = EphemeralUserDefaults()
        let original = HIDUsageMapping(source: RemoteHIDKeyMappingPolicy.remoteVoiceKey.source, destination: 99)
        var mappings = [original]
        var mapper: RemoteHIDKeyMapper!
        defer { mapper = nil }
        mapper = RemoteHIDKeyMapper(serviceProvider: {
            guard mapper.additionalIdentities.contains(alternate) else { return [] }
            return [.init(registryID: 123, locationID: 9, readMappings: { mappings },
                setMappings: { mappings = $0; return true })]
        }, recoveryDefaults: defaults, bootID: "binding-test")
        mapper.additionalIdentities = [alternate]
        #expect(mapper.apply(suppressPowerKey: true))
        #expect(mapper.isPowerKeySuppressed)
        #expect(mappings != [original])
        mapper.additionalIdentities = []
        #expect(mappings == [original])
        #expect(!mapper.isApplied)
        #expect(!mapper.isPowerKeySuppressed)
    }

    @Test func addDeviceOpensDeviceSelectionWithoutResettingConfiguredTools() throws {
        try withSettings { settings in
            settings.setOnboardingVoiceTool(.voiceBuddy)
            settings.voiceKeyMode = .leftCommand
            settings.voiceTapModeEnabled = false
            let profile = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
            settings.selectRemoteProfile(profile)
            settings.completeOnboarding()
            let original = settings.remoteDeviceProfiles
            SettingsPageBehavior.beginDeviceSetup(settings: settings)
            #expect(settings.onboardingStep == .permissions)
            #expect(settings.onboardingPurpose == .addDevice)
            #expect(settings.canDismissOnboarding)
            #expect(!settings.isOnboardingComplete)
            #expect(settings.onboardingDevice == nil)
            #expect(settings.onboardingVoiceTool == .voiceBuddy)
            #expect(settings.voiceKeyMode == .leftCommand)
            #expect(settings.remoteDeviceProfiles == original)
        }
    }
}

@Suite("Xiaomi HID identity binding")
@MainActor
struct XiaomiHIDBindingTests {
    @Test(arguments: [false, true])
    func ambiguousBluetoothProfilesWaitForExplicitBinding(selectSecond: Bool) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let first = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let second = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.selectRemoteProfile(selectSecond ? second : first)
        let before = settings.remoteDeviceProfiles
        #expect(settings.registerHIDRemote(fingerprint: "second-remote") == nil)
        #expect(settings.remoteDeviceProfiles == before)
        #expect(settings.bindCompatibleHID(.init(identity: .xiaomi, fingerprint: "second-remote"), to: second))
        #expect(settings.profileID(forHIDFingerprint: "second-remote") == second)
        #expect(settings.remoteDeviceProfiles.first { $0.id == first }?.hidFingerprint == nil)
        #expect(settings.registerHIDRemote(fingerprint: "second-remote") == second)
        #expect(settings.registerHIDRemote(fingerprint: "first-remote") == first)
    }

    @Test func aSingleXiaomiCandidateDoesNotBindAppleOrGoogleProfiles() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let mappings = RemoteDeviceMappings(buttonBindings: AppSettings.defaultBindings,
            buttonShortcuts: [:], secondaryButtonBindings: [:])
        let apple = RemoteDeviceProfile(model: .appleSiriRemoteA2854, mappings: mappings)
        let google = RemoteDeviceProfile(model: .chromecastVoiceRemote, mappings: mappings)
        settings.remoteDeviceProfiles = [apple, google]
        settings.selectRemoteProfile(apple.id)
        let xiaomi = try #require(settings.registerHIDRemote(fingerprint: "xiaomi-only"))
        #expect(xiaomi != apple.id && xiaomi != google.id)
        #expect(settings.remoteDeviceProfiles.first { $0.id == apple.id }?.hidFingerprint == nil)
        #expect(settings.remoteDeviceProfiles.first { $0.id == google.id }?.hidFingerprint == nil)
    }
}
