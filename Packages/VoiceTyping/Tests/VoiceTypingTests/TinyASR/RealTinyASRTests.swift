import AVFoundation
import Foundation
import Testing
@testable import VoiceTyping

private let environment = ProcessInfo.processInfo.environment
private let helper = environment["CLICKMIC_TINYASR_HELPER"].map { URL(fileURLWithPath: $0) }
private let models = environment["CLICKMIC_TINYASR_MODELS"].map { URL(fileURLWithPath: $0) }

/// The real helper and models with the voices of macOS. To run it, set CLICKMIC_TINYASR_HELPER to the program and
/// CLICKMIC_TINYASR_MODELS to a folder with the unpacked models. The voices are written to files and never heard.
@Suite(.serialized, .enabled(if: helper != nil && models != nil))
final class RealTinyASRTests {
    private struct Sentence {
        let language: SpeechLanguage
        /// In ASCII: `Process` takes accents apart, and `say` then quietly uses another voice.
        let voice: String
        let text: String
        /// Words that have to be understood.
        let words: [String]
    }

    private static let sentences = [
        Sentence(language: .english, voice: "Samantha",
                 text: "Let's meet at three o'clock this afternoon to talk about the release plan.",
                 words: ["afternoon", "release plan"]),
        Sentence(language: .german, voice: "Anna",
                 text: "Heute Nachmittag besprechen wir den neuen Plan. Bitte bringt eure Notizen mit.",
                 words: ["Nachmittag", "Notizen"]),
        Sentence(language: .spanish, voice: "Paulina",
                 text: "Esta tarde hablaremos del nuevo plan. Por favor, traigan sus notas.",
                 words: ["tarde", "notas"]),
        Sentence(language: .french, voice: "Thomas",
                 text: "Cet après-midi, nous parlerons du nouveau plan. Apportez vos notes.",
                 words: ["après-midi", "notes"]),
        Sentence(language: .brazilianPortuguese, voice: "Luciana",
                 text: "Hoje à tarde vamos falar sobre o novo plano. Tragam suas anotações.",
                 words: ["tarde", "anotações"]),
        Sentence(language: .japanese, voice: "Kyoko", text: "今日の午後に会議をします。資料を準備してください。",
                 words: ["会議", "資料"]),
        Sentence(language: .korean, voice: "Yuna", text: "오늘 오후에 회의를 합니다. 자료를 준비해 주세요.",
                 words: ["회의", "자료"]),
        Sentence(language: .simplifiedChinese, voice: "Tingting", text: "今天下午我们讨论一下新版本的发布计划。",
                 words: ["下午", "计划"]),
        Sentence(language: .traditionalChinese, voice: "Meijia", text: "今天下午我們討論一下新版本的發佈計劃。",
                 words: ["下午", "討論"]),
    ]

    private let folder: URL
    private let engine: TinyASREngine
    private let log = FakeHelper.Log()

    init() throws {
        let helper = try #require(helper), models = try #require(models)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ModelStore(directory: folder, transport: NoTransport())
        // Copies take no room on an APFS disk.
        for pack in Set([TinyASRCatalog.common] + TinyASRCatalog.languages.compactMap(TinyASRCatalog.pack)) {
            for file in pack.files {
                let target = store.url(of: file, in: pack)
                try FileManager.default.createDirectory(
                    at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: models.appendingPathComponent(file.name), to: target)
            }
        }
        engine = TinyASREngine(helper: helper, store: store, log: { [log] in log.add($0) })
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    private struct NoTransport: ModelTransport {
        func download(_: URL, expectedBytes: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
            throw LanguageInstallError.offline
        }
    }

    private func speak(_ text: String, voice: String) throws -> SpeechAudio {
        let file = folder.appendingPathComponent("speech.wav")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", file.path, "--data-format=LEI16@16000", text]
        try say.run()
        say.waitUntilExit()
        try #require(say.terminationStatus == 0, "The voice \(voice) is missing")
        let source = try AVAudioFile(forReading: file, commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = try #require(AVAudioPCMBuffer(
            pcmFormat: source.processingFormat, frameCapacity: AVAudioFrameCount(source.length)))
        try source.read(into: buffer)
        let samples = try #require(buffer.int16ChannelData)
        return SpeechAudio(samples: Array(UnsafeBufferPointer(start: samples[0], count: Int(buffer.frameLength))))
    }

