import Combine
import Foundation

private struct OnboardingReturnConfiguration: Codable {
    let completedVersion: Int
    let step: OnboardingStep
    let voiceTool: OnboardingVoiceTool
    let controlSource: OnboardingControlSource
    let device: String?
    let remoteAvailability: OnboardingRemoteAvailability
    let preferredGesture: VoiceGestureMode?
    let verifiedBinding: VoiceToolUserBinding?
    let voiceKeyMode: VoiceKeyMode
    let tapModeEnabled: Bool
    let selectedRemoteProfileID: UUID?
    let initialRemoteProfileIDs: [UUID]
    let initialRemoteHIDInputModes: [UUID: RemoteHIDInputMode]?
    let bypassInputSourceSwitching: Bool?
    let returnSection: SettingsSection?

    private enum CodingKeys: String, CodingKey {
        case completedVersion
        case step
        case voiceTool
        case controlSource
        case device
        case remoteAvailability
        case preferredGesture
        case verifiedBinding
        case voiceKeyMode
        case tapModeEnabled
        case selectedRemoteProfileID
        case initialRemoteProfileIDs
        case initialRemoteHIDInputModes
        case bypassInputSourceSwitching
        case returnSection
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case initialG9N9NInputModes
        case fnTapModeEnabled
    }

    init(
        completedVersion: Int,
        step: OnboardingStep,
        voiceTool: OnboardingVoiceTool,
        controlSource: OnboardingControlSource,
        device: String?,
        remoteAvailability: OnboardingRemoteAvailability,
        preferredGesture: VoiceGestureMode?,
        verifiedBinding: VoiceToolUserBinding?,
        voiceKeyMode: VoiceKeyMode,
        tapModeEnabled: Bool,
        selectedRemoteProfileID: UUID?,
        initialRemoteProfileIDs: [UUID],
        initialRemoteHIDInputModes: [UUID: RemoteHIDInputMode]?,
        bypassInputSourceSwitching: Bool?,
        returnSection: SettingsSection?
    ) {
        self.completedVersion = completedVersion
        self.step = step
        self.voiceTool = voiceTool
        self.controlSource = controlSource
        self.device = device
        self.remoteAvailability = remoteAvailability
        self.preferredGesture = preferredGesture
        self.verifiedBinding = verifiedBinding
        self.voiceKeyMode = voiceKeyMode
        self.tapModeEnabled = tapModeEnabled
        self.selectedRemoteProfileID = selectedRemoteProfileID
        self.initialRemoteProfileIDs = initialRemoteProfileIDs
        self.initialRemoteHIDInputModes = initialRemoteHIDInputModes
        self.bypassInputSourceSwitching = bypassInputSourceSwitching
        self.returnSection = returnSection
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacyContainer = try decoder.container(keyedBy: LegacyCodingKeys.self)
        self.completedVersion = try container.decode(Int.self, forKey: .completedVersion)
        self.step = try container.decode(OnboardingStep.self, forKey: .step)
        self.voiceTool = try container.decode(OnboardingVoiceTool.self, forKey: .voiceTool)
        self.controlSource = try container.decode(OnboardingControlSource.self, forKey: .controlSource)
        self.device = try container.decodeIfPresent(String.self, forKey: .device)
        self.remoteAvailability = try container.decode(OnboardingRemoteAvailability.self, forKey: .remoteAvailability)
        self.preferredGesture = try container.decodeIfPresent(VoiceGestureMode.self, forKey: .preferredGesture)
        self.verifiedBinding = try container.decodeIfPresent(VoiceToolUserBinding.self, forKey: .verifiedBinding)
        self.voiceKeyMode = try container.decode(VoiceKeyMode.self, forKey: .voiceKeyMode)
        self.tapModeEnabled = try container.decodeIfPresent(Bool.self, forKey: .tapModeEnabled)
            ?? legacyContainer.decode(Bool.self, forKey: .fnTapModeEnabled)
        self.selectedRemoteProfileID = try container.decodeIfPresent(UUID.self, forKey: .selectedRemoteProfileID)
        self.initialRemoteProfileIDs = try container.decode([UUID].self, forKey: .initialRemoteProfileIDs)
        self.initialRemoteHIDInputModes = try container.decodeIfPresent(
            [UUID: RemoteHIDInputMode].self,
            forKey: .initialRemoteHIDInputModes
        ) ?? legacyContainer.decodeIfPresent(
            [UUID: RemoteHIDInputMode].self,
            forKey: .initialG9N9NInputModes
        )
        self.bypassInputSourceSwitching = try container.decodeIfPresent(Bool.self, forKey: .bypassInputSourceSwitching)
        self.returnSection = try container.decodeIfPresent(SettingsSection.self, forKey: .returnSection)
    }
}

