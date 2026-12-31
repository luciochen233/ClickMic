import Foundation
import Testing
@testable import VoiceTyping

// One after the other, since all of them share the main thread and some measure time.
@MainActor
@Suite(.serialized) struct VoiceTypingSessionTests {
    /// For engines that hang.
    private static let short = VoiceTypingSession.Limits(call: 0.1, perSecond: 0, lastWords: 0.1)

    /// Keeps everything a preview would have seen.
    private final class Preview {
        var seen: [VoiceTypingSnapshot] = []
        var texts: [String] {
            seen.map { $0.text.settled + $0.text.open }.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
        }
    }

    private func session(
        _ engine: FakeEngine, _ mode: RecognitionMode, languages: [SpeechLanguage] = [.english],
        vocabulary: Vocabulary = Vocabulary(), limits: VoiceTypingSession.Limits = .init(sentence: 60)
    ) -> (VoiceTypingSession, Preview) {
        let configuration = VoiceTypingConfiguration(mode: mode, languages: languages, vocabulary: vocabulary)
        let session = VoiceTypingSession(engine: engine, configuration: configuration, limits: limits)
        let preview = Preview()
        session.onChange = { preview.seen.append($0) }
        return (session, preview)
    }

    /// Sends the sound in pieces, as the microphone does, but faster.
    private func speak(_ sound: TestSound, to session: VoiceTypingSession) async {
        let samples = sound.samples
        for start in stride(from: 0, to: samples.count, by: 240) {
            session.append(Array(samples[start..<min(start + 240, samples.count)]))
            if start % 2_400 == 0 { await Task.yield() }
        }
    }

    /// Waits for something that happens soon.
    private func until(_ condition: () -> Bool, _ location: SourceLocation = #_sourceLocation) async {
        for _ in 0..<2_000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(condition(), sourceLocation: location)
    }

    /// Waits for words of an unfinished sentence. The session rests after each look at it, and looks again when more
    /// sound comes. A microphone never stops, so this goes on with a little silence, much shorter than a pause.
    private func until(
        hearing session: VoiceTypingSession, _ condition: () -> Bool, _ location: SourceLocation = #_sourceLocation
    ) async {
        for _ in 0..<2_000 where !condition() {
            session.append([0])
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition(), sourceLocation: location)
    }

    private let twoParts = TestSound().say(1, 2, 3).silence(0.6).say(4, 5, 6).silence(0.3)

    // MARK: - Recording mode

