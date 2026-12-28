import Foundation
import Testing
import VoiceTyping

@Suite struct VocabularyTests {
    private func vocabulary(_ entries: (String, [String])...) -> Vocabulary {
        Vocabulary(entries: entries.map { VocabularyEntry(word: $0.0, misheard: $0.1) })
    }

    @Test(arguments: [
        ("Rost geschrieben", "Rust geschrieben"), ("in ROST.", "in Rust."), ("frost and rosty", "frost and rosty"),
        ("用Rost写的", "用Rust写的"), ("rost, rost", "Rust, Rust"), ("rost2", "rost2"), ("", ""), ("(rost)", "(Rust)"),
    ]) func onlyWholeWordsAreReplaced(text: String, expected: String) {
        #expect(vocabulary(("Rust", ["rost"])).corrected(text) == expected)
    }

    @Test func chineseAndJapaneseAreReplacedAnywhere() {
        #expect(vocabulary(("巧麦", ["敲脉", "桥麦"])).corrected("请打开敲脉设置，桥麦。") == "请打开巧麦设置，巧麦。")
        #expect(vocabulary(("会議", ["怪義"])).corrected("今日の怪義をします") == "今日の会議をします")
    }

    @Test func koreanWordsKeepTheirParticles() {
        let words = vocabulary(("클릭믹", ["클릭미"]), ("Rust", ["러스트"]))
        #expect(words.corrected("클릭미를 열고 러스트로 써요") == "클릭믹를 열고 Rust로 써요")
        #expect(words.corrected("클릭미디어") == "클릭미디어")
    }

    @Test func severalWordsCanBecomeOne() {
        #expect(vocabulary(("ClickMic", ["click mic", "click Mike"])).corrected("Open Click mic, not click mike.")
            == "Open ClickMic, not ClickMic.")
    }

    @Test func theLongestSpellingComesFirst() {
        let words = vocabulary(("A", ["one"]), ("B", ["one two three"]), ("C", ["zero one"]))
        #expect(words.corrected("zero one two three one") == "zero B A")
    }

    @Test func aReplacementIsNotReplacedAgain() {
        #expect(vocabulary(("two", ["one"]), ("three", ["two"])).corrected("one two") == "two three")
        #expect(vocabulary(("b a", ["a"])).corrected("a a") == "b a b a")
    }

    @Test func aWordThatIsAlreadyThereStays() {
        #expect(vocabulary(("巧麦", ["巧"])).corrected("巧麦和巧") == "巧麦和巧麦")
        #expect(vocabulary(("click mic", ["click"])).corrected("Click Mic or click") == "Click Mic or click mic")
    }

    @Test func emptyAndIdenticalSpellingsDoNothing() {
        #expect(vocabulary(("Rust", ["", " ", "Rust"]), ("", ["is"])).corrected("Rust is here") == "Rust is here")
        #expect(vocabulary(("GitHub", ["github"])).corrected("github Github") == "GitHub GitHub")
    }

    @Test func theOrderOfTheEntriesDoesNotMatter() {
        let entries = [("X", ["foo", "bar"]), ("Y", ["foo bar"]), ("Z", ["Foo"]), ("W", ["bar baz"])].map {
            VocabularyEntry(word: $0.0, misheard: $0.1)
        }
        let text = "foo bar baz foo bar foo baz"
        let expected = Vocabulary(entries: entries).corrected(text)
        #expect(Vocabulary(entries: entries.reversed()).corrected(text) == expected)
        #expect(Vocabulary(entries: [entries[2], entries[0], entries[3], entries[1]]).corrected(text) == expected)
    }

    @Test func specialCharactersAreOrdinaryText() {
        #expect(vocabulary(("C++", ["c plus plus"]), ("$1", ["a.c"])).corrected("c plus plus abc a.c") == "C++ abc $1")
    }

    @Test func hotWordsHaveNoDoubles() {
        #expect(vocabulary(("Rust", []), (" rust ", ["rost"]), ("", ["a"]), ("Claude", [])).hotWords == ["Rust", "Claude"])
    }

    @Test func aTypedListIsSplitAndCleaned() {
        #expect(Vocabulary.words(in: " rost, Rast ,, rost，ross\n rast、 a   b ") == ["rost", "Rast", "ross", "a b"])
        #expect(Vocabulary.words(in: String(repeating: "x", count: 99)).map(\.count) == [60])
    }

    @Test func typedEntriesAreCleaned() {
        let first = VocabularyEntry(word: " Rust,  Claude  Code ", misheard: [""])
        let cleaned = Vocabulary(entries: [
            first, VocabularyEntry(word: "Rust", misheard: ["rost, Rust", "ROST"]), VocabularyEntry(word: "  "),
        ]).cleaned()
        #expect(cleaned.entries.map(\.word) == ["Rust", "Claude Code"])
        #expect(cleaned.entries.map(\.misheard) == [["rost"], []])
        #expect(cleaned.entries.first?.id == first.id)
        #expect(Set(cleaned.entries.map(\.id)).count == 2)
        #expect(cleaned.cleaned() == cleaned)
    }

    @Test func thereAreLimits() {
        let many = Vocabulary(entries: (0..<300).map { VocabularyEntry(word: "word\($0)") }).cleaned()
        #expect(many.entries.count == 200)
        #expect(many.entries.last?.word == "word199")
    }
}
