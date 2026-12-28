import Foundation
@testable import VoiceTyping

/// Sound made for tests. Every word has a hidden number, so that a fake engine can "hear" which words are in it.
struct TestSound {
    static let words = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
        "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    ]
    private static let mark: [Int16] = [11, -13, 17, -19, 23, -29]

    private var wave: [Double] = []
    private var marks: [(position: Int, word: Int)] = []
    private var random = SplitMix(seed: 7)

    var duration: TimeInterval { Double(wave.count) / 16_000 }

    func silence(_ seconds: TimeInterval) -> TestSound {
        var sound = self
        sound.wave += [Double](repeating: 0, count: Int(seconds * 16_000))
        return sound
    }

    /// Buzzes like a voice, with a soft beginning and end. `peak` is the loudest sample.
    func say(_ words: Int..., seconds: TimeInterval = 0.35, peak: Double = 9_000) -> TestSound {
        say(words, seconds: seconds, peak: peak)
    }

    func say(_ words: some Sequence<Int>, seconds: TimeInterval = 0.35, peak: Double = 9_000) -> TestSound {
        var sound = self
        for word in words {
            let count = Int(seconds * 16_000)
            sound.marks.append((sound.wave.count + count / 2, word))
            for index in 0..<count {
                let time = Double(index) / 16_000
                let edge = min(time / 0.05, (seconds - time) / 0.08, 1)
                let buzz = 0.5 * sin(2 * .pi * 140 * time) + 0.3 * sin(2 * .pi * 420 * time) + 0.2 * sin(2 * .pi * 980 * time)
                sound.wave.append(buzz * peak * edge * (0.75 + 0.25 * sin(2 * .pi * 5 * time)))
            }
        }
        return sound
    }

    /// Adds steady noise from `start` on. `level` is its loudness in decibels.
    func noise(_ level: Double, from start: TimeInterval = 0) -> TestSound {
        var sound = self
        let scale = 32_768 * pow(10, level / 20) * 3.0.squareRoot()
        for index in Int(start * 16_000)..<sound.wave.count {
            sound.wave[index] += scale * Double.random(in: -1...1, using: &sound.random)
        }
        return sound
    }

    var samples: [Int16] {
        var samples = wave.map { Int16(max(-32_768, min(32_767, $0.rounded()))) }
        for (position, word) in marks {
            samples.replaceSubrange(position..<position + Self.mark.count + 1, with: Self.mark + [Int16(word)])
        }
        return samples
    }

    static func numbers(in samples: [Int16]) -> [Int] {
        guard samples.count > mark.count else { return [] }
        return samples.withUnsafeBufferPointer { samples in
            (0..<samples.count - mark.count).compactMap { start in
                guard samples[start] == mark[0], samples[start + 1] == mark[1] else { return nil }
                for index in 2..<mark.count where samples[start + index] != mark[index] { return nil }
                return Int(samples[start + mark.count])
            }
        }
    }

    /// "One two three."
    static func text(_ numbers: [Int]) -> String {
        guard !numbers.isEmpty else { return "" }
        let text = numbers.map { words[$0] }.joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }
}

struct SplitMix: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