    private func expect(_ words: [String], in text: String, _ language: SpeechLanguage) {
        for word in words {
            #expect(text.localizedCaseInsensitiveContains(word), "\(language.rawValue): \(text)")
        }
    }

    @Test func everyLanguageIsRecognizedInBothModes() async throws {
        for sentence in Self.sentences {
            let audio = try speak(sentence.text, voice: sentence.voice)
            let options = RecognitionOptions(language: sentence.language)
            let result = try await engine.transcribe(audio, options: options)
            expect(sentence.words, in: result.text, sentence.language)

            let live = try await engine.startLive(options: options)
            for start in stride(from: 0, to: audio.samples.count, by: 1_600) {
                live.append(SpeechAudio(samples: Array(audio.samples[start...].prefix(1_600))))
            }
            live.finish()
            var last = LiveText()
            for try await text in live.updates { last = text }
            expect(sentence.words, in: last.settled, sentence.language)
            #expect(last.open.isEmpty)
        }
        #expect(!log.lines.contains { $0.contains("ended with") })
    }

    /// In recording mode the sound can be cut right before the first word.
    @Test func aSuddenStartLosesNoWords() async throws {
        for (language, voice, text, word) in [
            (SpeechLanguage.brazilianPortuguese, "Luciana", "Abra a janela.", "janela"),
            (.japanese, "Kyoko", "窓を開けてください。ここはとても暑いです。", "窓"),
        ] {
            let samples = try speak(text, voice: voice).samples
            let start = try #require(samples.firstIndex { abs(Int($0)) > 200 })
            let audio = SpeechAudio(samples: Array(samples[max(0, start - 800)...]))
            let options = RecognitionOptions(language: language)
            expect([word], in: try await engine.transcribe(audio, options: options).text, language)
        }
    }

    @Test func theSpokenLanguageIsDetected() async throws {
        let languages = TinyASRCatalog.languages
        try await engine.prepare(languages)
        for sentence in Self.sentences where sentence.language != .traditionalChinese {
            let audio = try speak(sentence.text, voice: sentence.voice)
            let heard = try await engine.detectLanguage(in: audio, among: languages)
            #expect(heard == sentence.language, "\(sentence.language.rawValue) was heard as \(heard?.rawValue ?? "-")")
        }
        let silence = SpeechAudio(samples: Array(repeating: 0, count: 32_000))
        #expect(try await engine.detectLanguage(in: silence, among: languages) == nil)
        #expect(try await engine.transcribe(silence, options: RecognitionOptions(language: .english)).text.isEmpty)
    }

    @Test func hotWordsAreExpected() async throws {
        let audio = try speak("Open the settings of Click Mic and choose a language.", voice: "Samantha")
        var options = RecognitionOptions(language: .english)
        #expect(try await !engine.transcribe(audio, options: options).text.contains("ClickMic"))
        options.hotWords = ["ClickMic", "巧麦"]
        #expect(try await engine.transcribe(audio, options: options).text.contains("ClickMic"))
        let live = try await engine.startLive(options: options)
        live.append(audio)
        live.finish()
        var last = LiveText()
        for try await text in live.updates { last = text }
        #expect(last.settled.contains("ClickMic"), "\(last.settled)")
    }

    @Test func itComesBackAfterTheHelperWasKilled() async throws {
        let audio = try speak("Good morning.", voice: "Samantha")
        let options = RecognitionOptions(language: .english)
        let live = try await engine.startLive(options: options)
        live.append(audio)
        try killHelper()
        await #expect(throws: SpeechEngineError.engineStopped) { for try await _ in live.updates {} }
        expect(["morning"], in: try await engine.transcribe(audio, options: options).text, .english)
        await engine.unload()
        #expect(try helperProcess() == nil)
    }

    private func helperProcess() throws -> Int32? {
        let list = Process()
        let output = Pipe()
        list.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        list.arguments = ["-P", String(getpid()), try #require(helper).lastPathComponent]
        list.standardOutput = output
        try list.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func killHelper() throws { kill(try #require(try helperProcess()), SIGKILL) }
}
