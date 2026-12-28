import Foundation

/// The text of a recording whose parts are recognized one after the other.
///
/// An engine understands a few words far better in their sentence than alone: "新版本的" + "发布计划" came back as
/// "新版本的发展史。" + "发布计划。" So a new part is recognized together with the sentence before it, and the text of that
/// sentence can still change.
struct Transcript {
    /// Longer pieces take the engine too long, and it needs no more to understand a sentence.
    private static let longestPassage: TimeInterval = 20
    /// After a full stop, a new passage starts if the pause or the passage is this long. A full stop alone means
    /// little, since engines also write one where the speaker only paused.
    private static let longPause: TimeInterval = 1.5
    private static let longPassage: TimeInterval = 10

    private struct Passage {
        var audio: SpeechAudio
        var text: RecognizedText
        var language: SpeechLanguage
    }

    private var settled: TranscriptAssembler
    private var open: Passage?

    init(hotWords: [String], beginning: String = "", language: SpeechLanguage = .english) {
        settled = TranscriptAssembler(hotWords: hotWords)
        settled.append(RecognizedText(text: beginning, language: language))
    }

    var text: LiveText {
        guard let open else { return LiveText(settled: settled.text) }
        var whole = settled
        whole.append(open.text)
        return LiveText(settled: settled.text, open: String(whole.text.dropFirst(settled.text.count)))
    }

    /// The sound of the last sentence and the new part, if they belong together.
    func passage(with part: PauseSegmenter.Part, language: SpeechLanguage) -> SpeechAudio? {
        guard let open, open.language == language,
              open.audio.duration + part.audio.duration <= Self.longestPassage
        else { return nil }
        let isOver = open.text.endsSentence ?? true && TranscriptAssembler.endsSentence(open.text.text)
        let isLong = part.pauseBefore >= Self.longPause || open.audio.duration >= Self.longPassage
        let isQuestion = open.text.text.last.map { "?!？！".contains($0) } ?? false
        return isOver && (isLong || isQuestion) ? nil : SpeechAudio(samples: open.audio.samples + part.audio.samples)
    }

    /// Takes the text of a sound from `passage(with:language:)`. False if the engine left something out, which
    /// happens after a pause. The part then has to be recognized alone.
    mutating func extend(with text: RecognizedText, audio: SpeechAudio, part: PauseSegmenter.Part) -> Bool {
        guard let last = open, Self.length(of: text) > Self.length(of: last.text) else { return false }
        open = Passage(audio: audio, text: Self.text(text, of: part), language: last.language)
        return true
    }

    mutating func add(_ text: RecognizedText, of part: PauseSegmenter.Part, language: SpeechLanguage) {
        guard Self.length(of: text) > 0 else { return }
        if let open { settled.append(open.text) }
        open = Passage(audio: part.audio, text: Self.text(text, of: part), language: language)
    }

    private static func text(_ text: RecognizedText, of part: PauseSegmenter.Part) -> RecognizedText {
        var text = text
        if !part.endsAtPause, text.endsSentence == nil { text.endsSentence = false }
        return text
    }

    /// Letters and digits.
    private static func length(of text: RecognizedText) -> Int {
        text.text.count { $0.isLetter || $0.isNumber }
    }
}
