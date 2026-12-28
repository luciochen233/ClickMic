import Foundation

public struct VoiceTypingConfiguration: Equatable, Sendable {
    public static let pauseRange: ClosedRange<TimeInterval> = 0.3...0.5

    public var mode: RecognitionMode
    /// One language, or several to choose from by listening.
    public var languages: [SpeechLanguage]
    public var vocabulary: Vocabulary
    /// The silence that ends a part in recording mode, in seconds.
    public var pause: TimeInterval
    public init(
        mode: RecognitionMode,
        languages: [SpeechLanguage],
        vocabulary: Vocabulary = Vocabulary(),
        pause: TimeInterval = 0.4
    ) {
        self.mode = mode
        self.languages = languages
        self.vocabulary = vocabulary
        self.pause = pause
    }
}

/// What the preview shows.
public struct VoiceTypingSnapshot: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        /// The person is speaking or about to.
        case listening
        /// The person has let go, and the last words are on their way.
        case finishing
        /// The text is complete.
        case finished
        case failed(SpeechEngineError)
    }

    public var phase: Phase
    /// With corrections.
    public var text: LiveText
    /// How loud the sound is, from 0 to 1.
    public var level: Double
    /// The language in use, once it is known.
    public var language: SpeechLanguage?
    /// Recording mode: a part has been cut off and is being recognized.
    public var isRecognizing: Bool
    public init(
        phase: Phase = .idle, text: LiveText = LiveText(), level: Double = 0,
        language: SpeechLanguage? = nil, isRecognizing: Bool = false
    ) {
        self.phase = phase
        self.text = text
        self.level = level
        self.language = language
        self.isRecognizing = isRecognizing
    }
}

public struct VoiceTypingResult: Equatable, Sendable {
    /// The finished text with corrections. Empty if nobody spoke.
    public var text: String
    public var language: SpeechLanguage?
    /// Set if the engine failed. `text` then holds what was understood before that.
    public var error: SpeechEngineError?
    public init(text: String, language: SpeechLanguage? = nil, error: SpeechEngineError? = nil) {
        self.text = text
        self.language = language
        self.error = error
    }
}

/// Turns the sound of one press of the voice button into text, with any engine.
///
/// The caller calls `start`, `append` for every piece of sound, and then `finish` or `cancel`.
@MainActor
public final class VoiceTypingSession {
    /// In seconds.
    struct Limits {
        /// How long the engine may take for a call before the session goes on without it, loading included.
        var call: TimeInterval = 10
        /// More for every second of sound the call has to work on.
        var perSecond: TimeInterval = 1
        /// For the next words of a live recognition after the person has let go.
        var lastWords: TimeInterval = 5
        /// A part is only recognized together with its sentence if that is faster than this.
        var sentence: TimeInterval = 1.5
        /// Sound kept to recognize it again if a live recognition fails.
        var recording: TimeInterval = 5 * 60
    }

    /// Called for every change, also of the level.
    public var onChange: ((VoiceTypingSnapshot) -> Void)?
    public private(set) var snapshot = VoiceTypingSnapshot()

    private enum State { case idle, running, finishing, over }

    /// Speech needed to tell the language.
    private static let speechFramesForLanguage = Int(1 / SpeechDetector.frameDuration)
    private static let shortestSpeechForLanguage: TimeInterval = 0.8
    private static let levelInterval = Duration.milliseconds(33)

    private let engine: any SpeechEngine
    private let configuration: VoiceTypingConfiguration
    private let corrections: Corrections
    private let limits: Limits
    private let languages: [SpeechLanguage]
    /// Finds out by listening which of the languages is spoken.
    private let choosesLanguage: Bool

    private var state = State.idle
    private var worker: Task<Void, Never>?
    private var result: Task<VoiceTypingResult, Never>?
    /// Set while the worker has nothing to do.
    private var wakeWorker: CheckedContinuation<Void, Never>?
    private var failure: SpeechEngineError?

    private var meter = LevelMeter()
    private var lastChange: ContinuousClock.Instant?

    // Recording mode
    private var segmenter: PauseSegmenter
    private var parts: [PauseSegmenter.Part] = []
    private var transcript: Transcript
    /// How long the engine takes for a second of sound, at its best.
    private var timePerSecond: Double?