    @Test func partsAreRecognizedWhileThePersonSpeaks() async {
        let engine = FakeEngine()
        let (session, preview) = session(engine, .recording)
        session.start()
        #expect(session.snapshot == VoiceTypingSnapshot(phase: .listening, language: .english))
        await speak(TestSound().say(1, 2, 3).silence(0.6), to: session)
        await until { session.snapshot.text.open == "One two three." }
        #expect(session.snapshot.phase == .listening)
        await speak(TestSound().say(4, 5), to: session)
        let result = await session.finish()
        #expect(result == VoiceTypingResult(text: "One two three four five.", language: .english))
        #expect(session.snapshot == VoiceTypingSnapshot(
            phase: .finished, text: LiveText(settled: "One two three four five."), language: .english))
        #expect(preview.seen.contains { $0.isRecognizing })
        #expect(preview.seen.contains { $0.phase == .finishing })
        // The second part is heard together with the first one, which may be the same sentence.
        #expect(engine.transcribed == [[1, 2, 3], [1, 2, 3, 4, 5]])
    }

    @Test func aLongPauseAfterASentenceStartsANewOne() async {
        let engine = FakeEngine()
        let (session, _) = session(engine, .recording)
        session.start()
        await speak(TestSound().say(1, 2, 3).silence(2).say(4, 5, 6).silence(0.6).say(7, 8), to: session)
        #expect(await session.finish().text == "One two three. Four five six seven eight.")
        #expect(engine.transcribed == [[1, 2, 3], [4, 5, 6], [4, 5, 6, 7, 8]])
    }

    @Test func aPartTheEngineLeftOutIsRecognizedAlone() async {
        let engine = FakeEngine()
        engine.write = { words, _ in TestSound.text(Array(words.prefix(3))) }
        let (session, _) = session(engine, .recording)
        session.start()
        await speak(twoParts, to: session)
        #expect(await session.finish().text == "One two three. Four five six.")
        #expect(engine.transcribed == [[1, 2, 3], [1, 2, 3, 4, 5, 6], [4, 5, 6]])
    }

    @Test func anEngineSlowerThanSpeechGetsOnePartAtATime() async {
        let engine = FakeEngine()
        engine.transcribe = { _ in .takes(.milliseconds(30)) }
        let (session, _) = session(engine, .recording)
        session.start()
        var sound = TestSound()
        for part in 0..<5 { sound = sound.say(part * 3, part * 3 + 1, part * 3 + 2).silence(2) }
        await speak(sound, to: session)
        let result = await session.finish()
        #expect(result.text == (0..<5).map { TestSound.text([$0 * 3, $0 * 3 + 1, $0 * 3 + 2]) }.joined(separator: " "))
        #expect(engine.transcribed.map(\.first) == [0, 3, 6, 9, 12])
        #expect(!engine.hadTwoCallsAtOnce)
    }

    @Test func anEngineThatNeedsLongForASentenceGetsThePartsAlone() async {
        let engine = FakeEngine()
        engine.transcribe = { _ in .takes(.milliseconds(60)) }
        let (session, _) = session(engine, .recording, limits: .init(sentence: 0.05))
        session.start()
        await speak(twoParts, to: session)
        #expect(await session.finish().text == "One two three. Four five six.")
        #expect(engine.transcribed == [[1, 2, 3], [4, 5, 6]])
    }

    @Test func theLanguageIsFoundForEveryPart() async {
        let engine = FakeEngine()
        engine.spoken = { $0 < 4 ? .german : $0 < 10 ? .english : nil }
        let (session, _) = session(engine, .recording, languages: [.english, .german])
        session.start()
        #expect(session.snapshot.language == nil)
        // The last part is too short to tell, the one before it says nothing.
        await speak(
            TestSound().say(1, 2, 3).silence(0.6).say(4, 5, 6).silence(2).say(11, 12, 13).silence(2).say(9), to: session)
        let result = await session.finish()
        #expect(result.language == .english)
        #expect(engine.calls.filter { if case .detect = $0 { true } else { false } }
            == [.detect([1, 2, 3]), .detect([4, 5, 6]), .detect([11, 12, 13])])
        #expect(engine.calls.compactMap { if case .transcribe(_, let language) = $0 { language } else { nil } }
            == ["de", "en", "en", "en"])
    }

    // MARK: - Live mode with an engine that only knows finished sound

    private func repeatingEngine() -> FakeEngine {
        FakeEngine(detectsLanguage: false, recognizesEveryLanguage: true, repeatsForLive: true)
    }

    /// On a slow Mac the first look can take longer than all the others.
    @Test(arguments: [0, 300]) func anEngineWithoutALiveModeShowsWordsBeforeThePause(firstLook: Int) async {
        let engine = repeatingEngine()
        engine.transcribe = { $0 == 0 ? .takes(.milliseconds(firstLook)) : .works }
        let (session, preview) = session(engine, .live, limits: .init(sentence: 60, glance: 0))
        session.start()
        await speak(TestSound().say(1, 2, 3), to: session)
        await until(hearing: session) { session.snapshot.text.open.hasPrefix("One two") }
        #expect(session.snapshot.text.settled.isEmpty)
        #expect(session.snapshot.phase == .listening)
        await speak(TestSound().say(4).silence(0.6).say(5, 6), to: session)
        await until(hearing: session) { session.snapshot.text.open.hasPrefix("One two three four five") }
        let result = await session.finish()
        #expect(result == VoiceTypingResult(text: "One two three four five six.", language: .english))
        // The words themselves show that something happens.
        #expect(!preview.seen.contains { $0.isRecognizing })
        #expect(!engine.calls.contains(.startLive("en")))
        #expect(!engine.hadTwoCallsAtOnce)
        #expect(engine.transcribed.contains([1, 2, 3, 4]))
        #expect(engine.transcribed.last == [1, 2, 3, 4, 5, 6])
    }

    @Test func recordingModeWaitsForThePauseWithEveryEngine() async {
        let engine = repeatingEngine()
        let (session, _) = session(engine, .recording, limits: .init(sentence: 60, glance: 0))
        session.start()
        await speak(TestSound().say(1, 2, 3, 4), to: session)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(engine.transcribed.isEmpty)
        #expect(await session.finish().text == "One two three four.")
        #expect(engine.transcribed == [[1, 2, 3, 4]])
    }

    @Test func aFailedLookAtAnUnfinishedSentenceDoesNotMatter() async {
        let engine = repeatingEngine()
        engine.transcribe = { $0 == 0 ? .fails(.failed("broken")) : .works }
        let (session, _) = session(engine, .live, limits: .init(sentence: 60, glance: 0))
        session.start()
        await speak(TestSound().say(1, 2, 3), to: session)
        await until { engine.transcribed.count == 1 }
        await speak(TestSound().say(4), to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three four.", language: .english))
        // No second look after the failure.
        #expect(engine.transcribed.count == 2)
    }

    @Test func aSlowEngineOnlyGetsFinishedSentences() async {
        let engine = repeatingEngine()
        engine.transcribe = { _ in .takes(.milliseconds(40)) }
        let (session, _) = session(engine, .live, limits: .init(sentence: 60, glance: 0, longestGlance: 0.02))
        session.start()
        await speak(TestSound().say(1, 2, 3), to: session)
        await until { !session.snapshot.text.open.isEmpty }
        let looks = engine.transcribed.count
        await speak(TestSound().say(4, 5, 6), to: session)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.transcribed.count == looks)
        #expect(await session.finish().text == "One two three four five six.")
    }

    @Test func anEngineThatKnowsEveryLanguageIsAlwaysAskedForTheSame() async {
        let engine = FakeEngine(modes: [.recording], detectsLanguage: false, recognizesEveryLanguage: true)
        engine.spoken = { $0 < 4 ? .german : .english }
        let (session, preview) = session(engine, .recording, languages: [.simplifiedChinese])
        session.start()
        await speak(TestSound().say(1, 2, 3).silence(2).say(4, 5, 6).silence(0.6).say(7, 8), to: session)
        let result = await session.finish()
        #expect(result == VoiceTypingResult(text: "One two three. Four five six seven eight.", language: .english))
        #expect(preview.seen.contains { $0.language == .german })
        // It says how Chinese is written, whatever was heard before.
        #expect(engine.calls.allSatisfy { if case .transcribe(_, let language) = $0 { language == "zh-Hans" } else { true } })
        #expect(!engine.calls.contains { if case .detect = $0 { true } else { false } })
    }

    /// Such an engine writes a word, or the person's own words, for a breath that it gets alone.
    @Test(arguments: [true, false])
    func aBreathGoesToAnEngineThatKnowsEveryLanguageOnlyWithItsSentence(knowsEveryLanguage: Bool) async {
        let engine = FakeEngine(
            modes: [.recording], detectsLanguage: false, recognizesEveryLanguage: knowsEveryLanguage)
        let (session, _) = session(engine, .recording)
        session.start()
        let sentence = TestSound().say(1, 2, 3, peak: 20_000).silence(0.8)
        await speak(sentence.silence(0.3).noise(-80).noise(-52, from: sentence.duration), to: session)
        #expect(await session.finish().text == "One two three.")
        #expect(engine.calls.contains(.transcribe([], "en")) == !knowsEveryLanguage)
    }

    @Test func aSoftLastWordIsFoundTogetherWithItsSentence() async {
        let engine = FakeEngine(modes: [.recording], detectsLanguage: false, recognizesEveryLanguage: true)
        let (session, _) = session(engine, .recording)
        session.start()
        await speak(TestSound().say(1, 2, 3, peak: 20_000).silence(0.8).say(9, peak: 400).noise(-80), to: session)
        #expect(await session.finish().text == "One two three nine.")
    }

    @Test func theFirstLanguageIsUsedIfDetectionDoesNotWork() async {
        let engine = FakeEngine()
        engine.detect = { _ in .fails(.failed("no model")) }
        let (session, _) = session(engine, .recording, languages: [.german, .english])
        session.start()
        await speak(TestSound().say(1, 2, 3), to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three.", language: .german))
    }

    @Test func aPartThatFailedIsTriedAgain() async {
        let engine = FakeEngine()
        engine.transcribe = { $0 == 0 ? .fails(.engineStopped) : .works }
        let (session, _) = session(engine, .recording)
        session.start()
        await speak(twoParts, to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three four five six.", language: .english))
    }

    @Test func soundIsKeptWhileTheEngineFails() async {
        let engine = FakeEngine()
        engine.transcribe = { $0 < 2 ? .fails(.engineStopped) : .works }
        let (session, _) = session(engine, .recording)
        session.start()
        await speak(twoParts, to: session)
        await until { engine.transcribed.count == 2 && !session.snapshot.isRecognizing }
        #expect(session.snapshot.phase == .listening)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three four five six.", language: .english))
    }

    @Test func theTextUntilAFailureIsReturnedWithTheError() async {
        let engine = FakeEngine()
        engine.transcribe = { $0 == 0 ? .works : .fails(.failed("broken")) }
        let (session, _) = session(engine, .recording)
        session.start()
        await speak(TestSound().say(1, 2, 3).silence(2).say(4, 5, 6).silence(2).say(7, 8, 9), to: session)
        let result = await session.finish()
        #expect(result == VoiceTypingResult(text: "One two three.", language: .english, error: .failed("broken")))
        #expect(session.snapshot.phase == .failed(.failed("broken")))
        #expect(session.snapshot.text == LiveText(settled: "One two three."))
    }

    @Test func aLanguageThatIsMissingIsReportedAtOnce() async {
        let engine = FakeEngine()
        engine.transcribe = { _ in .fails(.languageNotInstalled(.english)) }
        let (session, _) = session(engine, .recording)
        session.start()
        await speak(TestSound().say(1, 2, 3).silence(0.6), to: session)
        await until { session.snapshot.phase == .failed(.languageNotInstalled(.english)) }
        await speak(TestSound().say(4), to: session)
        #expect(await session.finish() == VoiceTypingResult(
            text: "", language: .english, error: .languageNotInstalled(.english)))
        #expect(engine.transcribed.count == 1)
    }

    // MARK: - Live mode

    @Test func liveTextFollowsTheVoice() async {
        let engine = FakeEngine()
        let (session, preview) = session(engine, .live)
        session.start()
        await speak(TestSound().say(1), to: session)
        await until { session.snapshot.text.open == "One." }
        await speak(TestSound().say(2, 3), to: session)
        await until { session.snapshot.text == LiveText(settled: "One two.", open: " Three.") }
        let result = await session.finish()
        #expect(result == VoiceTypingResult(text: "One two three.", language: .english))
        #expect(session.snapshot == VoiceTypingSnapshot(
            phase: .finished, text: LiveText(settled: "One two three."), language: .english))
        #expect(engine.calls == [.startLive("en"), .liveFinish, .liveSound([1, 2, 3])])
        #expect(preview.seen.allSatisfy { !$0.isRecognizing })
    }

    @Test func soundBeforeTheEngineIsReadyComesFirst() async {
        let engine = FakeEngine()
        engine.startLive = .takes(.milliseconds(60))
        let (session, _) = session(engine, .live)
        session.start()
        await speak(TestSound().say(1, 2, 3), to: session)
        await until { session.snapshot.text.open == " Three." }
        await speak(TestSound().say(4), to: session)
        #expect(await session.finish().text == "One two three four.")
    }

    @Test func finishBeforeTheEngineIsReadyLosesNothing() async {
        let engine = FakeEngine()
        engine.startLive = .takes(.milliseconds(60))
        let (session, _) = session(engine, .live)
        session.start()
        await speak(TestSound().say(1, 2, 3), to: session)
        #expect(await session.finish().text == "One two three.")
    }

    @Test func theLanguageIsFoundBeforeTheLiveRecognitionStarts() async {
        let engine = FakeEngine()
        engine.spoken = { _ in .german }
        let (session, _) = session(engine, .live, languages: [.english, .german])
        session.start()
        await speak(TestSound().silence(0.5).say(1, 2), to: session)
        try? await Task.sleep(for: .milliseconds(20))
        // Less than a second of speech is not enough.
        #expect(engine.calls == [.prepare])
        await speak(TestSound().say(3, 4), to: session)
        await until { session.snapshot.language == .german && session.snapshot.text.open == " Four." }
        #expect(await session.finish() == VoiceTypingResult(text: "One two three four.", language: .german))
        #expect(engine.calls.contains(.startLive("de")))
    }

    @Test func aShortWordIsEnoughForTheLanguageAtTheEnd() async {
        let engine = FakeEngine()
        engine.spoken = { _ in .german }
        let (session, _) = session(engine, .live, languages: [.english, .german])
        session.start()
        await speak(TestSound().say(1), to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One.", language: .german))
    }

    @Test func noiseBeforeTheFirstWordDoesNotDecideTheLanguage() async {
        let engine = FakeEngine()
        engine.spoken = { $0 < 4 ? nil : .german }
        let (session, _) = session(engine, .live, languages: [.english, .german])
        session.start()
        await speak(TestSound().say(1, 2, 3), to: session)
        await until { engine.calls.contains(.detect([1, 2, 3])) }
        await speak(TestSound().say(4, 5, 6), to: session)
        #expect(await session.finish().language == .german)
    }

    @Test func theFirstLanguageIsUsedIfThereIsNoAnswer() async {
        let engine = FakeEngine()
        engine.spoken = { _ in nil }
        let (session, _) = session(engine, .live, languages: [.german, .english])
        session.start()
        await speak(TestSound().say(1, 2, 3, 4), to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three four.", language: .german))
    }

    @Test func aLiveRecognitionThatFailsIsReplaced() async {
        let engine = FakeEngine()
        engine.liveFails = (3, .engineStopped)
        let (session, preview) = session(engine, .live)
        session.start()
        await speak(TestSound().say(1, 2), to: session)
        await until { !session.snapshot.text.open.isEmpty }
        await speak(TestSound().say(3, 4).silence(0.6), to: session)
        // Goes on while the person speaks, and the text never gets shorter.
        await until { session.snapshot.text.open == "One two three four." }
        await speak(TestSound().say(5, 6), to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three four five six.", language: .english))
        #expect(zip(preview.texts, preview.texts.dropFirst()).allSatisfy { $0.count <= $1.count })
    }

    @Test(arguments: [SpeechEngineError.engineStopped, .failed("broken"), .timedOut])
    func aFailureAtTheEndOfALiveRecognitionIsRepaired(error: SpeechEngineError) async {
        let engine = FakeEngine()
        engine.finishLive = .fails(error)
        let (session, _) = session(engine, .live)
        session.start()
        await speak(twoParts, to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three four five six.", language: .english))
    }

    @Test func theLiveTextStaysIfNothingElseWorks() async {
        let engine = FakeEngine()
        engine.liveFails = (3, .engineStopped)
        engine.transcribe = { _ in .fails(.failed("broken")) }
        let (session, _) = session(engine, .live)
        session.start()
        await speak(TestSound().say(1, 2), to: session)
        await until { session.snapshot.text.open == " Two." }
        await speak(TestSound().say(3, 4), to: session)
        #expect(await session.finish() == VoiceTypingResult(
            text: "One. Two.", language: .english, error: .failed("broken")))
    }

    @Test func afterMinutesOfSpeechTheBeginningKeepsItsLiveText() async {
        let engine = FakeEngine()
        engine.liveFails = (13, .engineStopped)
        let (session, _) = session(engine, .live, limits: .init(recording: 2))
        session.start()
        await speak(TestSound().say(1...12), to: session)
        await until { session.snapshot.text.open == " Twelve." }
        await speak(TestSound().silence(2).say(13, 14, 15), to: session)
        let result = await session.finish()
        #expect(result.error == nil)
        #expect(result.text.hasPrefix("One two three four five six seven eight nine ten eleven. Twelve."))
        #expect(result.text.hasSuffix("Thirteen fourteen fifteen."))
    }

    @Test func aFailedDetectionIsRepairedToo() async {
        let engine = FakeEngine()
        engine.spoken = { _ in .german }
        engine.detect = { $0 == 0 ? .fails(.engineStopped) : .works }
        let (session, _) = session(engine, .live, languages: [.english, .german])
        session.start()
        await speak(twoParts, to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three four five six.", language: .german))
    }

    @Test func anEngineWithOnlyLiveModeHearsLive() async {
        let engine = FakeEngine(modes: [.live])
        let (session, _) = session(engine, .recording)
        session.start()
        await speak(twoParts, to: session)
        #expect(await session.finish().text == "One two three four five six.")
        #expect(engine.transcribed.isEmpty)
    }

    @Test func anEngineWithoutLiveModeGetsParts() async {
        let engine = FakeEngine(modes: [.recording])
        let (session, _) = session(engine, .live)
        session.start()
        await speak(twoParts, to: session)
        #expect(await session.finish().text == "One two three four five six.")
    }

    // MARK: - Both modes

    @Test(arguments: RecognitionMode.allCases) func withoutSoundThereIsNoWait(mode: RecognitionMode) async {
        let engine = FakeEngine()
        engine.prepare = .hangs
        engine.startLive = .hangs
        let (session, _) = session(engine, mode)
        session.start()
        let start = ContinuousClock.now
        #expect(await session.finish() == VoiceTypingResult(text: "", language: .english))
        #expect(start.duration(to: .now) < .seconds(5))
        #expect(session.snapshot.phase == .finished)
        #expect(engine.transcribed.isEmpty)
    }

    @Test(arguments: RecognitionMode.allCases) func silenceIsNotSentToARecognizer(mode: RecognitionMode) async {
        let engine = FakeEngine()
        let (session, _) = session(engine, mode)
        session.start()
        await speak(TestSound().silence(1).noise(-75), to: session)
        #expect(await session.finish().text == "")
        #expect(engine.transcribed.isEmpty)
        #expect(!engine.calls.contains(.liveFinish))
    }

    @Test(arguments: RecognitionMode.allCases, [FakeEngine.Behavior.hangs, .fails(.engineStopped)])
    func finishAlwaysReturns(mode: RecognitionMode, behavior: FakeEngine.Behavior) async {
        for step in 0..<4 {
            let engine = FakeEngine()
            switch step {
            case 0: engine.prepare = behavior
            case 1: engine.detect = { _ in behavior }
            case 2: engine.startLive = behavior
            default: engine.finishLive = behavior
            }
            // At first only one step does not work, then nothing after it does.
            for isBroken in [false, true] {
                if isBroken { engine.transcribe = { _ in behavior } }
                let (session, _) = session(engine, mode, languages: [.english, .german], limits: Self.short)
                session.start()
                await speak(twoParts, to: session)
                let start = ContinuousClock.now
                let result = await session.finish()
                #expect(start.duration(to: .now) < .seconds(5))
                #expect(session.snapshot.text.settled == result.text)
                if result.error == nil {
                    #expect(result.text == "One two three four five six.", "step \(step)")
                    #expect(session.snapshot.phase == .finished)
                } else {
                    #expect(session.snapshot.phase == result.error.map { .failed($0) })
                }
            }
        }
    }

    @Test func aHangingEngineIsReported() async {
        let engine = FakeEngine()
        engine.transcribe = { $0 == 0 ? .works : .hangs }
        let (session, _) = session(engine, .recording, limits: Self.short)
        session.start()
        await speak(TestSound().say(1, 2, 3).silence(2).say(4, 5, 6), to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three.", language: .english, error: .timedOut))
        #expect(engine.calls.contains(.unload))
    }

    @Test func aHangingEngineIsReplacedAndNothingIsLost() async {
        let engine = FakeEngine()
        engine.transcribe = { $0 == 1 ? .hangs : .works }
        let (session, _) = session(engine, .recording, limits: Self.short)
        session.start()
        await speak(TestSound().say(1, 2, 3).silence(2).say(4, 5, 6), to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three. Four five six.", language: .english))
        #expect(engine.calls.count { $0 == .unload } == 1)
    }

    @Test func aHangingLiveRecognitionIsReplacedAndNothingIsLost() async {
        let engine = FakeEngine()
        engine.finishLive = .hangs
        let (session, _) = session(engine, .live, limits: Self.short)
        session.start()
        await speak(twoParts, to: session)
        #expect(await session.finish() == VoiceTypingResult(text: "One two three four five six.", language: .english))
        #expect(engine.calls.contains(.unload))
    }

    /// The person was already speaking when the microphone opened.
    @Test func speechWithoutTextIsHeardOnceMoreWithoutItsBeginning() async {
        let engine = FakeEngine()
        engine.write = { numbers, _ in numbers.first == 1 ? "" : TestSound.text(numbers) }
        let (session, _) = session(engine, .recording)
        session.start()
        await speak(TestSound().say(1, seconds: 0.2).say(2, 3, 4), to: session)
        #expect(await session.finish().text == "Two three four.")
        #expect(engine.transcribed == [[1, 2, 3, 4], [2, 3, 4]])
    }

    @Test func moreSoundGetsMoreTime() async {
        let engine = FakeEngine()
        engine.transcribe = { _ in .takes(.milliseconds(250)) }
        let (session, _) = session(engine, .recording, limits: .init(call: 0.05, perSecond: 0.4, lastWords: 0.1))
        session.start()
        await speak(TestSound().say(1, 2, 3), to: session)
        #expect(await session.finish().error == nil)
    }

    @Test(arguments: RecognitionMode.allCases) func aMissingEngineIsReported(mode: RecognitionMode) async {
        let (missing, _) = session(FakeEngine(isAvailable: false), mode)
        missing.start()
        #expect(missing.snapshot.phase == .failed(.engineUnavailable))
        missing.append([1, 2, 3])
        #expect(await missing.finish() == VoiceTypingResult(text: "", error: .engineUnavailable))

        let (unknown, _) = session(FakeEngine(), mode, languages: [.korean])
        unknown.start()
        #expect(await unknown.finish().error == .languageNotSupported(.korean))
        let (none, _) = session(FakeEngine(), mode, languages: [])
        none.start()
        #expect(await none.finish().error != nil)
    }

    @Test(arguments: RecognitionMode.allCases, 0..<6) func nothingArrivesAfterCancel(mode: RecognitionMode, step: Int) async {
        let engine = FakeEngine()
        let slow = FakeEngine.Behavior.takes(.milliseconds(20))
        engine.prepare = slow
        engine.detect = { _ in slow }
        engine.startLive = slow
        // The last step cancels while the end is on its way, so that may not come too early.
        let last = step == 5 ? FakeEngine.Behavior.hangs : slow
        engine.finishLive = last
        engine.transcribe = { _ in last }
        let (session, preview) = session(engine, mode, languages: [.english, .german])
        var finishing: Task<VoiceTypingResult, Never>?
        if step > 0 { session.start() }
        if step > 1 { await speak(TestSound().say(1), to: session) }
        if step > 2 { await speak(TestSound().say(2, 3, 4).silence(0.6), to: session) }
        if step > 3 { try? await Task.sleep(for: .milliseconds(50)) }
        if step > 4 {
            finishing = Task { await session.finish() }
            await until { session.snapshot.phase == .finishing }
        }
        session.cancel()
        let count = preview.seen.count
        #expect(session.snapshot == VoiceTypingSnapshot())
        if let finishing { #expect(await finishing.value == VoiceTypingResult(text: "")) }
        session.append(twoParts.samples)
        try? await Task.sleep(for: .milliseconds(70))
        #expect(preview.seen.count == count)
        #expect(session.snapshot == VoiceTypingSnapshot())
        #expect(await session.finish() == VoiceTypingResult(text: ""))
        // A recognition that started in the meantime is stopped too.
        #expect(engine.calls.count { $0 == .liveCancel } == engine.calls.count { $0 == .startLive("en") })
    }

    @Test(arguments: RecognitionMode.allCases) func nothingArrivesAfterFinish(mode: RecognitionMode) async {
        let engine = FakeEngine()
        let (session, preview) = session(engine, mode)
        session.start()
        await speak(twoParts, to: session)
        let result = await session.finish()
        let count = preview.seen.count
        session.append(twoParts.samples)
        session.start()
        session.cancel()
        #expect(await session.finish() == result)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(preview.seen.count == count)
        #expect(session.snapshot.phase == .finished)
    }

    @Test(arguments: RecognitionMode.allCases) func manyQuickPressesDoNotMix(mode: RecognitionMode) async {
        let engine = FakeEngine()
        engine.startLive = .takes(.milliseconds(3))
        engine.transcribe = { _ in .takes(.milliseconds(3)) }
        var results: [Task<VoiceTypingResult, Never>] = []
        for press in 0..<20 {
            let (session, _) = session(engine, mode)
            session.start()
            await speak(TestSound().say(press, seconds: 0.3), to: session)
            if press % 4 == 3 {
                session.cancel()
            } else {
                results.append(Task { await session.finish() })
            }
        }
        var finished: [VoiceTypingResult] = []
        for result in results { finished.append(await result.value) }
        #expect(finished == (0..<20).filter { $0 % 4 != 3 }.map {
            VoiceTypingResult(text: TestSound.text([$0]), language: .english)
        })
    }

    @Test(arguments: RecognitionMode.allCases) func correctionsAreInThePreviewAndTheResult(mode: RecognitionMode) async {
        let engine = FakeEngine()
        engine.write = { words, options in
            #expect(options.hotWords == ["ClickMic"])
            return TestSound.text(words)
        }
        let vocabulary = Vocabulary(entries: [VocabularyEntry(word: "ClickMic", misheard: ["two"])])
        let (session, preview) = session(engine, mode, vocabulary: vocabulary)
        session.start()
        await speak(TestSound().say(1, 2, 3).silence(0.6), to: session)
        await until { session.snapshot.text.settled.contains("ClickMic") || session.snapshot.text.open.contains("ClickMic") }
        #expect(await session.finish().text == "One ClickMic three.")
        #expect(preview.texts.allSatisfy { !$0.lowercased().contains("two") })
    }

    @Test(arguments: RecognitionMode.allCases) func theLevelMovesWithTheVoice(mode: RecognitionMode) async {
        let (session, preview) = session(FakeEngine(), mode)
        session.start()
        // A quiet remote.
        await speak(TestSound().silence(1).noise(-70), to: session)
        #expect(session.snapshot.level < 0.05)
        await speak(TestSound().say(1, peak: 328), to: session)
        #expect(preview.seen.map(\.level).allSatisfy { (0...1).contains($0) })
        let quiet = session.snapshot.level
        await speak(TestSound().say(2, 3, peak: 20_000), to: session)
        #expect(session.snapshot.level > quiet)
        _ = await session.finish()
        #expect(session.snapshot.level == 0)
    }

    @Test func theLevelAloneIsNotReportedTooOften() async {
        let (session, preview) = session(FakeEngine(), .live)
        session.start()
        let start = ContinuousClock.now
        while start.duration(to: .now) < .milliseconds(200) {
            session.append([Int16](repeating: 0, count: 240))
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect((1...8).contains(preview.seen.count))
    }
}

@Suite struct LevelMeterTests {
    private func value(_ level: Float, floor: Float, frames: Int = 15) -> Double {
        var meter = LevelMeter()
        for _ in 0..<frames { meter.add(level: level, floor: floor) }
        return meter.value
    }

    @Test func quietSpeechIsWellVisible() {
        #expect(value(-50, floor: -68) > 0.4)
        #expect(value(-45, floor: -68) < 0.75)
        #expect(value(-15, floor: -68) > 0.95)
    }

    @Test func theBackgroundIsNotShown() {
        #expect(value(-68, floor: -68) == 0)
        #expect(value(-40, floor: -40) == 0)
        #expect(value(-100, floor: -76) == 0)
    }
}
