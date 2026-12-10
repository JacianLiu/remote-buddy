import Foundation
import Testing
@testable import RemoteBuddy

@Suite("HID hot-path idempotency")
@MainActor
struct HIDHotPathIdempotencyTests {
    final class MonitorToken {}

    @MainActor
    struct Harness {
        let defaults: UserDefaults
        let settings: AppSettings
        let model: BridgeAppModel
        let bridgeID: UUID
        let bridge: BluetoothRemoteBridge
        let secondaryBridgeID: UUID?
        let secondaryBridge: BluetoothRemoteBridge?
        let counters: Counters

        final class Counters {
            var serviceProviderCallCount = 0
            var setMappingsCount = 0
            var orderedFnWaitCount = 0
            var tapStartCount = 0
            var tapStopCount = 0
            var tapEnabled = false
            var hasMatchingHIDServices = true
            var allowWrites = true
            var primaryRegistryID: UInt64? = 123
            var primaryLocationID: UInt32? = 9
            var hidMappings: [HIDUsageMapping] = []
            var recordedWrites: [(registryID: UInt64?, mappings: [HIDUsageMapping])] = []
            var secondaryService: (
                enabled: Bool,
                registryID: UInt64?,
                locationID: UInt32,
                mappings: [HIDUsageMapping]
            ) = (false, 202, 10, [])
            var permissionSnapshot = HIDPermissionSnapshot(
                inputMonitoringGranted: true,
                accessibilityGranted: true
            )
            var logs: [String] = []
        }

        func startAndVerifyVoice(on targetBridge: BluetoothRemoteBridge? = nil, id: UUID? = nil) {
            let orderedFnBefore = counters.orderedFnWaitCount
            model.bluetoothBridgeDidStartVoice(targetBridge ?? bridge)
            if model.requiresOrderedVoiceFn {
                #expect(counters.orderedFnWaitCount == orderedFnBefore + 1)
            } else {
                #expect(model.voiceSession.isActive)
            }
            endVoiceSession(for: id)
        }

        func endVoiceSession(for id: UUID? = nil) {
            _ = model.voiceSession.pendingStart.cancel(ifOwnedBy: id ?? bridgeID)
            model.voiceSession.stopRequested = false
            model.voiceSession.end()
        }

        func cleanup(expectNoTapLogs: Bool = true) {
            if expectNoTapLogs {
                #expect(counters.logs.isEmpty)
            }
            model.releaseVoiceKeyIfNeeded()
            model.stopHIDMonitors()
            model.preferredInputSourceMonitor.stop()
            model.cancelHIDMappingRecovery(reason: "test_cleanup")
            bridge.stop()
            secondaryBridge?.stop()
            model.connections.bridges.values.forEach { $0.stop() }
            model.connections.discoveryBridge?.stop()
            model.connections.bridges.removeAll()
            model.connections.states.removeAll()
            model.started = false
        }
    }

    private static var defaultMappings: RemoteDeviceMappings {
        RemoteDeviceMappings(
            buttonBindings: AppSettings.defaultBindings,
            buttonShortcuts: [:],
            secondaryButtonBindings: [:]
        )
    }

    private static func makeStubPreferredInputSourceMonitor(
        settings: AppSettings,
        counters: Harness.Counters
    ) -> PreferredInputSourceMonitor {
        PreferredInputSourceMonitor(
            voiceTool: { [weak settings] in settings?.onboardingVoiceTool ?? .unselected },
            prepareInputSource: { _ in .selected },
            currentInputSourceID: { "test.input.source" },
            restoreInputSource: { _ in .selected },
            waitForInputSourceActivation: { _, _, _, done in
                counters.orderedFnWaitCount += 1
                done(false)
            },
            installMonitor: { _ in MonitorToken() },
            removeMonitor: { _ in },
            logger: { _ in }
        )
    }

