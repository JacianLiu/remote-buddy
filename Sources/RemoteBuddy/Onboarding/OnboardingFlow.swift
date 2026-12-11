import Foundation


enum OnboardingControlValidationPolicy {
    static func suppressConfiguredActions(
        at step: OnboardingStep,
        source: OnboardingControlSource,
        reportingModel: RemoteModel? = nil,
        onboardingWindowIsActive: Bool = true
    ) -> Bool {
        guard onboardingWindowIsActive else { return false }
        guard step == .remote || step == .controls else { return false }
        if let reportingModel {
            return source.matches(reportingModel)
        }
        switch source {
        case .xiaomiRemote, .t1Remote, .siriRemote, .chromecastRemote, .googleStreamerRemote:
            return true
        case .unselected:
            return false
        }
    }
}

enum OnboardingPermissionPollingPolicy {
    static func interval(step: OnboardingStep, source: OnboardingControlSource, permissionsReady: Bool) -> Int? {
        guard step != .complete else { return nil }
        if !permissionsReady { return 1 }
        return step == .voiceTool || OnboardingSecureInputPolicy.shouldMonitor(step: step, source: source) ? 5 : nil
    }
}

struct OnboardingSecureInputRecoveryRequest: Equatable {
    let id = UUID()
    let step: OnboardingStep
    let source: OnboardingControlSource

    func matches(step: OnboardingStep, source: OnboardingControlSource) -> Bool {
        self.step == step && self.source == source
    }
}

enum OnboardingSecureInputPolicy {
    static let warningDelay: TimeInterval = 3

    static func shouldMonitor(
        step: OnboardingStep,
        source: OnboardingControlSource
    ) -> Bool {
        guard step == .remote || step == .controls else { return false }
        switch source {
        case .xiaomiRemote, .t1Remote, .siriRemote, .chromecastRemote, .googleStreamerRemote:
            return true
        case .unselected:
            return false
        }
    }

    static func shouldShowWarning(
        step: OnboardingStep,
        source: OnboardingControlSource,
        remoteConnected: Bool,
        remoteButtonObserved: Bool,
        secureInputActive: Bool?,
        waitStartedAtUptime: TimeInterval?,
        nowUptime: TimeInterval
    ) -> Bool {
        guard shouldMonitor(step: step, source: source),
              remoteConnected,
              !remoteButtonObserved,
              secureInputActive == true,
              let waitStartedAtUptime
        else { return false }
        return nowUptime - waitStartedAtUptime >= warningDelay
    }
}


enum OnboardingBuildCapabilities {
    static var availableControlSources: [OnboardingControlSource] {
        let sources = RemoteSetupDevice.allCases.compactMap(\.onboardingSource)
        return sources.reduce(into: []) { unique, source in
            if !unique.contains(source) { unique.append(source) }
        }
    }
}

struct OnboardingVoicePairingPlan: Equatable {
    let binding: VoiceToolUserBinding
    let controlSource: OnboardingControlSource
    let tapModeEnabled: Bool
    let evidenceState: VoiceToolEvidenceState

