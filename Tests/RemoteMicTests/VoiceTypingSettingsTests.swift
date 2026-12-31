import Foundation
import Testing
import VoiceTyping
@testable import RemoteMic

@Suite struct VoiceTypingSettingsTests {
    // MARK: Languages

    private func languages(first appLanguage: String, mac: [String] = []) -> [SpeechLanguage] {
        SpeechLanguage.suggestedFirst(
            TinyASRCatalog.languages, appLanguage: Locale(identifier: appLanguage), macLanguages: mac
        )
    }

    @Test func aListOfLanguagesNamesEachOnlyOnce() {
        let names = SpeechLanguage.names(TinyASRCatalog.languages, in: Locale(identifier: "en"))
        #expect(names == "English, German, Spanish, French, Portuguese, Japanese, Korean, and Chinese")
    }

    @Test func aListThatIsTooLongForTheRecognizerSaysSo() throws {
        let suite = "VoiceTypingSettingsTests.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suite))
        defer { TestUserDefaults.cleanupForTesting(suite) }
        let localization = LocalizationStore(
            settings: AppSettings(defaults: defaults), resourceBundle: RemoteMicResourceBundle.mainOrDevelopment)
        func detail(_ count: Int, limit: Int?, usesHotWords: Bool = true) -> String {
            VoiceTypingWords.detail(
                for: Vocabulary(entries: (0..<count).map { VocabularyEntry(word: "Word \($0)") }),
                features: SpeechEngineFeatures(
                    languages: [.english], modes: [.recording], usesHotWords: usesHotWords, detectsLanguage: false, hotWordLimit: limit),
                using: localization)
        }
        #expect(detail(41, limit: 40).contains("40"))
        #expect(detail(40, limit: 40) == localization.text("voice_typing.words.detail"))
        #expect(detail(200, limit: nil) == localization.text("voice_typing.words.detail"))
        #expect(detail(41, limit: 40, usesHotWords: false) == localization.text("voice_typing.words.detail_corrections"))
    }

    @Test func theLanguageOfTheAppIsSuggestedFirst() {
        for language in TinyASRCatalog.languages {
            let sorted = languages(first: language.rawValue)
            #expect(sorted.first == language)
            #expect(Set(sorted) == Set(TinyASRCatalog.languages))
            #expect(sorted.count == TinyASRCatalog.languages.count)
        }
        #expect(languages(first: "de").dropFirst().prefix(2) == [.english, .spanish])
    }

    @Test func aLanguageOfThisMacStandsInForAnAppLanguageThatCannotBeRecognized() {
        #expect(languages(first: "it", mac: ["it-IT", "ja-JP", "de-DE"]).first == .japanese)
        #expect(languages(first: "nl", mac: ["zh-Hant-TW"]).first == .traditionalChinese)
        #expect(languages(first: "nl", mac: ["sv-SE"]) == TinyASRCatalog.languages)
        #expect(SpeechLanguage.suggestedFirst([], appLanguage: Locale(identifier: "de")).isEmpty)
    }

    @Test func everyLanguageHasAName() {
        for language in TinyASRCatalog.languages {
            #expect(language.nativeName != language.rawValue)
            #expect(language.name(in: Locale(identifier: "fr")) != language.rawValue)
        }
        #expect(SpeechLanguage.french.nativeName == "Français")
        #expect(SpeechLanguage.french.name(in: Locale(identifier: "es")) == "francés")
        #expect(SpeechLanguage.french.name(in: Locale(identifier: "es"), atStart: true) == "Francés")
    }

    @Test @MainActor func sizesHaveNoPartsOfAMegabyte() {
        let localization = localizationStore(.english)
        #expect(localization.size(38_016_714) == "38 MB")
        #expect(localization.size(38_600_000) == "39 MB")
        #expect(localization.size(2_300_000) == "2.3 MB")
    }

    @MainActor private func library(_ scenario: ScreenshotSpeechEngine.Scenario) async -> SpeechLanguageLibrary {
        let library = SpeechLanguageLibrary(engine: ScreenshotSpeechEngine(scenario))
        await library.refresh()
        return library
    }

