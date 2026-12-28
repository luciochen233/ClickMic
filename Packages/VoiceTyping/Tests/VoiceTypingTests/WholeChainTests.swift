import Foundation
import Testing
@testable import VoiceTyping

/// From sound to finished text with the real recognizer. Runs only if these are set:
/// CLICKMIC_TINYASR_HELPER (the program), CLICKMIC_TINYASR_MODELS (a folder with the unpacked models) and
/// CLICKMIC_SPEECH_WAV (recordings at 16 kHz).
@MainActor
@Suite("The whole chain with real sound", .enabled(if: WholeChain.isReady), .timeLimit(.minutes(2)))
struct WholeChainTests {
    @Test(arguments: RecognitionMode.allCases)
    func chineseAndEnglishFindTheirLanguage(mode: RecognitionMode) async throws {
        let chain = try WholeChain()
        for (name, words) in [("zh1", "发布计划"), ("en1", "release plan")] {
            let run = try await chain.speak(name, mode: mode, languages: [.simplifiedChinese, .english])
            #expect(run.result.error == nil)
            #expect(run.result.text.contains(words), "\(run.result.text)")
            #expect(run.states.contains { $0.phase == .listening && !($0.text.settled + $0.text.open).isEmpty } || mode == .recording)
            print("CHAIN \(name) \(mode.rawValue): first text \(run.firstText.map { "\($0)" } ?? "-"), after the end \(run.wait)")
        }
        await chain.engine.unload()
    }

    @Test func hotWordsAndCorrectionsReachTheText() async throws {
        let chain = try WholeChain()
        let words = Vocabulary(entries: [
            VocabularyEntry(word: "ClickMic", misheard: ["click Mike", "click Mic"]), VocabularyEntry(word: "pull request"),
        ])
        let run = try await chain.speak("en2", mode: .live, languages: [.english], vocabulary: words)
        #expect(run.result.text.contains("ClickMic"), "\(run.result.text)")
        #expect(run.result.text.contains("pull request"), "\(run.result.text)")
        await chain.engine.unload()
    }

    @Test(arguments: RecognitionMode.allCases, ["silence", "noise"])
    func nobodySpeaks(mode: RecognitionMode, name: String) async throws {
        let chain = try WholeChain()
        let run = try await chain.speak(name, mode: mode, languages: [.simplifiedChinese, .english])
        #expect(run.result == VoiceTypingResult(text: "", language: run.result.language))
        await chain.engine.unload()
    }

    @Test func aMissingLanguageIsNamed() async throws {
        let chain = try WholeChain(leavingOut: "ko.tzf")
        let run = try await chain.speak("ko1", mode: .live, languages: [.korean])
        #expect(run.result.error == .languageNotInstalled(.korean))
        #expect(run.result.text.isEmpty)
    }
}

/// The same with Qwen3-ASR: CLICKMIC_QWEN_HELPER, CLICKMIC_QWEN_MODEL (a folder with its four files) and CLICKMIC_SPEECH_WAV.
@MainActor
@Suite("The whole chain with Qwen3-ASR", .enabled(if: WholeChain.isReadyForQwen), .serialized, .timeLimit(.minutes(2)))
struct QwenWholeChainTests {
    @Test func everyLanguageIsWrittenDownWithoutAChoice() async throws {
        let chain = try WholeChain.withQwen()
        try await chain.engine.prepare([.simplifiedChinese])
        for (name, words, language) in [
            ("zh1", "发布计划", SpeechLanguage.simplifiedChinese), ("en1", "release plan", .english), ("mix1", "pull request", .simplifiedChinese),
        ] {
            let run = try await chain.speak(name, mode: .recording, languages: [.simplifiedChinese])
            #expect(run.result.error == nil)
            #expect(run.result.text.contains(words), "\(run.result.text)")
            #expect(run.result.language == language)
            print("CHAIN qwen \(name): first text \(run.firstText.map { "\($0)" } ?? "-"), after the end \(run.wait): \(run.result.text)")
        }
        await chain.engine.unload()
    }

    @Test func nobodySpeaks() async throws {
        let chain = try WholeChain.withQwen()
        let words = Vocabulary(entries: [VocabularyEntry(word: "ClickMic")])
        for name in ["silence", "noise"] {
            #expect(try await chain.speak(name, mode: .recording, languages: [.english], vocabulary: words).result.text.isEmpty)
        }
        await chain.engine.unload()
    }
}