    // Live mode
    private var isLive: Bool
    private var detector = SpeechDetector()
    /// Less than one frame for the detector.
    private var rest: [Int16] = []
    private var speechFrames = 0
    private var soundFrames = 0
    private var live: (any LiveRecognition)?
    private var liveEnd: Once<Void>?
    private var lastWordsClock: Task<Void, any Error>?
    private var liveText = LiveText()
    /// Counts the texts of the live recognition.
    private var liveUpdates = 0
    /// The sound so far, from `recordingStart` on.
    private var recording: [Int16] = []
    private var recordingStart = 0
    /// How much sound there was when the last live text came.
    private var heardSound = 0
    /// The same for the last text that no longer changes. That comes at a pause.
    private var settledSound = 0
    /// The live recognition failed, and its sound is recognized again.
    private var isRecovering = false

    public convenience init(engine: any SpeechEngine, configuration: VoiceTypingConfiguration) {
        self.init(engine: engine, configuration: configuration, limits: Limits())
    }

    init(engine: any SpeechEngine, configuration: VoiceTypingConfiguration, limits: Limits) {
        self.engine = engine
        self.configuration = configuration
        corrections = Corrections(configuration.vocabulary)
        self.limits = limits
        languages = configuration.languages.filter(engine.features.languages.contains)
        choosesLanguage = languages.count > 1 && engine.features.detectsLanguage
        let modes = engine.features.modes
        isLive = modes.contains(.live) && (configuration.mode == .live || !modes.contains(.recording))
        let range = VoiceTypingConfiguration.pauseRange
        segmenter = PauseSegmenter(pause: min(max(configuration.pause, range.lowerBound), range.upperBound))
        transcript = Transcript(hotWords: configuration.vocabulary.hotWords)
    }

    public func start() {
        guard state == .idle else { return }
        state = .running
        guard engine.isAvailable else { return fail(.engineUnavailable) }
        guard let first = languages.first else {
            return fail(configuration.languages.first.map { .languageNotSupported($0) } ?? .failed("no language"))
        }
        worker = Task { await work(first: first) }
        update {
            $0.phase = .listening
            if !choosesLanguage { $0.language = first }
        }
    }

    public func append(_ samples: [Int16]) {
        guard state == .running, failure == nil, !samples.isEmpty else { return }
        if isLive {
            appendLive(samples)
        } else {
            let new = segmenter.append(samples) { meter.add(level: $0, floor: $1) }
            if !new.isEmpty {
                parts += new
                wake()
            }
        }
        snapshot.level = meter.value
        if lastChange.map({ $0.duration(to: .now) >= Self.levelInterval }) ?? true { notify() }
    }

    /// Waits for the last words. Always returns, also if the engine fails or hangs.
    public func finish() async -> VoiceTypingResult {
        if let result { return await result.value }
        guard state == .running else {
            if state == .idle { state = .over }
            return VoiceTypingResult(text: "")
        }
        // Together, so that the worker never sees the end without the last sound.
        state = .finishing
        if failure == nil { finishSound() }
        let task = Task { await lastResult() }
        result = task
        return await task.value
    }

    public func cancel() {
        guard state != .over else { return }
        state = .over
        live?.cancel()
        live = nil
        worker?.cancel()
        wake()
        snapshot = VoiceTypingSnapshot()
        release()
    }

    // MARK: - Work

    private func work(first: SpeechLanguage) async {
        if isLive { await recognizeLive(first: first) }
        if !isLive { await recognizeParts(first: first) }
    }

    /// Waits until there is something new to do.
    private func sleep() async {
        await withCheckedContinuation { wakeWorker = $0 }
    }

    private func wake() {
        wakeWorker?.resume()
        wakeWorker = nil
    }

    private func call<Value: Sendable>(
        with sound: TimeInterval = 0,
        late: @escaping @Sendable (Value) -> Void = { _ in },
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        let value = try await callEngine(limit: limits.call + sound * limits.perSecond, late: late, operation)
        guard state != .over, !Task.isCancelled else {
            late(value)
            throw CancellationError()
        }
        return value
    }

