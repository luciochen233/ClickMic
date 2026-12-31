import Foundation
import Testing
import VoiceTyping
@testable import RemoteMic

/// The time limit is for a test that hangs. It includes the wait for the main thread, which all tests share.
@MainActor
@Suite("Built-in voice typing", .timeLimit(.minutes(10)))
struct BuiltInVoiceTypingTests {
    @Test func textGoesIntoTheTextFieldAndIntoTheHistory() async throws {
        let stage = Stage(engine: FakeEngine(texts: ["Hello world."]))
        await stage.typing.refresh()
        let utterance = stage.speak()
        try await stage.wait { stage.inserted == ["Hello world."] }
        #expect(stage.history.map(\.text) == ["Hello world."])
        #expect(stage.history.first?.sessionID == utterance.sessionID)
        #expect(stage.nothingToKeep.isEmpty)
        #expect(stage.copied.isEmpty)
        #expect(stage.problems.isEmpty)
    }

    @Test func textsArriveInTheOrderTheyWereSpoken() async throws {
        // The first one is the longest and takes the longest.
        let stage = Stage(engine: FakeEngine { audio in
            switch audio.duration {
            case 2.5...: ("One.", .milliseconds(250))
            case 1.5...: ("Two.", .milliseconds(50))
            default: ("Three.", .zero)
            }
        })
        await stage.typing.refresh()
        for seconds in [3, 2, 1] { stage.speak(seconds: seconds) }
        try await stage.wait { stage.inserted.count == 3 }
        #expect(stage.inserted == ["One.", "Two.", "Three."])
    }

    @Test func aTextThatCannotBeInsertedIsCopied() async throws {
        let stage = Stage(engine: FakeEngine(texts: ["Hello."]), insertion: .noTextField)
        await stage.typing.refresh()
        stage.speak()
        try await stage.wait { stage.copied == ["Hello."] }
        #expect(stage.problems == [.copiedInstead])
        #expect(stage.writings == [.onlyOnThisMac])
        #expect(stage.history.count == 1)
    }

    @Test func withoutThePermissionTheTextIsCopiedAndThePersonIsTold() async throws {
        let stage = Stage(engine: FakeEngine(texts: ["Hello."]), insertion: .noAccessibilityPermission)
        await stage.typing.refresh()
        stage.speak()
        try await stage.wait { stage.problems == [.noPermission] }
        #expect(stage.copied == ["Hello."])
    }

    @Test func theLastTextCanBeCopiedAgain() async throws {
        let stage = Stage(engine: FakeEngine(texts: ["Hello."]))
        await stage.typing.refresh()
        stage.typing.copyLastText()
        #expect(stage.copied.isEmpty)
        stage.speak()
        try await stage.wait { stage.typing.lastText == "Hello." }
        stage.typing.copyLastText()
        #expect(stage.copied == ["Hello."])
        #expect(stage.writings == [.copy])
    }

    @Test func quittingGivesTheClipboardBackAndStopsTheRecognizer() async throws {
        let engine = FakeEngine(texts: [])
        let stage = Stage(engine: engine)
        stage.typing.shutDown()
        #expect(stage.cleanUps == 1)
        try await stage.wait { engine.unloads == 1 }
    }

    @Test func aPasswordFieldGetsNothingAndNothingIsCopied() async throws {
        let stage = Stage(engine: FakeEngine(texts: ["Secret."]), insertion: .passwordField)
        await stage.typing.refresh()
        stage.speak()
        try await stage.wait { stage.problems == [.secureField] }
        #expect(stage.copied.isEmpty)
        #expect(stage.history.isEmpty)
        // Not even the sound.
        #expect(stage.nothingToKeep.count == 1)
        // The person can still copy it, if ClickMic was wrong about the field.
        #expect(stage.typing.lastText == "Secret.")
    }

    @Test func twoQuickTextsStayOnTheClipboardTogether() async throws {
        let stage = Stage(engine: FakeEngine(texts: ["One.", "Two."]), insertion: .noTextField)
        await stage.typing.refresh()
        stage.speak()
        // The person holds the button again before the first text is there.
        stage.typing.begin(stage.utterance())
        try await stage.wait { stage.copied == ["One."] }
        #expect(stage.problems.isEmpty)
        stage.typing.append(Stage.sound)
        stage.typing.finish()
        try await stage.wait { stage.problems == [.copiedInstead] }
        #expect(stage.copied.last == "One.\nTwo.")
    }

