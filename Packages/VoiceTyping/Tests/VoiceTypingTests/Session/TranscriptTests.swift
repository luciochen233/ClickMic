import Foundation
import Testing
@testable import VoiceTyping

@Suite struct TranscriptAssemblerTests {
    private func join(
        _ parts: [(text: String, ends: Bool?)], _ language: SpeechLanguage, hotWords: [String] = []
    ) -> String {
        var assembler = TranscriptAssembler(hotWords: hotWords)
        for part in parts {
            assembler.append(RecognizedText(text: part.text, language: language, endsSentence: part.ends))
        }
        return assembler.text
    }

    @Test func chineseAndJapaneseHaveNoSpaceBetweenParts() {
        #expect(join([("今天下午开会。", true), ("请准备材料。", true)], .simplifiedChinese) == "今天下午开会。请准备材料。")
        #expect(join([("今日の午後3時に", nil), ("会議をします。", true)], .japanese) == "今日の午後3時に会議をします。")
    }

    @Test func wordsWithLettersHaveASpaceBetweenThem() {
        #expect(join([("Good morning.", true), ("How are you?", true)], .english) == "Good morning. How are you?")
        #expect(join([("오늘 오후", false), ("회의를 합니다.", true)], .korean) == "오늘 오후 회의를 합니다.")
    }

    @Test func chineseAndLatinWordsAreSpacedLikeTheEngineDoes() {
        #expect(join([("把这个", false), ("function", false), ("改成", false)], .simplifiedChinese) == "把这个 function 改成")
        #expect(join([("今天下午", false), ("3", false), ("点", false)], .simplifiedChinese) == "今天下午3点")
        #expect(join([("好的。", true), ("GitHub 上有。", true)], .simplifiedChinese) == "好的。GitHub 上有。")
        #expect(join([("用 Rust", false), ("，很快。", true)], .simplifiedChinese) == "用 Rust，很快。")
        #expect(join([("Done.", true), ("好的。", true)], .simplifiedChinese) == "Done. 好的。")
    }

    @Test(arguments: ["…", "...", " …", "……"]) func anOpenEndIsRemovedAndTheSentenceGoesOn(ending: String) {
        #expect(join([("Open the" + ending, nil), ("Pull request.", true)], .english) == "Open the pull request.")
    }

    @Test func aFullStopGoesIfTheEngineHeardThatTheSentenceGoesOn() {
        #expect(join([("Open the.", false), ("Pull request.", true)], .english) == "Open the pull request.")
        #expect(join([("我昨天。", false), ("去了。", true)], .simplifiedChinese) == "我昨天去了。")
        #expect(join([("Open it.", nil), ("Pull request.", true)], .english) == "Open it. Pull request.")
    }

    @Test func theLastPartKeepsNoOpenEndEither() {
        #expect(join([("Let's meet this after...", false)], .english) == "Let's meet this after")
    }

    @Test(arguments: [
        (SpeechLanguage.english, "The plan.", "and the plan."), (.spanish, "El plan.", "and el plan."),
        (.french, "Le plan.", "and le plan."), (.brazilianPortuguese, "O plano.", "and o plano."),
        (.spanish, "¿Qué hora es?", "and ¿qué hora es?"), (.french, "À trois heures.", "and à trois heures."),
        (.german, "Der Plan.", "and Der Plan."),
    ]) func theNextPartStartsInLowerCase(language: SpeechLanguage, next: String, expected: String) {
        #expect(join([("and…", nil), (next, true)], language) == expected)
    }

    @Test(arguments: [
        "I think so.", "I'm here.", "I’ll go.", "GitHub is down.", "NASA said so.", "Claude knows.", "C is a language.",
        "3D is nice.",
    ]) func someWordsStayCapitalized(next: String) {
        #expect(join([("and…", nil), (next, true)], .english, hotWords: ["Claude Code", "Claude"]) == "and " + next)
    }

    @Test func aNewSentenceKeepsItsCapital() {
        #expect(join([("Is it?", nil), ("The plan.", true)], .english) == "Is it? The plan.")
        #expect(join([("He said \"yes.\"", nil), ("The plan.", true)], .english) == "He said \"yes.\" The plan.")
    }

    @Test func emptyPartsChangeNothing() {
        #expect(join([("", nil), ("One.", true), (" ", nil), ("...", nil), ("Two.", true)], .english) == "One. Two.")
    }
}

@Suite struct TranscriptTests {
    private func part(_ seconds: TimeInterval, after pause: TimeInterval = 0.5) -> PauseSegmenter.Part {
        PauseSegmenter.Part(
            audio: SpeechAudio(samples: [Int16](repeating: 1, count: Int(seconds * 16_000))), speech: seconds,
            pauseBefore: pause, endsAtPause: true)
    }

    private func transcript(_ text: String, seconds: TimeInterval, ends: Bool? = nil) -> Transcript {
        var transcript = Transcript(hotWords: [])
        transcript.add(
            RecognizedText(text: text, language: .english, endsSentence: ends), of: part(seconds), language: .english)
        return transcript
    }

    @Test func aPartIsRecognizedTogetherWithItsSentence() throws {
        var transcript = transcript("Open the pull.", seconds: 2)
        let next = part(1)
        let audio = try #require(transcript.passage(with: next, language: .english))
        #expect(audio.duration == 3)
        let text = RecognizedText(text: "Open the pull request.", language: .english)
        let isTaken = transcript.extend(with: text, audio: audio, part: next)
        #expect(isTaken)
        #expect(transcript.text == LiveText(settled: "", open: "Open the pull request."))
    }

    @Test func aSentenceThatIsOverStaysAsItIs() {
        #expect(transcript("It is done.", seconds: 2).passage(with: part(1, after: 2), language: .english) == nil)
        #expect(transcript("It is done.", seconds: 11).passage(with: part(1), language: .english) == nil)
        #expect(transcript("Is it done?", seconds: 2).passage(with: part(1), language: .english) == nil)
        #expect(transcript("It is", seconds: 11).passage(with: part(1, after: 2), language: .english) != nil)
        #expect(transcript("It is.", seconds: 11, ends: false).passage(with: part(1), language: .english) != nil)
        #expect(transcript("It is", seconds: 15).passage(with: part(6), language: .english) == nil)
        #expect(transcript("It is", seconds: 2).passage(with: part(1), language: .german) == nil)
    }

    @Test func aTextThatLeavesOutTheNewPartIsNotTaken() {
        var transcript = transcript("会議をします。", seconds: 2)
        let same = RecognizedText(text: "会議をします。", language: .japanese)
        let isTaken = transcript.extend(with: same, audio: SpeechAudio(), part: part(1))
        #expect(!isTaken)
        #expect(transcript.text.open == "会議をします。")
    }

    @Test func finishedSentencesAreSettled() {
        var transcript = transcript("One…", seconds: 2)
        transcript.add(RecognizedText(text: "Two.", language: .english), of: part(1), language: .english)
        #expect(transcript.text == LiveText(settled: "One", open: " two."))
        transcript.add(RecognizedText(text: "", language: .english), of: part(1), language: .english)
        #expect(transcript.text == LiveText(settled: "One", open: " two."))
    }
}
