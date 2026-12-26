import Testing
@testable import RemoteMic

struct AudioDeviceCatalogTests {
    @Test
    func processPrivateDefaultAggregateIsNotUserSelectable() {
        #expect(!CoreAudioDeviceCatalog.shouldPresentToUser(
            AudioDeviceInfo(
                id: 1,
                uid: "CADefaultDeviceAggregate-79424-2",
                name: "CADefaultDeviceAggregate-79424-2"
            )
        ))
    }

    @Test
    func physicalAndClickMicDevicesRemainUserSelectable() {
        #expect(CoreAudioDeviceCatalog.shouldPresentToUser(
            AudioDeviceInfo(id: 2, uid: VirtualMicrophonePolicy.deviceUID, name: "ClickMic")
        ))
        #expect(CoreAudioDeviceCatalog.shouldPresentToUser(
            AudioDeviceInfo(id: 3, uid: "BuiltInSpeakerDevice", name: "MacBook Pro 扬声器")
        ))
    }

    @Test
    func compatibleVoiceOutputRequiresClickMicOrBlackHole() {
        let clickMic = AudioDeviceInfo(id: 4, uid: VirtualMicrophonePolicy.deviceUID, name: "ClickMic")
        let blackHole = AudioDeviceInfo(id: 6, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")
        let sameNamePhysical = AudioDeviceInfo(id: 7, uid: "physical", name: "ClickMic")
        let speaker = AudioDeviceInfo(id: 8, uid: "BuiltInSpeakerDevice", name: "MacBook Pro 扬声器")

        #expect(VoiceOutputDevicePolicy.hasCompatibleDevice(in: [clickMic]))
        #expect(VoiceOutputDevicePolicy.hasCompatibleDevice(in: [blackHole]))
        #expect(!VoiceOutputDevicePolicy.hasCompatibleDevice(in: [sameNamePhysical]))
        #expect(!VoiceOutputDevicePolicy.hasCompatibleDevice(in: [speaker]))
        #expect(!VoiceOutputDevicePolicy.hasCompatibleDevice(in: []))
    }
}
