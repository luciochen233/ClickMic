import Foundation
@testable import VoiceTyping

/// Hears the hidden numbers of a `TestSound` and writes them as words. Can be made to fail or to hang at every step.
final class FakeEngine: SpeechEngine, @unchecked Sendable {
    enum Call: Equatable {
        case prepare
        case detect([Int])
        case transcribe([Int], String)
        case startLive(String)
        case liveSound([Int])
        case liveFinish
        case liveCancel
        case unload
    }

    enum Behavior: Sendable {
        case works
        case fails(SpeechEngineError)
        /// Never answers, and does not care about a cancelled task.
        case hangs
        case takes(Duration)
    }

    let id = SpeechEngineID(rawValue: "fake")
    let features: SpeechEngineFeatures
    let isAvailable: Bool
    let installer: any SpeechLanguageInstaller = NoInstaller()

    var prepare = Behavior.works
    /// The answer to every call, by its number.
    var detect: @Sendable (Int) -> Behavior = { _ in .works }
    var transcribe: @Sendable (Int) -> Behavior = { _ in .works }
    var startLive = Behavior.works
    var finishLive = Behavior.works
    /// A live recognition fails after this many words.
    var liveFails: (after: Int, error: SpeechEngineError)?
    /// The language of every word. Without one, nobody is heard.
    var spoken: @Sendable (Int) -> SpeechLanguage? = { _ in .english }
    var write: @Sendable ([Int], RecognitionOptions) -> String = { numbers, _ in TestSound.text(numbers) }

    private let lock = NSLock()
    private var log: [Call] = []
    private var isBusy = false
    private(set) var hadTwoCallsAtOnce = false

    init(
        languages: [SpeechLanguage] = [.english, .german, .simplifiedChinese],
        modes: Set<RecognitionMode> = [.live, .recording], detectsLanguage: Bool = true,
        recognizesEveryLanguage: Bool = false, repeatsForLive: Bool = false, isAvailable: Bool = true
    ) {
        features = SpeechEngineFeatures(
            languages: languages, modes: modes, usesHotWords: true, detectsLanguage: detectsLanguage,
            recognizesEveryLanguage: recognizesEveryLanguage, repeatsForLive: repeatsForLive)
        self.isAvailable = isAvailable
    }

    var calls: [Call] { lock.withLock { log } }
    var transcribed: [[Int]] { calls.compactMap { if case .transcribe(let words, _) = $0 { words } else { nil } } }

    fileprivate func add(_ call: Call) { lock.withLock { log.append(call) } }

    private func begin() { lock.withLock { if isBusy { hadTwoCallsAtOnce = true }; isBusy = true } }
    private func end() { lock.withLock { isBusy = false } }

    private func follow(_ behavior: Behavior) async throws {
        switch behavior {
        case .works: break
        case .fails(let error): throw error
        case .hangs: await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
        case .takes(let time): try? await Task.sleep(for: time)
        }
    }

    func prepare(_ languages: [SpeechLanguage]) async throws {
        add(.prepare)
        try await follow(prepare)
    }

    func detectLanguage(in audio: SpeechAudio, among languages: [SpeechLanguage]) async throws -> SpeechLanguage? {
        let words = TestSound.numbers(in: audio.samples)
        let count = calls.count { if case .detect = $0 { true } else { false } }
        add(.detect(words))
        begin()
        defer { end() }
        try await follow(detect(count))
        return words.lazy.compactMap(spoken).first
    }

    func transcribe(_ audio: SpeechAudio, options: RecognitionOptions) async throws -> RecognizedText {
        let words = TestSound.numbers(in: audio.samples)
        let count = transcribed.count
        add(.transcribe(words, options.language.rawValue))
        begin()
        defer { end() }
        try await follow(transcribe(count))
        let heard = features.recognizesEveryLanguage ? words.lazy.compactMap(spoken).first : nil
        return RecognizedText(text: write(words, options), language: heard ?? options.language)
    }

    func startLive(options: RecognitionOptions) async throws -> any LiveRecognition {
        add(.startLive(options.language.rawValue))
        try await follow(startLive)
        return FakeLive(engine: self, options: options)
    }

    func unload() async { add(.unload) }
}

private final class FakeLive: LiveRecognition, @unchecked Sendable {
    let updates: AsyncThrowingStream<LiveText, any Error>
    private let output: AsyncThrowingStream<LiveText, any Error>.Continuation
    private let engine: FakeEngine
    private let options: RecognitionOptions
    private let lock = NSLock()
    private var samples: [Int16] = []
    private var words: [Int] = []

    init(engine: FakeEngine, options: RecognitionOptions) {
        self.engine = engine
        self.options = options
        (updates, output) = AsyncThrowingStream.makeStream()
    }

    func append(_ audio: SpeechAudio) {
        lock.withLock {
            // Hidden numbers can lie across two pieces of sound.
            samples = samples.suffix(6) + audio.samples
            let new = TestSound.numbers(in: samples)
            guard !new.isEmpty else { return }
            words += new
            if let failure = engine.liveFails, words.count >= failure.after {
                output.finish(throwing: failure.error)
                return
            }
            output.yield(LiveText(
                settled: engine.write(Array(words.dropLast()), options),
                open: (words.count > 1 ? " " : "") + engine.write(words.suffix(1), options)))
        }
    }

    func finish() {
        engine.add(.liveFinish)
        let text = lock.withLock { () -> String in
            engine.add(.liveSound(words))
            return engine.write(words, options)
        }
        switch engine.finishLive {
        case .works:
            output.yield(LiveText(settled: text))
            output.finish()
        case .fails(let error): output.finish(throwing: error)
        case .hangs: break
        case .takes(let time):
            Task { [output] in
                try? await Task.sleep(for: time)
                output.yield(LiveText(settled: text))
                output.finish()
            }
        }
    }

    func cancel() {
        engine.add(.liveCancel)
        output.finish()
    }
}

private struct NoInstaller: SpeechLanguageInstaller {
    func state(of language: SpeechLanguage) async -> LanguageInstallState { .installed(bytes: nil) }
    func languagesSharingDownload(with language: SpeechLanguage) -> [SpeechLanguage] { [] }
    func install(_ language: SpeechLanguage, progress: @escaping @Sendable (Double) -> Void) async throws {}
    func remove(_ language: SpeechLanguage) async throws {}
}
