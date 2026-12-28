import Foundation
import Testing
@testable import RemoteMic

struct ConnectionSummaryTests {
    private func connected(
        _ display: RemoteDeviceCardStatusDisplay = .settled(.connected),
        isRecognized: Bool = true,
        isStreaming: Bool = false,
        voiceButton: String = "voice_button.status.fn_enabled",
        warning: VoiceKeyCompatibilityWarning? = nil,
        hasPermissions: Bool = true,
        outputHasProblem: Bool = false,
        canRecoverVoice: Bool = false
    ) -> ConnectionSummary {
        .connected(
            display, isRecognized: isRecognized, isStreaming: isStreaming,
            voiceButton: LocalizedMessage(voiceButton), voiceKeyWarning: warning,
            hasPermissions: hasPermissions, outputHasProblem: outputHasProblem, canRecoverVoice: canRecoverVoice
        )
    }

    private func disconnected(
        withoutRemote: Bool = false,
        block: String? = nil,
        status: String = "connection.status.searching",
        recovery: RemoteDeviceCardStatus? = .disconnected,
        isSearching: Bool = false
    ) -> ConnectionSummary {
        .disconnected(
            isUsedWithoutRemote: withoutRemote, bluetoothBlock: block.map { LocalizedMessage($0) },
            connectionStatus: LocalizedMessage(status), recovery: recovery, isSearching: isSearching
        )
    }

    @Test func onlyAFullyCheckedRemoteReadsAsReady() {
        #expect(connected().title.key == "connection.summary.ready")
        #expect(connected().tone == .good)
        #expect(connected().fix == nil)

        let notReady = [
            connected(.verifyingConnection),
            connected(.settled(.checking)),
            connected(.settled(.confirming)),
            connected(voiceButton: "voice_button.status.waiting"),
            connected(voiceButton: "voice_button.status.preparing"),
            connected(isRecognized: false),
            connected(warning: .karabiner),
            connected(voiceButton: "connection.voice_key_mode.command_permission"),
        ]
        for summary in notReady {
            #expect(summary.tone != .good)
            #expect(summary.title.key != "connection.summary.ready")
        }
    }

    /// The buttons work without a language, speaking does not.
    @Test func aMissingLanguageLeadsToThePageThatAddsIt() {
        let summary = ConnectionSummary.connected(
            .settled(.connected), isRecognized: true, isStreaming: false,
            voiceButton: LocalizedMessage("voice_button.status.built_in_enabled"), voiceKeyWarning: nil,
            hasPermissions: true, outputHasProblem: false, canRecoverVoice: false, needsLanguage: true
        )
        #expect(summary.title.key == "connection.summary.ready")
        #expect(summary.detail?.key == "connection.summary.language_needed")
        #expect(summary.fix == .openVoiceTyping)
        #expect(connected(voiceButton: "voice_button.status.built_in_enabled").detail?.key == "connection.status.voice_ready")
    }

    @Test func anUnrecognizedRemoteIsNeverPresentedAsWorking() {
        for status in [RemoteDeviceCardStatus.connected, .checking, .confirming] {
            let summary = connected(.settled(status), isRecognized: false)
            #expect(summary.tone == .problem)
            #expect(summary.title.key == "connection.summary.unrecognized")
        }
    }

    @Test func everyFailureNamesTheProblemAndItsFix() {
        #expect(connected(.settled(.buttonsFailed)).fix == .recheck)
        #expect(connected(.settled(.buttonsFailed), hasPermissions: false).fix == .showPermissions)
        #expect(connected(.settled(.deviceFailed), hasPermissions: false).fix == .showPermissions)
        #expect(connected(.settled(.voiceFailed)).fix == .recheck)
        #expect(connected(.settled(.voiceFailed), outputHasProblem: true, canRecoverVoice: true).fix == .recoverVoice)
        // The output device is chosen right below, so this hint needs no button.
        let output = connected(.settled(.voiceFailed), outputHasProblem: true)
        #expect(output.detail?.key == "connection.summary.output")
        #expect(output.fix == nil)
        #expect(connected(warning: .otherInputTool).detail?.key == VoiceKeyCompatibilityWarning.otherInputTool.messageKey)
        #expect(connected(warning: .otherInputTool).fix == .recheckVoiceKey)
        for status in [RemoteDeviceCardStatus.buttonsFailed, .voiceFailed, .deviceFailed] {
            #expect(connected(.settled(status)).tone == .problem)
        }
    }

    @Test func voiceInProgressComesFirst() {
        let summary = connected(.settled(.voiceFailed), isStreaming: true, warning: .karabiner)
        #expect(summary.title.key == "connection.status.voice_streaming")
        #expect(summary.tone == .good)
    }

