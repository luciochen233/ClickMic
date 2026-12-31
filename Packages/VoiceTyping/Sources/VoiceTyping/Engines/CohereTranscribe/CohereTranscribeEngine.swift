import Foundation

/// Recognizes with one of the two models of Cohere Transcribe 2, which run in a helper program on Apple silicon.
public final class CohereTranscribeEngine: SpeechEngine {
    public enum Size: Sendable { case nano, large }

    public let id: SpeechEngineID
    /// It only knows finished sound, but it is fast enough to recognize a sentence several times while someone speaks.
    /// It hears by itself which language is spoken.
    public let features = SpeechEngineFeatures(
        languages: TinyASRCatalog.languages, modes: [.live, .recording], usesHotWords: true, detectsLanguage: false,
        recognizesEveryLanguage: true, repeatsForLive: true)
    public let installer: any SpeechLanguageInstaller

    private let pack: ModelPack
    private let store: ModelStore
    private let helper: SpeechHelperProcess?
    private let client: SpeechHelperClient?

    /// `helper` is the program from `helpers/cohere-transcribe`, nil if this build does not have it. `log` gets short
    /// technical messages, never text or sound.
    public init(_ size: Size, helper: URL?, store: ModelStore, log: @escaping @Sendable (String) -> Void) {
        let pack = size == .nano ? CohereTranscribeCatalog.nano : CohereTranscribeCatalog.large
        id = size == .nano ? .cohereTranscribeNano : .cohereTranscribe2
        self.pack = pack
        self.store = store
        let process = helper.map { SpeechHelperProcess(program: $0, log: log) }
        self.helper = process
        // The graphics processor does the work, so the number of threads does not matter.
        client = process.map { SpeechHelperClient(process: $0, threads: 1, mostModels: 1) }
        installer = ModelPackInstaller(store: store, languages: TinyASRCatalog.languages) { _ in [pack] }
    }

    public var isAvailable: Bool {
        guard let helper else { return false }
        return FileManager.default.isExecutableFile(atPath: helper.program.path)
    }

    public func prepare(_ languages: [SpeechLanguage]) async throws {
        guard let language = languages.first else { return }
        let (client, model) = try await ready(for: language)
        try await client.load(model)
    }

    public func detectLanguage(in audio: SpeechAudio, among languages: [SpeechLanguage]) async throws -> SpeechLanguage? {
        nil
    }

    /// Writes down whatever language is spoken. `options.language` decides how Chinese is written.
    public func transcribe(_ audio: SpeechAudio, options: RecognitionOptions) async throws -> RecognizedText {
        let (client, model) = try await ready(for: options.language)
        let (text, endsSentence) = try await client.transcribe(
            audio, language: TinyASRCatalog.modelCode(for: options.language), hotWords: options.hotWords,
            model: model)
        return RecognizedText(
            text: text, language: TextLanguage.of(text, chinese: options.language) ?? options.language,
            endsSentence: endsSentence)
    }

    public func startLive(options: RecognitionOptions) async throws -> any LiveRecognition {
        throw SpeechEngineError.failed("Cohere Transcribe has no live mode of its own.")
    }

    public func unload() async { await client?.stop() }

    private func ready(for language: SpeechLanguage) async throws -> (SpeechHelperClient, SpeechHelperClient.Model) {
        guard let client, isAvailable else { throw SpeechEngineError.engineUnavailable }
        guard features.languages.contains(language) else { throw SpeechEngineError.languageNotSupported(language) }
        guard await store.isInstalled(pack) else { throw SpeechEngineError.languageNotInstalled(language) }
        let files = pack.files.map { (CohereTranscribeCatalog.role(of: $0), store.url(of: $0, in: pack)) }
        return (client, .init(name: id.rawValue, files: Dictionary(uniqueKeysWithValues: files)))
    }
}
