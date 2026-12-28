import Foundation

/// A word the person taught ClickMic.
public struct VocabularyEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// How the word is written. It is also a hot word: the engine expects to hear it.
    public var word: String
    /// What the engine writes by mistake. Replaced by `word`.
    public var misheard: [String]
    public init(id: UUID = UUID(), word: String, misheard: [String] = []) {
        self.id = id
        self.word = word
        self.misheard = misheard
    }
}

/// The person's own words and corrections.
public struct Vocabulary: Codable, Equatable, Sendable {
    public static let maximumEntries = 200
    /// Characters in one word or spelling.
    public static let maximumLength = 60

    public var entries: [VocabularyEntry]
    public init(entries: [VocabularyEntry] = []) { self.entries = entries }

    /// Every word once.
    public var hotWords: [String] { Self.withoutDoubles(entries.map { Self.tidied($0.word) }) }

    /// The text with every misheard spelling replaced.
    public func corrected(_ text: String) -> String {
        var found: [(range: Range<String.Index>, word: String)] = []
        for (spelling, word) in corrections {
            var rest = text.startIndex..<text.endIndex
            while let range = text.range(of: spelling, options: .caseInsensitive, range: rest), !range.isEmpty {
                let isFree = !found.contains { $0.range.overlaps(range) }
                if isFree, Self.isWhole(range, in: text), !Self.isPart(range, of: word, in: text) {
                    found.append((range, word))
                    rest = range.upperBound..<text.endIndex
                } else {
                    rest = text.index(after: range.lowerBound)..<text.endIndex
                }
            }
        }
        var result = "", end = text.startIndex
        for (range, word) in found.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            result += text[end..<range.lowerBound] + word
            end = range.upperBound
        }
        return result + text[end...]
    }

    /// The vocabulary without spaces around words, empty words and doubles, and not longer than allowed.
    /// "Rust, Claude" typed as one word becomes two.
    public func cleaned() -> Vocabulary {
        var cleaned: [VocabularyEntry] = []
        for entry in entries {
            // With a spelling to replace, the comma belongs to the word.
            let spellings = Self.words(in: entry.misheard.joined(separator: ","))
            let words = spellings.isEmpty ? Self.words(in: entry.word) : [Self.tidied(entry.word)]
            for (index, word) in words.enumerated() where !word.isEmpty {
                if let known = cleaned.firstIndex(where: { $0.word == word }) {
                    cleaned[known].misheard = Self.withoutDoubles(cleaned[known].misheard + spellings)
                } else if cleaned.count < Self.maximumEntries {
                    cleaned.append(VocabularyEntry(id: index == 0 ? entry.id : UUID(), word: word, misheard: spellings))
                }
            }
        }
        return Vocabulary(entries: cleaned.map { entry in
            VocabularyEntry(id: entry.id, word: entry.word, misheard: entry.misheard.filter { $0 != entry.word })
        })
    }

    /// The words of a list a person typed, separated by commas or lines.
    public static func words(in typed: String) -> [String] {
        withoutDoubles(typed.split { ",，、;；\n\r".contains($0) }.map { tidied(String($0)) })
    }

    private static func tidied(_ word: String) -> String {
        let words = word.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(words.prefix(maximumLength)).trimmingCharacters(in: .whitespaces)
    }

    private static func withoutDoubles(_ words: [String]) -> [String] {
        var known: Set<String> = []
        return words.filter { !$0.isEmpty && known.insert($0.lowercased()).inserted }
    }

    /// What to replace by what: the longest spelling first, and always in the same order.
    private var corrections: [(spelling: String, word: String)] {
        entries.flatMap { entry in
            entry.misheard.map { (spelling: Self.tidied($0), word: Self.tidied(entry.word)) }
        }
        .filter { !$0.spelling.isEmpty && !$0.word.isEmpty && $0.spelling != $0.word }
        .sorted {
            ($1.spelling.count, $0.spelling.lowercased(), $0.word) < ($0.spelling.count, $1.spelling.lowercased(), $1.word)
        }
    }

    /// "rost" is a word in "Rost geschrieben" and in "用Rost写的", but not in "frost".
    private static func isWhole(_ range: Range<String.Index>, in text: String) -> Bool {
        func belongsTogether(_ one: Character, _ other: Character) -> Bool {
            [one, other].allSatisfy { ($0.isLetter || $0.isNumber) && !$0.isWrittenWithoutSpaces }
                && one.isHangul == other.isHangul
        }
        if range.lowerBound > text.startIndex,
           belongsTogether(text[text.index(before: range.lowerBound)], text[range.lowerBound]) { return false }
        guard range.upperBound < text.endIndex,
              belongsTogether(text[text.index(before: range.upperBound)], text[range.upperBound])
        else { return true }
        return text[range.upperBound...].prefix { $0.isLetter || $0.isNumber }.isKoreanParticle
    }

    /// True if the word is already there: "巧" stands for "巧麦", but "巧麦" does not become "巧麦麦".
    private static func isPart(_ range: Range<String.Index>, of word: String, in text: String) -> Bool {
        var rest = word.startIndex..<word.endIndex
        while let inside = word.range(of: text[range], options: .caseInsensitive, range: rest) {
            let before = word[..<inside.lowerBound], after = word[inside.upperBound...]
            if text[..<range.lowerBound].lowercased().hasSuffix(before.lowercased()),
               text[range.upperBound...].lowercased().hasPrefix(after.lowercased()),
               !(before.isEmpty && after.isEmpty) { return true }
            rest = word.index(after: inside.lowerBound)..<word.endIndex
        }
        return false
    }
}