    @Test func twoTextsAreKeptIfBothPressesAreOverBeforeTheFirstText() async throws {
        let stage = Stage(engine: FakeEngine { audio in
            audio.duration < 1.5 ? ("One.", .milliseconds(200)) : ("Two.", .zero)
        }, insertion: .noTextField)
        await stage.typing.refresh()
        stage.speak(seconds: 1)
        stage.speak(seconds: 2)
        try await stage.wait { stage.copied.count == 2 }
        #expect(stage.copied.last == "One.\nTwo.")
        try await stage.wait { !stage.problems.isEmpty }
        #expect(stage.problems == [.copiedInstead])
    }

    @Test(arguments: [("com.example.notes", true), ("com.example.chat", false)])
    func aLateTextOnlyGoesIntoTheAppItWasSpokenFor(front: String, isInserted: Bool) async throws {
        let stage = Stage(engine: FakeEngine { _ in ("Hello.", .milliseconds(200)) }, latestInsertion: 0.1)
        await stage.typing.refresh()
        stage.speak()
        stage.frontmostApplication = front
        try await stage.wait { !stage.history.isEmpty }
        #expect(stage.inserted == (isInserted ? ["Hello."] : []))
        #expect(stage.copied == (isInserted ? [] : ["Hello."]))
    }

    @Test func aTextThatComesAtOnceFollowsThePerson() async throws {
        let stage = Stage(engine: FakeEngine(texts: ["Hello."]))
        await stage.typing.refresh()
        stage.speak()
        stage.frontmostApplication = "com.example.chat"
        try await stage.wait { stage.inserted == ["Hello."] }
    }

    /// Otherwise the setup guide ends the second try.
    @Test func nothingHeardDoesNotBelongToTheNextPress() async throws {
        let stage = Stage(engine: FakeEngine { audio in
            audio.duration < 1.5 ? ("", .milliseconds(100)) : ("Two.", .milliseconds(100))
        })
        await stage.typing.refresh()
        stage.speak(seconds: 1)
        stage.speak(seconds: 2)
        var problems: [BuiltInVoiceTyping.Problem] = []
        let watching = stage.typing.$problem.sink { if let problem = $0 { problems.append(problem) } }
        defer { watching.cancel() }
        try await stage.wait { stage.inserted == ["Two."] }
        #expect(problems.isEmpty)
    }

    @Test func aRecognizerThatIsNoLongerUsedLeavesTheMemoryAfterTheLastText() async throws {
        let first = FakeEngine(texts: ["One."]), second = FakeEngine(texts: [], id: .qwen3ASR)
        let stage = Stage(engine: first, other: second)
        await stage.typing.refresh()
        stage.typing.begin(stage.utterance())
        stage.preferences.engine = .qwen3ASR
        stage.typing.choicesChanged()
        stage.typing.append(Stage.sound)
        stage.typing.finish()
        // Right after letting go, the first one still works on the text.
        stage.typing.choicesChanged()
        #expect(first.unloads == 0)
        try await stage.wait { stage.inserted == ["One."] && first.unloads == 1 }
        try await stage.wait { second.prepared == [[.english]] }
        #expect(second.unloads == 0)
    }

    @Test func anEngineForOneLanguageLoadsOnlyThatOne() async throws {
        let engine = FakeEngine(texts: [], installed: [.english, .german])
        let stage = Stage(engine: engine)
        stage.preferences.languages = [.german, .english]
        await stage.typing.refresh()
        stage.typing.prepare()
        try await stage.wait { engine.prepared == [[.german]] }
    }

    @Test func aLanguageThatMacOSDeletedIsOfferedAgain() async throws {
        let engine = FakeEngine(texts: [])
        let stage = Stage(engine: engine)
        await stage.typing.refresh()
        #expect(stage.typing.readyLanguages == [.english])
        engine.transcribeError = .languageNotInstalled(.english)
        try await engine.remove(.english)
        stage.speak()
        try await stage.wait { stage.typing.readyLanguages.isEmpty }
        #expect(stage.typing.problem == .engine(.languageNotInstalled(.english)))
    }

    @Test func aCanceledSecondPressStillTellsAboutTheFirstText() async throws {
        let stage = Stage(engine: FakeEngine(texts: ["One."]), insertion: .noTextField)
        await stage.typing.refresh()
        stage.speak()
        stage.typing.begin(stage.utterance())
        try await stage.wait { stage.copied == ["One."] }
        stage.typing.cancel()
        #expect(stage.problems == [.copiedInstead])
    }