extension AppSettings {
    private static let onboardingReturnConfigurationKey = "onboarding.returnConfiguration"

    private var onboardingReturnConfiguration: OnboardingReturnConfiguration? {
        guard let data = defaults.data(forKey: Self.onboardingReturnConfigurationKey) else { return nil }
        return try? JSONDecoder().decode(OnboardingReturnConfiguration.self, from: data)
    }

    var canDismissOnboarding: Bool {
        guard let configuration = onboardingReturnConfiguration else { return false }
        return configuration.completedVersion >= Self.currentOnboardingVersion
    }

    func preserveCompletedOnboarding(returnSection: SettingsSection? = nil) {
        guard isOnboardingComplete, onboardingReturnConfiguration == nil else { return }
        discardOnboardingVoiceTrial()
        resetVoiceShortcutToPrimary()
        let configuration = OnboardingReturnConfiguration(
            completedVersion: onboardingCompletedVersion,
            step: onboardingStep,
            voiceTool: onboardingVoiceTool,
            controlSource: onboardingControlSource,
            device: onboardingDevice?.rawValue,
            remoteAvailability: onboardingRemoteAvailability,
            preferredGesture: onboardingPreferredGesture,
            verifiedBinding: verifiedVoiceToolBinding,
            voiceKeyMode: voiceKeyMode,
            tapModeEnabled: voiceTapModeEnabled,
            selectedRemoteProfileID: selectedRemoteProfileID,
            initialRemoteProfileIDs: remoteDeviceProfiles.map(\.id),
            initialRemoteHIDInputModes: Dictionary(
                uniqueKeysWithValues: remoteDeviceProfiles
                    .filter { RemoteCatalog.descriptor(for: $0.model).supportsBluetoothLogKeyRecovery }
                    .map { ($0.id, $0.effectiveHIDInputMode) }
            ),
            bypassInputSourceSwitching: bypassInputSourceSwitching,
            returnSection: returnSection
        )
        if let data = try? JSONEncoder().encode(configuration) {
            defaults.set(data, forKey: Self.onboardingReturnConfigurationKey)
        }
    }

    func uncommittedOnboardingRemoteProfileIDs() -> [UUID] {
        if let configuration = onboardingReturnConfiguration {
            let initialIDs = Set(configuration.initialRemoteProfileIDs)
            return remoteDeviceProfiles.map(\.id).filter { !initialIDs.contains($0) }
        }
        let forgottenBluetooth = forgottenBluetoothIdentifiers
        let forgottenHID = forgottenHIDFingerprints
        return remoteDeviceProfiles.compactMap { profile in
            let matchesForgottenBluetooth = profile.bluetoothIdentifier.map { forgottenBluetooth.contains($0) } ?? false
            let matchesForgottenHID = profile.hidFingerprint.map { forgottenHID.contains($0) } ?? false
            return (matchesForgottenBluetooth || matchesForgottenHID) ? profile.id : nil
        }
    }

    func confirmedTransientOnboardingProfile() -> RemoteDeviceProfile? {
        guard let selected = selectedRemoteProfile,
              onboardingControlSource.matchesConfirmedCandidate(selected.model),
              uncommittedOnboardingRemoteProfileIDs().contains(selected.id)
        else { return nil }
        return selected
    }

    func unconfirmedTransientRemoteProfileIDs() -> [UUID] {
        let confirmedID = confirmedTransientOnboardingProfile()?.id
        return uncommittedOnboardingRemoteProfileIDs().filter { $0 != confirmedID }
    }

