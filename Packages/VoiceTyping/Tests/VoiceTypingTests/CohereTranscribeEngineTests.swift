import Foundation
import Testing
@testable import VoiceTyping

@Suite("Cohere Transcribe")
struct CohereTranscribeEngineTests {
    private static let sizes: [(CohereTranscribeEngine.Size, ModelPack)] = [
        (.nano, CohereTranscribeCatalog.nano), (.large, CohereTranscribeCatalog.large),
    ]

    private func engine(_ size: CohereTranscribeEngine.Size, helper: URL?, models: URL? = nil) -> CohereTranscribeEngine {
        let folder = models ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return CohereTranscribeEngine(
            size, helper: helper, store: ModelStore(directory: folder, transport: LocalFolderModelTransport(folder: folder)),
            log: { _ in })
    }

    /// The files by name and size alone, which is all that `isInstalled` looks at.
    private func installedFolder(_ pack: ModelPack) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ModelStore(directory: folder, transport: LocalFolderModelTransport(folder: folder))
        for file in pack.files {
            let url = store.url(of: file, in: pack)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            #expect(FileManager.default.createFile(atPath: url.path, contents: nil))
            // A file of zeros that takes no room on the disk.
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(file.bytes))
            try handle.close()
        }
        return folder
    }

    @Test func theModelsArePinned() throws {
        // The page names these sizes.
        #expect(CohereTranscribeCatalog.nano.downloadBytes == 506_314_924)
        #expect(CohereTranscribeCatalog.large.downloadBytes == 1_547_564_814)
        #expect(CohereTranscribeCatalog.nano.files.map(CohereTranscribeCatalog.role) == ["tokenizer", "weights"])
        #expect(CohereTranscribeCatalog.large.files.map(CohereTranscribeCatalog.role) == ["tokenizer", "weights", "words"])
        for file in CohereTranscribeCatalog.nano.files + CohereTranscribeCatalog.large.files {
            #expect(file.sha256.count == 64)
            let source = try #require(file.sources.first)
            #expect(source.scheme == "https" && source.host == "huggingface.co")
            // A commit, not a branch that can change.
            let version = try #require(source.pathComponents.dropFirst(4).first)
            #expect(version.count == 40 && version.allSatisfy(\.isHexDigit), "\(source)")
        }
    }

    /// They can both be on the Mac, so they must not share a folder or a name.
    @Test func theTwoModelsAreKeptApart() {
        let nano = engine(.nano, helper: nil), large = engine(.large, helper: nil)
        #expect(nano.id != large.id)
        #expect(CohereTranscribeCatalog.nano.id != CohereTranscribeCatalog.large.id)
    }

    @Test func allLanguagesShareOneDownload() async {
        for (size, pack) in Self.sizes {
            let engine = engine(size, helper: nil)
            let shared = engine.installer.languagesSharingDownload(with: .german)
            #expect(Set(shared + [.german]) == Set(engine.features.languages))
            #expect(await engine.installer.state(of: .german) == .notInstalled(downloadBytes: pack.downloadBytes))
        }
    }

    @Test func aBuildWithoutTheHelperSaysSo() async {
        let engine = engine(.nano, helper: nil)
        #expect(!engine.isAvailable)
        await #expect(throws: SpeechEngineError.engineUnavailable) {
            try await engine.transcribe(SpeechAudio(samples: [1]), options: .init(language: .english))
        }
    }

    @Test func itSaysWhatItCanDo() {
        for (size, _) in Self.sizes {
            let features = engine(size, helper: nil).features
            #expect(features.allowsSeveralLanguages && !features.detectsLanguage)
            #expect(features.modes == [.live, .recording] && features.repeatsForLive)
            #expect(features.usesHotWords && features.hotWordLimit == nil)
        }
    }

    /// The stand-in for the helper answers with what it got, so this shows what the real one is sent.
    @Test func theHelperGetsTheSoundAndTheWords() async throws {
        for (size, pack) in Self.sizes { try await checkWhatTheHelperGets(size, pack) }
    }

    private func checkWhatTheHelperGets(_ size: CohereTranscribeEngine.Size, _ pack: ModelPack) async throws {
        let folder = try installedFolder(pack)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = engine(size, helper: FakeHelper.program, models: folder)
        let answer = try await engine.transcribe(
            SpeechAudio(samples: [1, 2, 3]), options: .init(language: .german, hotWords: ["ClickMic"]))
        let report = try #require(try JSONSerialization.jsonObject(with: Data(answer.text.utf8)) as? [String: Any])
        #expect(report["samples"] as? [Int] == [1, 2, 3])
        #expect(report["hotWords"] as? [String] == ["ClickMic"])
        #expect(report["language"] as? String == "de")
        await engine.unload()
    }

    // MARK: - With the real program

    /// CLICKMIC_COHERE_HELPER, CLICKMIC_COHERE_MODEL (the folder with the files of one model), CLICKMIC_SPEECH_WAV.
    private static let environment = ProcessInfo.processInfo.environment
    private static var hasRealModel: Bool { environment["CLICKMIC_COHERE_HELPER"] != nil }

    @MainActor
    private func withRealEngine(_ body: @MainActor (CohereTranscribeEngine) async throws -> Void) async throws {
        let models = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: models) }
        let source = URL(fileURLWithPath: try #require(Self.environment["CLICKMIC_COHERE_MODEL"]))
        let (size, pack) = try #require(Self.sizes.first { _, pack in
            pack.files.allSatisfy { FileManager.default.fileExists(atPath: source.appendingPathComponent($0.name).path) }
        })
        let store = ModelStore(directory: models, transport: LocalFolderModelTransport(folder: models))
        for file in pack.files {
            let link = store.url(of: file, in: pack), source = source.appendingPathComponent(file.name)
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A hard link, because the store does not accept symbolic links.
            do { try FileManager.default.linkItem(at: source, to: link) }
            catch { try FileManager.default.copyItem(at: source, to: link) }
        }
        let engine = engine(
            size, helper: URL(fileURLWithPath: try #require(Self.environment["CLICKMIC_COHERE_HELPER"])), models: models)
        try await engine.prepare([.english])
        try await body(engine)
        await engine.unload()
    }

    private func sound(_ name: String) throws -> SpeechAudio {
        let folder = URL(fileURLWithPath: try #require(Self.environment["CLICKMIC_SPEECH_WAV"]))
        // The sound is all that follows the word "data" and the length after it.
        let data = try Data(contentsOf: folder.appendingPathComponent("\(name).wav"))
        let start = try #require(data.range(of: Data("data".utf8))).upperBound + 4
        return SpeechAudio(samples: data[start...].withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) })
    }

    @Test(.enabled(if: hasRealModel), .timeLimit(.minutes(2)))
    func realSoundBecomesText() async throws {
        try await withRealEngine { (engine: CohereTranscribeEngine) async throws in
            func text(_ name: String, _ language: SpeechLanguage) async throws -> String {
                try await engine.transcribe(sound(name), options: .init(language: language)).text
            }
            #expect(try await text("en1", .english).contains("release plan"))
            #expect(try await text("zh1", .english).contains("发布计划"))
            #expect(try await text("tw1", .traditionalChinese).contains("開個會"))
            #expect(try await text("silence", .english).isEmpty)
        }
    }

    /// Speaks at normal speed and prints when words appear. `live1` is a text of a quarter of a minute.
    @MainActor
    @Test(.enabled(if: hasRealModel), .timeLimit(.minutes(2)))
    func realWordsAppearWhileSomeoneSpeaks() async throws {
        try await withRealEngine { (engine: CohereTranscribeEngine) async throws in
            let samples = try sound("live1").samples
            @MainActor func speak(_ mode: RecognitionMode, inRealTime: Bool) async -> (text: String, seen: [TimeInterval]) {
                let session = VoiceTypingSession(
                    engine: engine, configuration: VoiceTypingConfiguration(mode: mode, languages: [.english]))
                var seen: [TimeInterval] = [], last = ""
                let start = ContinuousClock.now
                session.onChange = {
                    let text = $0.text.settled + $0.text.open
                    guard text != last else { return }
                    last = text
                    let time = start.duration(to: .now) / .seconds(1)
                    seen.append(time)
                    if inRealTime { print(String(format: "  %5.2f s  ", time) + text.suffix(70)) }
                }
                session.start()
                for (index, position) in stride(from: 0, to: samples.count, by: 240).enumerated() {
                    session.append(Array(samples[position..<min(position + 240, samples.count)]))
                    if inRealTime { try? await Task.sleep(until: start + .milliseconds(15 * (index + 1))) }
                }
                return (await session.finish().text, seen)
            }
            let live = await speak(.live, inRealTime: true)
            print("  \(live.seen.count) changes in \(samples.count / 16_000) s")
            #expect(live.seen.count > 8)
            #expect(try #require(live.seen.first) < 2.5)
            #expect(live.text == (await speak(.recording, inRealTime: false)).text)
        }
    }
}