    static func resolve(
        tool: OnboardingVoiceTool,
        controlSource: OnboardingControlSource,
        preferredGesture: VoiceGestureMode? = nil,
        userBinding: VoiceToolUserBinding? = nil,
        selectedShortcut: VoiceKeyMode? = nil
    ) -> Self? {
        guard tool != .unselected, controlSource != .unselected else { return nil }
        let descriptor = VoiceToolRegistry.descriptor(for: tool)
        if let requiredShortcut = descriptor.requiredShortcut,
           (selectedShortcut ?? userBinding?.shortcut ?? requiredShortcut) != requiredShortcut {
            return nil
        }

        if let userBinding {
            var effectiveBinding = userBinding
            if selectedShortcut != nil && selectedShortcut != userBinding.shortcut ||
                preferredGesture != nil && preferredGesture != userBinding.gestureMode {
                effectiveBinding = VoiceToolUserBinding(
                    tool: userBinding.tool,
                    shortcut: selectedShortcut ?? userBinding.shortcut,
                    gestureMode: preferredGesture ?? userBinding.gestureMode,
                    source: .manuallyConfirmed,
                    validationState: .staged,
                    verifiedToolVersion: nil,
                    verifiedAt: nil
                )
            }
            guard effectiveBinding.tool == tool,
                  descriptor.supportedModes.contains(effectiveBinding.gestureMode),
                  canDrive(
                    gesture: effectiveBinding.gestureMode,
                    shortcut: effectiveBinding.shortcut,
                    from: controlSource
                  ) else { return nil }
            return makePlan(
                binding: effectiveBinding,
                controlSource: controlSource,
                evidenceState: descriptor.evidenceState
            )
        }

        let candidates = gestureCandidates(
            descriptor: descriptor,
            controlSource: controlSource,
            preferredGesture: preferredGesture
        )
        for gesture in candidates {
            let shortcut = selectedShortcut ?? descriptor.defaultShortcutByMode[gesture]
            guard let shortcut,
                  canDrive(gesture: gesture, shortcut: shortcut, from: controlSource)
            else { continue }
            return makePlan(
                binding: VoiceToolUserBinding(
                    tool: tool,
                    shortcut: shortcut,
                    gestureMode: gesture,
                    source: selectedShortcut == nil ? .documentedDefault : .manuallyConfirmed,
                    validationState: .staged,
                    verifiedToolVersion: nil,
                    verifiedAt: nil
                ),
                controlSource: controlSource,
                evidenceState: descriptor.evidenceState
            )
        }
        return nil
    }

    private static func gestureCandidates(
        descriptor: VoiceToolDescriptor,
        controlSource: OnboardingControlSource,
        preferredGesture: VoiceGestureMode?
    ) -> [VoiceGestureMode] {
        var result: [VoiceGestureMode] = []
        func append(_ mode: VoiceGestureMode?) {
            guard let mode, descriptor.supportedModes.contains(mode), !result.contains(mode) else {
                return
            }
            result.append(mode)
        }
        append(preferredGesture)
        if controlSource.supportedGestureModes.contains(.hold) { append(.hold) }
        append(descriptor.recommendedMode)
        append(.toggle)
        append(.hold)
        return result
    }

    private static func canDrive(
        gesture: VoiceGestureMode,
        shortcut: VoiceKeyMode,
        from source: OnboardingControlSource
    ) -> Bool {
        if source.supportedGestureModes.contains(gesture) { return true }
        return gesture == .toggle &&
            source.supportedGestureModes == [.hold]
    }

    private static func makePlan(
        binding: VoiceToolUserBinding,
        controlSource: OnboardingControlSource,
        evidenceState: VoiceToolEvidenceState
    ) -> Self {
        let tapMode = binding.gestureMode == .toggle &&
            !controlSource.supportedGestureModes.contains(.toggle)
        return Self(
            binding: binding,
            controlSource: controlSource,
            tapModeEnabled: tapMode,
            evidenceState: evidenceState
        )
    }
}

/// Onboarding 右栏使用的遥控器图片来源。
///
/// 物理遥控器的图片必须跟随用户选择的来源，不能把一张小米图片当成所有硬件的占位图。
enum OnboardingRemotePhotoKind: Equatable {
    case bundled(resourceName: String)
    case siriRemote
    case chromecastRemote
    case placeholder

    static func resolve(
        source: OnboardingControlSource,
        selectedModel: RemoteModel?,
        selectedDevice: RemoteSetupDevice? = nil
    ) -> Self {
        RemoteCatalog.onboardingPhotoKind(
            source: source,
            selectedModel: selectedModel,
            selectedDevice: selectedDevice
        )
    }
}

enum OnboardingVoiceToolAvailability: String, Equatable, Hashable {
    case available
    case notInstalled
    case unknown
}

enum OnboardingVoiceToolVisibilityPolicy {
    // Discovery affects availability badges and setup readiness, not the catalog.
    // Both onboarding and Settings must expose the same supported integrations.
    static let tools = VoiceToolRegistry.visibleTools
}