    private func options(for language: SpeechLanguage) -> RecognitionOptions {
        let words = configuration.vocabulary.hotWords
        return RecognitionOptions(language: language, hotWords: Array(words.prefix(engine.features.hotWordLimit ?? words.count)))
    }

    /// Loads the models while the person speaks. If that fails, the next call says why.
    private func prepare() async {
        _ = try? await call { [engine, languages] in try await engine.prepare(languages) }
    }

    /// Nil if the engine heard nobody or cannot tell.
    private func detectLanguage(in audio: SpeechAudio) async throws -> SpeechLanguage? {
        do {
            return try await call(with: audio.duration) { [engine, languages] in
                try await engine.detectLanguage(in: audio, among: languages)
            }
        } catch let error as SpeechEngineError where error != .timedOut && error != .engineStopped {
            return nil
        }
    }

    // MARK: - Recording mode

    private func recognizeParts(first: SpeechLanguage) async {
        await prepare()
        var failures = 0
        while state != .over {
            guard let part = parts.first else {
                if state == .finishing { return }
                await sleep()
                continue
            }
            do {
                update { $0.isRecognizing = true }
                try await recognize(part, first: first)
                guard state != .over else { return }
                parts.removeFirst()
                failures = 0
                update {
                    $0.text = corrected(shownText)
                    $0.isRecognizing = !parts.isEmpty
                }
            } catch is CancellationError {
                return
            } catch {
                let error = SpeechEngineError(error)
                failures += 1
                if error.isLasting { return fail(error) }
                if error == .timedOut { await restartEngine() }
                if failures == 1 { continue }
                if state == .finishing { return fail(error) }
                // The sound is kept, and there is one more try when the person lets go.
                update { $0.isRecognizing = false }
                while state == .running { await sleep() }
            }
        }
    }

    /// An engine that hangs would not answer the next call either. The next one loads it again.
    private func restartEngine() async {
        _ = try? await call { [engine] in await engine.unload() }
    }

    private func recognize(_ part: PauseSegmenter.Part, first: SpeechLanguage) async throws {
        let language = try await language(of: part, first: first)
        // An engine that knows every language says afterwards which one it was.
        let findsLanguage = engine.features.recognizesEveryLanguage
        let expected = findsLanguage ? snapshot.language ?? first : language
        if part.speech > 0 || findsLanguage, let audio = transcript.passage(with: part, language: expected), isFast(for: audio) {
            let text = try await transcribe(audio, language: language)
            if transcript.extend(with: text, audio: audio, part: part) { return }
        }
        // Alone, such an engine finds words in everything, also in a breath: "Okay.", or the person's own words.
        // A word that was said softly has been found together with its sentence above.
        if findsLanguage, part.speech == 0 { return }
        var text = try await transcribe(part.audio, language: language)
        if text.text.isEmpty, part.speech >= 0.5, !findsLanguage {
            // Somebody was already speaking when the sound began. Half a word can make an engine miss all the rest,
            // so it gets the sound once more without it.
            let rest = part.audio.samples.dropFirst(SpeechAudio.sampleRate / 5)
            text = try await transcribe(SpeechAudio(samples: Array(rest)), language: language)
        }
        let spoken = findsLanguage ? text.language : language
        transcript.add(text, of: part, language: spoken)
        if !text.text.isEmpty { update { $0.language = spoken } }
    }

    private func language(of part: PauseSegmenter.Part, first: SpeechLanguage) async throws -> SpeechLanguage {
        if engine.features.recognizesEveryLanguage { return first }
        let before = snapshot.language
        guard choosesLanguage else { return before ?? first }
        if let before, isRecovering || part.speech < Self.shortestSpeechForLanguage { return before }
        return try await detectLanguage(in: part.audio) ?? before ?? first
    }

    private func transcribe(_ audio: SpeechAudio, language: SpeechLanguage) async throws -> RecognizedText {
        let options = options(for: language), start = ContinuousClock.now
        let text = try await call(with: audio.duration) { [engine] in
            try await engine.transcribe(audio, options: options)
        }
        let time = start.duration(to: .now) / .seconds(1)
        timePerSecond = min(timePerSecond ?? .infinity, time / max(audio.duration, 0.1))
        return text
    }