    func dismissOnboarding() {
        onboardingVoiceTrigger = nil
        guard canDismissOnboarding, let configuration = onboardingReturnConfiguration else { return }
        resetVoiceShortcutToPrimary()
        for profileID in uncommittedOnboardingRemoteProfileIDs() {
            _ = removeRemoteProfile(profileID, rememberAsForgotten: false)
        }
        if let initialModes = configuration.initialRemoteHIDInputModes {
            for index in remoteDeviceProfiles.indices
            where RemoteCatalog.descriptor(for: remoteDeviceProfiles[index].model).supportsBluetoothLogKeyRecovery {
                guard let savedMode = initialModes[remoteDeviceProfiles[index].id] else { continue }
                remoteDeviceProfiles[index].hidInputMode = savedMode == .full ? nil : savedMode
            }
        }
        discardOnboardingVoiceTrial()
        onboardingVoiceTool = configuration.voiceTool
        onboardingControlSource = configuration.controlSource
        onboardingDevice = configuration.device.flatMap(RemoteSetupDevice.init(rawValue:))
        onboardingRemoteAvailability = configuration.remoteAvailability
        onboardingPreferredGesture = configuration.preferredGesture
        verifiedVoiceToolBinding = configuration.verifiedBinding
        voiceKeyMode = configuration.voiceKeyMode
        voiceTapModeEnabled = configuration.tapModeEnabled
        if let savedBypass = configuration.bypassInputSourceSwitching {
            bypassInputSourceSwitching = savedBypass
        }
        if let profileID = configuration.selectedRemoteProfileID {
            selectRemoteProfile(profileID)
        }
        synchronizeOnboardingRemoteWithSelectedProfile()
        completedOnboardingDestination = configuration.returnSection ?? onboardingPurpose.completionDestination
        onboardingPurpose = .initialSetup
        onboardingStep = configuration.step
        defaults.removeObject(forKey: Self.onboardingReturnConfigurationKey)
        onboardingCompletedVersion = configuration.completedVersion
    }

    func setOnboardingStep(_ step: OnboardingStep) {
        guard !isOnboardingComplete, onboardingStep != step else { return }
        // A lost prerequisite may require repair outside the shortened flow.
        if !onboardingPurpose.steps.contains(step) {
            onboardingPurpose = .initialSetup
        }
        onboardingStep = step
    }

    func recordFirstUseEvent(
        _ kind: FirstUseEventKind,
        step: OnboardingStep,
        failureReason: FirstUseFailureReason? = nil,
        voiceAttemptID: Int? = nil,
        voiceResult: FirstUseVoiceAttemptResult? = nil,
        at date: Date = Date()
    ) {
        let stepStartedAt = defaults.object(forKey: Keys.firstUseStepStartedAt) as? Date ?? date
        let event = FirstUseEvent(
            timestamp: date,
            kind: kind,
            step: step,
            elapsedMilliseconds: max(0, Int(date.timeIntervalSince(stepStartedAt) * 1_000)),
            failureReason: failureReason,
            voiceAttemptID: voiceAttemptID,
            voiceResult: voiceResult
        )
        if kind == .blocked,
           defaults.string(forKey: Keys.firstUseLastSignature) == event.deduplicationSignature {
            return
        }
        var events = firstUseEvents
        events.append(event)
        if events.count > 100 {
            events.removeFirst(events.count - 100)
        }
        if let data = try? JSONEncoder().encode(events) {
            defaults.set(data, forKey: Keys.firstUseEvents)
        }
        defaults.set(event.deduplicationSignature, forKey: Keys.firstUseLastSignature)
        if kind == .entered {
            defaults.set(date, forKey: Keys.firstUseStepStartedAt)
        }

        AppLogger.shared.write(event.runtimeLogMessage)
    }

    var firstUseEvents: [FirstUseEvent] {
        // Deliberately not reported through corruptedSettingKeys: a computed getter can run
        // many times and would append duplicates, and onboarding local diagnostics is not user
        // configuration that deserves a configuration-loss warning. It still logs and backs
        // up the unreadable bytes, then cleans the corrupted key so the loss stays recoverable
        // without repeatedly re-triggering decode failures on subsequent reads.
        guard let data = defaults.data(forKey: Keys.firstUseEvents) else { return [] }
        do {
            return try JSONDecoder().decode([FirstUseEvent].self, from: data)
        } catch {
            defaults.set(data, forKey: "\(Keys.firstUseEvents).corrupt")
            defaults.removeObject(forKey: Keys.firstUseEvents)
            AppLogger.shared.write(
                "SETTINGS decode_failed key=\(Keys.firstUseEvents) bytes=\(data.count) error=\(error)"
            )
            return []
        }
    }