enum OnboardingVoiceToolRuntimeState: String, Equatable, Hashable {
    case running
    case notRunning = "not_running"
    case unknown
    case notApplicable = "not_applicable"
}

enum OnboardingVoiceToolRuntimePolicy {
    static func requiresRunningApplication(for tool: OnboardingVoiceTool) -> Bool {
        switch VoiceToolRegistry.descriptor(for: tool).installationProbe {
        case .applicationBundle:
            return true
        case .inputSource, .none:
            return false
        }
    }

}

enum ChromecastOnboardingStepOutcome: Equatable {
    case recordSingleKey(buttons: Set<RemoteButton>)
    case awaitSingleKey(buttons: Set<RemoteButton>)
    case controlsObserved(buttons: Set<RemoteButton>)
}

enum ChromecastOnboardingDetection {
    /// G9N9N setup accepts only full single-key verification (either native IOHID
    /// or recovered via the opt-in `.mobileconfig` Bluetooth logging profile).
    static func evaluate(
        step: OnboardingStep,
        buttons: Set<RemoteButton>,
        singleKeyObserved: Bool
    ) -> ChromecastOnboardingStepOutcome {
        if step == .remote {
            if buttons.count == 1 || singleKeyObserved {
                return .recordSingleKey(buttons: buttons)
            }
            return .awaitSingleKey(buttons: buttons)
        }
        return .controlsObserved(buttons: buttons)
    }

    /// Show the two-path explanation & opt-in Bluetooth logging profile card on `.remote`
    /// until single-key input confirms a working G9N9N unit.
    static func shouldShowBluetoothLogRecoveryCard(
        step: OnboardingStep,
        source: OnboardingControlSource,
        singleKeyObserved: Bool
    ) -> Bool {
        step == .remote && (source == .chromecastRemote || source == .googleStreamerRemote) && !singleKeyObserved
    }
}

struct OnboardingCapabilities: Equatable {
    var systemFunctionKeyAvailable = false
    var bluetoothGranted = false
    var inputMonitoringGranted = false
    var accessibilityGranted = false
    var postEventAccessGranted = false
    var remoteConnected = false
    var remoteButtonObserved = false
    var microphoneDriverInstalled = false
    var audioReady = false
    var audioOutputSelected = false
    var voiceSessionStarted = false
    var voiceSamplesReceived = false
    var voiceSessionEnded = false
    var transcriptionAppeared = false
    var manualTranscriptInputObserved = false
    var nonTextResponseConfirmed = false
    var testedRemoteButtonCount = 0
}

struct OnboardingVoiceTestChecks {
    enum AudioDelivery: Equatable {
        case pending
        case delivered
        case interrupted
        case incomplete
    }

    let recordingCompleted: Bool
    let samplesReceived: Bool
    let attempt: FirstUseVoiceAttemptDiagnostic
    let responseObserved: Bool
    let voiceToolReady: Bool
    let trialActive: Bool
    let runtimePermissionFailure: FirstUseFailureReason?

    var audioDelivery: AudioDelivery {
        guard attempt.phase != .idle else { return .pending }
        let delivery = attempt.audioDelivery.result
        if delivery.isConfirmedFailure { return .interrupted }
        if attempt.result == .audioDeliveryFailed { return .incomplete }
        if delivery == .deliveredToSelectedDevice { return .delivered }
        return .pending
    }

    var recognitionVerified: Bool {
        responseObserved && voiceToolReady && trialActive &&
            runtimePermissionFailure == nil && attempt.result == .passed
    }

    var canContinue: Bool {
        recordingCompleted && samplesReceived && audioDelivery == .delivered && recognitionVerified
    }
}

enum OnboardingAudioSelectionPolicy {
    private static let supportedUIDs = [
        BuddyMicrophoneDevicePolicy.deviceUID,
        BuddyMicrophoneDevicePolicy.outputDeviceUID,
    ]

    static func isSupportedDevice(uid: String, name: String) -> Bool {
        supportedUIDs.contains(uid)
    }

