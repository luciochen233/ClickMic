import AppKit
import VoiceTyping
import VoiceTypingUI

/// The speech recognizers of this build. A new one only has to be added here.
enum SpeechEngines {
    @MainActor static func all() -> [any SpeechEngine] {
        let store = ModelStore(directory: folder, transport: URLSessionModelTransport())
        let log: @Sendable (String) -> Void = { AppLogger.shared.write("SPEECH HELPER \($0)") }
        return [
            TinyASREngine(helper: helper("clickmic-tinyasr"), store: store, log: log),
            AppleSpeechEngine(),
            // The app for Intel Macs does not have the helpers of the last three, so they are not offered there.
            Qwen3ASREngine(helper: helper("clickmic-qwen3-asr"), store: store, log: log),
            CohereTranscribeEngine(.nano, helper: helper("clickmic-cohere-transcribe"), store: store, log: log),
            CohereTranscribeEngine(.large, helper: helper("clickmic-cohere-transcribe"), store: store, log: log),
        ]
    }

    /// Where the downloaded languages are.
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.dataDirectoryName, isDirectory: true)
            .appendingPathComponent("Speech", isDirectory: true)
    }

    /// A program next to the app's own one. Nil if this build does not have it.
    private static func helper(_ name: String) -> URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(name)")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }
}

extension BridgeAppModel {
    /// Joins the engines, the preview, the text field and the settings.
    @MainActor
    func makeBuiltInVoiceTyping() -> BuiltInVoiceTyping {
        // A new store each time, because the person can change the language of the app.
        let text: (String) -> String = { [settings] in LocalizationStore(settings: settings).text($0) }
        let inserter = TextInserter()
        let preview = VoiceTypingPreview(
            texts: .init(
                failure: { text(BuiltInVoiceTyping.Problem.engine($0).textKey) },
                finished: { spoken in String(format: text("voice_typing.announcement.finished"), spoken) },
                nothingHeard: { text("voice_typing.announcement.nothing_heard") }
            ),
            screen: { ActionFeedbackScreenResolver.preferredScreen() }
        )
        let voiceTyping = BuiltInVoiceTyping(
            engines: makeSpeechEngines(),
            preferences: { [weak self] in self?.settings.voiceTyping ?? VoiceTypingPreferences() },
            dependencies: .init(
                showPreview: preview.update,
                announceEnd: preview.announceEnd,
                dismissPreview: preview.dismiss,
                showProblem: { problem in
                    guard problem == .copiedInstead else { return preview.show(.init(text(problem.textKey))) }
                    preview.show(.init(
                        text("voice_typing.saved_in_clipboard"), detail: text("voice_typing.saved_in_clipboard.detail"),
                        spoken: text(problem.textKey), isWarning: false
                    ))
                },
                frontmostApplication: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
                insert: inserter.insert,
                copy: { inserter.copy($0, as: $1) },
                cleanUp: inserter.cleanUp
            )
        )
        for library in voiceTyping.libraries {
            library.onChange = { [weak self, weak library, weak voiceTyping] language, isInstalled in
                guard let self, let library else { return }
                // It always knows every language, so there is nothing to switch on.
                if library.engine.features.recognizesEveryLanguage { return voiceTyping?.choicesChanged() ?? () }
                if isInstalled, !library.engine.features.detectsLanguage {
                    // Somebody who adds a language wants to speak it.
                    return self.settings.voiceTyping.putFirst(language)
                }
                self.settings.voiceTyping.setLanguage(
                    language, on: isInstalled,
                    // Another recognizer may still have the language.
                    keepingOthers: library.engine.id != self.settings.voiceTyping.engine
                )
            }
        }
        return voiceTyping
    }
}