    @MainActor private func wait(until isTrue: () -> Bool) async throws {
        for _ in 0..<500 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isTrue())
    }

    @Test @MainActor func theQuestionBeforeRemovingNamesWhatGoesWithIt() async {
        let library = await library(.installed)
        #expect(library.installedTogether(with: .english) == [.spanish, .brazilianPortuguese])
        #expect(library.installedTogether(with: .german) == [.french])
        #expect(library.installedTogether(with: .japanese).isEmpty)
        #expect(await self.library(.empty).installedTogether(with: .english).isEmpty)
    }

    @Test @MainActor func aDownloadShowsOnEveryLanguageItBrings() async throws {
        let library = await library(.downloading)
        #expect(library.downloading == nil)
        library.install(.english)
        #expect(library.downloading == .english)
        #expect(library.download(bringing: .spanish) == .english)
        #expect(library.download(bringing: .english) == nil)
        #expect(library.download(bringing: .german) == nil)
        try await wait { library.states[.english] == .installing(progress: 0.42) }

        library.cancelInstall(of: .english)
        try await wait { library.downloading == nil }
        #expect(library.download(bringing: .spanish) == nil)
        #expect(library.errors.isEmpty)
    }

    @Test @MainActor func aFailedDownloadCanBeTriedAgain() async throws {
        let library = await library(.error)
        library.install(.english)
        try await wait { library.errors[.english] == .offline }
        #expect(!library.isInstalled(.english))
        library.install(.english)
        #expect(library.errors[.english] == nil)
        library.cancelInstall(of: .english)
    }

    @Test @MainActor func anOldAnswerDoesNotBringARemovedLanguageBack() async throws {
        let engine = HesitantEngine()
        let library = SpeechLanguageLibrary(engine: engine)
        await library.refresh()
        #expect(library.isInstalled(.japanese))

        engine.hold(.japanese)
        let slowRefresh = Task { await library.refresh() }
        try await wait { engine.isHolding }
        library.remove(.japanese)
        try await wait { !library.isInstalled(.japanese) }
        engine.release()
        await slowRefresh.value
        #expect(!library.isInstalled(.japanese))
        #expect(library.isInstalled(.english))
    }

    @Test @MainActor func everyDownloadErrorHasItsOwnText() {
        let localization = localizationStore(.english)
        let errors: [LanguageInstallError] = [
            .offline, .server, .damaged, .diskFull(neededBytes: 80_000_000), .failed("reason"),
        ]
        let texts = errors.map { $0.text(using: localization) }
        #expect(Set(texts).count == errors.count)
        #expect(texts[3].contains("80 MB"))
        #expect(!texts[4].contains("reason"))
    }

    // MARK: Words

    @Test func wordsAreTidiedAndComeNewestFirst() {
        var words = Vocabulary()
        words.add("  Claude   Code ", replacing: "cloud code, clod code，Cloud Code; ,")
        words.add("ClickMic", replacing: "")
        words.add("   ", replacing: "nothing")
        #expect(words.entries.map(\.word) == ["ClickMic", "Claude Code"])
        #expect(words.entries[1].misheard == ["cloud code", "clod code"])
        words.add(String(repeating: "a", count: 500), replacing: "")
        #expect(words.entries[0].word.count == Vocabulary.maximumLength)
    }

    @Test func aListOfWordsBecomesSeveralEntries() {
        var words = Vocabulary()
        words.add("Rust, Claude Code、小米", replacing: " ")
        #expect(words.entries.map(\.word) == ["Rust", "Claude Code", "小米"])
        #expect(words.entries.allSatisfy { $0.misheard.isEmpty })
        words.add("Meier, Anna", replacing: "maier anna")
        #expect(words.entries.first == words.entries.first { $0.word == "Meier, Anna" })
        #expect(words.entries.count == 4)
    }

    @Test func aWordIsOnlyThereOnce() {
        var words = Vocabulary()
        words.add("Clickmic", replacing: "click mike")
        words.add("Xiaomi", replacing: "")
        words.add("ClickMic", replacing: "klick mic, click mike, ClickMic")
        #expect(words.entries.map(\.word) == ["ClickMic", "Xiaomi"])
        #expect(words.entries[0].misheard == ["click mike", "klick mic"])
    }

    @Test func aFullListStillTakesCorrections() {
        var words = Vocabulary(entries: (0..<Vocabulary.maximumEntries).map { VocabularyEntry(word: "word \($0)") })
        #expect(words.isFull)
        words.add("one more", replacing: "")
        #expect(words.entries.count == Vocabulary.maximumEntries)
        words.add("word 7", replacing: "ward 7")
        #expect(words.entries.count == Vocabulary.maximumEntries)
        #expect(words.entries.first?.misheard == ["ward 7"])
    }

    @Test func aWordCanBeChangedInPlace() throws {
        var words = Vocabulary()
        words.add("Clod", replacing: "")
        let id = try #require(words.entries.first?.id)
        #expect(words.change(id, to: "Claude", replacing: "clod")?.word == "Claude")
        #expect(words.entries == [VocabularyEntry(id: id, word: "Claude", misheard: ["clod"])])
        #expect(words.change(id, to: "  ", replacing: "")?.word == "Claude")
        #expect(words.entries.first?.misheard == [])
        #expect(words.change(UUID(), to: "x", replacing: "") == nil)
    }

    // MARK: Texts

    @Test func everyProblemHasAShortText() throws {
        let problems: [BuiltInVoiceTyping.Problem] = [
            .noLanguage, .copiedInstead, .noPermission, .secureField, .nothingHeard, .engine(.engineUnavailable),
            .engine(.languageNotInstalled(.english)),
            .engine(.languageNotSupported(.english)), .engine(.engineStopped), .engine(.timedOut), .engine(.failed("")),
        ]
        for (language, texts) in try allTexts() {
            for problem in problems {
                let text = try #require(texts[problem.textKey], "\(language) \(problem.textKey)")
                // With the name of a permission in it, a text can take two lines.
                #expect(text.count <= (problem == .noPermission ? 90 : 60), "\(language) \(problem.textKey)")
            }
        }
        #expect(Set(problems.map(\.textKey)).count == 7)
    }

    @Test func everyEngineHasItsTexts() throws {
        for (language, texts) in try allTexts() {
            for engine in [SpeechEngineID.tinyASR, .appleSpeech, .qwen3ASR, .cohereTranscribeNano, .cohereTranscribe2] {
                for part in ["name", "detail", "download"] {
                    #expect(texts[engine.textKey(part)] != nil, "\(language) \(engine.textKey(part))")
                }
            }
            for mode in RecognitionMode.allCases {
                #expect(texts["voice_typing.mode.\(mode.rawValue).title"] != nil, "\(language)")
                #expect(texts["voice_typing.mode.\(mode.rawValue).detail"] != nil, "\(language)")
            }
        }
    }
}

