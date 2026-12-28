import Foundation
import NaturalLanguage

/// Recognizes with Qwen3-ASR, which runs in a helper program on Apple silicon.
public final class Qwen3ASREngine: SpeechEngine {
    public let id = SpeechEngineID.qwen3ASR
    /// It has no live mode, and it hears by itself which language is spoken.
    public let features = SpeechEngineFeatures(
        languages: TinyASRCatalog.languages, modes: [.recording], usesHotWords: true, detectsLanguage: false,
        recognizesEveryLanguage: true, hotWordLimit: 40)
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
        if let asian = asianLanguage(of: text, chinese: chinese) { return asian }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.english, .german, .spanish, .french, .portuguese]
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage else { return nil }
        return found == .portuguese ? .brazilianPortuguese : SpeechLanguage(found.rawValue)
    }

    /// Chinese, Japanese and Korean have characters of their own. A sentence in them often has English words in it,
    /// so it is one of them if it has at least as many of these characters as words in Latin letters.
    private static func asianLanguage(of text: String, chinese: SpeechLanguage) -> SpeechLanguage? {
        var han = 0, kana = 0, hangul = 0, latinWords = 0, inLatinWord = false
        for scalar in text.unicodeScalars {
            var isLatin = false
            switch scalar.value {
            case 0x3041...0x30FF where scalar.properties.isAlphabetic, 0x31F0...0x31FF: kana += 1
            case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: hangul += 1
            case _ where scalar.properties.isIdeographic: han += 1
            default: isLatin = scalar.properties.isAlphabetic || (inLatinWord && "'’-".unicodeScalars.contains(scalar))
            }
            if isLatin, !inLatinWord { latinWords += 1 }
            inLatinWord = isLatin
        }
        let own = han + kana + hangul
        guard own > 0, own >= latinWords else { return nil }
        if hangul > 0, hangul >= kana { return .korean }
        if kana > 0 { return .japanese }
        return chinese == .traditionalChinese ? .traditionalChinese : .simplifiedChinese
    }

    /// The fast cores. More than eight do not help.
    private static let threads: Int = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 else { return 4 }
        return min(Int(count), 8)
    }()
}
