import Foundation
import SwiftUI

enum T1RemoteDescriptor {
    // Only buttons outside the shared Report 1 Enter/arrow channel are customizable so
    // the rear QWERTY keyboard's Enter and arrow keys always pass straight through.
    static let mappingLayout = RemoteMappingLayoutSpec(
        illustrationResource: "T1RemoteIllustration",
        canvasHeight: 650,
        // Match the 480 × 1443 T1 front illustration without stretching buttons or their anchors.
        remoteSize: CGSize(width: 160, height: 160.0 * 1443 / 480),
        voiceSide: .right,
        voiceAnchor: UnitPoint(x: 0.689, y: 0.373),
        voiceTargetY: 0.57,
        placements: [
            .init(button: .back, side: .left, anchor: .init(x: 0.284, y: 0.374), targetY: 0.36),
            .init(button: .mute, side: .left, anchor: .init(x: 0.291, y: 0.494), targetY: 0.56),
            .init(button: .power, side: .right, anchor: .init(x: 0.763, y: 0.070), targetY: 0.08),
            .init(button: .volumeUp, side: .right, anchor: .init(x: 0.985, y: 0.192), targetY: 0.22),
            .init(button: .volumeDown, side: .right, anchor: .init(x: 0.985, y: 0.256), targetY: 0.37),
            .init(button: .home, side: .right, anchor: .init(x: 0.690, y: 0.495), targetY: 0.76),
            .init(button: .menu, side: .right, anchor: .init(x: 0.690, y: 0.604), targetY: 0.91),
        ]
    )

    static let commonPhraseExtraRows: [[RemoteButton?]] = [
        [.mute, .home],
        [nil, .menu],
    ]

    static func usageGuide(voiceAutoStopDuration: VoiceAutoStopDuration) -> ConnectionDeviceUsageGuide {
        let minuteText = String(voiceAutoStopDuration.minutes)
        return ConnectionDeviceUsageGuide(
            badgeKey: "connection.device_guide.badge.t1_toggle",
            badgeSymbol: "waveform",
            badgeTint: .indigo,
            items: [
                ConnectionDeviceUsageItem(
                    symbol: "waveform",
                    tint: .indigo,
                    titleKey: "connection.device_guide.t1.voice.title",
                    titleArguments: [minuteText],
                    detailKey: "connection.device_guide.t1.voice.detail",
                    detailArguments: [minuteText]
                ),
                ConnectionDeviceUsageItem(
                    symbol: "sparkles",
                    tint: .blue,
                    titleKey: "connection.device_guide.t1.hold_compat.title",
                    detailKey: "connection.device_guide.t1.hold_compat.detail"
                ),
            ]
        )
    }

    static let descriptor = RemoteDescriptor(
        model: .t1Remote,
        setupDevice: .t1Remote,
        controlSource: .t1Remote,
        localizationKey: "remote.device.model.t1_remote",
        stableHardwareModelID: "t1-remote",
        cardFamilyOrder: 1,
        photoResource: "T1RemoteIllustration",
        setupIllustrationResource: "T1RemoteSetupIllustration",
        setupIconSystemName: "antenna.radiowaves.left.and.right",
        controlSourceIconSystemName: "keyboard",
        batteryVisibility: .always,
        mappingLayout: mappingLayout,
        mappingPageSubtitleKey: "button_mapping.t1.subtitle",
        mappingCanvasHeaderNoteKey: "t1.remote.keyboard_airmouse_note",
        customizableButtons: [.power, .back, .home, .menu, .volumeUp, .volumeDown, .mute],
        onboardingTestButtons: [
            .power, .up, .left, .ok, .right, .down,
            .back, .home, .menu, .mute, .volumeUp, .volumeDown,
        ],
        commonPhraseExtraRows: commonPhraseExtraRows,
        pairingGuide: RemotePairingGuideSpec(
            titleKey: "onboarding.remote.t1_pairing.title",
            firstStepKey: "onboarding.remote.t1_pairing.first",
            secondStepKey: "onboarding.remote.t1_pairing.second",
            thirdStepKey: "onboarding.remote.t1_pairing.third"
        ),
        controlsDetailKey: "onboarding.controls.t1.detail",
        voicePromptHoldKey: "onboarding.voice_prompt.t1.hold",
        voicePromptTapKey: "onboarding.voice_prompt.t1.tap",
        usageGuide: { _, duration in usageGuide(voiceAutoStopDuration: duration) },
        protocolFamily: .t1Remote,
        standardHIDIdentity: .t1Remote,
        requiresPowerKeySuppressionForHIDMonitoring: true,
        allowsHIDSeizure: false,
        hasHardwareVoiceKey: false,
        showsManualCompatibleHIDPicker: true,
        factoryNameMatcher: { T1RemoteProtocol.isCandidateName($0) }
    )
}
