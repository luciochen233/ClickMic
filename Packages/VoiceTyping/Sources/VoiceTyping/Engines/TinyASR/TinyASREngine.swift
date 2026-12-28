import Foundation

/// Recognizes nine languages on this Mac with TinyASR, which runs in a helper program.
public final class TinyASREngine: SpeechEngine {
    /// Each one takes about 80 MB of memory.
    static let mostRecognizers = 3
    /// Without a moment of silence before the first word, the model can lose the first words or the whole sentence.
    /// Silence at the end makes it add words that nobody said.
    static let silence = Array(repeating: Int16(0), count: SpeechAudio.sampleRate / 5)
    /// A finished recording needs more of it, above all if it begins in the middle of a word: of 587 such pieces, 32
    /// lost a third or more with 0.2 s, and 13 with this.
    static let silenceBeforeRecording = Array(repeating: Int16(0), count: SpeechAudio.sampleRate / 2)

    public let id = SpeechEngineID.tinyASR
    public let features = SpeechEngineFeatures(
        languages: TinyASRCatalog.languages, modes: [.live, .recording], usesHotWords: true, detectsLanguage: true)
    public let installer: any SpeechLanguageInstaller

    private let store: ModelStore
    private let isInstalled: @Sendable (ModelPack) async -> Bool
    private let helper: SpeechHelperProcess?
    private let client: SpeechHelperClient?

    /// `helper` is the program from `helpers/tinyasr`, nil if this build does not have it. `log` gets short technical
    /// messages, never text or sound.
    public convenience init(helper: URL?, store: ModelStore, log: @escaping @Sendable (String) -> Void) {
        self.init(
            helper: helper.map { SpeechHelperProcess(program: $0, log: log) }, store: store,
            isInstalled: { await store.isInstalled($0) })
    }

    init(
        helper: SpeechHelperProcess?, store: ModelStore, isInstalled: @escaping @Sendable (ModelPack) async -> Bool
    ) {
        self.helper = helper
        self.store = store
        self.isInstalled = isInstalled
        client = helper.map {
            SpeechHelperClient(process: $0, threads: Self.threads, mostModels: Self.mostRecognizers)
        }
        installer = ModelPackInstaller(store: store, languages: TinyASRCatalog.languages) { language in
            TinyASRCatalog.pack(for: language).map { [TinyASRCatalog.common, $0] } ?? []
        }
    }

    public var isAvailable: Bool {
        guard let helper else { return false }
        return FileManager.default.isExecutableFile(atPath: helper.program.path)
    }

    /// Languages that are not installed are left out, unless that leaves none.
    public func prepare(_ languages: [SpeechLanguage]) async throws {
        let client = try availableClient()
        var recognizers: [SpeechHelperClient.Model] = []
        var firstError: (any Error)?
        for language in languages {
            do {
                let recognizer = try await recognizer(for: language)
                if !recognizers.contains(recognizer) { recognizers.append(recognizer) }
            } catch {
                firstError = firstError ?? error
            }
        }
        if recognizers.isEmpty, let firstError { throw firstError }
        for recognizer in recognizers.prefix(Self.mostRecognizers) { try await client.load(recognizer) }
        if Set(languages).count > 1 { try await client.load(detector) }
    }

    public func detectLanguage(
        in audio: SpeechAudio, among languages: [SpeechLanguage]
    ) async throws -> SpeechLanguage? {
        let client = try availableClient()
        let candidates = languages.filter(features.languages.contains)
        guard let first = candidates.first else {
            guard let unknown = languages.first else { return nil }
            throw SpeechEngineError.languageNotSupported(unknown)
        }
        guard await isInstalled(TinyASRCatalog.common) else { throw SpeechEngineError.languageNotInstalled(first) }
        let code = try await client.detectLanguage(
            in: audio, candidates: candidates.map(TinyASRCatalog.modelCode), model: detector)
        guard let code else { return nil }
        // The detector hears "zh" for both ways to write Chinese.
        let language = candidates.first { TinyASRCatalog.modelCode(for: $0) == code }
            ?? candidates.first { $0.rawValue.hasPrefix(code + "-") }
        guard let language else { throw SpeechEngineError.failed("The speech helper heard an unexpected language.") }
        return language
    }

    public func transcribe(_ audio: SpeechAudio, options: RecognitionOptions) async throws -> RecognizedText {
        let client = try availableClient()
        let (text, endsSentence) = try await client.transcribe(
            SpeechAudio(samples: Self.silenceBeforeRecording + audio.samples),
            language: TinyASRCatalog.modelCode(for: options.language), hotWords: options.hotWords,
            model: recognizer(for: options.language))
        return RecognizedText(text: text, language: options.language, endsSentence: endsSentence)
    }

    public func startLive(options: RecognitionOptions) async throws -> any LiveRecognition {
        let live = try await availableClient().startLive(
            language: TinyASRCatalog.modelCode(for: options.language), hotWords: options.hotWords,
            model: recognizer(for: options.language))
        live.append(SpeechAudio(samples: Self.silence))
        return live
    }

    public func unload() async { await client?.stop() }

    private func availableClient() throws -> SpeechHelperClient {
        guard let client, isAvailable else { throw SpeechEngineError.engineUnavailable }
        return client
    }

    // MARK: - Models

    private var detector: SpeechHelperClient.Model {
        SpeechHelperClient.Model(
            name: "language-detector", files: ["lid": commonFile("tinylid.bin"), "vad": commonFile("silero_vad.onnx")],
            isSmall: true)
    }

    private func recognizer(for language: SpeechLanguage) async throws -> SpeechHelperClient.Model {
        guard let pack = TinyASRCatalog.pack(for: language), let file = pack.files.first else {
            throw SpeechEngineError.languageNotSupported(language)
        }
        guard await isInstalled(TinyASRCatalog.common), await isInstalled(pack) else {
            throw SpeechEngineError.languageNotInstalled(language)
        }
        return SpeechHelperClient.Model(
            name: pack.id, files: ["asr": store.url(of: file, in: pack), "vad": commonFile("silero_vad.onnx")])
    }

    private func commonFile(_ name: String) -> URL {
        let pack = TinyASRCatalog.common
        let file = pack.files.first { $0.name == name } ?? pack.files[0]
        return store.url(of: file, in: pack)
    }

    /// The fast cores, but not all of them on a big Mac: more than four hardly help.
    private static let threads: Int = {
        for name in ["hw.perflevel0.physicalcpu", "hw.physicalcpu"] {
            var count: Int32 = 0
            var size = MemoryLayout<Int32>.size
            if sysctlbyname(name, &count, &size, nil, 0) == 0, count > 0 { return min(Int(count), 4) }
        }
        return 1
    }()
}
