import Foundation

struct VoiceTriggerConfiguration: Codable, Equatable {
    let voiceKeyMode: VoiceKeyMode
    let voiceTapModeEnabled: Bool

    private enum CodingKeys: String, CodingKey {
        case voiceKeyMode
        case voiceTapModeEnabled
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case voiceFnTapModeEnabled
    }

    init(voiceKeyMode: VoiceKeyMode, voiceTapModeEnabled: Bool) {
        self.voiceKeyMode = voiceKeyMode
        self.voiceTapModeEnabled = voiceTapModeEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacyContainer = try decoder.container(keyedBy: LegacyCodingKeys.self)
        self.voiceKeyMode = try container.decode(VoiceKeyMode.self, forKey: .voiceKeyMode)
        self.voiceTapModeEnabled = try container.decodeIfPresent(Bool.self, forKey: .voiceTapModeEnabled)
            ?? legacyContainer.decode(Bool.self, forKey: .voiceFnTapModeEnabled)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(voiceKeyMode, forKey: .voiceKeyMode)
        try container.encode(voiceTapModeEnabled, forKey: .voiceTapModeEnabled)
    }
}
