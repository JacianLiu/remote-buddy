import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Mixed remote voice mapping")
@MainActor
struct MixedRemoteVoiceMappingTests {
    @Test(arguments: VoiceKeyMode.allCases, [false, true])
    func googleSelectionPreservesTheXiaomiTriggerPolicy(mode: VoiceKeyMode, tapMode: Bool) throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setAllApplicationIntegrations(enabled: false)
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.setOnboardingVoiceTool(.other)
        settings.voiceKeyMode = mode
        settings.voiceTapModeEnabled = tapMode
        let model = BridgeAppModel(settings: settings)
        var mappings: [HIDUsageMapping] = []
        let mapper = RemoteHIDKeyMapper(serviceProvider: {
            [RemoteHIDMappingService(registryID: 1, readMappings: { mappings },
                setMappings: { mappings = $0; return true })]
        }, recoveryDefaults: defaults, bootID: "test")
        let expectedNeutral = mode != .function || tapMode
        for profile in [xiaomi, google, xiaomi] {
            settings.selectRemoteProfile(profile)
            #expect(model.shouldNeutralizeNativeVoiceKey == expectedNeutral)
            #expect(mapper.apply(neutralizeVoiceKey: model.shouldNeutralizeNativeVoiceKey))
            #expect(mappings.contains(expectedNeutral
                ? RemoteHIDKeyMappingPolicy.neutralRemoteVoiceKey
                : RemoteHIDKeyMappingPolicy.remoteVoiceKey))
        }
        mapper.restore()
    }

    @Test func orderedInputSourceActivationKeepsNativeFnNeutralForEitherSelection() throws {
        let defaults = EphemeralUserDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.setAllApplicationIntegrations(enabled: false)
        let xiaomi = settings.registerBluetoothRemote(identifier: UUID(), model: .rc003)
        let google = settings.registerBluetoothRemote(identifier: UUID(), model: .chromecastVoiceRemote)
        settings.setOnboardingVoiceTool(.weixin)
        settings.voiceKeyMode = .function
        settings.voiceTapModeEnabled = false
        let model = BridgeAppModel(settings: settings)
        for profile in [google, xiaomi] {
            settings.selectRemoteProfile(profile)
            #expect(model.requiresOrderedVoiceFn)
            #expect(model.shouldNeutralizeNativeVoiceKey)
        }
        settings.setOnboardingVoiceTool(.other)
        #expect(!model.shouldNeutralizeNativeVoiceKey)
    }
}
