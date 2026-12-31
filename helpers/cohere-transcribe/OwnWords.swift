// The person's own words. The model takes no such list, so the helper chooses the next piece of the text itself where
// one of the words could be meant.

import Foundation

/// Cuts text into the pieces that the model writes, as its `tokenizer.json` says.
final class Tokenizer {
    private struct Pair: Hashable {
        var first: String
        var second: String
    }

    let pieces: [String]
    private let ids: [String: Int32]
    /// A pair with a lower number is joined first.
    private let merges: [Pair: Int]

    init?(path: String) {
        guard let data = FileManager.default.contents(atPath: path),
              let model = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["model"] as? [String: Any],
              let vocabulary = model["vocab"] as? [String: Int], let merges = model["merges"] as? [[String]]
        else { return nil }
        ids = vocabulary.mapValues { Int32(truncatingIfNeeded: $0) }
        var pieces = Array(repeating: "", count: vocabulary.count)
        for (piece, id) in vocabulary where pieces.indices.contains(id) { pieces[id] = piece }
        self.pieces = pieces
        self.merges = Dictionary(
            merges.enumerated().filter { $1.count == 2 }.map { (Pair(first: $1[0], second: $1[1]), $0) },
            uniquingKeysWith: min)
    }

    /// `text` with "▁" for spaces.
    func tokens(of text: String) -> [Int32] {
        var parts = text.precomposedStringWithCompatibilityMapping.replacingOccurrences(of: " ", with: "▁")
            .unicodeScalars.map { String($0) }
        while true {
            var best: (index: Int, rank: Int)?
            for index in parts.indices.dropLast() {
                if let rank = merges[Pair(first: parts[index], second: parts[index + 1])], rank < best?.rank ?? .max {
                    best = (index, rank)
                }
            }
            guard let best else { break }
            parts[best.index] += parts.remove(at: best.index + 1)
        }
        // A character without a piece of its own is written byte by byte.
        return parts.flatMap { part in ids[part].map { [$0] } ?? part.utf8.compactMap { ids[String(format: "<0x%02X>", $0)] } }
    }
}

/// The words as a tree of pieces, for all texts with the same words.
final class WordTree {
    struct Node {
        var children: [Int32: Int] = [:]
        var endsWord = false
    }

    let words: [String]
    let pieces: [String]
    private(set) var nodes = [Node()]

    init(words: [String], tokenizer: Tokenizer) {
        self.words = words
        pieces = tokenizer.pieces
        for word in words {
            // With a space in front, and without one as in Chinese text.
            for tokens in Set([tokenizer.tokens(of: " " + word), tokenizer.tokens(of: word)]) { add(tokens) }
        }
    }

    private func add(_ word: [Int32]) {
        var node = 0
        for token in word {
            if let next = nodes[node].children[token] {
                node = next
            } else {
                nodes.append(Node())
                nodes[node].children[token] = nodes.count - 1
                node = nodes.count - 1
            }
        }
        if node > 0 { nodes[node].endsWord = true }
    }
}

/// Chooses the pieces of one text. Where one of the words could begin, it goes on with this word as long as the model
/// finds it nearly as likely as what it would write otherwise. If the word turns out to be another one, everything
/// since its beginning is taken back.
final class WordFinder {
    /// How much less likely than the model's own choice a word can be, as the sum of the differences between the scores.
    /// Measured with 84 names and technical terms in nine languages, spoken by the voices of macOS. Written correctly
    /// without this, with 4, 5, 6 and 8: 49, 58, 62, 67 and 70 by nano, 50, 58, 64, 66 and 69 by the large model.
    /// In 504 sentences without any of 124 such words, one appears at 7.9. People are harder to understand: in one of
    /// 28 recordings, nano writes "Obsidian" for "obscenity" from 4.2 on.
    private static let limit: Float = 4
    private static let end: Int32 = 3

