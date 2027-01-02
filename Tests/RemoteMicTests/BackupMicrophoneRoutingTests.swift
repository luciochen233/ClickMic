import Foundation
import Testing
@testable import RemoteMic

@Suite("Backup microphone routing")
struct BackupMicrophoneRoutingTests {
    private typealias Decision = BackupMicrophoneRouting.Decision
    private let silent = Decision(capture: false, feed: false)
    private let heard = Decision(capture: true, feed: true)

    // MARK: Which microphone an app hears

    @Test func withoutAVirtualMicrophoneNothingCaptures() {
        var routing = BackupMicrophoneRouting()
        #expect(routing.update(isOn: false, consumerActive: true, remoteBusy: false, now: 0) == silent)
        _ = routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 1)
        #expect(routing.update(isOn: false, consumerActive: true, remoteBusy: false, now: 2) == silent)
        #expect(routing == BackupMicrophoneRouting())
    }

    @Test func staysOffUntilAnAppListens() {
        var routing = BackupMicrophoneRouting()
        #expect(routing.update(isOn: true, consumerActive: false, remoteBusy: false, now: 0) == silent)
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 1) == heard)
        #expect(routing.owner == .backup)
    }

    @Test func voiceTypingStartedByTheRemoteNeverStartsTheBackupMicrophone() {
        var routing = BackupMicrophoneRouting()
        // The remote's voice button is pressed first, then the app starts listening.
        #expect(!routing.update(isOn: true, consumerActive: false, remoteBusy: true, now: 0).capture)
        #expect(!routing.update(isOn: true, consumerActive: true, remoteBusy: true, now: 0.2).capture)
        #expect(routing.owner == .remote)
        // The button is released while the app is still listening for a moment.
        #expect(!routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 3).capture)
        #expect(!routing.update(isOn: true, consumerActive: false, remoteBusy: false, now: 3.2).capture)
        #expect(!routing.update(isOn: true, consumerActive: false, remoteBusy: false, now: 4).capture)
        #expect(routing.owner == .none)
    }

    @Test func anAppThatKeepsListeningAfterTheRemoteGetsTheBackupMicrophone() {
        var routing = BackupMicrophoneRouting()
        // A call starts while the voice button is held, and goes on after it.
        _ = routing.update(isOn: true, consumerActive: true, remoteBusy: true, now: 0)
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 5) == silent)
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 5.9) == silent)
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 6) == heard)
    }

    @Test func aSecondPressStartsTheWaitAgain() {
        var routing = BackupMicrophoneRouting()
        _ = routing.update(isOn: true, consumerActive: true, remoteBusy: true, now: 0)
        _ = routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 5)
        _ = routing.update(isOn: true, consumerActive: true, remoteBusy: true, now: 5.5)
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 6.5) == silent)
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 7.5) == heard)
    }

    @Test func remoteInterruptsTheBackupMicrophoneAndHandsItBack() {
        var routing = BackupMicrophoneRouting()
        _ = routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 0)
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: true, now: 1)
            == Decision(capture: true, feed: false))
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 2) == heard)
    }

    @Test func briefListenerGapKeepsTheSameSession() {
        var routing = BackupMicrophoneRouting()
        _ = routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 0)
        #expect(routing.update(isOn: true, consumerActive: false, remoteBusy: false, now: 1).capture)
        #expect(routing.update(isOn: true, consumerActive: false, remoteBusy: false, now: 1.3).capture)
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 1.4).capture)
        #expect(routing.update(isOn: true, consumerActive: false, remoteBusy: false, now: 2).capture)
        #expect(!routing.update(isOn: true, consumerActive: false, remoteBusy: false, now: 2.6).capture)
    }

    @Test func nextSessionAfterARemoteSessionCanUseTheBackupMicrophone() {
        var routing = BackupMicrophoneRouting()
        _ = routing.update(isOn: true, consumerActive: true, remoteBusy: true, now: 0)
        _ = routing.update(isOn: true, consumerActive: false, remoteBusy: false, now: 1)
        _ = routing.update(isOn: true, consumerActive: false, remoteBusy: false, now: 2)
        #expect(routing.update(isOn: true, consumerActive: true, remoteBusy: false, now: 3) == heard)
    }

    @Test func onlySleepAndAnotherPersonSilenceIt() {
        func silences(_ events: SystemAudioLifecycleEvent...) -> Bool {
            var state = SystemAudioSuspensionState()
            events.forEach { state.apply($0) }
            return state.silencesBackupMicrophone
        }
        #expect(!silences())
        // A call goes on while the screen is dark.
        #expect(!silences(.screenDidSleep))
        #expect(silences(.screenDidSleep, .systemWillSleep))
        #expect(silences(.sessionDidResignActive))
        #expect(!silences(.systemWillSleep, .systemDidWake))
    }

    // MARK: When it is there

    private func withModel(
        _ tool: VoiceInputTool, output: AudioDeviceInfo?, selected: String? = nil, seesRecordingApps: Bool = true,
        _ check: (BridgeAppModel) -> Void
    ) throws {
        let name = "BackupMicrophoneRoutingTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.voiceInputTool = tool
        settings.selectedAudioDeviceUID = selected ?? output?.uid ?? ""
        let model = BridgeAppModel(settings: settings, initialAudioDevices: output.map { [$0] } ?? [])
        model.seesRecordingApps = seesRecordingApps
        check(model)
    }

    private let clickMic = AudioDeviceInfo(
        id: 1, uid: VirtualMicrophonePolicy.deviceUID, name: VirtualMicrophonePolicy.deviceName)

    @Test(arguments: [VoiceInputTool.builtIn, .other])
    func appsHearTheBackupMicrophoneWithEveryVoiceTypingTool(_ tool: VoiceInputTool) throws {
        try withModel(tool, output: clickMic) { #expect($0.backupMicrophoneFeedsApps) }
        let blackHole = AudioDeviceInfo(id: 2, uid: "BlackHole2ch_UID", name: "BlackHole 2ch")
        try withModel(tool, output: blackHole) { #expect($0.backupMicrophoneFeedsApps) }
    }

    @Test func appsNeedAVirtualMicrophoneForIt() throws {
        let speakers = AudioDeviceInfo(id: 3, uid: "speakers", name: "Speakers")
        try withModel(.builtIn, output: speakers) { #expect(!$0.backupMicrophoneFeedsApps) }
        try withModel(.builtIn, output: nil) { #expect(!$0.backupMicrophoneFeedsApps) }
        // It was chosen once, but is no longer installed.
        try withModel(.other, output: nil, selected: clickMic.uid) { #expect(!$0.backupMicrophoneFeedsApps) }
    }

    @Test func onlyOwnVoiceTypingAndOldSystemsNeedAVoiceKey() throws {
        try withModel(.builtIn, output: clickMic) { #expect($0.macMicrophoneNeedsVoiceKey) }
        try withModel(.other, output: clickMic) { #expect(!$0.macMicrophoneNeedsVoiceKey) }
        try withModel(.other, output: clickMic, seesRecordingApps: false) {
            #expect($0.macMicrophoneNeedsVoiceKey)
            #expect(!$0.backupMicrophoneFeedsApps)
        }
    }

    @Test func theVirtualMicrophoneCanBeChosenWithOwnVoiceTyping() throws {
        try withModel(.builtIn, output: clickMic) { #expect($0.offersVirtualMicrophone) }
        // It is an extra there, so nobody is told to install it.
        try withModel(.builtIn, output: nil) { #expect(!$0.offersVirtualMicrophone) }
        try withModel(.other, output: nil) { #expect($0.offersVirtualMicrophone) }
    }

    /// An app that records keeps the virtual microphone playing. Whoever waits for its end waits forever.
    @Test func ownVoiceTypingEndsWithoutTheVirtualMicrophone() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"),
            encoding: .utf8
        )
        let helper = try #require(source.range(of: "private func endVoiceAfterDraining("))
        let body = source[helper.lowerBound...].prefix(600)
        #expect(body.contains("if builtInVoiceSessionActive {\n            completion(.normal)\n            return"))
        #expect(body.contains("maximumDelay: nil"))
        #expect(source.components(separatedBy: "maximumDelay: nil").count == 2)
        for end in ["source: \"bluetooth_voice_stop\"", "source: Self.microphoneSourceName,\n            operationID: generation"] {
            #expect(source.contains("endVoiceAfterDraining(\n            \(end)"))
        }
    }

    @Test func nobodyUsesADeviceThatDoesNotExist() {
        #expect(CoreAudioDeviceCatalog.inputConsumerBundleIDs(ofDeviceUID: "") == [])
    }

    @Test func everyStatusHasItsOwnText() throws {
        let statuses: [BackupMicrophoneStatus] = [.off, .waiting, .starting, .live, .remote, .failed(.permission)]
        for (language, texts) in try allTexts() {
            #expect(Set(statuses.compactMap { texts[$0.statusKey] }).count == statuses.count, "\(language)")
        }
    }
}