    static func isSupportedDeviceSelected(
        selectedUID: String,
        availableSupportedUIDs: some Sequence<String>
    ) -> Bool {
        BuddyMicrophoneDevicePolicy.isBuddyMicrophoneUID(selectedUID) &&
            availableSupportedUIDs.contains { BuddyMicrophoneDevicePolicy.isBuddyMicrophoneUID($0) }
    }
}

enum OnboardingTranscriptInputPolicy {
    static func canEditText(keyCode: UInt16, characters: String?, commandHeld: Bool) -> Bool {
        // Navigation, shortcuts and function keys are not evidence of manual text.
        guard !commandHeld else { return false }
        if [51, 117].contains(keyCode) { return true }
        return characters?.unicodeScalars.contains { !CharacterSet.controlCharacters.contains($0) &&
            !(0xF700...0xF8FF).contains($0.value) } == true
    }

    static func isManualPaste(eventTypeRawValue: UInt?, sourceStateID: Int64?,
        sourceUnixProcessID: Int64?) -> Bool {
        // Context-menu paste has no keyDown; a physical Cmd-V is manual. Synthetic
        // key events from dictation tools must remain eligible for voice validation.
        guard eventTypeRawValue == keyDownEventTypeRawValue else { return true }
        return isConfirmedPhysicalKeyboardInput(eventTypeRawValue: eventTypeRawValue,
            sourceStateID: sourceStateID, sourceUnixProcessID: sourceUnixProcessID)
    }

    private static let keyDownEventTypeRawValue: UInt = 10
    private static let hidSystemStateRawValue: Int64 = 1

    static func isSyntheticVoiceTriggerEvent(marker: Int64?) -> Bool {
        guard let marker else { return false }
        return marker == KeyboardInjector.orderedVoiceEventMarker || marker == KeyboardInjector.syntheticEventMarker
    }

    static func isUnconsumedVoiceShortcutKeyDown(eventTypeRawValue: UInt?, marker: Int64?) -> Bool {
        guard eventTypeRawValue == keyDownEventTypeRawValue,
              let marker else {
            return false
        }
        return marker == KeyboardInjector.orderedVoiceEventMarker
    }

    static func isConfirmedPhysicalKeyboardInput(
        eventTypeRawValue: UInt?,
        sourceStateID: Int64?,
        sourceUnixProcessID: Int64?
    ) -> Bool {
        guard eventTypeRawValue == keyDownEventTypeRawValue,
              sourceStateID == hidSystemStateRawValue,
              let sourceUnixProcessID,
              sourceUnixProcessID <= 0 else {
            return false
        }
        return true
    }
}

enum OnboardingVoiceTestConfigurationPolicy {
    static func requiresGlobalVoiceConfirmation(for voiceTool: OnboardingVoiceTool) -> Bool {
        VoiceToolRegistry.descriptor(for: voiceTool).requiresGlobalVoiceConfirmation
    }
}

enum OnboardingFlowPolicy {
    static func isPhysicalRemoteRecognized(
        at step: OnboardingStep,
        voiceConnectionReady: Bool,
        validatedHIDButtonObserved: Bool
    ) -> Bool {
        voiceConnectionReady || (step == .remote && validatedHIDButtonObserved)
    }

    static func shouldAutoSelectPhysicalRemote(
        at step: OnboardingStep,
        remoteConnected: Bool,
        suppressForUserBack: Bool = false
    ) -> Bool {
        step == .remoteAvailability && remoteConnected && !suppressForUserBack
    }

    static func shouldRequestRemoteReconnect(
        remoteConnected: Bool,
        remoteButtonObserved: Bool,
        recoveryRequested: Bool
    ) -> Bool {
        !remoteConnected && remoteButtonObserved && !recoveryRequested
    }

