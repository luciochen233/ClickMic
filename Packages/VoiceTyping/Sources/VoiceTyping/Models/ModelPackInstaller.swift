import Foundation

/// Installs languages whose files are kept in a `ModelStore`.
public struct ModelPackInstaller: SpeechLanguageInstaller {
    let store: ModelStore
    let languages: [SpeechLanguage]
    let packs: @Sendable (SpeechLanguage) -> [ModelPack]

    /// `packs` names everything a language needs. Packs can be shared between languages.
    public init(
        store: ModelStore, languages: [SpeechLanguage],
        packs: @escaping @Sendable (SpeechLanguage) -> [ModelPack]
    ) {
        self.store = store
        self.languages = languages
        self.packs = packs
    }

    public func state(of language: SpeechLanguage) async -> LanguageInstallState { .unsupported }
    public func languagesSharingDownload(with language: SpeechLanguage) -> [SpeechLanguage] { [] }
    public func install(_ language: SpeechLanguage, progress: @escaping @Sendable (Double) -> Void) async throws {}
    public func remove(_ language: SpeechLanguage) async throws {}
}