    @Test func aMissingLanguageIsReportedAtOnce() async throws {
        let stage = Stage(engine: FakeEngine(texts: [], installed: []))
        await stage.typing.refresh()
        stage.speak()
        #expect(stage.problems == [.noLanguage])
        #expect(stage.inserted.isEmpty)
        #expect(stage.typing.problem == .noLanguage)
    }

    @Test(arguments: [true, false])
    func aFailureIsShownOnce(showsPreview: Bool) async throws {
        let engine = FakeEngine(texts: [])
        engine.transcribeError = .engineStopped
        let stage = Stage(engine: engine, showsPreview: showsPreview)
        await stage.typing.refresh()
        stage.speak()
        try await stage.wait { stage.typing.problem == .engine(.engineStopped) }
        #expect(stage.problems == (showsPreview ? [] : [.engine(.engineStopped)]))
        #expect(stage.failedPreviews == (showsPreview ? 1 : 0))
    }

    @Test(arguments: [true, false])
    func voiceOverHearsTheTextWithoutThePreviewToo(showsPreview: Bool) async throws {
        let stage = Stage(engine: FakeEngine(texts: ["Hello."]), showsPreview: showsPreview)
        await stage.typing.refresh()
        stage.speak()
        try await stage.wait { stage.inserted == ["Hello."] }
        // The preview announces it by itself.
        #expect(stage.announcements == (showsPreview ? 0 : 1))
    }

    @Test func silenceTypesNothing() async throws {
        let engine = FakeEngine(texts: [""])
        let stage = Stage(engine: engine)
        await stage.typing.refresh()
        stage.speak()
        // The setup guide waits for this.
        try await stage.wait { stage.typing.problem == .nothingHeard }
        #expect(stage.inserted.isEmpty)
        #expect(stage.history.isEmpty)
        #expect(stage.nothingToKeep.count == 1)
        #expect(stage.problems.isEmpty)
    }

    /// The recording is all that is left of what the person said.
    @Test func afterAFailureTheSoundIsKept() async throws {
        let engine = FakeEngine(texts: [])
        engine.transcribeError = .engineStopped
        let stage = Stage(engine: engine)
        await stage.typing.refresh()
        stage.speak()
        try await stage.wait { stage.typing.problem == .engine(.engineStopped) }
        #expect(stage.nothingToKeep.isEmpty)
    }

    @Test func cancelTypesNothing() async throws {
        let stage = Stage(engine: FakeEngine(texts: ["Hello."]))
        await stage.typing.refresh()
        stage.typing.begin(stage.utterance())
        stage.typing.append(Stage.sound)
        stage.typing.cancel()
        stage.typing.finish()
        try await Task.sleep(for: .milliseconds(150))
        #expect(stage.inserted.isEmpty)
        #expect(stage.dismissals == 1)
    }

    @Test func memoryIsFreedAfterAWhile() async throws {
        let engine = FakeEngine(texts: ["Hello."])
        let stage = Stage(engine: engine, idleTime: .milliseconds(30))
        await stage.typing.refresh()
        stage.speak()
        try await stage.wait { engine.unloads > 0 }
        #expect(stage.inserted == ["Hello."])
    }

    @Test func aDownloadShowsItsProgressAndSwitchesTheLanguageOn() async throws {
        let engine = FakeEngine(texts: [], installed: [])
        let library = SpeechLanguageLibrary(engine: engine)
        await library.refresh()
        #expect(library.states[.english] == .notInstalled(downloadBytes: 10))
        var changes: [String] = []
        library.onChange = { changes.append("\($0.rawValue) \($1)") }
        library.install(.english)
        #expect(library.states[.english] == .installing(progress: 0))
        let stage = Stage(engine: engine)
        try await stage.wait { changes == ["en true"] }
        #expect(library.isInstalled(.english))
        library.remove(.english)
        try await stage.wait { !library.isInstalled(.english) }
        try await stage.wait { changes == ["en true", "en false"] }
    }