    /// True if nobody has to wait long for it.
    private func isFast(for audio: SpeechAudio) -> Bool {
        (timePerSecond ?? 0) * audio.duration <= limits.sentence
    }

    // MARK: - Live mode

    private func appendLive(_ samples: [Int16]) {
        recording += samples
        let longest = Int(limits.recording) * SpeechAudio.sampleRate
        // Not with every piece of sound, since it moves all the rest.
        if recording.count > longest + longest / 10 {
            recordingStart += recording.count - longest
            recording.removeFirst(recording.count - longest)
        }
        live?.append(SpeechAudio(samples: samples))

        rest += samples
        var start = 0
        while rest.count - start >= SpeechDetector.frameLength {
            let frame = detector.add(rest[start..<start + SpeechDetector.frameLength])
            meter.add(level: frame.level, floor: detector.floor)
            start += SpeechDetector.frameLength
            speechFrames = max(speechFrames + (frame.kind == .speech ? 1 : 0) - frame.noiseFrames, 0)
            soundFrames = max(soundFrames + (frame.kind == .silence ? 0 : 1) - frame.noiseFrames, 0)
        }
        rest.removeFirst(start)
        if live == nil { wake() }
    }

    private func recognizeLive(first: SpeechLanguage) async {
        do {
            let language = try await spokenLanguage(first: first)
            update { $0.language = language }
            let options = options(for: language)
            let started = try await call(late: { $0.cancel() }) { [engine] in
                try await engine.startLive(options: options)
            }
            guard state != .over else { return started.cancel() }
            // Nothing can come between these lines, so the sound stays in order.
            if !recording.isEmpty { started.append(SpeechAudio(samples: recording)) }
            live = started
            try await readTexts(of: started)
            live = nil
        } catch is CancellationError {
            return
        } catch {
            live = nil
            let error = SpeechEngineError(error)
            if error.isLasting { return fail(error) }
            if error == .timedOut { await restartEngine() }
            await switchToParts(first: first)
        }
    }

    /// Listens until there is enough speech to tell the language.
    private func spokenLanguage(first: SpeechLanguage) async throws -> SpeechLanguage {
        guard choosesLanguage else { return first }
        await prepare()
        // The first sound can be a noise that nobody made with their voice.
        for attempt in 1...3 {
            while state == .running, speechFrames < attempt * Self.speechFramesForLanguage { await sleep() }
            try Task.checkCancellation()
            let audio = SpeechAudio(samples: recording.suffix(10 * SpeechAudio.sampleRate))
            if let language = try await detectLanguage(in: audio) { return language }
            if state != .running { break }
        }
        return first
    }

    /// Returns when the engine has sent its last text.
    private func readTexts(of live: any LiveRecognition) async throws {
        let end = Once<Void>()
        let reader = Task {
            do {
                for try await text in live.updates {
                    guard !Task.isCancelled, state != .over else { return }
                    heardSound = recordingStart + recording.count
                    if text.settled != liveText.settled { settledSound = heardSound }
                    liveText = text
                    liveUpdates += 1
                    update { $0.text = corrected(text) }
                }
                end.resolve(state == .running ? .failure(SpeechEngineError.engineStopped) : .success(()))
            } catch {
                end.resolve(.failure(error is CancellationError ? SpeechEngineError.engineStopped : error))
            }
        }
        liveEnd = end
        defer {
            reader.cancel()
            lastWordsClock?.cancel()
            liveEnd = nil
        }
        if state == .finishing { finishLive() }
        do {
            try await end.value()
        } catch SpeechEngineError.timedOut {
            live.cancel()
            throw SpeechEngineError.timedOut
        }
    }

    private func finishLive() {
        guard let live, let end = liveEnd else { return }
        live.finish()
        lastWordsClock = Task {
            var seen: Int
            repeat {
                seen = liveUpdates
                let waiting = Double(recordingStart + recording.count - heardSound) / Double(SpeechAudio.sampleRate)
                try await Task.sleep(for: .seconds(limits.lastWords + min(waiting, 20) * limits.perSecond))
            } while seen != liveUpdates
            end.resolve(.failure(SpeechEngineError.timedOut))
        }
    }

