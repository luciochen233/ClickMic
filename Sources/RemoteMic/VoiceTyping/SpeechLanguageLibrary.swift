import Combine
import Foundation
import VoiceTyping

/// The languages of one engine: which ones are on this Mac, and downloads in progress.
@MainActor
final class SpeechLanguageLibrary: ObservableObject {
    @Published private(set) var states: [SpeechLanguage: LanguageInstallState] = [:]
    @Published private(set) var errors: [SpeechLanguage: LanguageInstallError] = [:]

    let engine: any SpeechEngine
    /// Called after a language was installed or removed, with whether it is there now.
    var onChange: ((SpeechLanguage, Bool) -> Void)?
    private var downloads: [SpeechLanguage: Task<Void, Never>] = [:]
    /// Goes up with every download that ended and every language that was removed.
    private var changes = 0

    init(engine: any SpeechEngine) {
        self.engine = engine
    }

    var languages: [SpeechLanguage] { engine.features.languages }

    /// What a person can add. A recognizer that knows every language is one download, and its first language stands for it.
    var choices: [SpeechLanguage] {
        engine.features.recognizesEveryLanguage ? Array(languages.prefix(1)) : languages
    }

    /// The name of a language, or of the recognizer if it has all of them in one download.
    func name(of language: SpeechLanguage, using localization: LocalizationStore) -> String {
        engine.features.recognizesEveryLanguage
            ? localization.text(engine.id.textKey("name")) : language.name(in: localization.locale)
    }

    var installed: [SpeechLanguage] {
        languages.filter { if case .installed = states[$0] { true } else { false } }
    }

    func isInstalled(_ language: SpeechLanguage) -> Bool { installed.contains(language) }

    /// A language that is on its way, the first one if there are several.
    var downloading: SpeechLanguage? { languages.first { downloads[$0] != nil } }

    /// The other languages that are removed together with this one.
    func installedTogether(with language: SpeechLanguage) -> [SpeechLanguage] {
        engine.installer.languagesSharingDownload(with: language).filter(isInstalled)
    }

    /// The language that is being downloaded and brings this one along.
    func download(bringing language: SpeechLanguage) -> SpeechLanguage? {
        guard downloads[language] == nil, !isInstalled(language) else { return nil }
        return engine.installer.languagesSharingDownload(with: language).first { downloads[$0] != nil }
    }

    /// Asks the engine again. Downloads in progress keep their own state.
    func refresh() async {
        var current: [SpeechLanguage: LanguageInstallState] = [:]
        var seenChanges: Int
        repeat {
            seenChanges = changes
            for language in languages { current[language] = await engine.installer.state(of: language) }
        } while seenChanges != changes
        for language in downloads.keys { current[language] = states[language] }
        // All at once, so that a list does not fill up row by row.
        if states != current { states = current }
    }

    func install(_ language: SpeechLanguage) {
        guard downloads[language] == nil else { return }
        errors[language] = nil
        states[language] = .installing(progress: 0)
        downloads[language] = Task { [weak self, engine] in
            var failure: LanguageInstallError?
            do {
                try await engine.installer.install(language) { [weak self] progress in
                    Task { @MainActor [weak self] in self?.show(progress, for: language) }
                }
            } catch let error as LanguageInstallError {
                failure = error
            } catch {
                failure = Task.isCancelled ? .cancelled : .failed(String(describing: type(of: error)))
            }
            await self?.finishInstall(of: language, failure: failure)
        }
    }

    func cancelInstall(of language: SpeechLanguage) {
        downloads[language]?.cancel()
    }

    func remove(_ language: SpeechLanguage) {
        guard downloads[language] == nil else { return }
        let affected = [language] + engine.installer.languagesSharingDownload(with: language)
        Task {
            var isRemoved = true
            do {
                try await engine.installer.remove(language)
                errors[language] = nil
            } catch {
                isRemoved = false
                errors[language] = error as? LanguageInstallError ?? .failed(String(describing: type(of: error)))
            }
            changes += 1
            await refresh()
            // macOS can keep a language for other apps. For ClickMic it is still gone.
            for other in affected where !isInstalled(other) || (isRemoved && other == language) { onChange?(other, false) }
        }
    }

    private func show(_ progress: Double, for language: SpeechLanguage) {
        guard downloads[language] != nil else { return }
        states[language] = .installing(progress: progress)
    }

    private func finishInstall(of language: SpeechLanguage, failure: LanguageInstallError?) async {
        downloads[language] = nil
        changes += 1
        await refresh()
        if let failure {
            if failure != .cancelled { errors[language] = failure }
            AppLogger.shared.write("VOICE TYPING language=\(language.rawValue) phase=install result=\(Self.name(of: failure))")
        } else {
            AppLogger.shared.write("VOICE TYPING language=\(language.rawValue) phase=install result=ready")
            onChange?(language, true)
        }
    }

    private static func name(of error: LanguageInstallError) -> String {
        switch error {
        case .offline: "offline"
        case .server: "server"
        case .damaged: "damaged"
        case .diskFull: "disk_full"
        case .cancelled: "cancelled"
        case let .failed(reason): "failed detail=\(reason)"
        }
    }
}
