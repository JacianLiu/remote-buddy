import CoreGraphics
import Foundation
import SwiftUI

enum RemoteMappingSide: Equatable, Sendable {
    case left
    case right
}

struct RemoteMappingPlacement: Identifiable, Equatable, Sendable {
    let button: RemoteButton
    let side: RemoteMappingSide
    let anchor: UnitPoint
    let targetY: CGFloat

    var id: RemoteButton { button }
}

struct RemoteMappingLayoutSpec: Equatable, Sendable {
    let illustrationResource: String
    let canvasHeight: CGFloat
    let remoteSize: CGSize
    let voiceSide: RemoteMappingSide
    let voiceAnchor: UnitPoint
    let voiceTargetY: CGFloat
    let placements: [RemoteMappingPlacement]
}

struct RemotePairingGuideSpec: Equatable, Sendable {
    let titleKey: String
    let firstStepKey: String
    let secondStepKey: String
    let thirdStepKey: String?

    init(
        titleKey: String,
        firstStepKey: String,
        secondStepKey: String,
        thirdStepKey: String? = nil
    ) {
        self.titleKey = titleKey
        self.firstStepKey = firstStepKey
        self.secondStepKey = secondStepKey
        self.thirdStepKey = thirdStepKey
    }

    var tuple: (title: String, firstStep: String, secondStep: String, thirdStep: String?) {
        (titleKey, firstStepKey, secondStepKey, thirdStepKey)
    }
}

enum RemoteBatteryVisibility: Equatable, Sendable {
    case always
    case whenLevelKnown
    case whenLevelKnownOrCharging
}

