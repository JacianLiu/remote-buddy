import Foundation

enum BuddyMicrophoneDevicePolicy {
    /// User-facing virtual microphone UID (input-only in driver 0.1.3+; duplex in legacy 0.1.2).
    static let deviceUID = "BuddyMic2ch_UID"
    /// Hidden output-only sink UID introduced in driver 0.1.3 so Remote Buddy never opens an input stream.
    static let outputDeviceUID = "BuddyMic2ch_2_UID"
    static let deviceName = "Remote Buddy Mic"
    static let outputDeviceName = "Remote Buddy Mic Output"

    static func isBuddyMicrophoneUID(_ uid: String) -> Bool {
        uid == deviceUID || uid == outputDeviceUID
    }

    static func device(in devices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        // A display name can be shared by unrelated devices; only the driver UID proves identity.
        // Prefer the hidden output-only sink (driver 0.1.3+) and fall back to the legacy duplex UID (0.1.2).
        devices.first { $0.uid == outputDeviceUID } ?? devices.first { $0.uid == deviceUID }
    }

    static func resolveOutputDevice(for requestedUID: String, in devices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        if isBuddyMicrophoneUID(requestedUID) {
            return device(in: devices)
        }
        return devices.first { $0.uid == requestedUID }
    }

    static func displayName(for device: AudioDeviceInfo) -> String {
        device.uid == outputDeviceUID ? deviceName : device.name
    }

    static func status(in devices: [AudioDeviceInfo]) -> LocalizedMessage {
        if let device = device(in: devices) {
            return LocalizedMessage("audio.compatibility.device_detected", arguments: [displayName(for: device)])
        }
        return LocalizedMessage("audio.compatibility.device_not_detected", arguments: [deviceName])
    }
}