    @Test func theModelSwitchesAnInstalledLanguageOnAndARemovedOneOff() async throws {
        let engine = FakeEngine(texts: [], installed: [])
        let defaults = try #require(TestUserDefaults(suiteName: "BuiltInVoiceTypingTests.\(UUID().uuidString)"))
        let settings = AppSettings(defaults: defaults)
        settings.voiceInputTool = .builtIn
        settings.setOnboardingPreferredGesture(.toggle)
        let model = BridgeAppModel(settings: settings)
        model.makeSpeechEngines = { [engine] }
        #expect(model.usesBuiltInVoiceTyping)
        #expect(model.macMicrophoneVoiceGesture == .hold)
        let library = try #require(model.builtInVoiceTyping.library)
        let stage = Stage(engine: engine)
        await library.refresh()
        library.install(.english)
        try await stage.wait { settings.voiceTyping.languages == [.english] }
        #expect(model.builtInVoiceTyping.readyLanguages == [.english])
        library.remove(.english)
        try await stage.wait { settings.voiceTyping.languages.isEmpty }
    }

    @Test func anEngineWithEveryLanguageLeavesTheChosenLanguagesAlone() async throws {
        let engine = FakeEngine(texts: [], installed: [])
        engine.features = SpeechEngineFeatures(
            languages: [.english, .german], modes: [.recording], usesHotWords: true, detectsLanguage: false,
            recognizesEveryLanguage: true
        )
        let defaults = try #require(TestUserDefaults(suiteName: "BuiltInVoiceTypingTests.\(UUID().uuidString)"))
        let settings = AppSettings(defaults: defaults)
        settings.voiceInputTool = .builtIn
        settings.voiceTyping.languages = [.german]
        let model = BridgeAppModel(settings: settings)
        model.makeSpeechEngines = { [engine] }
        let library = try #require(model.builtInVoiceTyping.library)
        #expect(library.choices == [.english])
        await library.refresh()
        #expect(model.needsSpeechLanguage)
        library.install(.english)
        try await Stage(engine: engine).wait { library.isInstalled(.english) }
        #expect(!model.needsSpeechLanguage)
        #expect(settings.voiceTyping.languages == [.german])
    }

    @Test func aFailedDownloadSaysWhyAndCanBeRepeated() async throws {
        let engine = FakeEngine(texts: [], installed: [])
        engine.installError = .offline
        let library = SpeechLanguageLibrary(engine: engine)
        await library.refresh()
        library.install(.english)
        let stage = Stage(engine: engine)
        try await stage.wait { library.errors[.english] == .offline }
        #expect(library.states[.english] == .notInstalled(downloadBytes: 10))
        engine.installError = nil
        library.install(.english)
        try await stage.wait { library.isInstalled(.english) }
        #expect(library.errors.isEmpty)
    }
}

/// Everything around the voice typing, without a clipboard, a window or a real text field.
@MainActor
private final class Stage {
    static let sound = (0..<16_000).map { Int16(sin(Double($0) * 0.2) * 12_000) }

    var preferences = VoiceTypingPreferences()
    var frontmostApplication: String? = "com.example.notes"
    private(set) var typing: BuiltInVoiceTyping!
    private(set) var inserted: [String] = []
    private(set) var copied: [String] = []
    private(set) var writings: [ClipboardWriting] = []
    private(set) var problems: [BuiltInVoiceTyping.Problem] = []
    private(set) var dismissals = 0
    private(set) var cleanUps = 0
    private(set) var failedPreviews = 0
    private(set) var announcements = 0
    private(set) var history: [(sessionID: UUID, text: String)] = []
    private(set) var nothingToKeep: [UUID] = []

    init(
        engine: FakeEngine, other: FakeEngine? = nil, insertion: TextInserter.Outcome = .inserted,
        idleTime: Duration = .seconds(600), latestInsertion: TimeInterval = 60, showsPreview: Bool = true
    ) {
        preferences.mode = .recording
        preferences.languages = [.english]
        preferences.showsPreview = showsPreview
        typing = BuiltInVoiceTyping(
            engines: [engine] + [other].compactMap { $0 },
            preferences: { [weak self] in self?.preferences ?? VoiceTypingPreferences() },
            dependencies: .init(
                showPreview: { [weak self] in if case .failed = $0.phase { self?.failedPreviews += 1 } },
                announceEnd: { [weak self] in if $0.phase == .finished { self?.announcements += 1 } },
                dismissPreview: { [weak self] in self?.dismissals += 1 },
                showProblem: { [weak self] in self?.problems.append($0) },
                frontmostApplication: { [weak self] in self?.frontmostApplication },
                insert: { [weak self] text, completion in
                    if insertion == .inserted { self?.inserted.append(text) }
                    completion(insertion)
                },
                copy: { [weak self] text, writing in
                    self?.copied.append(text)
                    self?.writings.append(writing)
                },
                cleanUp: { [weak self] in self?.cleanUps += 1 }
            ),
            idleTime: idleTime, latestInsertion: latestInsertion
        )
        typing.onText = { [weak self] utterance, text, _ in self?.history.append((utterance.sessionID, text)) }
        typing.onNothingToKeep = { [weak self] in self?.nothingToKeep.append($0.sessionID) }
    }

