import Foundation
import Testing
@testable import RemoteBuddy

extension HIDHotPathIdempotencyTests {
    @Test func voiceStartRevalidatesWhenSecondXiaomiHIDServiceAppearsLater() throws {
        let harness = try makeHarness(
            configureProfile: true,
            configureSecondProfile: true,
            modelType: .rc003,
            voiceKeyMode: .function,
            voiceTool: .weixin,
            hasMatchingHIDServices: true,
            secondaryServiceEnabled: false
        )
        defer { harness.cleanup() }
        let model = harness.model
        let bridge2 = try #require(harness.secondaryBridge)
        let bridge2ID = try #require(harness.secondaryBridgeID)
        let counters = harness.counters

        // Only remote 1's HID service is present when bridge 2 becomes Bluetooth-ready.
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey))

        bridge2.simulateReadyStateForTesting()
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)

        // Pre-populate service 2 with stale non-neutral mapping to avoid asserting on empty defaults.
        counters.secondaryService.mappings = [RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey]
        counters.secondaryService.enabled = true

        // Verify explicit live validation invalidates isVoiceKeyNeutralized (true -> false) on unmapped service 2.
        #expect(!model.voiceFunctionMapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: model.shouldNeutralizeNativeVoiceKey
        ))
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)

        // Restore cached-neutralization flag before voice start to also verify voiceStart's internal invalidation + catchup.
        counters.secondaryService.enabled = false
        model.applyHIDSettings()
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)

        counters.secondaryService.enabled = true
        counters.secondaryService.mappings = [RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey]
        counters.recordedWrites.removeAll()
        let writesBeforeVoice = counters.setMappingsCount
        harness.startAndVerifyVoice(on: bridge2, id: bridge2ID)

        #expect(counters.setMappingsCount == writesBeforeVoice + 2)
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        let secondaryWrite = try #require(counters.recordedWrites.last(where: { $0.registryID == 202 }))
        #expect(secondaryWrite.mappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey))
        #expect(secondaryWrite.mappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(model.hidAllowedLocationIDs == Set([9, 10]))

        // Subsequent voice press on remote 2 reuses the healthy neutralized set without extra writes.
        let writesAfterCatchup = counters.setMappingsCount
        let tapStartsAfterCatchup = counters.tapStartCount
        let monitor2AfterCatchup = try #require(model.hidMonitors["remote-2"])
        harness.startAndVerifyVoice(on: bridge2, id: bridge2ID)

        #expect(counters.setMappingsCount == writesAfterCatchup)
        #expect(counters.tapStartCount == tapStartsAfterCatchup)
        #expect(model.hidMonitors["remote-2"] === monitor2AfterCatchup)
    }

    @Test func refreshValidityDetectsNewRegistryIDResetMappingsNilRegistryIDAndPowerMismatch() throws {
        let harness = try makeHarness(
            voiceKeyMode: .function,
            voiceTool: .weixin,
            hasMatchingHIDServices: true
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters

        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)

        // 1. Different registryID after reconnect invalidates neutralization even with leftover power-only mapping.
        counters.primaryRegistryID = 456
        counters.hidMappings = [RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey]
        #expect(!model.voiceFunctionMapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: true
        ))
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)

        let writesBeforeNewID = counters.setMappingsCount
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforeNewID + 1)
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)

        // 2. Reused registryID (456) whose OS mappings were reset forces reapply on voice start.
        counters.hidMappings = []
        counters.recordedWrites.removeAll()
        let writesBeforeReset = counters.setMappingsCount
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforeReset + 1)
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(counters.recordedWrites.last?.mappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey) == true)

        // 3. nil registryID cannot be verified as already applied and rolls back when neutralization is required.
        counters.primaryRegistryID = nil
        #expect(model.voiceFunctionMapper.needsReapply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(!model.voiceFunctionMapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: true
        ))
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(!model.voiceFunctionMapper.apply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)

        counters.primaryRegistryID = 789
        model.applyHIDSettings()
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)

        // 4. Power-key suppression mismatch on the live service invalidates live validity and restores on voice start.
        counters.hidMappings = [RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey]
        #expect(!model.voiceFunctionMapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: model.shouldNeutralizeNativeVoiceKey
        ))
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)

        counters.recordedWrites.removeAll()
        let writesBeforePowerToggle = counters.setMappingsCount
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforePowerToggle + 1)
        #expect(counters.recordedWrites.last?.mappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey) == true)
        #expect(counters.recordedWrites.last?.mappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey) == true)
    }

    @Test func transientEmptyServicesAndFailedVoiceStartWritePreserveTapMode() throws {
        let harness = try makeHarness(
            voiceKeyMode: .function,
            voiceTool: .unselected,
            voiceTapModeEnabled: true,
            hasMatchingHIDServices: true
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters

        #expect(harness.settings.voiceTapModeEnabled)
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)

        // HID service disappearance resets all applied flags so hardware remotes wait for re-neutralization,
        // without discarding the user's Fn-tap preference.
        counters.hasMatchingHIDServices = false
        let writesBeforeJitter = counters.setMappingsCount
        #expect(!model.voiceFunctionMapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: true
        ))
        #expect(!model.voiceFunctionMapper.isApplied)
        #expect(!model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(model.voiceFunctionMapper.powerSuppressedLocationIDs == nil)
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(harness.settings.voiceTapModeEnabled)
        #expect(counters.setMappingsCount == writesBeforeJitter)

        // While the hardware remote's HID service is still absent, Bluetooth voice start is rejected
        // yet the Fn-tap preference remains intact across the disconnect.
        model.bluetoothBridgeDidStartVoice(harness.bridge)
        #expect(!model.voiceSession.isActive)
        harness.endVoiceSession()
        #expect(harness.settings.voiceTapModeEnabled)
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)

        // Returning service sees cleared appliedConfiguration and reapplies once; subsequent voice press reuses it.
        counters.hasMatchingHIDServices = true
        counters.hidMappings = []
        counters.recordedWrites.removeAll()
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforeJitter + 1)
        #expect(counters.recordedWrites.last?.mappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey) == true)
        #expect(harness.settings.voiceTapModeEnabled)
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforeJitter + 1)

        // If a returning service fails to write during voice start (`allowVoiceKeyModeFallback: false`),
        // Fn-tap mode preference is still preserved rather than flipped to false.
        counters.primaryRegistryID = 456
        counters.hidMappings = []
        counters.allowWrites = false
        model.bluetoothBridgeDidStartVoice(harness.bridge)
        #expect(!model.voiceSession.isActive)
        harness.endVoiceSession()
        #expect(harness.settings.voiceTapModeEnabled)
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
    }

    @Test func refreshValidityDiscriminatesUnneutralizedEmptyServicesAndResetsAllStateOnDivergence() throws {
        let harness = try makeHarness(
            voiceKeyMode: .leftCommand,
            voiceTool: .unselected,
            hasMatchingHIDServices: true
        )
        defer { harness.cleanup() }
        let mapper = harness.model.voiceFunctionMapper
        let counters = harness.counters

        // Switch to power-suppression-only apply so isVoiceKeyNeutralized == false while services stay non-empty.
        #expect(mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: false))
        #expect(!mapper.isVoiceKeyNeutralized)
        #expect(mapper.isPowerKeySuppressed)
        #expect(mapper.powerSuppressedLocationIDs == Set([9]))

        // Discriminating case: empty services + isVoiceKeyNeutralized == false when neutralization is expected
        // MUST return false and clear all applied flags (old code returned services.isEmpty == true).
        counters.hasMatchingHIDServices = false
        #expect(!mapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: true
        ))
        #expect(!mapper.hasMatchingServices)
        #expect(!mapper.isApplied)
        #expect(!mapper.isPowerKeySuppressed)
        #expect(mapper.powerSuppressedLocationIDs == nil)
        #expect(!mapper.isVoiceKeyNeutralized)

        // Divergence (.needsReapply) without voice neutralization also resets power-key suppression flags.
        counters.hasMatchingHIDServices = true
        counters.hidMappings = []
        #expect(mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: false))
        #expect(mapper.isApplied)
        #expect(mapper.isPowerKeySuppressed)
        #expect(mapper.powerSuppressedLocationIDs == Set([9]))

        counters.hidMappings = []
        #expect(!mapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: false
        ))
        #expect(!mapper.isApplied)
        #expect(!mapper.isPowerKeySuppressed)
        #expect(mapper.powerSuppressedLocationIDs == nil)
        #expect(!mapper.isVoiceKeyNeutralized)
    }

    @Test func hardwareRemoteRejectsBluetoothVoiceBeforeReconnectedHIDServiceAppearsWhilePreservingPreference() throws {
        let harness = try makeHarness(
            voiceKeyMode: .leftCommand,
            voiceTool: .unselected,
            hasMatchingHIDServices: true
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters

        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(harness.settings.voiceKeyMode == .leftCommand)

        // Simulate disconnect where HID service disappears before Bluetooth voice starts on reconnect.
        counters.hasMatchingHIDServices = false
        model.bluetoothBridgeDidStartVoice(harness.bridge)
        #expect(!model.voiceSession.isActive)
        #expect(!model.voiceFunctionMapper.isApplied)
        #expect(!model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(harness.settings.voiceKeyMode == .leftCommand)
        harness.endVoiceSession()

        // Once the reconnected HID service arrives, voice start re-neutralizes it once and reuses on repeat.
        counters.hasMatchingHIDServices = true
        counters.hidMappings = []
        counters.recordedWrites.removeAll()
        let writesBeforeReconnect = counters.setMappingsCount
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforeReconnect + 1)
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(counters.recordedWrites.last?.mappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey) == true)
        #expect(harness.settings.voiceKeyMode == .leftCommand)
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforeReconnect + 1)
    }

    @Test func pruneAppliedServicesShrinksIntersectionSoReturningServiceMustReapply() throws {
        let harness = try makeHarness(
            voiceKeyMode: .leftCommand,
            voiceTool: .unselected,
            hasMatchingHIDServices: true,
            secondaryServiceEnabled: true
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters

        #expect(!model.voiceFunctionMapper.needsReapply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(model.voiceFunctionMapper.powerSuppressedLocationIDs == Set([9, 10]))

        // Drop primary (123, location 9) while keeping secondary (202, location 10), then prune.
        counters.hasMatchingHIDServices = false
        model.voiceFunctionMapper.pruneAppliedServices()
        #expect(!model.voiceFunctionMapper.needsReapply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(model.voiceFunctionMapper.powerSuppressedLocationIDs == Set([10]))

        // Dropping the last remaining service clears all applied state (`needsReapply` is false until a service returns).
        counters.secondaryService.enabled = false
        model.voiceFunctionMapper.pruneAppliedServices()
        #expect(!model.voiceFunctionMapper.hasMatchingServices)
        #expect(!model.voiceFunctionMapper.isApplied)
        #expect(!model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(model.voiceFunctionMapper.powerSuppressedLocationIDs == nil)
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(!model.voiceFunctionMapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: true
        ))

        // Reconnecting the pruned primary service (123) forces reapplication.
        counters.secondaryService.enabled = true
        counters.hasMatchingHIDServices = true
        counters.hidMappings = []
        #expect(model.voiceFunctionMapper.needsReapply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(!model.voiceFunctionMapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: true
        ))
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)

        // When appliedConfiguration is nil (e.g. duplicate registryID), pruneAppliedServices still clears stale flags.
        counters.secondaryService.registryID = counters.primaryRegistryID
        #expect(model.voiceFunctionMapper.apply(suppressPowerKey: true, neutralizeVoiceKey: true))
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        model.voiceFunctionMapper.pruneAppliedServices()
        #expect(!model.voiceFunctionMapper.isApplied)
        #expect(!model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
    }

    @Test func pureFunctionModeRevalidatesPowerSuppressionOnlyWhenCustomMappingEnabled() throws {
        let harness = try makeHarness(
            voiceKeyMode: .function,
            voiceTool: .unselected,
            hasMatchingHIDServices: true,
            secondaryServiceEnabled: false
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters

        #expect(!model.shouldNeutralizeNativeVoiceKey)
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(model.voiceFunctionMapper.isPowerKeySuppressed)
        let initialWrites = counters.setMappingsCount

        // Steady state skips teardown and extra writes.
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == initialWrites)

        // Late second service without power-key suppression is caught and patched on voice start.
        counters.secondaryService.enabled = true
        counters.secondaryService.mappings = []
        counters.recordedWrites.removeAll()
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == initialWrites + 2)
        let secondaryWrite = try #require(counters.recordedWrites.last(where: { $0.registryID == 202 }))
        #expect(secondaryWrite.mappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(model.hidAllowedLocationIDs == Set([9, 10]))
    }

    @Test func partialMappingOptionsDuplicateRegistryIDAndNilRegistryIDWithoutNeutralization() throws {
        let harness = try makeHarness(
            voiceKeyMode: .leftCommand,
            voiceTool: .unselected,
            hasMatchingHIDServices: true
        )
        defer { harness.cleanup() }
        let mapper = harness.model.voiceFunctionMapper
        let counters = harness.counters

        // 1. suppressPowerKey: false + neutralizeVoiceKey: true applies and validates cleanly.
        #expect(mapper.apply(suppressPowerKey: false, neutralizeVoiceKey: true))
        #expect(mapper.isVoiceKeyNeutralized)
        #expect(!mapper.isPowerKeySuppressed)
        #expect(!mapper.needsReapply(suppressPowerKey: false, neutralizeVoiceKey: true))

        // 2. suppressPowerKey: true + neutralizeVoiceKey: false leaves voice key unneutralized and suppresses power.
        #expect(mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: false))
        #expect(!mapper.isVoiceKeyNeutralized)
        #expect(mapper.isPowerKeySuppressed)
        #expect(!mapper.needsReapply(suppressPowerKey: true, neutralizeVoiceKey: false))
        #expect(mapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: false
        ))

        // 3. Duplicate registryID across two services leaves appliedConfiguration nil -> every consecutive voice start reapplies.
        counters.secondaryService.enabled = true
        counters.secondaryService.registryID = counters.primaryRegistryID
        #expect(mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: false))
        #expect(mapper.needsReapply(suppressPowerKey: true, neutralizeVoiceKey: false))
        #expect(!mapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: false
        ))

        harness.settings.voiceKeyMode = .function
        harness.model.applyHIDSettings()
        let writesBeforeConsecutiveDuplicateVoice = counters.setMappingsCount
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforeConsecutiveDuplicateVoice + 2)
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforeConsecutiveDuplicateVoice + 4)

        // Restoring distinct registryIDs restores steady-state reuse across consecutive voice starts.
        counters.secondaryService.registryID = 202
        harness.model.applyHIDSettings()
        let writesBeforeUniqueReuse = counters.setMappingsCount
        harness.startAndVerifyVoice()
        harness.startAndVerifyVoice()
        #expect(counters.setMappingsCount == writesBeforeUniqueReuse)

        // 4. nil registryID without voice neutralization skips unidentifiable service without caching appliedConfiguration.
        counters.secondaryService.enabled = false
        counters.primaryRegistryID = nil
        #expect(!mapper.apply(suppressPowerKey: true, neutralizeVoiceKey: false))
        #expect(mapper.needsReapply(suppressPowerKey: true, neutralizeVoiceKey: false))
    }

    @Test func candidateAvailableAndConnectedRefreshCoalescesDefersFlushesAndCancelsStaleWork() throws {
        let harness = try makeHarness(
            voiceKeyMode: .leftCommand,
            voiceTool: .unselected,
            hasMatchingHIDServices: true,
            secondaryServiceEnabled: false
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters
        let refreshScheduler = ControlledTestScheduler()
        model.scheduleHIDServiceMappingRefresh = refreshScheduler.voiceSchedule

        #expect(counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey))

        let monitor = try #require(model.hidMonitors["test-remote"])
        let profileID = try #require(harness.settings.selectedRemoteProfileID)

        // During an active voice session, candidate callbacks defer instead of dropping the refresh,
        // wait out flush attempts while active, and apply on endVoiceSessionIfNeeded.
        model.beginVoiceSessionIfNeeded()
        #expect(model.isStreaming)
        counters.secondaryService.enabled = true
        counters.secondaryService.mappings = [RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey]
        let writesDuringActiveVoice = counters.setMappingsCount

        monitor.onCandidateAvailable?()
        #expect(model.pendingHIDServiceMappingRefresh)
        model.flushPendingHIDServiceMappingRefreshIfNeeded()
        #expect(model.pendingHIDServiceMappingRefresh)
        #expect(counters.setMappingsCount == writesDuringActiveVoice)

        model.endVoiceSessionIfNeeded(flushAudio: false)
        #expect(!model.pendingHIDServiceMappingRefresh)
        #expect(counters.secondaryService.mappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey))
        #expect(model.hidAllowedLocationIDs == Set([9, 10]))

        // Coalesces multiple rapid triggers while idle into a single async refresh pass (1 needsReapply + 1 apply).
        counters.secondaryService.mappings = []
        let callsBeforeRefresh = counters.serviceProviderCallCount
        let writesBeforeRefresh = counters.setMappingsCount
        monitor.onCandidateAvailable?()
        monitor.onCandidateAvailable?()
        monitor.onDeviceConnected?(profileID, "test-remote")
        #expect(model.pendingHIDServiceMappingRefresh)

        #expect(refreshScheduler.activeCount == 1)
        refreshScheduler.runAll()

        #expect(!model.pendingHIDServiceMappingRefresh)
        #expect(counters.secondaryService.mappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey))
        #expect(counters.secondaryService.mappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(counters.serviceProviderCallCount == callsBeforeRefresh + 2)
        #expect(counters.setMappingsCount == writesBeforeRefresh + 2)

        // Sleeping retains deferred refresh flag and flushes once wake clears suspension.
        counters.secondaryService.mappings = []
        model.handleSystemAudioLifecycle(.systemWillSleep)
        monitor.onCandidateAvailable?()
        #expect(model.pendingHIDServiceMappingRefresh)
        model.handleSystemAudioLifecycle(.systemDidWake)
        #expect(!model.pendingHIDServiceMappingRefresh)
        #expect(counters.secondaryService.mappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey))

        // stop() generation bump invalidates queued async closures even if started and pendingHIDServiceMappingRefresh
        // are re-armed before the stale main-queue closure runs.
        counters.secondaryService.mappings = []
        monitor.onCandidateAvailable?()
        #expect(model.pendingHIDServiceMappingRefresh)
        model.stop()
        #expect(!model.pendingHIDServiceMappingRefresh)
        let writesAfterStop = counters.setMappingsCount
        model.started = true
        model.pendingHIDServiceMappingRefresh = true
        #expect(refreshScheduler.activeCount == 1)
        refreshScheduler.runAll()
        #expect(counters.setMappingsCount == writesAfterStop)
        #expect(model.pendingHIDServiceMappingRefresh)
        #expect(counters.secondaryService.mappings.isEmpty)
        model.pendingHIDServiceMappingRefresh = false

        // prepareForTermination() blocks further queueing.
        model.prepareForTermination()
        monitor.onCandidateAvailable?()
        #expect(!model.pendingHIDServiceMappingRefresh)
        #expect(refreshScheduler.activeCount == 0)
    }

    @Test func dualPendingFlagsCoalesceAndEmptyServiceRefreshSchedulesRecovery() throws {
        let harness = try makeHarness(
            voiceKeyMode: .function,
            voiceTool: .unselected,
            hasMatchingHIDServices: true,
            secondaryServiceEnabled: false
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters
        let refreshScheduler = ControlledTestScheduler()
        model.scheduleHIDServiceMappingRefresh = refreshScheduler.voiceSchedule
        let monitor = try #require(model.hidMonitors["test-remote"])

        // 1. Both pendingVoiceToolMappingRefresh and pendingHIDServiceMappingRefresh set while streaming
        // coalesce into a single applyHIDSettings() pass on endVoiceSessionIfNeeded.
        model.beginVoiceSessionIfNeeded()
        counters.secondaryService.enabled = true
        counters.secondaryService.mappings = []
        let writesBeforeVoiceEnd = counters.setMappingsCount
        let probesBeforeVoiceEnd = counters.serviceProviderCallCount
        model.voiceToolDidChange()
        monitor.onCandidateAvailable?()
        #expect(model.pendingVoiceToolMappingRefresh)
        #expect(model.pendingHIDServiceMappingRefresh)
        #expect(counters.setMappingsCount == writesBeforeVoiceEnd)

        model.endVoiceSessionIfNeeded(flushAudio: false)
        #expect(!model.pendingVoiceToolMappingRefresh)
        #expect(!model.pendingHIDServiceMappingRefresh)
        #expect(counters.serviceProviderCallCount == probesBeforeVoiceEnd + 1)
        #expect(counters.setMappingsCount == writesBeforeVoiceEnd + 2)
        #expect(counters.secondaryService.mappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))

        // 2. When flush sees .noServices while custom mapping is enabled, it schedules active recovery instead of dropping silently.
        counters.hasMatchingHIDServices = false
        counters.secondaryService.enabled = false
        model.cancelHIDMappingRecovery(reason: "reset_before_no_services_flush")
        #expect(model.hidMappingRecoveryWorkItem == nil)
        monitor.onCandidateAvailable?()
        #expect(model.pendingHIDServiceMappingRefresh)
        #expect(refreshScheduler.activeCount == 1)
        refreshScheduler.runAll()
        #expect(!model.pendingHIDServiceMappingRefresh)
        #expect(model.hidMappingRecoveryWorkItem != nil)
        #expect(model.hidMappingRecoveryAttempt == 1)
        model.cancelHIDMappingRecovery(reason: "test_step")

        // 3. Pure .function with empty HID services skips immediate applyHIDSettings
        // on voice start yet still schedules active HID mapping recovery for non-Chromecast profiles.
        #expect(model.voiceFunctionMapper.refreshAppliedMappingsValidity(
            expectedPowerKeySuppression: true,
            expectedVoiceKeyNeutralization: false
        ) == false)
        harness.startAndVerifyVoice()
        #expect(model.hidMappingRecoveryWorkItem != nil)
        #expect(model.hidMappingRecoveryAttempt == 1)
    }

    @Test func powerKeySuppressionFollowsMonitoringPermissionsAndRestoresOnRevocation() throws {
        let originalPower = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey.source,
            destination: 0x0007_0000_0045
        )
        let harness = try makeHarness(
            configureProfile: false,
            hasMatchingHIDServices: true,
            initialPermissionSnapshot: HIDPermissionSnapshot(
                inputMonitoringGranted: false,
                accessibilityGranted: true
            ),
            initialHIDMappings: [originalPower]
        )
        defer { harness.cleanup() }
        let model = harness.model
        let counters = harness.counters

        // 1. With Input Monitoring missing, applyHIDSettings must not suppress Power or start monitors.
        model.applyHIDSettings()
        #expect(model.hidMonitors.isEmpty)
        #expect(model.discoveryHIDMonitor?.isMonitoring == false)
        #expect(!model.hidEventSuppressor.isRunning)
        #expect(!model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(!counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(counters.hidMappings.contains(originalPower))

        // 2. Granting Input Monitoring starts monitoring and applies Power -> F20.
        counters.permissionSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true
        )
        model.refreshHIDAfterPermissionChange()
        #expect(model.discoveryHIDMonitor?.isMonitoring == true)
        #expect(model.hidEventSuppressor.isRunning)
        #expect(model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(!counters.hidMappings.contains(originalPower))

        // 3. Revoking Input Monitoring stops monitoring and restores the original Power mapping.
        counters.permissionSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: false,
            accessibilityGranted: true
        )
        model.refreshHIDAfterPermissionChange()
        #expect(model.discoveryHIDMonitor?.isMonitoring == false)
        #expect(!model.hidEventSuppressor.isRunning)
        #expect(!model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(!counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(counters.hidMappings.contains(originalPower))

        // 4. Re-granting Input Monitoring re-enables monitoring and Power suppression.
        counters.permissionSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true
        )
        model.refreshHIDAfterPermissionChange()
        #expect(model.discoveryHIDMonitor?.isMonitoring == true)
        #expect(model.hidEventSuppressor.isRunning)
        #expect(model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))

        // 5. Revoking Accessibility also tears down monitoring and restores the original Power mapping.
        counters.permissionSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: false
        )
        model.refreshHIDAfterPermissionChange()
        #expect(model.discoveryHIDMonitor?.isMonitoring == false)
        #expect(!model.hidEventSuppressor.isRunning)
        #expect(!model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(!counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(counters.hidMappings.contains(originalPower))
    }

    @Test(arguments: [UInt32(9), nil] as [UInt32?])
    func revokingAccessibilityWithPendingTapReleaseRestoresPowerWhilePreservingVoiceMapping(
        locationID: UInt32?
    ) throws {
        let originalPower = HIDUsageMapping(
            source: RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey.source,
            destination: 0x0007_0000_0045
        )
        let harness = try makeHarness(
            configureProfile: true,
            modelType: .rc001,
            voiceKeyMode: .function,
            voiceTapModeEnabled: true,
            hasMatchingHIDServices: true,
            initialHIDMappings: [originalPower]
        )
        defer { harness.cleanup(expectNoTapLogs: false) }
        let model = harness.model
        let settings = harness.settings
        let counters = harness.counters
        counters.primaryLocationID = locationID

        let clock = ControlledTestScheduler()
        var canRelease = false
        model.voiceTapSession = VoiceTapSessionController(
            startDelay: 0,
            tapDuration: 0.1,
            schedule: clock.voiceSchedule,
            setTriggerPressed: { down in down || canRelease },
            enqueueAudio: { _ in },
            drainAudio: { _, done in done() },
            onFailure: { _ in },
            logger: { counters.logs.append($0) }
        )

        model.applyHIDSettings()
        #expect(model.voiceFunctionMapper.isPowerKeySuppressed == (locationID != nil))
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey))

        // Start a Fn-tap voice session whose release fails, leaving cleanup pending.
        #expect(model.voiceTapSession.startVoice())
        clock.advance(to: 100)
        #expect(model.voiceTapSession.requiresCleanupBeforeMapping)

        // Disable Fn tap mode and revoke Accessibility before release succeeds.
        settings.voiceTapModeEnabled = false
        counters.permissionSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: false
        )
        model.refreshHIDAfterPermissionChange()

        #expect(model.voiceTapSession.requiresCleanupBeforeMapping)
        #expect(!model.hidEventSuppressor.isRunning)
        #expect(model.hidMonitors.values.allSatisfy { !$0.isMonitoring })
        #expect(model.discoveryHIDMonitor?.isMonitoring != true)
        #expect(!model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(!counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(counters.hidMappings.contains(originalPower))
        #expect(model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey))

        // Restore Accessibility and allow release; cleanup completes and re-applies HID settings.
        counters.permissionSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true
        )
        canRelease = true
        model.refreshHIDAfterPermissionChange()
        clock.advance(to: 1200)

        #expect(!model.voiceTapSession.requiresCleanupBeforeMapping)
        #expect(model.voiceFunctionMapper.isPowerKeySuppressed == (locationID != nil))
        #expect(counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey))
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(!counters.hidMappings.contains(RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey))
    }

    @Test func tapModePreferenceIsNeverMutatedOutsideOnboarding() throws {
        let harness = try makeHarness(
            configureProfile: true,
            modelType: .rc001,
            voiceKeyMode: .function,
            voiceTool: .typeless,
            voiceTapModeEnabled: true,
            hasMatchingHIDServices: true
        )
        defer { harness.cleanup(expectNoTapLogs: false) }
        let model = harness.model
        let settings = harness.settings
        let counters = harness.counters

        #expect(settings.voiceTapModeEnabled)
        #expect(model.voiceTapSession.isEnabled)

        // Tap failure (start or stop) must preserve the user's tap mode preference.
        model.handleVoiceTapFailure(.startTapFailed)
        #expect(settings.voiceTapModeEnabled)
        #expect(model.voiceTapSession.isEnabled)
        model.handleVoiceTapFailure(.stopTapFailed)
        #expect(settings.voiceTapModeEnabled)

        // Revoking Accessibility pauses the runtime tap session without clearing the stored setting,
        // and restoring Accessibility automatically resumes the tap session.
        counters.permissionSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: false
        )
        model.refreshHIDAfterPermissionChange()
        #expect(settings.voiceTapModeEnabled)
        #expect(!model.voiceTapSession.isEnabled)

        counters.permissionSnapshot = HIDPermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityGranted: true
        )
        model.refreshHIDAfterPermissionChange()
        #expect(settings.voiceTapModeEnabled)
        #expect(model.voiceTapSession.isEnabled)

        // Partial neutralization failure (e.g. a second service lacking registryID) must preserve
        // tap mode, pause the runtime tap session, keep verification failure armed for recovery,
        // and fall back to hardware Fn mapping + power key suppression on valid services.
        counters.secondaryService = (true, nil, 10, [])
        counters.hidMappings = []
        counters.recordedWrites.removeAll()
        model.applyHIDSettings()
        #expect(settings.voiceTapModeEnabled)
        #expect(!model.voiceTapSession.isEnabled)
        #expect(model.voiceFunctionMapper.isApplied)
        #expect(!model.voiceFunctionMapper.isVoiceKeyNeutralized)
        #expect(model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(model.hidEventSuppressor.isRunning)
        #expect(model.voiceFunctionMapper.lastApplyFailedVerification)
        #expect(counters.recordedWrites.last?.mappings.contains(RemoteHIDKeyMappingPolicy.remoteVoiceKey) == true)
        #expect(counters.recordedWrites.last?.mappings.contains(RemoteHIDKeyMappingPolicy.suppressedRemotePowerKey) == true)

        // Failing all HID writes on an existing service must also preserve tap mode
        // while keeping verification failure intact for recovery.
        counters.secondaryService.enabled = false
        counters.primaryRegistryID = 999
        counters.hidMappings = []
        counters.allowWrites = false
        model.applyHIDSettings()
        #expect(settings.voiceTapModeEnabled)
        #expect(!model.voiceTapSession.isEnabled)
        #expect(!model.voiceFunctionMapper.isApplied)
        #expect(!model.voiceFunctionMapper.isPowerKeySuppressed)
        #expect(model.voiceFunctionMapper.lastApplyFailedVerification)
    }
}
