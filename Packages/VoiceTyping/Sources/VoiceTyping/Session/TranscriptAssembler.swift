import Foundation

/// Joins the texts of parts that were recognized one by one.
struct TranscriptAssembler {
    private(set) var text = ""
    /// Words that keep their capital letter in the middle of a sentence.
    private let ownCapitals: Set<String>

    init(hotWords: [String] = []) {
        ownCapitals = Set(hotWords.compactMap { $0.split(separator: " ").first.map(String.init) })
    }

    mutating func append(_ part: RecognizedText) {
        var addition = Self.withoutOpenEnding(part)
        guard !addition.isEmpty else { return }
        if !text.isEmpty, !Self.endsSentence(text) {
            addition = continuingSentence(addition, language: part.language)
        }
        text += Self.space(between: text, and: addition) + addition
    }

    /// Without the dots an engine writes where the speaker has not finished the sentence.
    static func withoutOpenEnding(_ part: RecognizedText) -> String {
        var text = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard part.endsSentence == false || text.hasSuffix("…") || text.hasSuffix("...") else { return text }
        while let last = text.last, ".…。".contains(last) || last.isWhitespace { text.removeLast() }
        return text
    }

    static func endsSentence(_ text: String) -> Bool {
        let last = text.last { !"\"'”’»)）」』".contains($0) && !$0.isWhitespace }
        return last.map { ".?!…。？！".contains($0) } ?? false
    }

    /// "把这个 function 改成", "下午3点", "用。Then".
    static func space(between text: String, and addition: String) -> String {
        guard let last = text.last, let first = addition.first, !last.isWhitespace, !first.isWhitespace else { return "" }
        if last.isWideMark || first.isWideMark || first.isClosingMark { return "" }
        if last.isWrittenWithoutSpaces, first.isWrittenWithoutSpaces || first.isNumber { return "" }
        if last.isNumber, first.isWrittenWithoutSpaces { return "" }
        return " "
    }

    /// The engine starts every part with a capital letter. German is left alone, since its nouns have one anyway.
    private func continuingSentence(_ text: String, language: SpeechLanguage) -> String {
        guard ["en", "es", "fr", "pt"].contains(language.rawValue.prefix(2)),
              let start = text.firstIndex(where: { $0.isLetter || $0.isNumber }), text[start].isUppercase
        else { return text }
        let word = text[start...].prefix { $0.isLetter || $0.isNumber || "'’-".contains($0) }
        let rest = word.dropFirst()
        if ownCapitals.contains(String(word)) || rest.contains(where: \.isUppercase) { return text }
        if word.first == "I", rest.isEmpty || "'’".contains(rest.first ?? " ") { return text }
        // "C" or "X" is a name, "A" and "Y" are words.
        if rest.isEmpty, !"AÀEÉOÓUY".contains(word) { return text }
        return text[..<start] + text[start].lowercased() + text[text.index(after: start)...]
    }
}

extension Character {
    /// Chinese characters and Japanese kana.
    var isWrittenWithoutSpaces: Bool {
        guard let scalar = unicodeScalars.first?.value else { return false }
        return switch scalar {
        case 0x3005...0x3007, 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xF900...0xFAFF, 0xFF66...0xFF9F, 0x20000...0x3FFFF: true
        default: false
        }
    }

    /// Chinese and Japanese punctuation, which brings its own space.
    fileprivate var isWideMark: Bool {
        guard let scalar = unicodeScalars.first?.value, !isWrittenWithoutSpaces, !isLetter, !isNumber else { return false }
        return (0x3000...0x303F).contains(scalar) || (0xFF00...0xFFEF).contains(scalar)
    }

    fileprivate var isClosingMark: Bool { ",.;:?!%…)]}»”’".contains(self) }

    var isHangul: Bool {
        unicodeScalars.first.map { (0xAC00...0xD7A3).contains($0.value) } ?? false
    }
}

extension StringProtocol {
    /// A Korean word can carry one of these at its end, without a space.
    var isKoreanParticle: Bool {
        [
            "은", "는", "이", "가", "을", "를", "의", "에", "에서", "에게", "한테", "께", "도", "만", "로", "으로", "와", "과",
            "랑", "이랑", "하고", "나", "이나", "까지", "부터", "처럼", "보다", "라고", "이라고", "입니다", "이에요", "예요",
        ].contains(String(self))
    }
}