/// Looks up one language, but does not tell the answer until it may.
private final class HesitantEngine: SpeechEngine, SpeechLanguageInstaller, @unchecked Sendable {
    private let engine = ScreenshotSpeechEngine(.installed)
    private let lock = NSLock()
    private var languageToHold: SpeechLanguage?
    private var holds = false

    func hold(_ language: SpeechLanguage) { lock.withLock { languageToHold = language } }
    func release() { lock.withLock { holds = false } }
    var isHolding: Bool { lock.withLock { holds } }

    func state(of language: SpeechLanguage) async -> LanguageInstallState {
        let state = await engine.state(of: language)
        let waits = lock.withLock {
            guard languageToHold == language else { return false }
            languageToHold = nil
            holds = true
            return true
        }
        while waits, isHolding { try? await Task.sleep(for: .milliseconds(5)) }
        return state
    }

    var id: SpeechEngineID { engine.id }
    var features: SpeechEngineFeatures { engine.features }
    var isAvailable: Bool { true }
    var installer: any SpeechLanguageInstaller { self }
    func languagesSharingDownload(with language: SpeechLanguage) -> [SpeechLanguage] {
        engine.languagesSharingDownload(with: language)
    }
    func install(_ language: SpeechLanguage, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await engine.install(language, progress: progress)
    }
    func remove(_ language: SpeechLanguage) async throws { try await engine.remove(language) }
    func prepare(_ languages: [SpeechLanguage]) async throws {}
    func detectLanguage(in audio: SpeechAudio, among languages: [SpeechLanguage]) async throws -> SpeechLanguage? { nil }
    func transcribe(_ audio: SpeechAudio, options: RecognitionOptions) async throws -> RecognizedText {
        RecognizedText(text: "", language: options.language)
    }
    func startLive(options: RecognitionOptions) async throws -> any LiveRecognition { throw SpeechEngineError.engineUnavailable }
    func unload() async {}
}
