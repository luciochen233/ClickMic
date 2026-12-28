#if canImport(RemoteMic)
@testable import RemoteMic
#endif
import AppKit
import Foundation
import Testing
import VoiceTyping

/// The setup guide for someone who uses ClickMic's own voice typing.
@Suite(.serialized)
struct OnboardingVoiceTypingTests {
    // MARK: - Languages

    @Test @MainActor func continueWaitsUntilOneLanguageIsInstalled() async throws {
        for scenario in [ScreenshotSpeechEngine.Scenario.empty, .downloading] {
            let fixture = try languagePage(scenario)
            defer { fixture.close() }
            try await fixture.waitUntil { fixture.model.builtInVoiceTyping.library?.states.isEmpty == false }
            fixture.probe.invoke("continue")
            #expect(fixture.settings.onboardingStep == .voiceTool, "\(scenario)")
        }
    }

    @Test @MainActor func oneInstalledLanguageIsEnoughWhileAnotherIsDownloading() async throws {
        let fixture = try languagePage(.installed)
        defer { fixture.close() }
        let library = try #require(fixture.model.builtInVoiceTyping.library)
        try await fixture.waitUntil { library.isInstalled(.german) }
        library.install(.korean)
        try await fixture.waitUntil {
            fixture.probe.invoke("continue")
            return fixture.settings.onboardingStep != .voiceTool
        }
        #expect(!library.isInstalled(.korean))
        // There is no page for a virtual microphone.
        #expect(fixture.settings.onboardingStep == .voiceTest)
    }

