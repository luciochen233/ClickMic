import AVFoundation
import Foundation
import Speech
import Testing
@testable import VoiceTyping

@Suite("Apple Speech")
struct AppleSpeechEngineTests {
    @Test func theRegionOfThePersonComesFirst() {
        func candidates(_ language: SpeechLanguage, _ locale: String) -> [String] {
            AppleSpeechEngine.candidates(for: language, near: Locale(identifier: locale))
        }
        #expect(candidates(.english, "en_GB") == ["en_GB", "en_US"])
        #expect(candidates(.english, "de_DE") == ["en_US"])
        #expect(candidates(.german, "de_AT") == ["de_AT", "de_DE"])
        #expect(candidates(.german, "de_DE") == ["de_DE"])
        #expect(candidates(.brazilianPortuguese, "pt_PT") == ["pt_BR"])
        #expect(candidates(.simplifiedChinese, "zh_Hant_TW") == ["zh_CN"])
        #expect(candidates(.traditionalChinese, "zh_Hans_CN") == ["zh_TW"])
    }

    @Test func theLanguageInUseKeepsItsPlace() {
        func unneeded(_ reserved: [String], _ wanted: String, inUse: String? = nil) -> Int? {
            AppleSpeechInstaller.unneeded(reserved, wanted: [wanted], inUse: inUse, limit: 3)
        }
        #expect(unneeded(["en-US", "de-DE"], "fr-FR") == nil)
        #expect(unneeded(["en-US", "de-DE", "fr-FR"], "fr-FR") == nil)
        #expect(unneeded(["en-US", "de-DE", "fr-FR"], "ja-JP") == 0)
        #expect(unneeded(["en-US", "de-DE", "fr-FR"], "ja-JP", inUse: "en-US") == 1)
    }

    /// macOS knows no English for Germany, and then answers with any other one.
    @Test func aRegionWithoutItsOwnVariantGetsTheUsualOne() async throws {
        guard #available(macOS 26, *), SpeechTranscriber.isAvailable else { return }
        for _ in 0..<5 {
            for (language, region, expected) in [
                (SpeechLanguage.english, "en_DE", "US"), (.english, "en_GB", "GB"), (.german, "de_LU", "DE"), (.spanish, "es_AR", "ES"),
                (.simplifiedChinese, "en_DE", "CN"), (.traditionalChinese, "zh_Hans_CN", "TW"), (.brazilianPortuguese, "pt_PT", "BR"),
            ] {
                let transcriber = try await AppleSpeech.transcriber(for: language, near: Locale(identifier: region), live: true)
                #expect(transcriber.selectedLocales.map(\.region?.identifier) == [expected])
            }
        }
    }

    @Test func errorsOfTheDownloadAreUnderstood() {
        func error(_ domain: String, _ code: Int, under underlying: NSError? = nil) -> NSError {
            NSError(domain: domain, code: code, userInfo: underlying.map { [NSUnderlyingErrorKey: $0] } ?? [:])
        }
        func result(_ error: NSError, isCancelled: Bool = false) -> LanguageInstallError {
            AppleSpeechInstaller.installError(from: error, isCancelled: isCancelled)
        }
        #expect(result(error("Assets", 3, under: error(NSURLErrorDomain, NSURLErrorNotConnectedToInternet))) == .offline)
        #expect(result(error(NSURLErrorDomain, NSURLErrorBadServerResponse)) == .server)
        #expect(result(error(NSPOSIXErrorDomain, Int(ENOSPC))) == .diskFull(neededBytes: 0))
        #expect(result(error(NSCocoaErrorDomain, NSUserCancelledError)) == .cancelled)
        #expect(result(error("Assets", 3), isCancelled: true) == .cancelled)
        #expect(result(error("Assets", 3)) == .failed("Assets 3"))
    }

    @Test func soundKeepsItsLengthInAnotherFormat() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let feed = try AudioFeed(format: format)
        let sound = (0..<1_600).map { Int16(sin(Double($0) * 0.2) * 8_000) }
        let frames = (0..<20).compactMap { _ in feed.buffer(for: sound) }.reduce(0) { $0 + Int($1.frameLength) }
        // The converter holds back a few samples until more sound comes.
        #expect(abs(frames - 20 * 4_800) < 200)
        #expect(feed.buffer(for: []) == nil)
    }

    @Test func soundInTheSameFormatIsPassedOn() throws {
        let buffer = try #require(AudioFeed(format: AudioFeed.sourceFormat).buffer(for: [1, -2, 3]))
        #expect(buffer.frameLength == 3)
        #expect(buffer.int16ChannelData?[0][1] == -2)
    }
}

