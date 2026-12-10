import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Onboarding remote selection") @MainActor
struct OnboardingRemoteSelectionTests {
    @Test(arguments: [OnboardingControlSource.xiaomiRemote, .chromecastRemote])
    func selectsTheOnlyConnectedRemoteMatchingTheChosenFamily(source: OnboardingControlSource) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        let expected = source == .xiaomiRemote ? xiaomi : google
        settings.selectRemoteProfile(source == .xiaomiRemote ? google : xiaomi)
        settings.onboardingControlSource = source
        settings.setOnboardingStep(.remote)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.connectedRemoteProfileIDs = [xiaomi, google]
        model.selectOnboardingRemoteIfNeeded()
        #expect(settings.selectedRemoteProfileID == expected)
    }

    @Test func waitsForAConnectionAndDoesNotGuessBetweenMultipleMatchingRemotes() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let first = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let second = settings.registerBluetoothRemote(identifier: UUID(), model: .rc001)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(google)
        settings.onboardingControlSource = .xiaomiRemote
        settings.setOnboardingStep(.remote)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.selectOnboardingRemoteIfNeeded()
        #expect(settings.selectedRemoteProfileID == google)
        model.connectedRemoteProfileIDs = [first, second, google]
        model.selectOnboardingRemoteIfNeeded()
        #expect(settings.selectedRemoteProfileID == google)
        settings.selectRemoteProfile(second)
        model.selectOnboardingRemoteIfNeeded()
        #expect(settings.selectedRemoteProfileID == second)
        model.connectedRemoteProfileIDs = [first, google]
        model.selectOnboardingRemoteIfNeeded()
        #expect(settings.selectedRemoteProfileID == first)
    }

    @Test func explicitUnsupportedDeviceSelectionSurvivesConnectedRemotePreselection() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        settings.setOnboardingStep(.remoteAvailability)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.connectedRemoteProfileIDs = [xiaomi]
        let view = OnboardingView(model: model, permissionOverrides: .allGranted)
        view.routeConnectedPhysicalRemoteIfNeeded()
        #expect(settings.onboardingDevice == .xiaomi)
        view.selectDevice(.siriRemote)
        view.routeConnectedPhysicalRemoteIfNeeded()
        #expect(settings.onboardingDevice == .siriRemote)
        #expect(settings.onboardingControlSource == .unselected)
        #expect(!view.canContinue)
        view.continueFlow()
        #expect(settings.onboardingStep == .remoteAvailability)
        #expect(settings.onboardingDevice == .siriRemote)
        view.selectDevice(.xiaomi)
        #expect(view.canContinue)
    }

    @Test func otherStepsKeepTheCurrentDeviceSelection() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.selectRemoteProfile(google)
        settings.onboardingControlSource = .xiaomiRemote
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        model.connectedRemoteProfileIDs = [xiaomi]
        for step in OnboardingStep.visibleCases where step != .remote {
            settings.setOnboardingStep(step)
            model.selectOnboardingRemoteIfNeeded()
            #expect(settings.selectedRemoteProfileID == google)
        }
    }

    @Test func enteringRemoteAvailabilityPreselectsFirstRemoteWhenUnselected() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setOnboardingStep(.remoteAvailability)
        let model = BridgeAppModel(settings: settings, initialAudioDevices: [])
        let view = OnboardingView(model: model, permissionOverrides: .allGranted)

        view.prepareForStep(.remoteAvailability)
        #expect(settings.onboardingDevice == .chromecastG9N9N)
        #expect(settings.onboardingControlSource == .chromecastRemote)
        #expect(view.canContinue)

        view.selectDevice(.t1Remote)
        view.prepareForStep(.remoteAvailability)
        #expect(settings.onboardingDevice == .t1Remote)
        #expect(settings.onboardingControlSource == .t1Remote)

        view.selectDevice(.siriRemote)
        view.prepareForStep(.remoteAvailability)
        #expect(settings.onboardingDevice == .siriRemote)
        #expect(settings.onboardingControlSource == .unselected)
    }
}

@Suite("G9N9N setup button reports")
struct G9N9NOnboardingTests {
    @Test func singleButtonsSatisfySetupChecksWithoutBypassingVoiceOrPermissions() throws {
        var capabilities = OnboardingCapabilities(
            bluetoothGranted: true, inputMonitoringGranted: true,
            accessibilityGranted: true, remoteConnected: true
        )
        func allows(_ step: OnboardingStep, _ state: OnboardingCapabilities) -> Bool {
            OnboardingFlowPolicy.canContinue(from: step, voiceTool: .doubao,
                selectedDevice: .chromecastG9N9N, capabilities: state)
        }
        #expect(!allows(.remote, capabilities))

        // A single OK press satisfies the first button check.
        var observed = try #require(G9N9NProtocol.usages(reportID: 1,
            data: Data([1, 7, 0]), descriptor: G9N9NProtocol.indexedConsumerDescriptor))
        #expect(observed == [RemoteButton.ok.hidUsage])
        capabilities.remoteButtonObserved = !observed.isEmpty
        capabilities.testedRemoteButtonCount = observed.count
        #expect(allows(.remote, capabilities))
        #expect(!allows(.controls, capabilities))

        // Two further individual buttons satisfy the three-distinct-key gate.
        for index: UInt8 in [3, 11] {
            observed.formUnion(try #require(G9N9NProtocol.usages(reportID: 1,
                data: Data([1, index, 0]), descriptor: G9N9NProtocol.indexedConsumerDescriptor)))
        }
        capabilities.testedRemoteButtonCount = observed.count
        #expect(observed.count == 3)
        #expect(allows(.controls, capabilities))
        #expect(!allows(.voiceTest, capabilities))
        capabilities.accessibilityGranted = false
        #expect(!allows(.remote, capabilities))
        #expect(!allows(.controls, capabilities))
    }
}

@Suite("Onboarding device page policy")
@MainActor
struct OnboardingDevicePagePolicyTests {
    @Test @MainActor func devicePagePolicyMatchesViewForEverySelection() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setOnboardingStep(.remoteAvailability)
        let view = OnboardingView(model: BridgeAppModel(settings: settings, initialAudioDevices: []))
        #expect(!view.canContinue)
        for device in RemoteSetupDevice.allCases {
            view.selectDevice(device)
            #expect(OnboardingFlowPolicy.canContinue(from: .remoteAvailability, voiceTool: .unselected,
                remoteAvailability: settings.onboardingRemoteAvailability,
                selectedDevice: device, capabilities: view.capabilities) == view.canContinue)
            #expect(view.canContinue == device.canStartSetup)
            #expect(view.failureReason == nil)
        }
        #expect(!OnboardingFlowPolicy.canContinue(from: .remoteAvailability, voiceTool: .unselected,
            capabilities: .init()))
    }
}