    /// A language that is on this Mac but switched off types nothing.
    @Test @MainActor func aLanguageThatIsSwitchedOffDoesNotCount() async throws {
        let fixture = try languagePage(.installed)
        defer { fixture.close() }
        fixture.settings.voiceTyping.languages = []
        try await fixture.waitUntil { fixture.model.builtInVoiceTyping.library?.isInstalled(.german) == true }
        fixture.settleLayout()
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .voiceTool)
    }

    @Test @MainActor func goingOnWithoutALanguageLeavesOutTheVoiceTest() async throws {
        let fixture = try languagePage(.empty)
        defer { fixture.close() }
        try await fixture.waitUntil { fixture.probe.actions["voice-tool.languages.skip"] != nil }
        try await fixture.waitUntil {
            fixture.settleLayout()
            fixture.probe.invoke("voice-tool.languages.skip")
            return fixture.settings.onboardingStep == .controls
        }
        #expect(fixture.settings.onboardingSkipsVoiceTest)
        fixture.settleLayout()
        fixture.probe.invoke("back")
        #expect(fixture.settings.onboardingStep == .voiceTool)
    }

    @Test @MainActor func aMissingPermissionIsAskedForNextToTheTool() async throws {
        let fixture = try languagePage(.installed, accessibility: false)
        defer { fixture.close() }
        try await fixture.waitUntil {
            fixture.settleLayout()
            return fixture.probe.actions["permission.accessibility"] != nil
        }
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .voiceTool)
        fixture.probe.invoke("voice-tool.other")
        fixture.settleLayout()
        fixture.probe.invoke("continue")
        #expect(fixture.settings.onboardingStep == .audio)
    }

    // MARK: - Choosing a tool

    @Test @MainActor func theRunningAppFollowsTheChoiceInTheGuide() throws {
        let fixture = try languagePage(.empty)
        defer { fixture.close() }
        #expect(fixture.model.usesBuiltInVoiceTyping)
        fixture.probe.invoke("voice-tool.vokie")
        #expect(fixture.settings.voiceInputTool == .vokie)
        #expect(!fixture.model.usesBuiltInVoiceTyping)
        fixture.settleLayout()
        fixture.probe.invoke("voice-tool.built_in")
        #expect(fixture.settings.voiceInputTool == .builtIn)
        #expect(fixture.model.usesBuiltInVoiceTyping)
        #expect(!fixture.settings.voiceFnTapModeEnabled)
    }

    /// The guide of a test changes the tool too, and must not make macOS show a window.
    @Test func onlyTheRunningAppAsksMacOSForPermissions() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/BridgeAppModel.swift"), encoding: .utf8
        )
        for function in ["func requestNextHIDPermissionIfNeeded(", "func applyVoiceToolChosenInGuide("] {
            let start = try #require(source.range(of: function))
            #expect(source[start.upperBound...].prefix(600).contains("guard started, "), "\(function)")
        }
    }

    @Test func closingTheGuideGivesThePreviousToolBack() throws {
        let suiteName = "RemoteMicTests.OnboardingVoiceTyping.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.voiceInputTool = .vokie
        settings.completeOnboarding()
        settings.restartOnboarding()
        settings.setOnboardingVoiceTool(.builtIn)
        #expect(settings.voiceInputTool == .builtIn)
        #expect(settings.cancelOnboardingRerun())
        #expect(settings.voiceInputTool == .vokie)
    }

    @Test func thisMacCannotSuggestWhatItCannotRun() throws {
        let suiteName = "RemoteMicTests.OnboardingVoiceTyping.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(defaults: defaults)
        settings.voiceInputTool = .builtIn
        #expect(settings.suggestedOnboardingVoiceTool(builtInIsAvailable: false) == .other)
    }

    // MARK: - Voice test

    @Test @MainActor func theVoiceTestHasNoChecksForAnotherApp() throws {
        let fixture = try OnboardingOffscreenFixture(
            step: .voiceTest, voiceTool: .builtIn, controlSource: .xiaomiRemote, speechLanguages: .installed
        )
        defer { fixture.close() }
        for id in [
            "voice-test.confirm.voice-key", "voice-test.confirm.microphone", "voice-test.confirm.input-method",
            "voice-test.audio-setup", "voice-test.volume.set-400", "voice-tool.reopen",
        ] {
            #expect(fixture.probe.actions[id] == nil, "\(id)")
        }
    }

    @Test func theSoundIsDeliveredWhenTheSessionEnds() {
        #expect(delivery(samples: 0, ended: false) == .receiving)
        #expect(delivery(samples: 0, ended: true) == .noSamples)
        #expect(delivery(samples: 320, ended: false) == .receiving)
        #expect(delivery(samples: 320, ended: true) == .deliveredToBuiltIn)
        #expect(VoiceAudioDeliveryResult.deliveredToBuiltIn.isDelivered)
        #expect(!VoiceAudioDeliveryResult.deliveredToBuiltIn.isConfirmedFailure)
        #expect(!VoiceAudioDeliveryResult.receiving.isDelivered)
    }

    @Test func onlyArrivedTextPassesTheTest() {
        func result(text: Bool, focus: Bool = true, final: Bool = true) -> FirstUseVoiceAttemptResult {
            FirstUseVoiceAttemptPolicy.terminalResultAfterSession(
                manualInputObserved: false,
                samplesReceived: true,
                transcriptionAppeared: text,
                triggerReady: true,
                focusReadyAtDeadline: focus,
                audioDeliveryResult: .deliveredToBuiltIn,
                voiceTool: .builtIn,
                finalObservation: final
            )
        }
        #expect(result(text: true) == .passed)
        #expect(result(text: false) == .noText)
        #expect(result(text: false, focus: false) == .inputTargetFocusLost)
    }

    @Test func everyFailureHasTextsThatNameNoOtherApp() throws {
        let texts = try englishTexts()
        for failure in [FirstUseFailureReason.voiceNoLanguage, .voiceTypingFailed, .voiceNoText] {
            for part in ["title", "detail", "action"] {
                let key = "onboarding.recovery.\(failure.rawValue).\(part)"
                let text = try #require(texts[key], "\(key)")
                #expect(!text.localizedCaseInsensitiveContains("microphone"), "\(key)")
                #expect(!text.localizedCaseInsensitiveContains("typing app"), "\(key)")
            }
        }
    }

    // MARK: - Problem report

    @Test func theProblemReportDescribesThisTool() {
        func report(_ tool: OnboardingVoiceTool) -> String {
            FirstUseDiagnosticSnapshot(
                appVersion: "1.0",
                appBuild: "1",
                systemMajorVersion: 14,
                architecture: "arm64",
                voiceTool: tool,
                voiceKeyMode: .function,
                context: FirstUseDiagnosticContext(
                    step: .voiceTest, voiceTool: tool, capabilities: OnboardingCapabilities(), hasSelectedAudioUID: false
                ),
                voiceAttempt: FirstUseVoiceAttemptDiagnostic(attemptID: 1, phase: .failed, result: .noText),
                bluetoothStatus: "",
                buttonStatus: "",
                audioStatus: "",
                events: [],
                appLanguage: "en",
                voiceTyping: tool == .builtIn ? VoiceTypingDiagnostic(
                    engine: "tinyasr", mode: "live", installedLanguages: ["de", "en"], chosenLanguages: ["de"]
                ) : nil
            ).redactedText
        }
        let builtIn = report(.builtIn)
        #expect(!builtIn.contains("voice_external_tool_"))
        for line in [
            "voice_tool=built_in", "onboarding_voice_key_policy=not_used", "voice_key_policy_compliant=true",
            "voice_terminal_result=no_text", "voice_typing_engine=tinyasr", "voice_typing_mode=live",
            "voice_typing_languages_installed=de,en", "voice_typing_languages_on=de", "voice_typing_problem=none",
        ] {
            #expect(builtIn.contains(line), "\(line)")
        }
        #expect(builtIn.range(of: "voice_typing_problem")!.lowerBound < builtIn.range(of: "recent_events:")!.lowerBound)
        let other = report(.other)
        #expect(other.contains("voice_external_tool_"))
        #expect(!other.contains("voice_typing_"))
    }

    // MARK: - Helpers

    @MainActor private func languagePage(
        _ scenario: ScreenshotSpeechEngine.Scenario,
        accessibility: Bool = true
    ) throws -> OnboardingOffscreenFixture {
        try OnboardingOffscreenFixture(
            step: .voiceTool,
            voiceTool: .builtIn,
            controlSource: .xiaomiRemote,
            speechLanguages: scenario,
            permissions: .init(bluetooth: .allowedAlways, inputMonitoring: true, accessibility: accessibility)
        )
    }

    private func delivery(samples: Int, ended: Bool) -> VoiceAudioDeliveryResult {
        let output = VirtualAudioOutputDiagnosticSnapshot(
            selectedDeviceKind: .unavailable, actualDeviceKind: .unavailable,
            engineRunning: false, playerPlaying: false, boundToSelectedDevice: false
        )
        return VoiceAudioDeliveryDiagnostic(
            generation: 1, source: UsageEventSource.bluetoothRemote.rawValue, route: .builtIn, sessionEnded: ended,
            receivedBatches: samples == 0 ? 0 : 1, receivedSamples: samples,
            outputAtStart: output, outputAtObservation: output
        ).result
    }
}