@MainActor
private final class WholeChain {
    struct Run {
        var result: VoiceTypingResult
        var states: [VoiceTypingSnapshot]
        /// From the first sound.
        var firstText: Duration?
        /// From the last sound to the result.
        var wait: Duration
    }

    nonisolated static var isReady: Bool {
        ["CLICKMIC_TINYASR_HELPER", "CLICKMIC_TINYASR_MODELS", "CLICKMIC_SPEECH_WAV"].allSatisfy { folder($0) != nil }
    }
    nonisolated static var isReadyForQwen: Bool {
        ["CLICKMIC_QWEN_HELPER", "CLICKMIC_QWEN_MODEL", "CLICKMIC_SPEECH_WAV"].allSatisfy { folder($0) != nil }
    }
    nonisolated static func folder(_ name: String) -> URL? {
        ProcessInfo.processInfo.environment[name].map { URL(fileURLWithPath: $0) }
    }

    let engine: any SpeechEngine
    private let models: URL

    private init(models: URL, engine: any SpeechEngine) {
        self.models = models
        self.engine = engine
    }

    convenience init(leavingOut missing: String? = nil) throws {
        let packs = [TinyASRCatalog.common] + TinyASRCatalog.languages.compactMap(TinyASRCatalog.pack)
        let (models, store) = try Self.store(of: Set(packs), from: "CLICKMIC_TINYASR_MODELS", leavingOut: missing)
        self.init(models: models, engine: TinyASREngine(
            helper: Self.folder("CLICKMIC_TINYASR_HELPER"), store: store, log: { _ in }))
    }

    static func withQwen() throws -> WholeChain {
        let (models, store) = try store(of: [Qwen3ASRCatalog.pack], from: "CLICKMIC_QWEN_MODEL")
        return WholeChain(models: models, engine: Qwen3ASREngine(
            helper: folder("CLICKMIC_QWEN_HELPER"), store: store, log: { _ in }))
    }

    /// A store that has the packs already, as after a download.
    private static func store(
        of packs: Set<ModelPack>, from variable: String, leavingOut missing: String? = nil
    ) throws -> (URL, ModelStore) {
        let models = FileManager.default.temporaryDirectory.appendingPathComponent("WholeChain-\(UUID().uuidString)")
        let store = ModelStore(directory: models, transport: LocalFolderModelTransport(folder: models))
        let source = try #require(folder(variable))
        for pack in packs {
            for file in pack.files where file.name != missing {
                let target = store.url(of: file, in: pack)
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.linkItem(at: source.appendingPathComponent(file.name), to: target)
            }
        }
        return (models, store)
    }

    deinit { try? FileManager.default.removeItem(at: models) }

    /// Speaks at the speed of a person, in pieces like those of the remote.
    func speak(
        _ name: String, mode: RecognitionMode, languages: [SpeechLanguage], vocabulary: Vocabulary = Vocabulary()
    ) async throws -> Run {
        let data = try Data(contentsOf: #require(Self.folder("CLICKMIC_SPEECH_WAV")).appendingPathComponent("\(name).wav"))
        let start = try #require(data.range(of: Data("data".utf8))).upperBound + 4
        let samples = data[start...].withUnsafeBytes { bytes in
            (0..<bytes.count / 2).map { Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
        }
        let session = VoiceTypingSession(
            engine: engine,
            configuration: VoiceTypingConfiguration(mode: mode, languages: languages, vocabulary: vocabulary))
        let clock = ContinuousClock()
        let began = clock.now
        var states: [VoiceTypingSnapshot] = []
        var firstText: Duration?
        session.onChange = { state in
            states.append(state)
            if firstText == nil, !(state.text.settled + state.text.open).isEmpty { firstText = clock.now - began }
        }
        session.start()
        for (index, position) in stride(from: 0, to: samples.count, by: 320).enumerated() {
            session.append(Array(samples[position..<min(position + 320, samples.count)]))
            try await clock.sleep(until: began + .milliseconds(20 * (index + 1)))
        }
        let end = clock.now
        let result = await session.finish()
        return Run(result: result, states: states, firstText: firstText, wait: clock.now - end)
    }
}