struct RemoteDescriptor: Sendable {
    let model: RemoteModel
    let setupDevice: RemoteSetupDevice?
    let controlSource: OnboardingControlSource?
    let canStartSetup: Bool
    let localizationKey: String
    let stableHardwareModelID: String?
    let cardFamilyOrder: Int
    let disModelNumbers: [String]
    let googleHardwareModelNumber: String?
    let photoResource: String?
    let setupIllustrationResource: String?
    let setupIconSystemName: String
    let controlSourceIconSystemName: String
    let batteryVisibility: RemoteBatteryVisibility
    let mappingLayout: RemoteMappingLayoutSpec?
    let mappingPageSubtitleKey: String?
    let mappingCanvasHeaderNoteKey: String?
    let customizableButtons: [RemoteButton]
    let onboardingTestButtons: [RemoteButton]?
    let defaultButtonBindingOverrides: [RemoteButton: ButtonAction]
    let defaultSecondaryBindingOverrides: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]]
    let defaultApplicationProfiles: [String: ApplicationButtonProfile]
    let commonPhraseExtraRows: [[RemoteButton?]]
    let pairingGuide: RemotePairingGuideSpec?
    let controlsDetailKey: String?
    let voicePromptHoldKey: String?
    let voicePromptTapKey: String?
    let usageGuide: (@Sendable (RemoteDeviceProfile, VoiceAutoStopDuration) -> ConnectionDeviceUsageGuide?)?
    let factoryNameMatcher: @Sendable (String) -> Bool
    let protocolFamily: RemoteProtocolFamily?
    let standardHIDIdentity: RemoteHIDIdentity?
    let requiresPowerKeySuppressionForHIDMonitoring: Bool
    let allowsHIDSeizure: Bool
    let hasHardwareVoiceKey: Bool
    let supportsSmartToggleVoiceButton: Bool
    let supportsBluetoothLogKeyRecovery: Bool
    let allowsHIDIdentityFallbackWithoutNameMatch: Bool
    let showsManualCompatibleHIDPicker: Bool

    init(
        model: RemoteModel,
        setupDevice: RemoteSetupDevice? = nil,
        controlSource: OnboardingControlSource? = nil,
        canStartSetup: Bool = true,
        localizationKey: String,
        stableHardwareModelID: String? = nil,
        cardFamilyOrder: Int,
        disModelNumbers: [String] = [],
        googleHardwareModelNumber: String? = nil,
        photoResource: String? = nil,
        setupIllustrationResource: String? = nil,
        setupIconSystemName: String = "antenna.radiowaves.left.and.right",
        controlSourceIconSystemName: String = "appletvremote.gen4.fill",
        batteryVisibility: RemoteBatteryVisibility = .always,
        mappingLayout: RemoteMappingLayoutSpec? = nil,
        mappingPageSubtitleKey: String? = nil,
        mappingCanvasHeaderNoteKey: String? = nil,
        customizableButtons: [RemoteButton] = [],
        onboardingTestButtons: [RemoteButton]? = nil,
        defaultButtonBindingOverrides: [RemoteButton: ButtonAction] = [:],
        defaultSecondaryBindingOverrides: [RemoteButton: [ButtonTrigger: ConfiguredButtonAction]] = [:],
        defaultApplicationProfiles: [String: ApplicationButtonProfile] = [:],
        commonPhraseExtraRows: [[RemoteButton?]] = [],
        pairingGuide: RemotePairingGuideSpec? = nil,
        controlsDetailKey: String? = nil,
        voicePromptHoldKey: String? = nil,
        voicePromptTapKey: String? = nil,
        usageGuide: (@Sendable (RemoteDeviceProfile, VoiceAutoStopDuration) -> ConnectionDeviceUsageGuide?)? = nil,
        protocolFamily: RemoteProtocolFamily? = nil,
        standardHIDIdentity: RemoteHIDIdentity? = nil,
        requiresPowerKeySuppressionForHIDMonitoring: Bool = false,
        allowsHIDSeizure: Bool = true,
        hasHardwareVoiceKey: Bool = false,
        supportsSmartToggleVoiceButton: Bool = false,
        supportsBluetoothLogKeyRecovery: Bool = false,
        allowsHIDIdentityFallbackWithoutNameMatch: Bool = false,
        showsManualCompatibleHIDPicker: Bool = false,
        factoryNameMatcher: @escaping @Sendable (String) -> Bool
    ) {
        self.model = model
        self.setupDevice = setupDevice
        self.controlSource = controlSource
        self.canStartSetup = canStartSetup
        self.localizationKey = localizationKey
        self.stableHardwareModelID = stableHardwareModelID
        self.cardFamilyOrder = cardFamilyOrder
        self.disModelNumbers = disModelNumbers
        self.googleHardwareModelNumber = googleHardwareModelNumber
        self.photoResource = photoResource
        self.setupIllustrationResource = setupIllustrationResource
        self.setupIconSystemName = setupIconSystemName
        self.controlSourceIconSystemName = controlSourceIconSystemName
        self.batteryVisibility = batteryVisibility
        self.mappingLayout = mappingLayout
        self.mappingPageSubtitleKey = mappingPageSubtitleKey
        self.mappingCanvasHeaderNoteKey = mappingCanvasHeaderNoteKey
        self.customizableButtons = customizableButtons
        self.onboardingTestButtons = onboardingTestButtons
        self.defaultButtonBindingOverrides = defaultButtonBindingOverrides
        self.defaultSecondaryBindingOverrides = defaultSecondaryBindingOverrides
        self.defaultApplicationProfiles = defaultApplicationProfiles
        self.commonPhraseExtraRows = commonPhraseExtraRows
        self.pairingGuide = pairingGuide
        self.controlsDetailKey = controlsDetailKey
        self.voicePromptHoldKey = voicePromptHoldKey
        self.voicePromptTapKey = voicePromptTapKey
        self.usageGuide = usageGuide
        self.protocolFamily = protocolFamily
        self.standardHIDIdentity = standardHIDIdentity
        self.requiresPowerKeySuppressionForHIDMonitoring = requiresPowerKeySuppressionForHIDMonitoring
        self.allowsHIDSeizure = allowsHIDSeizure
        self.hasHardwareVoiceKey = hasHardwareVoiceKey
        self.supportsSmartToggleVoiceButton = supportsSmartToggleVoiceButton
        self.supportsBluetoothLogKeyRecovery = supportsBluetoothLogKeyRecovery
        self.allowsHIDIdentityFallbackWithoutNameMatch = allowsHIDIdentityFallbackWithoutNameMatch
        self.showsManualCompatibleHIDPicker = showsManualCompatibleHIDPicker
        self.factoryNameMatcher = factoryNameMatcher
    }
}
