import AppKit
import VoiceTyping
import VoiceTypingUI

/// The speech recognizers of this build. A new one only has to be added here.
enum SpeechEngines {
    @MainActor static func all() -> [any SpeechEngine] { [] }
}

extension BridgeAppModel {
    /// Joins the engines, the preview, the text field and the settings.
    @MainActor
    func makeBuiltInVoiceTyping() -> BuiltInVoiceTyping {
        let voiceTyping = BuiltInVoiceTyping(
            engines: makeSpeechEngines(),
            preferences: { [weak self] in self?.settings.voiceTyping ?? VoiceTypingPreferences() },
            dependencies: .init(
                showPreview: { _ in },
                dismissPreview: {},
                showProblem: { _ in },
                insert: { _, completion in completion(.notInserted) },
                copy: { _ in }
            )
        )
        for library in voiceTyping.libraries {
            library.onChange = { [weak self, weak library] language, isInstalled in
                guard let self, let library else { return }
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
