import Testing
@testable import RemoteMic

@Suite struct VoiceInputReadinessTests {
    private var working: VoiceInputReadiness.Facts {
        .init(isToolRunning: true, isRemoteConnected: true)
    }

    private func resolve(_ change: (inout VoiceInputReadiness.Facts) -> Void) -> VoiceInputReadiness {
        var facts = working
        change(&facts)
        return .resolve(facts)
    }

    @Test func readyOnlyWhenNothingIsWrong() {
        #expect(resolve { _ in } == .ready(usesMacMicrophone: false))
        #expect(!resolve { _ in }.isProblem)
        #expect(resolve { $0.isToolRunning = nil } == .ready(usesMacMicrophone: false))
    }

    @Test func everyProblemIsNamed() {
        #expect(resolve { $0.isToolInstalled = false } == .toolMissing)
        #expect(resolve { $0.needsFunctionKey = true } == .functionKeyNeeded)
        #expect(resolve { $0.needsAccessibility = true } == .accessibilityNeeded)
        #expect(resolve { $0.isRemoteConnected = false } == .remoteDisconnected)
        #expect(resolve { $0.hasRemoteVoiceFailed = true } == .remoteVoiceFailed)
        #expect(resolve { $0.hasVoiceOutput = false } == .voiceOutputMissing)
        #expect(resolve { $0.isInputSourceUnavailable = true } == .inputSourceUnavailable)
        #expect(resolve { $0.isToolRunning = false } == .toolClosed)
        for problem in [
            VoiceInputReadiness.toolMissing, .functionKeyNeeded, .accessibilityNeeded, .remoteDisconnected,
            .remoteVoiceFailed, .macMicrophoneFailed, .voiceOutputMissing, .inputSourceUnavailable, .toolClosed,
        ] {
            #expect(problem.isProblem)
        }
    }

    @Test func thisMacsMicrophoneStandsInForADisconnectedRemote() {
        #expect(resolve { $0.isRemoteConnected = false; $0.macMicrophone = .on } == .ready(usesMacMicrophone: true))
        #expect(resolve { $0.macMicrophone = .on } == .ready(usesMacMicrophone: false))
        #expect(resolve { $0.isRemoteConnected = false; $0.macMicrophone = .failed } == .remoteDisconnected)
        #expect(resolve {
            $0.isRemoteConnected = false
            $0.isUsedWithoutRemote = true
            $0.macMicrophone = .failed
        } == .macMicrophoneFailed)
        #expect(resolve {
            $0.isRemoteConnected = false
            $0.macMicrophone = .on
            $0.hasVoiceOutput = false
        } == .voiceOutputMissing)
    }

    /// Opening the tool does not help while its microphone or permission is missing.
    @Test func theProblemToFixFirstComesFirst() {
        #expect(resolve { $0.isToolRunning = false; $0.isRemoteConnected = false } == .remoteDisconnected)
        #expect(resolve { $0.isToolInstalled = false; $0.isRemoteConnected = false } == .toolMissing)
        #expect(resolve { $0.needsAccessibility = true; $0.needsFunctionKey = true } == .functionKeyNeeded)
    }
}