    func setOnboardingVoiceTool(_ voiceTool: OnboardingVoiceTool) {
        guard onboardingVoiceTool != voiceTool else { return }
        discardOnboardingVoiceTrial()
        onboardingVoiceTool = voiceTool
        bypassInputSourceSwitching = false
        onboardingPreferredGesture = nil
        stagedVoiceToolBinding = nil
    }

    func setOnboardingPreferredGesture(_ gesture: VoiceGestureMode?) {
        guard onboardingPreferredGesture != gesture else { return }
        discardOnboardingVoiceTrial()
        onboardingPreferredGesture = gesture
        stagedVoiceToolBinding = nil
    }

    func selectOnboardingDevice(_ device: RemoteSetupDevice) {
        setOnboardingControlSource(device.onboardingSource ?? .unselected)
        onboardingDevice = device
    }

    // Integration setup skips device selection, so derive its source from the
    // current profile instead of reusing a previous wizard's selection.
    func synchronizeOnboardingRemoteWithSelectedProfile() {
        let source = selectedRemoteProfile.flatMap {
            RemoteCatalog.descriptor(for: $0.model).controlSource
        } ?? .unselected
        setOnboardingControlSource(source)
    }

    func setOnboardingControlSource(_ source: OnboardingControlSource) {
        onboardingDevice = RemoteSetupDevice.device(for: source)
        guard onboardingControlSource != source else { return }
        onboardingControlSource = source
        switch source {
        case .xiaomiRemote, .t1Remote, .siriRemote, .chromecastRemote, .googleStreamerRemote:
            onboardingRemoteAvailability = .hasRemote
        case .unselected:
            onboardingRemoteAvailability = .unselected
        }
        discardOnboardingVoiceTrial()
    }


    func beginOnboardingVoiceTrial(_ plan: OnboardingVoicePairingPlan) {
        resetVoiceShortcutToPrimary()
        onboardingVoiceTrigger = VoiceTriggerConfiguration(voiceKeyMode: plan.binding.shortcut,
            voiceTapModeEnabled: plan.tapModeEnabled)
        var trialBinding = plan.binding
        trialBinding.validationState = .staged
        trialBinding.verifiedAt = nil
        trialBinding.verifiedToolVersion = nil
        stagedVoiceToolBinding = trialBinding
        if let data = try? JSONEncoder().encode(trialBinding) {
            defaults.set(data, forKey: Keys.onboardingStagedVoiceBinding)
        }
        AppLogger.shared.write(
            "ONBOARDING BINDING staged tool=\(plan.binding.tool.rawValue) " +
                "control_source=\(plan.controlSource.rawValue) " +
                "gesture=\(plan.binding.gestureMode.rawValue) " +
                "shortcut=\(plan.binding.shortcut.rawValue) " +
                "tap_mode=\(plan.tapModeEnabled) " +
                "binding_source=\(plan.binding.source.rawValue)"
        )
    }

    func verifyOnboardingVoiceBinding(at date: Date = Date()) {
        guard let stagedVoiceToolBinding else { return }
        let previousTool = verifiedVoiceToolBinding?.tool ?? onboardingVoiceTool
        let verified = stagedVoiceToolBinding.verified(at: date)
        resetVoiceShortcutToPrimary()
        voiceKeyMode = verified.shortcut
        voiceTapModeEnabled = verified.gestureMode == .toggle
        onboardingVoiceTrigger = nil
        verifiedVoiceToolBinding = verified
        if verified.tool != previousTool || verified.tool.preferredInputSourceID == nil {
            bypassInputSourceSwitching = false
        }
        self.stagedVoiceToolBinding = nil
        defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
        AppLogger.shared.write(
            "ONBOARDING BINDING verified tool=\(verified.tool.rawValue) " +
                "gesture=\(verified.gestureMode.rawValue) " +
                "shortcut=\(verified.shortcut.rawValue) " +
                "binding_source=\(verified.source.rawValue)"
        )
    }

