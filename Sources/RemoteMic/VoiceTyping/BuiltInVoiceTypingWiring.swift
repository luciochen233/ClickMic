import AppKit
import VoiceTyping
import VoiceTypingUI

extension BridgeAppModel {
    /// Joins the engines, the preview, the text field and the settings.
    /// A new engine only has to be added to `engines`.
    @MainActor
    func makeBuiltInVoiceTyping() -> BuiltInVoiceTyping {
        BuiltInVoiceTyping(
            engines: [],
            preferences: { [weak self] in self?.settings.voiceTyping ?? VoiceTypingPreferences() },
            dependencies: .init(
                showPreview: { _ in },
                dismissPreview: {},
                showProblem: { _ in },
                insert: { _, completion in completion(.notInserted) },
                copy: { _ in }
            )
        )
    }
}