/// With the real recognizer. Needs macOS 26, its English language, and CLICKMIC_SPEECH_WAV: a folder with en1.wav and silence.wav.
@Suite("Apple Speech with real sound", .serialized, .enabled(if: RealAppleSpeech.isReady), .timeLimit(.minutes(1)))
struct RealAppleSpeechTests {
    private let engine = AppleSpeechEngine(locale: Locale(identifier: "en_US"))

    @Test func englishIsReadyAndNeedsNoDownload() async throws {
        #expect(engine.isAvailable)
        #expect(await engine.installer.state(of: .english) == .installed(bytes: nil))
        if case .installed = await engine.installer.state(of: SpeechLanguage("tlh")) { Issue.record("Klingon is installed") }
        await #expect(throws: SpeechEngineError.languageNotSupported(SpeechLanguage("tlh"))) {
            try await engine.transcribe(SpeechAudio(samples: [0]), options: .init(language: SpeechLanguage("tlh")))
        }
    }

    @Test func aRecordingBecomesText() async throws {
        let text = try await engine.transcribe(RealAppleSpeech.sound("en1"), options: .init(language: .english)).text
        #expect(text.contains("release plan"))
        #expect(!text.hasPrefix(" "))
        #expect(try await engine.transcribe(RealAppleSpeech.sound("silence"), options: .init(language: .english)).text == "")
        #expect(try await engine.transcribe(SpeechAudio(), options: .init(language: .english)).text == "")
    }

    @Test func liveTextGrowsAndIsSettledAtTheEnd() async throws {
        let live = try await engine.startLive(options: .init(language: .english))
        let sound = try RealAppleSpeech.sound("en1")
        for start in stride(from: 0, to: sound.samples.count, by: 240) {
            live.append(SpeechAudio(samples: Array(sound.samples[start..<min(start + 240, sound.samples.count)])))
        }
        live.finish()
        live.append(sound)
        var updates: [LiveText] = []
        for try await update in live.updates { updates.append(update) }
        #expect(updates.count > 2)
        #expect(updates.last?.open == "")
        #expect(updates.last?.settled.contains("release plan") == true)
    }

    @Test func cancelEndsAtOnce() async throws {
        let live = try await engine.startLive(options: .init(language: .english))
        live.append(try RealAppleSpeech.sound("en1"))
        live.cancel()
        live.finish()
        for try await _ in live.updates {}
        try await engine.prepare([.english])
        await engine.unload()
    }

    /// The same steps as in the app, with the person's words.
    @Test(arguments: RecognitionMode.allCases)
    @MainActor func aSessionWritesDownWhatWasSaid(mode: RecognitionMode) async throws {
        let sound = try RealAppleSpeech.sound("en1")
        let session = VoiceTypingSession(engine: engine, configuration: VoiceTypingConfiguration(
            mode: mode, languages: [.english],
            vocabulary: Vocabulary(entries: [VocabularyEntry(word: "launch plan", misheard: ["release plan"])])
        ))
        session.start()
        for start in stride(from: 0, to: sound.samples.count, by: 3_200) {
            session.append(Array(sound.samples[start..<min(start + 3_200, sound.samples.count)]))
            try await Task.sleep(for: .milliseconds(20))
        }
        let result = await session.finish()
        #expect(result.error == nil)
        #expect(result.text.contains("launch plan"), "\(result.text)")
        #expect(result.language == .english)
    }

    @Test func aCancelledTaskDoesNotReturnText() async throws {
        let sound = try RealAppleSpeech.sound("en1")
        let task = Task { try await engine.transcribe(sound, options: .init(language: .english)) }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
    }
}

private enum RealAppleSpeech {
    static let folder = ProcessInfo.processInfo.environment["CLICKMIC_SPEECH_WAV"].map { URL(fileURLWithPath: $0) }
    static var isReady: Bool { folder != nil }

    static func sound(_ name: String) throws -> SpeechAudio {
        let file = try AVAudioFile(
            forReading: #require(folder).appendingPathComponent("\(name).wav"),
            commonFormat: .pcmFormatInt16, interleaved: true
        )
        let buffer = try #require(AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)
        ))
        try file.read(into: buffer)
        return SpeechAudio(samples: Array(UnsafeBufferPointer(
            start: buffer.int16ChannelData?[0], count: Int(buffer.frameLength)
        )))
    }
}
