import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import RemoteBuddy

@Suite("Virtual microphone identity")
struct AudioDeviceIdentityTests {
    @Test(arguments: ["Remote Buddy", "Remote Buddy Mic", "Foreign USB Mic", "Unrelated Audio Device", "BlackHole 2ch"])
    func matchingNameDoesNotProveDriverIsInstalled(name: String) {
        let foreign = AudioDeviceInfo(id: 1, uid: "unrelated-output", name: name)
        #expect(BuddyMicrophoneDevicePolicy.device(in: [foreign]) == nil)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(foreign) == .other)
        #expect(!CoreAudioDeviceCatalog.ensureVirtualAudioDeviceAudible(foreign).applicable)
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDevice(uid: foreign.uid, name: foreign.name))
    }

    @Test func stableUIDRecognizesRenamedDrivers() {
        let owned = AudioDeviceInfo(id: 1, uid: BuddyMicrophoneDevicePolicy.deviceUID, name: "Renamed microphone")
        #expect(BuddyMicrophoneDevicePolicy.device(in: [owned])?.id == owned.id)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(owned) == .buddyMic)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(
            AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "Renamed BlackHole")) == .blackHole2ch)
        #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(uid: owned.uid, name: owned.name))
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDevice(uid: "BlackHole2ch_UID", name: "Renamed BlackHole"))
    }

    @Test func classifiesDeviceUIDsAcrossAllDiagnosticKinds() {
        #expect(VirtualAudioDeviceDiagnosticKind.classify(nil) == .unavailable)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(deviceUID: "") == .unavailable)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(deviceUID: BuddyMicrophoneDevicePolicy.deviceUID) == .buddyMic)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(deviceUID: BuddyMicrophoneDevicePolicy.outputDeviceUID) == .buddyMic)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(deviceUID: "BlackHole2ch_UID") == .blackHole2ch)
        #expect(VirtualAudioDeviceDiagnosticKind.classify(deviceUID: "unrelated-output") == .other)
    }

    @Test func splitOutputSinkIsPreferredAndLegacyDuplexRemainsFallback() {
        let legacy = AudioDeviceInfo(id: 10, uid: BuddyMicrophoneDevicePolicy.deviceUID, name: BuddyMicrophoneDevicePolicy.deviceName)
        let splitOutput = AudioDeviceInfo(id: 20, uid: BuddyMicrophoneDevicePolicy.outputDeviceUID, name: BuddyMicrophoneDevicePolicy.outputDeviceName)

        // Driver 0.1.3+: output device list contains only the hidden output sink.
        #expect(BuddyMicrophoneDevicePolicy.device(in: [splitOutput]) == splitOutput)
        #expect(BuddyMicrophoneDevicePolicy.resolveOutputDevice(for: BuddyMicrophoneDevicePolicy.deviceUID, in: [splitOutput]) == splitOutput)
        #expect(BuddyMicrophoneDevicePolicy.displayName(for: splitOutput) == BuddyMicrophoneDevicePolicy.deviceName)
        #expect(BuddyMicrophoneDevicePolicy.status(in: [splitOutput]) == LocalizedMessage("audio.compatibility.device_detected", arguments: [BuddyMicrophoneDevicePolicy.deviceName]))
        #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(uid: splitOutput.uid, name: splitOutput.name))
        #expect(OnboardingAudioSelectionPolicy.isSupportedDeviceSelected(
            selectedUID: BuddyMicrophoneDevicePolicy.deviceUID,
            availableSupportedUIDs: [splitOutput.uid]
        ))

        // If both UIDs appear during a transition, prefer the output-only sink.
        #expect(BuddyMicrophoneDevicePolicy.device(in: [legacy, splitOutput]) == splitOutput)
        #expect(BuddyMicrophoneDevicePolicy.resolveOutputDevice(for: BuddyMicrophoneDevicePolicy.deviceUID, in: [legacy, splitOutput]) == splitOutput)

        // Legacy driver 0.1.2 fallback.
        #expect(BuddyMicrophoneDevicePolicy.device(in: [legacy]) == legacy)
        #expect(BuddyMicrophoneDevicePolicy.resolveOutputDevice(for: BuddyMicrophoneDevicePolicy.deviceUID, in: [legacy]) == legacy)
        #expect(BuddyMicrophoneDevicePolicy.displayName(for: legacy) == BuddyMicrophoneDevicePolicy.deviceName)
    }
}

@Suite("Device audio format lifetime")
struct AudioFormatLifetimeTests {
    @Test func streamResetAndPeripheralResetPreserveHighNibbleFirstADPCMDecoding() {
        let decoder = ATVVAudioDecoder()
        #expect(decoder.beginStream())
        decoder.reset()
        #expect(decoder.beginStream())
        decoder.synchronize(predictor: 0, stepIndex: 0)
        let bytes = Data([0x12, 0x34, 0x56])
        let reference = ATVVAudioDecoder()
        reference.synchronize(predictor: 0, stepIndex: 0)
        #expect(decoder.append(bytes, frameSize: 3, gainDB: 0) == reference.append(bytes, frameSize: 3, gainDB: 0))
        decoder.resetPeripheral()
        #expect(decoder.beginStream())
        let high = ATVVAudioDecoder()
        #expect(decoder.append(bytes, frameSize: 3, gainDB: 0) == high.append(bytes, frameSize: 3, gainDB: 0))
    }
}