    private struct Attempt {
        var start: Int
        var node: Int
        var cost: Float
        /// What the model would have written at the start.
        var plain: Int32
        /// Other words that could begin there, the least likely first.
        var others: [(token: Int32, cost: Float)]
    }

    private let nodes: [WordTree.Node]
    private let pieces: [String]
    private var tokens: [Int32] = []
    private var attempt: Attempt?
    /// The last word that was not the model's own choice.
    private var last = 0..<0

    init(_ tree: WordTree) {
        nodes = tree.nodes
        pieces = tree.pieces
    }

    /// The next piece. A smaller `count` than the number of pieces so far takes the last ones back.
    func choose(_ scores: UnsafeBufferPointer<Float>, count: inout Int32) -> Int32 {
        var best = 0
        for index in scores.indices where scores[index] > scores[best] { best = index }
        guard scores[best].isFinite else { return -1 }
        let token = next(scores, best: Int32(best))
        count = Int32(tokens.count)
        tokens.append(token)
        return token
    }

    private func next(_ scores: UnsafeBufferPointer<Float>, best: Int32) -> Int32 {
        let highest = scores[Int(best)]
        if var attempt {
            let node = nodes[attempt.node]
            let child = node.children.keys.max { scores[Int($0)] < scores[Int($1)] }
            let cost = child.map { highest - scores[Int($0)] } ?? .infinity
            // A longer word may go on where a shorter one ends.
            let goesOn = node.endsWord ? child == best : attempt.cost + cost <= Self.limit
            if let child, goesOn {
                attempt.node = node.children[child] ?? 0
                attempt.cost += cost
                self.attempt = attempt
                return child
            }
            self.attempt = nil
            let isWord = node.endsWord && (attempt.cost == 0 || !continuesWord(best) && !repeatsLast(attempt.start))
            if !isWord, attempt.cost > 0 {
                tokens.removeSubrange(attempt.start...)
                guard let other = attempt.others.popLast() else { return attempt.plain }
                return begin(other, attempt)
            }
            if isWord, attempt.cost > 0 { last = attempt.start..<tokens.count }
        }
        guard best != Self.end else { return best }
        let others = nodes[0].children.keys.map { (token: $0, cost: highest - scores[Int($0)]) }
            .filter { $0.cost <= Self.limit && canBegin($0.token) }.sorted { $0.cost > $1.cost }
        guard let first = others.last else { return best }
        return begin(first, Attempt(start: tokens.count, node: 0, cost: 0, plain: best, others: others.dropLast()))
    }

    private func begin(_ word: (token: Int32, cost: Float), _ old: Attempt) -> Int32 {
        var attempt = old
        attempt.node = nodes[0].children[word.token] ?? 0
        attempt.cost = word.cost
        self.attempt = attempt
        return word.token
    }

    /// Favoring a word makes it likely again right after itself, without end.
    private func repeatsLast(_ start: Int) -> Bool {
        last.upperBound == start && !last.isEmpty && tokens[last] == tokens[start...]
    }

    /// Without a space, a word can only begin where the text before it is not a word that goes on.
    private func canBegin(_ token: Int32) -> Bool {
        let piece = pieces[Int(token)]
        guard !piece.hasPrefix("▁"), let last = tokens.last.flatMap({ pieces[Int($0)].last }) else { return true }
        return !Self.isLetter(last) || Self.isAsian(last) || piece.first.map(Self.isAsian) ?? false
    }

    private func continuesWord(_ token: Int32) -> Bool {
        guard token != Self.end, let first = pieces[Int(token)].first, let last = tokens.last.flatMap({ pieces[Int($0)].last })
        else { return false }
        return Self.isLetter(first) && !Self.isAsian(first) && !Self.isAsian(last)
    }

    private static func isLetter(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    /// Written without spaces, or as in Korean with an ending right after the word.
    private static func isAsian(_ character: Character) -> Bool {
        character.unicodeScalars.first.map { (0x3040...0x9FFF).contains($0.value) || (0xAC00...0xD7A3).contains($0.value) } ?? false
    }
}
