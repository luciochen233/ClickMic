import Foundation
import Testing
@testable import VoiceTyping

@Suite("Qwen3-ASR")
struct Qwen3ASREngineTests {
    private func engine(helper: URL?, models: URL? = nil) -> Qwen3ASREngine {
        let folder = models ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return Qwen3ASREngine(
            helper: helper, store: ModelStore(directory: folder, transport: LocalFolderModelTransport(folder: folder)),
            log: { _ in })
    }

    @Test func theModelIsPinned() throws {
        let pack = Qwen3ASRCatalog.pack
        #expect(Set(pack.files.map(\.name)) == ["config.json", "vocab.json", "merges.txt", "model.safetensors"])
        for file in pack.files {
            #expect(file.sha256.count == 64)
            #expect(file.sources.allSatisfy { $0.scheme == "https" && $0.host == "huggingface.co" })
            #expect(file.sources.allSatisfy { $0.path.contains(Qwen3ASRCatalog.revision) })
        }
    }

    @Test func allLanguagesShareOneDownload() async {
        let engine = engine(helper: nil)
        let shared = engine.installer.languagesSharingDownload(with: .german)
        #expect(Set(shared + [.german]) == Set(engine.features.languages))
        #expect(await engine.installer.state(of: .german) == .notInstalled(downloadBytes: Qwen3ASRCatalog.pack.downloadBytes))
    }

    @Test func aBuildWithoutTheHelperSaysSo() async {
        let engine = engine(helper: nil)
        #expect(!engine.isAvailable)
        await #expect(throws: SpeechEngineError.engineUnavailable) {
            try await engine.transcribe(SpeechAudio(samples: [1]), options: .init(language: .english))
        }
    }

    @Test func severalLanguagesNeedNoDetection() {
        let features = engine(helper: nil).features
        #expect(features.allowsSeveralLanguages && !features.detectsLanguage)
        #expect(features.modes == [.recording])
    }

    @Test func theTextShowsItsLanguage() {
        func language(_ text: String, chinese: SpeechLanguage = .simplifiedChinese) -> SpeechLanguage? {
            Qwen3ASREngine.language(of: text, chinese: chinese)
        }
        #expect(language("Let us move the meeting to tomorrow morning.") == .english)
        #expect(language("Wir verschieben die Besprechung auf morgen früh.") == .german)
        #expect(language("Vamos mudar a reunião para amanhã de manhã, você concorda?") == .brazilianPortuguese)
        #expect(language("明日の朝に会議をしましょう。") == .japanese)
        #expect(language("내일 아침에 회의를 합시다.") == .korean)
        #expect(language("我们明天早上开个会。") == .simplifiedChinese)
        #expect(language("我們明天早上開個會。", chinese: .traditionalChinese) == .traditionalChinese)
        #expect(language("我们明天早上开个会。", chinese: .traditionalChinese) == .traditionalChinese)
        #expect(language("") == nil)
        #expect(language("12.5") == nil)
    }

    @Test func aFewForeignWordsDoNotChangeTheLanguage() {
        func language(_ text: String) -> SpeechLanguage? { Qwen3ASREngine.language(of: text, chinese: .simplifiedChinese) }
        #expect(language("帮我把这个 function 改成 async，然后提交一个 pull request。") == .simplifiedChinese)
        #expect(language("打开 GitHub") == .simplifiedChinese)
        #expect(language("この function を async に変えてください。") == .japanese)
        #expect(language("이 function을 async로 바꿔 주세요.") == .korean)
        #expect(language("Let's take the train to 北京 tomorrow morning.") == .english)
    }

    /// With the real program: CLICKMIC_QWEN_HELPER, CLICKMIC_QWEN_MODEL (the folder with the four files), CLICKMIC_SPEECH_WAV.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CLICKMIC_QWEN_HELPER"] != nil), .timeLimit(.minutes(2)))
    func realSoundBecomesText() async throws {
        let environment = ProcessInfo.processInfo.environment
        let models = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: models) }
        let pack = Qwen3ASRCatalog.pack
        let store = ModelStore(directory: models, transport: LocalFolderModelTransport(folder: models))
        for file in pack.files {
            let link = store.url(of: file, in: pack)
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A hard link, because the store does not accept symbolic links.
            let source = URL(fileURLWithPath: try #require(environment["CLICKMIC_QWEN_MODEL"])).appendingPathComponent(file.name)
            do { try FileManager.default.linkItem(at: source, to: link) }
            catch { try FileManager.default.copyItem(at: source, to: link) }
        }
        let engine = engine(helper: URL(fileURLWithPath: environment["CLICKMIC_QWEN_HELPER"]!), models: models)
        func text(_ name: String, _ language: SpeechLanguage, _ words: [String] = []) async throws -> String {
            let file = URL(fileURLWithPath: try #require(environment["CLICKMIC_SPEECH_WAV"])).appendingPathComponent("\(name).wav")
            // The sound is all that follows the word "data" and the length after it.
            let data = try Data(contentsOf: file)
            let start = try #require(data.range(of: Data("data".utf8))).upperBound + 4
            let samples = data[start...].withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            return try await engine.transcribe(
                SpeechAudio(samples: samples), options: .init(language: language, hotWords: words)).text
        }
        try await engine.prepare([.english])
        #expect(try await text("en2", .english, ["ClickMic"]).contains("ClickMic"))
        #expect(try await text("zh1", .english).contains("发布计划"))
        #expect(try await text("tw1", .traditionalChinese).contains("開個會"))
        #expect(try await text("silence", .english, ["ClickMic"]).isEmpty)
        await engine.unload()
    }
}