    static func canContinue(
        from step: OnboardingStep,
        voiceTool: OnboardingVoiceTool,
        remoteAvailability: OnboardingRemoteAvailability = .hasRemote,
        controlMethod: OnboardingControlMethod = .physicalRemote,
        voiceKeyMode: VoiceKeyMode = .function,
        voiceToolSetupReady: Bool = false,
        selectedDevice: RemoteSetupDevice? = nil,
        requiresMicrophoneSetup: Bool = true,
        capabilities: OnboardingCapabilities
    ) -> Bool {
        if [.remote, .controls, .voiceTrigger, .voiceTest].contains(step),
           missingRuntimePermission(controlMethod: controlMethod, capabilities: capabilities) != nil {
            return false
        }
        if step == .voiceTest, !capabilities.postEventAccessGranted {
            return false
        }
        switch step {
        case .voiceTool:
            return voiceTool != .unselected && voiceToolSetupReady
        case .remoteAvailability:
            return selectedDevice?.canStartSetup == true
        case .permissions:
            return missingSetupPermission(capabilities: capabilities) == nil &&
                (!requiresMicrophoneSetup ||
                    (capabilities.microphoneDriverInstalled && capabilities.audioOutputSelected && capabilities.audioReady))
        case .remote:
            return capabilities.remoteConnected && capabilities.remoteButtonObserved
        case .voiceTrigger:
            return true
        case .voiceTest:
            let outputConfirmed = capabilities.transcriptionAppeared ||
                (voiceTool.supportsNonTextConfirmation && capabilities.nonTextResponseConfirmed)
            return capabilities.voiceSessionStarted &&
                capabilities.voiceSamplesReceived &&
                capabilities.voiceSessionEnded &&
                !capabilities.manualTranscriptInputObserved &&
                outputConfirmed
        case .controls:
            return capabilities.remoteConnected && capabilities.testedRemoteButtonCount >= 3
        case .complete:
            return true
        }
    }

    static func missingSetupPermission(capabilities: OnboardingCapabilities) -> FirstUseFailureReason? {
        if let failure = missingRuntimePermission(controlMethod: .physicalRemote, capabilities: capabilities) {
            return failure
        }
        return capabilities.postEventAccessGranted ? nil : .postEventAccessRestricted
    }

    static func missingRuntimePermission(controlMethod: OnboardingControlMethod,
                                         capabilities: OnboardingCapabilities) -> FirstUseFailureReason? {
        if controlMethod.requiresBluetoothPermission && !capabilities.bluetoothGranted {
            return .bluetoothPermissionDenied
        }
        if controlMethod.requiresInputMonitoringPermission && !capabilities.inputMonitoringGranted {
            return .inputMonitoringPermissionDenied
        }
        if !capabilities.accessibilityGranted { return .accessibilityPermissionDenied }
        return nil
    }

    static func recoveryStep(
        from step: OnboardingStep,
        voiceTool: OnboardingVoiceTool,
        remoteAvailability: OnboardingRemoteAvailability = .hasRemote,
        controlMethod: OnboardingControlMethod = .physicalRemote,
        capabilities: OnboardingCapabilities,
        hasSelectedAudioUID: Bool
    ) -> OnboardingStep? {
        let context = FirstUseDiagnosticContext(
            step: step,
            remoteAvailability: remoteAvailability,
            controlMethod: controlMethod,
            capabilities: capabilities,
            hasSelectedAudioUID: hasSelectedAudioUID
        )
        guard let failure = context.failureReason else { return nil }
        return failure.recoveryStep
    }

    static func isControlSelectionValid(
        remoteAvailability: OnboardingRemoteAvailability,
        controlMethod: OnboardingControlMethod
    ) -> Bool {
        switch remoteAvailability {
        case .hasRemote:
            return controlMethod == .physicalRemote
        case .noRemote:
            return false
        case .unselected:
            return false
        }
    }
}

enum OnboardingLaunchPolicy {
    static func shouldStartRuntime(isComplete: Bool, step: OnboardingStep) -> Bool {
        isComplete || step.requiresRuntime
    }

    static func shouldShowMainWindow(
        isComplete: Bool,
        completedUpdate: Bool,
        openMainWindowAtLaunch: Bool
    ) -> Bool {
        !isComplete || completedUpdate || openMainWindowAtLaunch
    }
}