    func discardOnboardingVoiceTrial() {
        stagedVoiceToolBinding = nil
        defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
        AppLogger.shared.write("ONBOARDING BINDING discarded reason=trial_not_verified")
    }

    func selectOnboardingVoiceTrigger(_ mode: VoiceKeyMode) {
        guard mode != selectedVoiceTrigger.voiceKeyMode else { return }
        discardOnboardingVoiceTrial()
        onboardingVoiceTrigger = VoiceTriggerConfiguration(voiceKeyMode: mode,
            voiceTapModeEnabled: selectedVoiceTrigger.voiceTapModeEnabled)
        onboardingPreferredGesture = nil
    }

    func selectOnboardingTapMode(_ enabled: Bool) {
        discardOnboardingVoiceTrial()
        onboardingVoiceTrigger = VoiceTriggerConfiguration(voiceKeyMode: selectedVoiceTrigger.voiceKeyMode,
            voiceTapModeEnabled: enabled)
        onboardingPreferredGesture = nil
    }

    func completeOnboarding() {
        resetVoiceShortcutToPrimary()
        let previousTool = onboardingReturnConfiguration?.voiceTool
        completedOnboardingDestination = onboardingReturnConfiguration?.returnSection
            ?? onboardingPurpose.completionDestination
        finalizeTransientOnboardingRemotes()
        defaults.removeObject(forKey: Self.onboardingReturnConfigurationKey)
        recordFirstUseEvent(.completed, step: .complete)
        onboardingStep = .complete
        onboardingCompletedVersion = Self.currentOnboardingVersion
        if onboardingVoiceTool.preferredInputSourceID == nil ||
            (previousTool != nil && previousTool != onboardingVoiceTool) {
            bypassInputSourceSwitching = false
        }
    }

    func skipOnboarding() {
        guard !isOnboardingComplete, !canDismissOnboarding else { return }
        resetVoiceShortcutToPrimary()
        let skippedStep = onboardingStep
        discardOnboardingVoiceTrial()
        onboardingVoiceTrigger = nil
        if verifiedVoiceToolBinding == nil {
            onboardingVoiceTool = .unselected
            bypassInputSourceSwitching = false
            onboardingPreferredGesture = nil
        }
        finalizeTransientOnboardingRemotes()
        synchronizeOnboardingRemoteWithSelectedProfile()
        completedOnboardingDestination = .general
        onboardingPurpose = .initialSetup
        onboardingStep = .complete
        onboardingCompletedVersion = Self.currentOnboardingVersion
        recordFirstUseEvent(.skipped, step: skippedStep)
    }

    private func finalizeTransientOnboardingRemotes() {
        let confirmedProfiles = confirmedTransientOnboardingProfile().map { [$0] } ?? []
        for profileID in unconfirmedTransientRemoteProfileIDs() {
            _ = removeRemoteProfile(profileID, rememberAsForgotten: false)
        }
        unforgetRemotes(confirmedProfiles)
    }

    func restartOnboarding() {
        resetVoiceShortcutToPrimary()
        onboardingVoiceTrigger = nil
        preserveCompletedOnboarding()
        onboardingPurpose = .initialSetup
        discardOnboardingVoiceTrial()
        verifiedVoiceToolBinding = nil
        defaults.removeObject(forKey: Keys.firstUseEvents)
        onboardingVoiceTool = .unselected
        bypassInputSourceSwitching = false
        onboardingRemoteAvailability = .unselected
        onboardingControlSource = .unselected
        onboardingDevice = nil
        onboardingPreferredGesture = nil
        onboardingStep = .permissions
        onboardingCompletedVersion = 0
        defaults.removeObject(forKey: Keys.firstUseStepStartedAt)
        defaults.removeObject(forKey: Keys.firstUseLastSignature)
    }

    static func discardInterruptedOnboardingTrial(in defaults: UserDefaults) {
        // A staged trigger is only used while resuming the explicit voice test.
        // The committed trigger is never overwritten by a trial.
        guard defaults.integer(forKey: Keys.onboardingCompletedVersion) < currentOnboardingVersion,
              defaults.string(forKey: Keys.onboardingStep) == OnboardingStep.voiceTest.rawValue else {
            defaults.removeObject(forKey: Keys.onboardingStagedVoiceBinding)
            return
        }
    }
}
