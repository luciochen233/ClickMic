import Testing
@testable import RemoteMic

struct VirtualMicrophoneTests {
    // The UID still identifies the driver when its display name changes.
    @Test func recognizesTheDriverByUIDAfterARename() {
        let device = AudioDeviceInfo(
            id: 1,
            uid: VirtualMicrophonePolicy.deviceUID,
            name: "renamed by user"
        )

        #expect(VirtualMicrophonePolicy.device(in: [device])?.id == device.id)
    }

    @Test func brandNameRequiresStableUID() {
        let unrelated = AudioDeviceInfo(id: 4, uid: "physical", name: "ClickMic")
        let brand = AudioDeviceInfo(id: 5, uid: VirtualMicrophonePolicy.deviceUID, name: "ClickMic")
        #expect(VirtualMicrophonePolicy.device(in: [unrelated]) == nil)
        #expect(VirtualMicrophonePolicy.device(in: [unrelated, brand]) == brand)
        #expect(OnboardingAudioSelectionPolicy.isSupportedDevice(uid: brand.uid, name: brand.name))
        #expect(!OnboardingAudioSelectionPolicy.isSupportedDevice(uid: unrelated.uid, name: unrelated.name))
        #expect(VirtualAudioDeviceDiagnosticKind.classify(brand) == .clickMicVirtual)
        let recovered = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: brand.uid, rememberedUID: "", availableDevices: [brand],
            hasHistoricalConfiguration: true
        )
        #expect(recovered.uid == brand.uid)
        #expect(recovered.source == .currentSelection)
    }

    @Test func reportsWhenTheDriverIsMissing() {
        let physicalDevice = AudioDeviceInfo(id: 3, uid: "BuiltIn", name: "MacBook 麦克风")

        #expect(VirtualMicrophonePolicy.device(in: [physicalDevice]) == nil)
    }
}