    func makeHarness(
        configureProfile: Bool = true,
        configureSecondProfile: Bool = false,
        modelType: RemoteModel = .rc001,
        voiceKeyMode: VoiceKeyMode = .function,
        voiceTool: OnboardingVoiceTool = .unselected,
        voiceTapModeEnabled: Bool = false,
        hasMatchingHIDServices: Bool = true,
        secondaryServiceEnabled: Bool = false,
        initialPermissionSnapshot: HIDPermissionSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true
        ),
        initialHIDMappings: [HIDUsageMapping] = []
    ) throws -> Harness {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setAllApplicationIntegrations(enabled: false)
        settings.voiceKeyMode = voiceKeyMode
        settings.setOnboardingVoiceTool(voiceTool)
        settings.voiceTapModeEnabled = voiceTapModeEnabled

        let bridgeID = UUID()
        let secondaryBridgeID: UUID? = configureSecondProfile ? UUID() : nil
        if configureProfile {
            var profiles = [
                RemoteDeviceProfile(
                    model: modelType,
                    bluetoothIdentifier: bridgeID,
                    hidFingerprint: "test-remote",
                    mappings: Self.defaultMappings
                )
            ]
            if let secondaryBridgeID {
                profiles.append(
                    RemoteDeviceProfile(
                        model: modelType,
                        bluetoothIdentifier: secondaryBridgeID,
                        hidFingerprint: "remote-2",
                        mappings: Self.defaultMappings
                    )
                )
            }
            settings.remoteDeviceProfiles = profiles
            settings.selectedRemoteProfileID = profiles[0].id
        }

        let counters = Harness.Counters()
        counters.permissionSnapshot = initialPermissionSnapshot
        counters.hidMappings = initialHIDMappings
        counters.hasMatchingHIDServices = hasMatchingHIDServices
        counters.secondaryService.enabled = secondaryServiceEnabled

        let mapper = RemoteHIDKeyMapper(
            serviceProvider: {
                counters.serviceProviderCallCount += 1
                var services: [RemoteHIDMappingService] = []
                if counters.hasMatchingHIDServices {
                    let regID = counters.primaryRegistryID
                    services.append(
                        RemoteHIDMappingService(
                            registryID: regID,
                            locationID: counters.primaryLocationID,
                            readMappings: { counters.hidMappings },
                            setMappings: {
                                guard counters.allowWrites else { return false }
                                counters.setMappingsCount += 1
                                counters.recordedWrites.append((registryID: regID, mappings: $0))
                                counters.hidMappings = $0
                                return true
                            }
                        )
                    )
                }
                if counters.secondaryService.enabled {
                    let regID = counters.secondaryService.registryID
                    services.append(
                        RemoteHIDMappingService(
                            registryID: regID,
                            locationID: counters.secondaryService.locationID,
                            readMappings: { counters.secondaryService.mappings },
                            setMappings: {
                                guard counters.allowWrites else { return false }
                                counters.setMappingsCount += 1
                                counters.recordedWrites.append((registryID: regID, mappings: $0))
                                counters.secondaryService.mappings = $0
                                return true
                            }
                        )
                    )
                }
                return services
            },
            recoveryDefaults: defaults,
            bootID: "idempotency-test"
        )

        let suppressor = KeyboardEventSuppressor(
            permissionsGranted: { counters.permissionSnapshot.accessibilityGranted },
            tapOperations: .init(
                start: {
                    counters.tapStartCount += 1
                    counters.tapEnabled = true
                    return true
                },
                stop: {
                    if counters.tapEnabled {
                        counters.tapStopCount += 1
                    }
                    counters.tapEnabled = false
                },
                isEnabled: { counters.tapEnabled }
            )
        )

        let model = BridgeAppModel(
            settings: settings,
            initialAudioDevices: [],
            voiceFunctionMapper: mapper,
            hidEventSuppressor: suppressor,
            permissionSnapshotProvider: { counters.permissionSnapshot }
        )
        // Stub ordered-Fn wait and voice key state updates so tests never post OS key events.
        model.preferredInputSourceMonitor = Self.makeStubPreferredInputSourceMonitor(
            settings: settings,
            counters: counters
        )
        model.voiceKeyStateSetter = { _, _ in true }
        model.voiceTapSession = VoiceTapSessionController(
            setTriggerPressed: { _ in true },
            enqueueAudio: { _ in },
            drainAudio: { _, completion in completion() },
            onFailure: { _ in },
            logger: { counters.logs.append($0) }
        )

        let bridge = BluetoothRemoteBridge(
            settings: settings,
            delegate: model,
            targetIdentifier: bridgeID,
            scheduleReconnect: { _, _ in }
        )
        var secondaryBridge: BluetoothRemoteBridge?
        if let secondaryBridgeID {
            let second = BluetoothRemoteBridge(
                settings: settings,
                delegate: model,
                targetIdentifier: secondaryBridgeID,
                scheduleReconnect: { _, _ in }
            )
            model.connections.bridges[secondaryBridgeID] = second
            secondaryBridge = second
        }
        if configureProfile {
            model.connections.bridges[bridgeID] = bridge
            bridge.simulateReadyStateForTesting()
            model.connections.states[ObjectIdentifier(bridge)] = bridge.state
        }
        model.started = true

        return Harness(
            defaults: defaults,
            settings: settings,
            model: model,
            bridgeID: bridgeID,
            bridge: bridge,
            secondaryBridgeID: secondaryBridgeID,
            secondaryBridge: secondaryBridge,
            counters: counters
        )
    }

    @Test func shouldReapplyHIDSettingsBeforeVoiceStartTruthTable() {
        let granted = HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: true)
        let deniedAccessibility = HIDPermissionSnapshot(inputMonitoringGranted: true, accessibilityGranted: false)

        // Plain Fn skips reapplication when power-key suppression matches live services or no HID services exist, and recovers when services mismatch.
        #expect(!BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: false,
            requiresOrderedFn: false,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: true,
            isVoiceKeyNeutralized: false,
            currentServicesMatchDesiredMapping: true,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))
        #expect(!BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: false,
            requiresOrderedFn: false,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: false,
            isVoiceKeyNeutralized: false,
            currentServicesMatchDesiredMapping: false,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))
        #expect(BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: false,
            requiresOrderedFn: false,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: true,
            isVoiceKeyNeutralized: false,
            currentServicesMatchDesiredMapping: false,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))

        // Steady-state ordered-Fn (e.g. Weixin) skips reapplication when neutralized and healthy.
        #expect(!BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: false,
            requiresOrderedFn: true,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: true,
            isVoiceKeyNeutralized: true,
            currentServicesMatchDesiredMapping: true,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))

        // Missing neutralization, service mismatch, interrupted monitoring, missing config, or permission changes trigger recovery.
        #expect(BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: false,
            requiresOrderedFn: true,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: true,
            isVoiceKeyNeutralized: true,
            currentServicesMatchDesiredMapping: false,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))
        #expect(BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: false,
            requiresOrderedFn: true,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: true,
            isVoiceKeyNeutralized: false,
            currentServicesMatchDesiredMapping: true,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))
        #expect(BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: false,
            requiresOrderedFn: true,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: true,
            isVoiceKeyNeutralized: true,
            currentServicesMatchDesiredMapping: true,
            tapSessionEnabled: false,
            monitoringInterrupted: true,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))
        #expect(BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: false,
            requiresOrderedFn: true,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: true,
            isVoiceKeyNeutralized: true,
            currentServicesMatchDesiredMapping: true,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: false,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))
        #expect(BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: false,
            requiresOrderedFn: true,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: true,
            isVoiceKeyNeutralized: true,
            currentServicesMatchDesiredMapping: true,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: deniedAccessibility,
            currentPermissionSnapshot: granted
        ))

        // Chromecast remote (no hardware voice key) does not flap when no Xiaomi HID service exists.
        #expect(!BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .leftCommand,
            tapModeEnabled: false,
            requiresOrderedFn: false,
            hasHardwareVoiceKey: false,
            hasMatchingHIDServices: false,
            isVoiceKeyNeutralized: false,
            currentServicesMatchDesiredMapping: false,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))

        // Hardware-key remote (.leftCommand) forces reapplication when neutralization is missing even before HID services appear.
        #expect(BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .leftCommand,
            tapModeEnabled: false,
            requiresOrderedFn: false,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: false,
            isVoiceKeyNeutralized: false,
            currentServicesMatchDesiredMapping: false,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))

        // Fn-tap mode requires session activation only when Accessibility is granted and session is disabled.
        #expect(BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: true,
            requiresOrderedFn: false,
            hasHardwareVoiceKey: false,
            hasMatchingHIDServices: false,
            isVoiceKeyNeutralized: false,
            currentServicesMatchDesiredMapping: false,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))
        #expect(!BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: true,
            requiresOrderedFn: false,
            hasHardwareVoiceKey: false,
            hasMatchingHIDServices: false,
            isVoiceKeyNeutralized: false,
            currentServicesMatchDesiredMapping: false,
            tapSessionEnabled: false,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: deniedAccessibility,
            currentPermissionSnapshot: deniedAccessibility
        ))
        #expect(!BridgeAppModel.shouldReapplyHIDSettingsBeforeVoiceStart(
            mode: .function,
            tapModeEnabled: true,
            requiresOrderedFn: false,
            hasHardwareVoiceKey: true,
            hasMatchingHIDServices: true,
            isVoiceKeyNeutralized: true,
            currentServicesMatchDesiredMapping: true,
            tapSessionEnabled: true,
            monitoringInterrupted: false,
            monitoringConfigurationApplied: true,
            appliedPermissionSnapshot: granted,
            currentPermissionSnapshot: granted
        ))
    }

    @Test func absentHIDServicesWaitWithoutRepeatedPermissionRecovery() throws {
        let harness = try makeHarness(hasMatchingHIDServices: false)
        defer { harness.cleanup() }
        let model = harness.model
        model.hidMonitoringInterrupted = true
        model.applyHIDSettings()
        let target = try #require(model.hidMonitors["test-remote"])
        let discovery = try #require(model.discoveryHIDMonitor)
        #expect(target.isMonitoring)
        #expect(target.isWaitingForMatchingServices)
        #expect(!model.hidMonitoringInterrupted)
        #expect(model.hidStatus.key == "button_mapping.status.waiting_for_device")
        #expect(model.appliedHIDMonitoringConfiguration?.waitForMatchingServices == true)
        let starts = harness.counters.tapStartCount
        for _ in 0..<3 { model.refreshHIDAfterPermissionChange() }
        #expect(model.hidMonitors["test-remote"] === target)
        #expect(model.discoveryHIDMonitor === discovery)
        #expect(harness.counters.tapStartCount == starts)

        // A later service arrival must replace the observer with a mapped monitor.
        harness.counters.hasMatchingHIDServices = true
        model.applyHIDSettings()
        #expect(model.hidMonitors["test-remote"] !== target)
        #expect(model.appliedHIDMonitoringConfiguration?.waitForMatchingServices == false)
        #expect(model.hidPowerKeySuppressed)
        #expect(model.hidMonitors["test-remote"]?.isWaitingForMatchingServices == false)
        #expect(!model.hidMonitoringInterrupted)
    }

    @Test func presentServiceWithFailedMappingDoesNotBecomeHealthyWaitingState() throws {
        let harness = try makeHarness(hasMatchingHIDServices: true)
        defer { harness.cleanup() }
        harness.counters.allowWrites = false
        harness.counters.hidMappings = []
        harness.model.hidMonitoringInterrupted = true
        harness.model.applyHIDSettings()
        #expect(harness.model.voiceFunctionMapper.hasMatchingServices)
        #expect(harness.model.hidMonitors["test-remote"]?.isMonitoring == false)
        #expect(harness.model.hidMonitoringInterrupted)
        #expect(harness.model.appliedHIDMonitoringConfiguration == nil)
    }

    @Test func voiceStartSkipsHIDTeardownWhenOrderedFnAlreadyNeutralizedAndRecoversWhenNeeded() throws {
        let harness = try makeHarness(
            voiceKeyMode: .function,
            voiceTool: .weixin,
            hasMatchingHIDServices: true
        )
        defer { harness.cleanup() }
        let model = harness.model
        let bridge = harness.bridge
        let counters = harness.counters

        // Bridge becoming .ready in makeHarness already ran applyHIDSettings() once.
        #expect(model.requiresOrderedVoiceFn)
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(counters.tapStartCount == 1)
        #expect(counters.tapStopCount == 0)
        #expect(counters.setMappingsCount == 1)
        let initialMonitor = try #require(model.hidMonitors["test-remote"])
        let initialDiscovery = try #require(model.discoveryHIDMonitor)

        for _ in 0..<3 {
            harness.startAndVerifyVoice(on: bridge)
        }

        #expect(counters.tapStartCount == 1)
        #expect(counters.tapStopCount == 0)
        #expect(counters.setMappingsCount == 1)
        #expect(model.hidMonitors["test-remote"] === initialMonitor)
        #expect(model.discoveryHIDMonitor === initialDiscovery)

        // When monitoring was interrupted, voice start triggers HID recovery.
        model.hidMonitoringInterrupted = true
        harness.startAndVerifyVoice(on: bridge)

        #expect(!model.hidMonitoringInterrupted)
        #expect(counters.tapStopCount == 1)
        #expect(counters.tapStartCount == 2)
        #expect(model.hidMonitors["test-remote"] !== initialMonitor)
    }

    @Test func voiceStartRecoversWhenAppliedMonitoringConfigurationIsMissing() throws {
        let harness = try makeHarness(
            voiceKeyMode: .function,
            voiceTool: .weixin,
            hasMatchingHIDServices: true
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters

        let initialMonitor = try #require(model.hidMonitors["test-remote"])
        #expect(!model.hidMonitoringInterrupted)
        #expect(model.appliedHIDMonitoringConfiguration != nil)

        // Simulate unhealthy monitor start leaving appliedHIDMonitoringConfiguration nil without setting interrupted.
        model.appliedHIDMonitoringConfiguration = nil
        harness.startAndVerifyVoice()

        #expect(model.appliedHIDMonitoringConfiguration != nil)
        #expect(counters.tapStopCount == 1)
        #expect(counters.tapStartCount == 2)
        #expect(model.hidMonitors["test-remote"] !== initialMonitor)
    }

    @Test func voiceStartReappliesSettingsWhenServiceWasNotYetNeutralized() throws {
        let harness = try makeHarness(
            voiceKeyMode: .leftCommand,
            voiceTool: .unselected,
            hasMatchingHIDServices: false
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters

        model.applyHIDSettings()
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(counters.setMappingsCount == 0)

        counters.hasMatchingHIDServices = true
        harness.startAndVerifyVoice()

        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(counters.setMappingsCount == 1)
    }

    @Test func applyHIDSettingsReusesHealthyMonitorsUnlessConfigChangesOrRecheckForced() throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters

        model.applyHIDSettings()
        let firstMonitor = try #require(model.hidMonitors["test-remote"])
        let firstDiscovery = try #require(model.discoveryHIDMonitor)
        #expect(counters.tapStartCount == 1)
        #expect(counters.tapStopCount == 0)

        // Unchanged config and healthy monitors skip teardown/recreation.
        model.applyHIDSettings()
        #expect(model.hidMonitors["test-remote"] === firstMonitor)
        #expect(model.discoveryHIDMonitor === firstDiscovery)
        #expect(counters.tapStartCount == 1)
        #expect(counters.tapStopCount == 0)

        // Explicit user recheck forces a full rebuild.
        model.recheckRemoteInput()
        let recheckedMonitor = try #require(model.hidMonitors["test-remote"])
        #expect(recheckedMonitor !== firstMonitor)
        #expect(counters.tapStopCount == 1)
        #expect(counters.tapStartCount == 2)

        // Allowed location set change invalidates monitor config and forces rebuild.
        counters.secondaryService.enabled = true
        model.applyHIDSettings()
        let multiLocationMonitor = try #require(model.hidMonitors["test-remote"])
        #expect(multiLocationMonitor !== recheckedMonitor)
        #expect(counters.tapStopCount == 2)
        #expect(counters.tapStartCount == 3)

        // Binding a compatible non-standard HID identity changes config and forces rebuild.
        let profileID = try #require(harness.settings.selectedRemoteProfileID)
        let bound = harness.settings.bindCompatibleHID(
            RemoteHIDBinding(
                identity: RemoteHIDIdentity(vendorID: 0x1234, productID: 0x5678),
                fingerprint: "bound-fp"
            ),
            to: profileID
        )
        #expect(bound)
        model.applyHIDSettings()
        let reboundMonitor = try #require(model.hidMonitors["bound-fp"])
        #expect(reboundMonitor !== multiLocationMonitor)
        #expect(counters.tapStopCount == 3)
        #expect(counters.tapStartCount == 4)

        // External suppressor stop invalidates suppressorHealthy and forces rebuild.
        model.hidEventSuppressor.stop()
        model.applyHIDSettings()
        let afterSuppressorRecovery = try #require(model.hidMonitors["bound-fp"])
        _ = try #require(model.discoveryHIDMonitor)
        #expect(afterSuppressorRecovery !== reboundMonitor)
        #expect(counters.tapStopCount == 4)
        #expect(counters.tapStartCount == 5)

        // External target or discovery monitor stop invalidates reuse so next applyHIDSettings recovers.
        afterSuppressorRecovery.stop()
        model.applyHIDSettings()
        let recoveredMonitor = try #require(model.hidMonitors["bound-fp"])
        let recoveredDiscovery = try #require(model.discoveryHIDMonitor)
        #expect(recoveredMonitor !== afterSuppressorRecovery)
        #expect(counters.tapStartCount == 6)

        recoveredDiscovery.stop()
        model.applyHIDSettings()
        #expect(model.discoveryHIDMonitor !== recoveredDiscovery)
        #expect(counters.tapStartCount == 7)

        // Removing the remote device clears applied monitoring config and stops target monitor, while discovery monitor stays active.
        #expect(model.removeRemoteDevice(profileID))
        #expect(model.appliedHIDMonitoringConfiguration == nil)
        #expect(model.hidMonitors["bound-fp"] == nil)

        model.applyHIDSettings()
        #expect(model.appliedHIDMonitoringConfiguration != nil)
        #expect(model.hidMonitors.isEmpty)
        #expect(model.discoveryHIDMonitor?.isMonitoring == true)
        #expect(counters.logs.isEmpty)
    }

    @Test func startHIDMonitorsAndSystemAudioLifecyclePreserveSleepReasonsAndFlags() throws {
        let harness = try makeHarness(
            configureProfile: false
        )
        defer { harness.cleanup() }
        let model = harness.model

        #expect(SystemAudioLifecycleEvent.systemWillSleep.rawValue == "system_will_sleep")
        #expect(SystemAudioLifecycleEvent.systemDidWake.rawValue == "system_did_wake")

        model.handleSystemAudioLifecycle(.systemWillSleep)
        #expect(model.audio.suspensionState.suspendsHIDMonitoring)
        #expect(model.hidMonitoringInterrupted)

        model.startHIDMonitors(powerKeySuppressed: false)
        #expect(model.hidMonitoringInterrupted)
        #expect(model.appliedHIDMonitoringConfiguration == nil)

        model.handleSystemAudioLifecycle(.systemDidWake)
        #expect(!model.audio.suspensionState.suspendsHIDMonitoring)
        #expect(!model.hidMonitoringInterrupted)
    }

    @Test func registerBluetoothBridgeHandlesRejectionsPromotionAndPendingTelemetry() throws {
        let harness = try makeHarness(configureProfile: false)
        defer { harness.cleanup() }
        let model = harness.model
        let bridge = harness.bridge

        // Bridge without deviceIdentifier logs missing_identifier rejection.
        let unattached = BluetoothRemoteBridge(
            settings: harness.settings,
            delegate: model,
            targetIdentifier: nil,
            scheduleReconnect: { _, _ in }
        )
        defer { unattached.stop() }
        var rejectedMessages: [String] = []
        #expect(model.registerBluetoothBridgeIfNeeded(unattached) { rejectedMessages.append($0) } == nil)
        #expect(rejectedMessages == [
            "REMOTE PROFILE phase=completed result=rejected reason=missing_identifier"
        ])

        // Verifying mismatched identity fails cleanly.
        #expect(!bridge.bindVerifiedIdentity(UUID()))

        // Forgotten Bluetooth identifiers are ignored without persisting.
        let forgottenID = UUID()
        let forgottenProfileID = harness.settings.registerBluetoothRemote(identifier: forgottenID, model: .rc001)
        #expect(harness.settings.removeRemoteProfile(forgottenProfileID))
        #expect(harness.settings.forgottenBluetoothIdentifiers.contains(forgottenID))
        let forgottenBridge = BluetoothRemoteBridge(
            settings: harness.settings,
            delegate: model,
            targetIdentifier: forgottenID,
            scheduleReconnect: { _, _ in }
        )
        defer { forgottenBridge.stop() }
        var forgottenMessages: [String] = []
        #expect(model.registerBluetoothBridgeIfNeeded(forgottenBridge) { forgottenMessages.append($0) } == nil)
        #expect(forgottenMessages.isEmpty)

        // New registration persists and logs created=true.
        var messages: [String] = []
        let profileID = try #require(
            model.registerBluetoothBridgeIfNeeded(bridge) { messages.append($0) }
        )
        #expect(messages == [
            "REMOTE PROFILE phase=completed result=persisted reason=verified_remote_path created=true"
        ])

        // Re-registering an already-attached bridge with no pending telemetry does not spam logs.
        messages.removeAll()
        let repeatedID = model.registerBluetoothBridgeIfNeeded(bridge) { messages.append($0) }
        #expect(repeatedID == profileID)
        #expect(messages.isEmpty)

        // Pending battery, power state, and model telemetry all flush and trigger created=false log.
        model.pendingRemoteBatteryLevels[harness.bridgeID] = 85
        model.pendingRemotePowerStates[harness.bridgeID] = .onBattery
        model.pendingRemoteModels[harness.bridgeID] = .rc003
        let telemetryID = model.registerBluetoothBridgeIfNeeded(bridge) { messages.append($0) }
        #expect(telemetryID == profileID)
        #expect(model.remoteBatteryLevels[profileID] == 85)
        #expect(model.remotePowerStates[profileID] == .onBattery)
        #expect(harness.settings.remoteDeviceProfiles.first(where: { $0.id == profileID })?.model == .rc003)
        #expect(messages == [
            "REMOTE PROFILE phase=completed result=persisted reason=verified_remote_path created=false"
        ])

        // Discovery bridge promotion attaches into bridges and logs created=true for newly discovered peer.
        let promotedID = UUID()
        let discovery = BluetoothRemoteBridge(
            settings: harness.settings,
            delegate: model,
            targetIdentifier: nil,
            scheduleReconnect: { _, _ in }
        )
        model.connections.discoveryBridge = discovery
        #expect(discovery.bindVerifiedIdentity(promotedID))
        messages.removeAll()
        let newProfileID = try #require(
            model.registerBluetoothBridgeIfNeeded(discovery) { messages.append($0) }
        )
        #expect(newProfileID != profileID)
        #expect(model.connections.bridges[promotedID] === discovery)
        #expect(model.connections.discoveryBridge !== discovery)
        #expect(messages == [
            "REMOTE PROFILE phase=completed result=persisted reason=verified_remote_path created=true"
        ])
    }
}
