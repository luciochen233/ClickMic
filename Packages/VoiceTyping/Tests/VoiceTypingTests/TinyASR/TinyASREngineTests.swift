import Foundation
import Testing
@testable import VoiceTyping

/// The engine with a fake helper and empty files as models.
@Suite struct TinyASREngineTests {
    private struct Setup {
        let engine: TinyASREngine
        let folder: URL
        func remove() { try? FileManager.default.removeItem(at: folder) }

        func report(_ language: SpeechLanguage, _ hotWords: [String] = []) async throws -> FakeHelper.Report {
            let options = RecognitionOptions(language: language, hotWords: hotWords)
            return try await FakeHelper.Report(engine.transcribe(SpeechAudio(samples: [1]), options: options).text)
        }
    }

    /// `missing` are the languages that are not installed.
    private func setUp(missing: Set<SpeechLanguage> = []) throws -> Setup {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ModelStore(directory: folder, transport: NoTransport())
        let missingPacks = missing.compactMap(TinyASRCatalog.pack)
        for pack in [TinyASRCatalog.common] + TinyASRCatalog.languages.compactMap(TinyASRCatalog.pack) {
            for file in pack.files {
                let url = store.url(of: file, in: pack)
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: url)
            }
        }
        let engine = TinyASREngine(
            helper: FakeHelper.process(), store: store, isInstalled: { !missingPacks.contains($0) })
        return Setup(engine: engine, folder: folder)
    }

    private struct NoTransport: ModelTransport {
        func download(_: URL, expectedBytes: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
            throw LanguageInstallError.offline
        }
    }

    @Test func itIsOnlyAvailableWithItsHelper() async throws {
        let store = ModelStore(directory: URL(fileURLWithPath: "/nowhere"), transport: NoTransport())
        #expect(TinyASREngine(helper: FakeHelper.program, store: store, log: { _ in }).isAvailable)
        for helper in [nil, URL(fileURLWithPath: "/nowhere/helper")] {
            let engine = TinyASREngine(helper: helper, store: store, log: { _ in })
            #expect(!engine.isAvailable)
            await #expect(throws: SpeechEngineError.engineUnavailable) { try await engine.prepare([.english]) }
            await engine.unload()
        }
    }

    @Test func everyLanguageHasItsPackAndCode() async throws {
        let setup = try setUp()
        defer { setup.remove() }
        #expect(setup.engine.features.languages.count == 9)
        for language in setup.engine.features.languages {
            let report = try await setup.report(language, ["巧麦"])
            #expect(report.language == (language == .brazilianPortuguese ? "pt" : language.rawValue))
            #expect(report.hotWords == ["巧麦"])
        }
        // In the order of the catalog: Portuguese comes after French, and Japanese is the third pack.
        #expect(try await setup.report(.traditionalChinese).history == [
            "load tinyasr-en-es-it-pt", "load tinyasr-fr-de", "load tinyasr-ja", "unload tinyasr-fr-de",
            "load tinyasr-ko", "unload tinyasr-en-es-it-pt", "load tinyasr-zh",
        ])
    }

    @Test func prepareLoadsWhatIsInstalled() async throws {
        let setup = try setUp(missing: [.japanese])
        defer { setup.remove() }
        try await setup.engine.prepare([.simplifiedChinese, .japanese, .traditionalChinese])
        #expect(try await setup.report(.simplifiedChinese).history == ["load tinyasr-zh", "load language-detector"])
        // One language needs no detector.
        await setup.engine.unload()
        try await setup.engine.prepare([.german])
        #expect(try await setup.report(.french).history == ["load tinyasr-fr-de"])
    }

    @Test func prepareKeepsTheFirstLanguages() async throws {
        let setup = try setUp()
        defer { setup.remove() }
        try await setup.engine.prepare([.korean, .english, .german, .japanese, .simplifiedChinese])
        #expect(try await setup.report(.korean).history == [
            "load tinyasr-ko", "load tinyasr-en-es-it-pt", "load tinyasr-fr-de", "load language-detector",
        ])
    }

    @Test func missingLanguagesAreReported() async throws {
        let setup = try setUp(missing: [.japanese])
        defer { setup.remove() }
        let engine = setup.engine
        await #expect(throws: SpeechEngineError.languageNotInstalled(.japanese)) {
            try await engine.prepare([.japanese])
        }
        await #expect(throws: SpeechEngineError.languageNotInstalled(.japanese)) {
            try await setup.report(.japanese)
        }
        await #expect(throws: SpeechEngineError.languageNotInstalled(.japanese)) {
            try await engine.startLive(options: RecognitionOptions(language: .japanese))
        }
        await #expect(throws: SpeechEngineError.languageNotSupported(SpeechLanguage("nl"))) {
            try await setup.report(SpeechLanguage("nl"))
        }
    }

    /// The fake hears the candidate whose number is the first sample.
    @Test(arguments: [
        ([.english, .simplifiedChinese, .traditionalChinese], 2, .simplifiedChinese),
        ([.english, .traditionalChinese, .simplifiedChinese], 2, .traditionalChinese),
        ([.traditionalChinese, .english], 1, .traditionalChinese),
        ([.english, .brazilianPortuguese], 2, .brazilianPortuguese),
        ([.english, .brazilianPortuguese], 0, nil),
    ] as [([SpeechLanguage], Int16, SpeechLanguage?)])
    func theDetectedLanguageIsOneOfTheCandidates(
        candidates: [SpeechLanguage], heard: Int16, expected: SpeechLanguage?
    ) async throws {
        let setup = try setUp()
        defer { setup.remove() }
        let audio = SpeechAudio(samples: [heard])
        #expect(try await setup.engine.detectLanguage(in: audio, among: candidates) == expected)
    }

    @Test func theSoundBeginsWithSilence() async throws {
        let setup = try setUp()
        defer { setup.remove() }
        #expect(try await setup.report(.english).samples == Array(repeating: 0, count: 3_200) + [1])
    }

    @Test func liveRecognitionWorks() async throws {
        let setup = try setUp()
        defer { setup.remove() }
        let live = try await setup.engine.startLive(options: RecognitionOptions(language: .korean))
        live.append(SpeechAudio(samples: [3]))
        live.finish()
        var last = LiveText()
        for try await text in live.updates { last = text }
        #expect(last == LiveText(settled: "0 3"))
    }

    @Test func unloadEndsLiveRecognition() async throws {
        let setup = try setUp()
        defer { setup.remove() }
        let live = try await setup.engine.startLive(options: RecognitionOptions(language: .korean))
        await setup.engine.unload()
        await #expect(throws: SpeechEngineError.engineStopped) { for try await _ in live.updates {} }
    }

    @Test func itWorksAgainAfterACrashAndAfterUnload() async throws {
        let setup = try setUp()
        defer { setup.remove() }
        try await setup.engine.prepare([.english])
        await #expect(throws: SpeechEngineError.engineStopped) { try await setup.report(.english, ["crash"]) }
        let second = try await setup.report(.english)
        #expect(second.history == ["load tinyasr-en-es-it-pt"])
        await setup.engine.unload()
        #expect(!FakeHelper.processExists(second.pid))
        #expect(try await setup.report(.english).pid != second.pid)
    }
}