    @Test func aMissingRemoteIsNotAProblemForSomeoneWithoutOne() {
        let summary = disconnected(withoutRemote: true, block: "bluetooth.status.off", recovery: nil)
        #expect(summary.tone == .neutral)
        #expect(summary.fix == .addRemote)
        #expect(summary.detail?.key == "connection.no_remote.detail")
    }

    @Test func aRemoteThatIsNotThereOffersAWayBack() {
        #expect(disconnected().tone == .busy)
        #expect(disconnected().fix == .connect)
        #expect(disconnected(status: "connection.history.empty").title.key == "connection.summary.offline")
        #expect(disconnected(recovery: .connecting).fix == .cancelConnect)
        for recovery in [RemoteDeviceCardStatus.notFound, .paused, .cancelled] {
            #expect(disconnected(recovery: recovery).tone != .busy)
            #expect(disconnected(recovery: recovery).fix == .connect)
        }
        #expect(disconnected(recovery: nil).fix == .find)
        #expect(disconnected(recovery: nil, isSearching: true).fix == .cancelSearch)
        #expect(disconnected(recovery: nil, isSearching: true).tone == .busy)

        let failed = disconnected(status: "connection.error.voice_service_timeout")
        #expect(failed.tone == .problem)
        #expect(failed.detail?.key == "connection.error.voice_service_timeout")

        for block in ["bluetooth.status.off", "bluetooth.status.permission_denied", "bluetooth.status.unsupported"] {
            let summary = disconnected(block: block)
            #expect(summary.title.key == block)
            #expect(summary.tone == .problem)
            #expect(summary.fix == .openBluetoothSettings)
        }
    }

    @Test func everySentenceExists() throws {
        var summaries = [
            connected(), connected(.settled(.checking)), connected(isRecognized: false), connected(isStreaming: true),
            connected(voiceButton: "connection.voice_key_mode.command_permission"),
            connected(.settled(.voiceFailed), outputHasProblem: true), connected(warning: .karabiner),
            disconnected(withoutRemote: true), disconnected(status: "connection.history.empty"),
            disconnected(status: "connection.error.voice_service_timeout"),
        ]
        for status in RemoteDeviceCardStatus.allCases {
            summaries.append(connected(.settled(status)))
            summaries.append(connected(.settled(status), hasPermissions: false))
            summaries.append(disconnected(recovery: status))
        }
        for block in ["bluetooth.status.off", "bluetooth.status.permission_denied"] {
            summaries.append(disconnected(block: block))
        }
        let texts = try englishTexts()
        for message in summaries.flatMap({ [$0.title, $0.detail].compactMap { $0 } }) {
            #expect(texts[message.key] != nil, "\(message.key)")
        }
    }

    @Test func problemsStayOutsideTheClosedVoiceSettings() throws {
        let source = try String(
            contentsOf: sourceRoot.appendingPathComponent("Sources/RemoteMic/SettingsView.swift"), encoding: .utf8
        )
        let start = try #require(source.range(of: "private var connectionVoiceSettings: some View {"))
        let end = try #require(source.range(
            of: "private var outputDeviceHasProblem", range: start.upperBound..<source.endIndex
        ))
        let page = source[start.upperBound..<end.lowerBound]
        let more = try #require(page.range(of: "MoreOptions("))
        for visible in [
            "microphoneRow", "microphoneProblems", "outputDeviceRow",
            "audio.compatibility.missing_notice", "virtualMicrophoneSteps", "outputDeviceHasProblem",
        ] {
            let found = try #require(page.range(of: visible), "\(visible)")
            #expect(found.lowerBound < more.lowerBound, "\(visible)")
        }
    }

    @Test func anAppsSummaryNeverClaimsWhatIsNotSet() {
        var profile = CustomApplicationProfile(
            displayName: "Notes", bundleIdentifier: "com.example.notes", applicationPath: ""
        )
        #expect(profile.focusSummaryKey == "custom_application.focus.short.none")
        profile.focusStrategy = .keyboardShortcut
        #expect(profile.focusSummaryKey == "custom_application.focus.short.none")
        profile.focusShortcut = CustomKeyboardShortcut(keyCode: 1, modifierFlags: [.command], keyLabel: "S")
        #expect(profile.focusSummaryKey == "custom_application.focus.short.shortcut")
        profile.focusStrategy = .recordedAccessibility
        #expect(profile.focusSummaryKey == "custom_application.focus.short.needs_learning")
        profile.accessibilityTarget = AccessibilityFocusTarget(
            role: "AXTextArea", identifier: "", title: "", description: "", help: "", placeholder: "",
            context: "", windowTitle: "", normalizedFrame: nil
        )
        #expect(profile.focusSummaryKey == "custom_application.focus.short.recorded")
    }

    private var sourceRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