    /// After a live recognition failed: recognizes all the sound again, and the rest of it part by part.
    private func switchToParts(first: SpeechLanguage) async {
        isRecovering = true
        var position = 0
        if recordingStart > 0 {
            // The beginning is gone, so its text has to stay. The best place to go on is the last pause, because the
            // open text is only a guess, and the sound after it can begin in the middle of a word.
            let hasPause = !liveText.settled.isEmpty && settledSound >= recordingStart
            position = hasPause ? settledSound : heardSound
            transcript = Transcript(
                hotWords: configuration.vocabulary.hotWords,
                beginning: liveText.settled + (hasPause ? "" : liveText.open), language: snapshot.language ?? first)
            liveText = LiveText()
        }
        while state != .over, position < recordingStart + recording.count {
            let start = max(position - recordingStart, 0)
            let end = min(start + 10 * SpeechAudio.sampleRate, recording.count)
            parts += segmenter.append(Array(recording[start..<end]))
            position = recordingStart + end
            // Leaves room for the rest of the app.
            await Task.yield()
        }
        guard state != .over else { return }
        isLive = false
        recording = []
        if state == .finishing, let part = segmenter.finish() { parts.append(part) }
    }

    // MARK: - Changes

    private func notify() {
        guard state != .over else { return }
        lastChange = .now
        onChange?(snapshot)
    }

    private func update(_ change: (inout VoiceTypingSnapshot) -> Void) {
        guard state != .over else { return }
        let old = snapshot
        change(&snapshot)
        if snapshot != old { notify() }
    }

    private func corrected(_ text: LiveText) -> LiveText {
        LiveText(settled: corrections.applied(to: text.settled), open: corrections.applied(to: text.open))
    }

    /// What is known so far. The text of a failed live recognition stays until there is more of the new one.
    private var shownText: LiveText {
        let text = transcript.text
        let isLonger = text.settled.count + text.open.count >= liveText.settled.count + liveText.open.count
        return isLonger ? text : liveText
    }

    /// Nothing more can be recognized.
    private func fail(_ error: SpeechEngineError) {
        failure = error
        update {
            $0.phase = .failed(error)
            $0.level = 0
            $0.isRecognizing = false
        }
    }

    private func finishSound() {
        update {
            $0.phase = .finishing
            $0.level = 0
        }
        if !isLive {
            if let part = segmenter.finish() { parts.append(part) }
            // With nothing left to do, a model that is still loading does not matter.
            if parts.isEmpty { worker?.cancel() }
        } else if soundFrames < 3, liveUpdates == 0 {
            // Nobody spoke.
            live?.cancel()
            worker?.cancel()
        } else {
            finishLive()
        }
        wake()
    }

    private func lastResult() async -> VoiceTypingResult {
        await worker?.value
        guard state == .finishing else { return VoiceTypingResult(text: "") }

        let text = corrections.applied(to: finalText)
        update {
            $0.phase = failure.map { .failed($0) } ?? .finished
            $0.text = LiveText(settled: text)
            $0.level = 0
            $0.isRecognizing = false
        }
        state = .over
        release()
        return VoiceTypingResult(text: text, language: snapshot.language, error: failure)
    }

    private var finalText: String {
        let recognized = transcript.text.settled + transcript.text.open
        let heard = TranscriptAssembler.withoutOpenEnding(
            RecognizedText(text: liveText.settled + liveText.open, language: languages.first ?? .english))
        // After a failed live recognition both can hold something.
        return failure != nil && heard.count > recognized.count || recognized.isEmpty ? heard : recognized
    }

    /// Frees the sound.
    private func release() {
        segmenter = PauseSegmenter()
        parts = []
        recording = []
        rest = []
        live = nil
    }
}

extension SpeechEngineError {
    /// Any other error becomes `failed` with its type only, since its description could hold recognized text.
    fileprivate init(_ error: any Error) {
        self = error as? SpeechEngineError ?? .failed(String(describing: type(of: error)))
    }

    /// Trying again does not help.
    fileprivate var isLasting: Bool {
        switch self {
        case .engineUnavailable, .languageNotInstalled, .languageNotSupported: true
        case .engineStopped, .timedOut, .failed: false
        }
    }
}
