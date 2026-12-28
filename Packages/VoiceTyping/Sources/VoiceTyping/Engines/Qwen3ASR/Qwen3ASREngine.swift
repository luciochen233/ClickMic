import Foundation
import NaturalLanguage

/// The model Qwen3-ASR 0.6B: slower and with a much bigger download than TinyASR, but it makes fewer mistakes, above
/// all with several languages in one sentence. Pinned to one version by its checksums.
public enum Qwen3ASRCatalog {
    static let revision = "5eb144179a02acc5e5ba31e748d22b0cf3e303b0"

    /// One model has all languages.
    public static let pack = ModelPack(id: "qwen3-asr-0.6b", files: [
        file("config.json", 6_193, "76d3ae4601ce939830b2517f4a6cadb86cc51316c3900af6b020b051c21a478c"),
        file("vocab.json", 2_776_833, "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
        file("merges.txt", 1_671_853, "8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5"),
        file("model.safetensors", 1_876_091_704, "79d6cbd4c98c7bbffe9db2edac07f56cd6637d0d5944b27f6c2b8353840323ea"),
    ])

    private static func file(_ name: String, _ bytes: Int64, _ sha256: String) -> ModelFile {
        ModelFile(
            name: name,
            sources: [URL(string: "https://huggingface.co/Qwen/Qwen3-ASR-0.6B/resolve/\(revision)/\(name)")!],
            compression: .none, downloadBytes: bytes, bytes: bytes, sha256: sha256)
    }
}

/// Recognizes with Qwen3-ASR, which runs in a helper program on Apple silicon.
public final class Qwen3ASREngine: SpeechEngine {
    public let id = SpeechEngineID.qwen3ASR
    /// It has no live mode, and it hears by itself which language is spoken.
    public let features = SpeechEngineFeatures(
        languages: TinyASRCatalog.languages, modes: [.recording], usesHotWords: true, detectsLanguage: false,
        recognizesEveryLanguage: true)
    public let installer: any SpeechLanguageInstaller

    private let store: ModelStore
    private let helper: SpeechHelperProcess?
    private let client: SpeechHelperClient?

    /// `helper` is the program from `helpers/qwen3-asr`, nil if this build does not have it. `log` gets short technical
    /// messages, never text or sound.
    public init(helper: URL?, store: ModelStore, log: @escaping @Sendable (String) -> Void) {
        self.store = store
        let process = helper.map { SpeechHelperProcess(program: $0, log: log) }
        self.helper = process
        client = process.map { SpeechHelperClient(process: $0, threads: Self.threads, mostModels: 1) }
        installer = ModelPackInstaller(store: store, languages: TinyASRCatalog.languages) { _ in [Qwen3ASRCatalog.pack] }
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
            audio, language: TinyASRCatalog.modelCode(for: options.language), hotWords: options.hotWords, model: model)
        return RecognizedText(
            text: text, language: Self.language(of: text, chinese: options.language) ?? options.language,
            endsSentence: endsSentence)
    }

    public func startLive(options: RecognitionOptions) async throws -> any LiveRecognition {
        throw SpeechEngineError.failed("Qwen3-ASR has no live mode.")
    }

    public func unload() async { await client?.stop() }

    private func ready(for language: SpeechLanguage) async throws -> (SpeechHelperClient, SpeechHelperClient.Model) {
        guard let client, isAvailable else { throw SpeechEngineError.engineUnavailable }
        guard features.languages.contains(language) else { throw SpeechEngineError.languageNotSupported(language) }
        let pack = Qwen3ASRCatalog.pack
        guard await store.isInstalled(pack) else { throw SpeechEngineError.languageNotInstalled(language) }
        let roles = ["config.json": "config", "vocab.json": "vocab", "merges.txt": "merges", "model.safetensors": "weights"]
        let files = pack.files.compactMap { file in roles[file.name].map { ($0, store.url(of: file, in: pack)) } }
        return (client, .init(name: "qwen3-asr", files: Dictionary(uniqueKeysWithValues: files)))
    }

    /// The model does not say which language it heard, but the text shows it. `chinese` is how Chinese is written.
    static func language(of text: String, chinese: SpeechLanguage) -> SpeechLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [
            .english, .german, .spanish, .french, .portuguese, .japanese, .korean, .simplifiedChinese, .traditionalChinese,
        ]
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage else { return nil }
        switch found {
        case .portuguese: return .brazilianPortuguese
        case .simplifiedChinese, .traditionalChinese:
            return chinese == .traditionalChinese ? .traditionalChinese : .simplifiedChinese
        default: return SpeechLanguage(found.rawValue)
        }
    }

    /// The fast cores. More than eight do not help.
    private static let threads: Int = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 else { return 4 }
        return min(Int(count), 8)
    }()
}
