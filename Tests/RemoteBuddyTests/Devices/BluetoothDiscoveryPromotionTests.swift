import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Bluetooth discovery promotion")
@MainActor
struct BluetoothDiscoveryPromotionTests {
    @Test func dailyRuntimeStopsDiscoveryWithoutStoppingRegisteredBridges() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        let model = BridgeAppModel(settings: settings)
        let identifier = UUID()
        _ = settings.registerBluetoothRemote(identifier: identifier, model: .rc003)
        let registered = BluetoothRemoteBridge(settings: settings, delegate: model, targetIdentifier: identifier)
        let discovery = BluetoothRemoteBridge(settings: settings, delegate: model)
        model.connections.bridges[identifier] = registered
        model.connections.discoveryBridge = discovery
        model.connections.states[ObjectIdentifier(discovery)] = .scanning
        model.started = true
        defer { model.started = false }
        #expect(!model.shouldDiscoverNewBluetoothRemotes)
        model.synchronizeBluetoothDiscovery()
        #expect(model.connections.discoveryBridge == nil)
        #expect(model.connections.states[ObjectIdentifier(discovery)] == nil)
        #expect(model.connections.bridges[identifier] === registered)
        model.refreshRemoteDiscovery()
        #expect(model.connections.discoveryBridge == nil)
    }

    @Test func discoveryRemainsAvailableForFirstDeviceSetupAndOnboardingSteps() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        let model = BridgeAppModel(settings: settings)
        // An empty profile list alone must not enroll system-paired hardware.
        #expect(!model.shouldDiscoverNewBluetoothRemotes)
        _ = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        #expect(!model.shouldDiscoverNewBluetoothRemotes)
        settings.onboardingCompletedVersion = 0
        for step: OnboardingStep in [.remoteAvailability, .remote, .controls] {
            settings.onboardingStep = step
            #expect(model.shouldDiscoverNewBluetoothRemotes)
        }
        settings.onboardingStep = .voiceTest
        #expect(!model.shouldDiscoverNewBluetoothRemotes)
    }

    @Test func freshInstallWithoutProfilesDoesNotDiscoverUntilUserReachesDeviceStep() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)
        // Mirrors a reinstall: no profiles, onboarding incomplete, default step.
        #expect(settings.remoteDeviceProfiles.isEmpty)
        #expect(!settings.isOnboardingComplete)
        #expect(settings.onboardingStep == .permissions)
        #expect(!model.shouldDiscoverNewBluetoothRemotes)
        settings.onboardingStep = .remote
        #expect(model.shouldDiscoverNewBluetoothRemotes)
    }

    @Test(arguments: ["step", "completion"])
    func settingsPublisherStopsDiscoveryAfterValuesAreCommitted(change: String) async throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.onboardingCompletedVersion = 0
        settings.onboardingStep = .controls
        let model = BridgeAppModel(settings: settings)
        let discovery = BluetoothRemoteBridge(settings: settings, delegate: model)
        model.connections.discoveryBridge = discovery
        model.connections.states[ObjectIdentifier(discovery)] = .scanning
        model.started = true
        defer { model.started = false }
        #expect(model.shouldDiscoverNewBluetoothRemotes)
        switch change {
        case "step": settings.onboardingStep = .voiceTest
        default: settings.onboardingCompletedVersion = AppSettings.currentOnboardingVersion
        }
        #expect(!model.shouldDiscoverNewBluetoothRemotes)
        try await waitForTestCondition("discovery bridge stopped") {
            model.connections.discoveryBridge == nil
                && model.connections.states[ObjectIdentifier(discovery)] == nil
        }
    }

    @Test func registrationPinsTheKnownBridgeIdentity() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)
        let identifier = UUID()
        let bridge = BluetoothRemoteBridge(settings: settings, delegate: model,
            excludedIdentifiers: { Set(model.connections.bridges.keys) })
        // Exercise registration's known-bridge identity fallback without a CBPeripheral.
        model.connections.bridges[identifier] = bridge
        model.connections.discoveryBridge = bridge
        #expect(bridge.targetIdentifier == nil)
        #expect(!bridge.acceptsCandidateIdentifier(identifier))
        let profileID = try #require(model.registerBluetoothBridgeIfNeeded(bridge))
        #expect(settings.profileID(forBluetoothIdentifier: identifier) == profileID)
        #expect(bridge.targetIdentifier == identifier)
        #expect(bridge.deviceIdentifier == identifier)
        #expect(bridge.acceptsCandidateIdentifier(identifier))
        #expect(model.connections.discoveryBridge == nil)
    }

    @Test func promotedDiscoveryBridgeRetainsItsDeviceAndCanReconnect() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)
        let identifier = UUID()
        let other = UUID()
        let bridge = BluetoothRemoteBridge(settings: settings, delegate: model,
            excludedIdentifiers: { Set(model.connections.bridges.keys) })
        model.connections.discoveryBridge = bridge
        #expect(bridge.deviceIdentifier == nil)
        #expect(bridge.acceptsCandidateIdentifier(identifier))

        // Simulate the verified handshake identity, without creating a Bluetooth manager.
        #expect(bridge.bindVerifiedIdentity(identifier))
        let profileID = try #require(model.registerBluetoothBridgeIfNeeded(bridge))
        #expect(model.connections.discoveryBridge == nil)
        #expect(model.connections.bridges[identifier] === bridge)
        #expect(settings.profileID(forBluetoothIdentifier: identifier) == profileID)

        // No peripheral is retained here, just as after sleep/disconnect teardown.
        #expect(bridge.deviceIdentifier == identifier)
        #expect(bridge.targetIdentifier == identifier)
        #expect(bridge.acceptsCandidateIdentifier(identifier))
        #expect(!bridge.acceptsCandidateIdentifier(other))
        #expect(VoiceRemoteAdmission.decide(identifier: identifier,
            targetIdentifier: bridge.targetIdentifier, advertisesVoiceService: false,
            name: "Renamed remote", advertisedName: nil) == .adoptSavedIdentity)
        #expect(!bridge.bindVerifiedIdentity(other))
        #expect(bridge.deviceIdentifier == identifier)
        #expect(model.registerBluetoothBridgeIfNeeded(bridge) == profileID)
    }

    @Test func discoveryStillExcludesRegisteredDevicesAndBoundBridgeAllowsScanFallback() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let model = BridgeAppModel(settings: settings)
        let identifier = UUID()
        let other = UUID()
        let discovery = BluetoothRemoteBridge(settings: settings, delegate: model,
            excludedIdentifiers: { [identifier] })
        #expect(!discovery.acceptsCandidateIdentifier(identifier))
        #expect(discovery.acceptsCandidateIdentifier(other))

        let registered = BluetoothRemoteBridge(settings: settings, delegate: model,
            targetIdentifier: identifier, excludedIdentifiers: { [identifier, other] })
        #expect(registered.acceptsCandidateIdentifier(identifier))
        #expect(!registered.acceptsCandidateIdentifier(other))
        // Saved identity does not bypass the foreign-product rejection.
        #expect(!VoiceRemoteAdmission.decide(identifier: identifier,
            targetIdentifier: registered.targetIdentifier, advertisesVoiceService: true,
            name: "Chromecast Remote", advertisedName: nil).isAdopted)
    }

    @Test func removeAndAddReplacementEnablesDiscoveryStartsFreshAndReconnectMatchesBluetoothProfile() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let firstID = UUID()
        let keptID = UUID()
        let firstProfile = settings.registerBluetoothRemote(identifier: firstID, model: .rc003)
        let keptProfile = settings.registerBluetoothRemote(identifier: keptID, model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(firstProfile)
        settings.setGainDB(18, for: firstProfile)
        settings.setBaseBinding(.init(action: .commandCopy, shortcut: nil), for: .ok, trigger: .singleClick, profileID: firstProfile)
        settings.completeOnboarding()

        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        #expect(!model.shouldDiscoverNewBluetoothRemotes)

        // Removing one device while another remains keeps background discovery off until user clicks Add Device.
        #expect(model.removeRemoteDevice(firstProfile))
        #expect(!model.shouldDiscoverNewBluetoothRemotes)
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingControlSource(.xiaomiRemote)
        settings.setOnboardingStep(.remote)
        #expect(model.shouldDiscoverNewBluetoothRemotes)

        // Adding a replacement remote creates a clean profile with default mappings and gain.
        let replacementID = UUID()
        let replacementProfile = settings.registerBluetoothRemote(identifier: replacementID, model: .rc003)
        #expect(replacementProfile != firstProfile)
        #expect(settings.gainDB(for: replacementProfile) != 18)
        #expect(settings.configuredAction(for: .ok, trigger: .singleClick, profileID: replacementProfile).action != .commandCopy)
        settings.selectRemoteProfile(replacementProfile)
        settings.setOnboardingStep(.complete)
        model.completeOnboardingSetup()
        #expect(!model.shouldDiscoverNewBluetoothRemotes)

        // Removing the final profiles must not re-enroll system-paired remotes.
        // Discovery resumes only when the user re-enters a device step.
        #expect(model.removeRemoteDevice(replacementProfile))
        #expect(model.removeRemoteDevice(keptProfile))
        #expect(!model.shouldDiscoverNewBluetoothRemotes)
        SettingsPageBehavior.beginDeviceSetup(settings: settings)
        settings.setOnboardingStep(.remote)
        #expect(model.shouldDiscoverNewBluetoothRemotes)

        // Reconnect action appears only for profiles backed by a Bluetooth identifier.
        let bluetoothProfile = RemoteDeviceProfile(
            model: .rc003,
            bluetoothIdentifier: UUID(),
            mappings: RemoteDeviceMappings(buttonBindings: [:], buttonShortcuts: [:], secondaryButtonBindings: [:])
        )
        let hidOnlyProfile = RemoteDeviceProfile(
            model: .rc003,
            bluetoothIdentifier: nil,
            mappings: RemoteDeviceMappings(buttonBindings: [:], buttonShortcuts: [:], secondaryButtonBindings: [:])
        )
        #expect(SettingsPageBehavior.showsReconnectAction(for: bluetoothProfile))
        #expect(!SettingsPageBehavior.showsReconnectAction(for: hidOnlyProfile))
    }
}