@Suite("Foreign audio device safety")
struct ForeignAudioDeviceSafetyTests {
    @Test func foreignBlackHoleDevicesDoNotReceiveAudibilityRepairs() {
        let device = AudioDeviceInfo(id: 0, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")
        #expect(!CoreAudioDeviceCatalog.ensureVirtualAudioDeviceAudible(device).applicable)
    }
}

@Suite("CoreAudio property writer and audibility repair")
@MainActor
struct CoreAudioAudibilityRepairTests {
    @Test func deviceWriterRejectsGlobalRoutesBeforeCallingCoreAudio() {
        var calls = 0
        let writer: CoreAudioDevicePropertyWriter.Writer = { _, _, _, _, _, _ in calls += 1; return noErr }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        #expect(!CoreAudioDevicePropertyWriter.write(UInt32(0), to: AudioObjectID(kAudioObjectSystemObject),
            address: &address, writer: writer))
        #expect(!CoreAudioDevicePropertyWriter.write(UInt32(0), to: AudioObjectID(kAudioObjectUnknown),
            address: &address, writer: writer))
        address.mSelector = kAudioHardwarePropertyDefaultOutputDevice
        #expect(!CoreAudioDevicePropertyWriter.write(UInt32(0), to: 42, address: &address, writer: writer))
        #expect(calls == 0)
        address.mSelector = kAudioDevicePropertyMute
        #expect(CoreAudioDevicePropertyWriter.write(UInt32(0), to: 42, address: &address, writer: writer))
        #expect(calls == 1)
        #expect(!CoreAudioDevicePropertyWriter.write(UInt32(0), to: 42, address: &address,
            writer: { _, _, _, _, _, _ in kAudioHardwareIllegalOperationError }))
    }

    @Test func volumeAndMuteRepairReadinessRequiresObservedRecovery() {
        let muted = VirtualAudioDeviceAudibilitySnapshot(output: .init(mute: true, volume: 0.1))
        #expect(muted.requiresAudibilityRepair)
        var result = VirtualAudioDeviceAudibilityRepairResult(applicable: true, before: muted, after: muted)
        #expect(!result.isReady)
        result.after = .init()
        #expect(!result.isReady)
        result.after = .init(output: .init(mute: false, volume: 1))
        #expect(result.isReady)
        result.writeFailed = true
        #expect(!result.isReady)
        #expect(!VirtualAudioDeviceLevelPolicy.requiresVolumeRestore(volume: 0.2))
        #expect(VirtualAudioDeviceLevelPolicy.requiresVolumeRestore(volume: 0.199))
        for value in [Float.nan, .infinity, -.infinity] {
            #expect(!VirtualAudioDeviceLevelPolicy.requiresVolumeRestore(volume: value))
        }
    }

    @Test func audibilityRepairRestoresBothScopesAndReadsBackActualState() {
        var state = VirtualAudioDeviceAudibilitySnapshot(
            output: .init(mute: true, volume: 0), input: .init(mute: true, volume: 0.1))
        var writes: [AudioObjectPropertyScope] = []
        let result = VirtualAudioAudibilityRepair.run(read: { state }, writeMute: { scope, value in
            #expect(value == 0)
            writes.append(scope)
            if scope == kAudioDevicePropertyScopeOutput { state.output.mute = false }
            else { state.input.mute = false }
            return true
        }, writeVolume: { scope, value in
            #expect(value == 1)
            writes.append(scope)
            if scope == kAudioDevicePropertyScopeOutput { state.output.volume = value }
            else { state.input.volume = value }
            return true
        })
        #expect(result.isReady)
        #expect(result.unmuteAttempted && result.volumeRestoreAttempted)
        #expect(!result.writeFailed)
        #expect(writes == [kAudioDevicePropertyScopeOutput, kAudioDevicePropertyScopeOutput,
                           kAudioDevicePropertyScopeInput, kAudioDevicePropertyScopeInput])
    }

    @Test func failedAudibilityWriteCannotClaimReadinessAndUnknownLevelsAreNotWritten() {
        let muted = VirtualAudioDeviceAudibilitySnapshot(output: .init(mute: true, volume: 0))
        let failed = VirtualAudioAudibilityRepair.run(read: { muted },
            writeMute: { _, _ in false }, writeVolume: { _, _ in false })
        #expect(failed.writeFailed)
        #expect(!failed.isReady)
        var writes = 0
        let unknown = VirtualAudioAudibilityRepair.run(read: { .init() },
            writeMute: { _, _ in writes += 1; return true },
            writeVolume: { _, _ in writes += 1; return true })
        #expect(!unknown.unmuteAttempted && !unknown.volumeRestoreAttempted)
        #expect(writes == 0)
    }
}

@Suite("CoreAudio HAL buffer bounds")
@MainActor
struct CoreAudioHALBufferBoundsTests {
    @Test func malformedHALBufferCountsCannotReadOutsideReturnedData() {
        let list = UnsafeMutablePointer<AudioBufferList>.allocate(capacity: 1)
        list.initialize(to: AudioBufferList(mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 0, mData: nil)))
        defer { list.deinitialize(count: 1); list.deallocate() }
        let size = MemoryLayout<AudioBufferList>.size
        #expect(CoreAudioDeviceCatalog.channelCount(in: list, byteCount: size, allocatedByteCount: size) == 2)
        #expect(CoreAudioDeviceCatalog.channelCount(in: list, byteCount: 4, allocatedByteCount: size) == 0)
        #expect(CoreAudioDeviceCatalog.channelCount(in: list, byteCount: size + 1, allocatedByteCount: size) == 0)
        list.pointee.mNumberBuffers = 2
        #expect(CoreAudioDeviceCatalog.channelCount(in: list, byteCount: size, allocatedByteCount: size) == 0)
    }
}
