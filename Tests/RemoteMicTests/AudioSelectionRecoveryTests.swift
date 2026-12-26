import Foundation
import Testing
@testable import RemoteMic

@Suite("Audio selection recovery")
struct AudioSelectionRecoveryTests {
    private let clickMic = AudioDeviceInfo(id: 1, uid: VirtualMicrophonePolicy.deviceUID, name: "ClickMic")
    private let blackHole = AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")

    @Test func currentSelectionAlwaysWins() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "custom-device",
            rememberedUID: clickMic.uid,
            availableDevices: [clickMic],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == "custom-device")
        #expect(decision.source == .currentSelection)
        #expect(decision.kind == .unavailable)
    }

    @Test func rememberedVirtualMicSelectionIsRestoredWhenAvailable() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: clickMic.uid,
            availableDevices: [clickMic],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == clickMic.uid)
        #expect(decision.source == .rememberedSelection)
        #expect(decision.kind == .clickMicVirtual)
    }

    @Test func uniqueSupportedDeviceIsRestoredAfterHistoricalConfiguration() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: "",
            availableDevices: [clickMic],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == clickMic.uid)
        #expect(decision.source == .uniqueHistoricalCandidate)
        #expect(decision.supportedCandidateCount == 1)
    }

    @Test func multipleSupportedDevicesAreNeverGuessed() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: "",
            availableDevices: [clickMic, blackHole],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == nil)
        #expect(decision.source == .none)
        #expect(decision.reason == .multipleSupportedCandidates)
    }

    @Test func noHistoricalConfigurationDoesNotAutoSelect() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: "",
            availableDevices: [clickMic],
            hasHistoricalConfiguration: false
        )

        #expect(decision.uid == nil)
        #expect(decision.reason == .noHistory)
    }

    @Test func unavailableRememberedDeviceDoesNotSwitchToAnotherCandidate() {
        let decision = VirtualAudioSelectionRecoveryPolicy.resolve(
            selectedUID: "",
            rememberedUID: "missing-device",
            availableDevices: [clickMic],
            hasHistoricalConfiguration: true
        )

        #expect(decision.uid == nil)
        #expect(decision.reason == .rememberedDeviceUnavailable)
    }

    @Test func rememberedAudioSelectionSurvivesRestartAndEmptyCurrentSelection() throws {
        let suiteName = "RemoteMicTests.AudioSelectionRecovery.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let firstLaunch = AppSettings(defaults: defaults)
        firstLaunch.selectedAudioDeviceUID = clickMic.uid
        #expect(firstLaunch.lastKnownAudioDeviceUID == clickMic.uid)

        let restarted = AppSettings(defaults: defaults)
        #expect(restarted.selectedAudioDeviceUID == clickMic.uid)
        #expect(restarted.lastKnownAudioDeviceUID == clickMic.uid)

        restarted.selectedAudioDeviceUID = ""
        #expect(restarted.lastKnownAudioDeviceUID == clickMic.uid)

        let afterImport = AppSettings(defaults: defaults)
        #expect(afterImport.selectedAudioDeviceUID.isEmpty)
        #expect(afterImport.lastKnownAudioDeviceUID == clickMic.uid)
    }

    @Test func startupPathInvokesRecoveryAndLogsFailureBoundary() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )

        #expect(source.contains("VirtualAudioSelectionRecoveryPolicy.resolve("))
        #expect(source.contains("AUDIO SELECTION RECOVERY phase=\\(phase)"))
        #expect(source.contains("AUDIO SELECTION RECOVERY phase=completed result=restored"))
        #expect(source.contains("AUDIO SELECTION RECOVERY phase=failed result=not_restored"))
    }
}
