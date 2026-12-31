import Foundation
import VoiceTyping

/// A pretend recognizer for pictures of the pages. It goes through the same steps as a real one,
/// but downloads nothing and understands nothing.
final class ScreenshotSpeechEngine: SpeechEngine, SpeechLanguageInstaller, @unchecked Sendable {
    /// What the languages look like in the picture.
    enum Scenario: String, CaseIterable {
        case empty, downloading, installed, error

        fileprivate var installed: [SpeechLanguage] {
            switch self {
            case .empty, .downloading: []
            case .error: [.french, .german]
            case .installed: [.english, .spanish, .brazilianPortuguese, .french, .german, .japanese]
            }
        }
        /// How far the downloads are.
        fileprivate var downloading: [SpeechLanguage: Double] { self == .downloading ? [.english: 0.42] : [:] }
        fileprivate var failing: [SpeechLanguage: LanguageInstallError] {
            self == .error ? [.english: .offline, .japanese: .diskFull(neededBytes: 82_000_000)] : [:]
        }
        /// The languages that are switched on.
        fileprivate var chosen: [SpeechLanguage] {
            switch self {
            case .empty, .downloading: []
            case .error: [.german]
            case .installed: [.english, .german, .japanese]
            }
        }
    }

    let id: SpeechEngineID
    let features: SpeechEngineFeatures
    let isAvailable = true
    private let scenario: Scenario
    private let lock = NSLock()
    private var installed: Set<SpeechLanguage>

    /// `own` is the language of the person in the picture. With languages installed, theirs is there too.
    init(
        _ scenario: Scenario, id: SpeechEngineID = .tinyASR, features: SpeechEngineFeatures? = nil, own: SpeechLanguage? = nil
    ) {
        self.scenario = scenario
        self.id = id
        self.features = features ?? SpeechEngineFeatures(
            languages: TinyASRCatalog.languages, modes: [.live, .recording], usesHotWords: true, detectsLanguage: true
        )
        installed = Set(scenario.installed)
        if scenario == .installed, let own { installed.formUnion([own] + languagesSharingDownload(with: own)) }
    }

    /// Fills a page: the languages that are on, and the downloads that run or fail.
    @MainActor static func show(
        _ scenario: Scenario, in voiceTyping: BuiltInVoiceTyping, settings: AppSettings, own: SpeechLanguage? = nil
    ) {
        settings.voiceTyping.languages = scenario.chosen
        if scenario == .installed, let own, !scenario.chosen.contains(own) { settings.voiceTyping.languages.insert(own, at: 0) }
        guard let library = voiceTyping.library else { return }
        Task {
            await library.refresh()
            for language in Array(scenario.downloading.keys) + Array(scenario.failing.keys) { library.install(language) }
        }
    }

    // MARK: Languages

    var installer: any SpeechLanguageInstaller { self }

    func state(of language: SpeechLanguage) async -> LanguageInstallState {
        guard features.languages.contains(language) else { return .unsupported }
        // An engine that knows every language has one download for all of them.
        let oneDownload = switch id {
        case .cohereTranscribeNano: CohereTranscribeCatalog.nano
        case .cohereTranscribe2: CohereTranscribeCatalog.large
        default: Qwen3ASRCatalog.pack
        }
        let bytes = features.recognizesEveryLanguage ? oneDownload.downloadBytes
            : TinyASRCatalog.pack(for: language).map { $0.downloadBytes + TinyASRCatalog.common.downloadBytes }
        return lock.withLock { installed.contains(language) } ? .installed(bytes: bytes) : .notInstalled(downloadBytes: bytes)
    }

    func languagesSharingDownload(with language: SpeechLanguage) -> [SpeechLanguage] {
        if features.recognizesEveryLanguage { return features.languages.filter { $0 != language } }
        guard let pack = TinyASRCatalog.pack(for: language) else { return [] }
        return features.languages.filter { $0 != language && TinyASRCatalog.pack(for: $0) == pack }
    }

    func install(_ language: SpeechLanguage, progress: @escaping @Sendable (Double) -> Void) async throws {
        if let error = scenario.failing[language] { throw error }
        if let done = scenario.downloading[language] {
            progress(done)
            try await Task.sleep(for: .seconds(3_600))
        }
        // Only somebody who clicks through the page gets here.
        for step in 0...20 {
            progress(Double(step) / 20)
            try await Task.sleep(for: .milliseconds(80))
        }
        lock.withLock { installed.formUnion([language] + languagesSharingDownload(with: language)) }
    }

    func remove(_ language: SpeechLanguage) async throws {
        lock.withLock { installed.subtract([language] + languagesSharingDownload(with: language)) }
    }

    // MARK: Recognition

    func prepare(_ languages: [SpeechLanguage]) async throws {}
    func detectLanguage(in audio: SpeechAudio, among languages: [SpeechLanguage]) async throws -> SpeechLanguage? { nil }
    func transcribe(_ audio: SpeechAudio, options: RecognitionOptions) async throws -> RecognizedText {
        RecognizedText(text: "", language: options.language)
    }
    func startLive(options: RecognitionOptions) async throws -> any LiveRecognition { throw SpeechEngineError.engineUnavailable }
    func unload() async {}
}