    func utterance() -> BuiltInVoiceTyping.Utterance {
        .init(
            sessionID: UUID(), startedAt: Date(), source: .unknown,
            application: .init(applicationName: "Notes", bundleIdentifier: "com.example.notes"))
    }

    @discardableResult
    func speak(seconds: Int = 1) -> BuiltInVoiceTyping.Utterance {
        let utterance = utterance()
        typing.begin(utterance)
        for _ in 0..<seconds { typing.append(Self.sound) }
        typing.finish()
        return utterance
    }

    func wait(for condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Nothing happened in 4 seconds")
    }
}

private final class FakeEngine: SpeechEngine, SpeechLanguageInstaller, @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String]
    private let answer: (@Sendable (SpeechAudio) -> (String, Duration))?
    private var installed: Set<SpeechLanguage>
    private var _calls = 0
    private var _unloads = 0
    private var _prepared: [[SpeechLanguage]] = []
    private var _installError: LanguageInstallError?
    private var _transcribeError: SpeechEngineError?

    /// Gives one text after the other.
    init(texts: [String], installed: Set<SpeechLanguage> = [.english], id: SpeechEngineID = .tinyASR) {
        self.id = id
        self.texts = texts
        self.installed = installed
        answer = nil
    }

    /// Gives a text for the sound, after a while.
    init(answer: @escaping @Sendable (SpeechAudio) -> (String, Duration)) {
        id = .tinyASR
        texts = []
        installed = [.english]
        self.answer = answer
    }

    var calls: Int { lock.withLock { _calls } }
    var unloads: Int { lock.withLock { _unloads } }
    var installError: LanguageInstallError? {
        get { lock.withLock { _installError } }
        set { lock.withLock { _installError = newValue } }
    }

    var transcribeError: SpeechEngineError? {
        get { lock.withLock { _transcribeError } }
        set { lock.withLock { _transcribeError = newValue } }
    }

    let id: SpeechEngineID
    let isAvailable = true
    var features = SpeechEngineFeatures(
        languages: [.english, .german], modes: [.recording], usesHotWords: false, detectsLanguage: false
    )
    var installer: any SpeechLanguageInstaller { self }

    var prepared: [[SpeechLanguage]] { lock.withLock { _prepared } }
    func prepare(_ languages: [SpeechLanguage]) async throws { lock.withLock { _prepared.append(languages) } }
    func detectLanguage(in audio: SpeechAudio, among languages: [SpeechLanguage]) async throws -> SpeechLanguage? { nil }
    func transcribe(_ audio: SpeechAudio, options: RecognitionOptions) async throws -> RecognizedText {
        if let transcribeError { throw transcribeError }
        let (text, delay) = lock.withLock {
            _calls += 1
            return answer?(audio) ?? (texts.isEmpty ? "" : texts.removeFirst(), .zero)
        }
        try await Task.sleep(for: delay)
        return RecognizedText(text: text, language: options.language, endsSentence: true)
    }
    func startLive(options: RecognitionOptions) async throws -> any LiveRecognition { throw SpeechEngineError.engineUnavailable }
    func unload() async { lock.withLock { _unloads += 1 } }

    func state(of language: SpeechLanguage) async -> LanguageInstallState {
        lock.withLock { installed.contains(language) ? .installed(bytes: 20) : .notInstalled(downloadBytes: 10) }
    }
    func languagesSharingDownload(with language: SpeechLanguage) -> [SpeechLanguage] { [] }
    func install(_ language: SpeechLanguage, progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(0.5)
        try await Task.sleep(for: .milliseconds(20))
        if let installError { throw installError }
        lock.withLock { _ = installed.insert(language) }
    }
    func remove(_ language: SpeechLanguage) async throws { lock.withLock { _ = installed.remove(language) } }
}
