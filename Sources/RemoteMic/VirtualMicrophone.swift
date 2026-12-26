import Foundation

/// The virtual microphone built from this repository (`scripts/build-virtual-mic-driver.sh`).
enum VirtualMicrophonePolicy {
    static let deviceUID = "ClickMic2ch_UID"
    static let deviceName = "ClickMic"

    static func device(in devices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        // Only the UID identifies the driver; a physical device may share its name.
        devices.first { $0.uid == deviceUID }
    }
}
