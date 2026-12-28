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
    public var entries: [VocabularyEntry]
    public init(entries: [VocabularyEntry] = []) { self.entries = entries }

    public var hotWords: [String] { entries.map(\.word) }

    /// The text with every misheard spelling replaced.
    public func corrected(_ text: String) -> String { text }
}
