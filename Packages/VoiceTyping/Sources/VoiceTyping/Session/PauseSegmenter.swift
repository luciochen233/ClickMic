import Foundation

/// Cuts speech into parts at its pauses, without a model.
///
/// Every sample ends up in exactly one part, except for long clear silence.
struct PauseSegmenter {
    struct Part: Equatable, Sendable {
        var audio: SpeechAudio
        /// How much of the sound is speech, in seconds.
        var speech: TimeInterval
        /// False if the part became too long and was cut while the person was speaking.
        var endsAtPause: Bool
    }

    /// Silence kept before and after speech, for soft beginnings and ends of words.
    static let margin: TimeInterval = 0.2
    /// Less speech than this waits for the next part.
    static let shortestSpeech: TimeInterval = 0.25
    static let longestPart: TimeInterval = 20
    /// Where a part that is too long can be cut, counted from its end.
    static let cutRange: TimeInterval = 5

    private let pauseFrames: Int
    private let marginFrames = Self.frames(Self.margin)
    private var detector = SpeechDetector()
    /// The sound that is not in a part yet, in whole frames.
    private var samples: [Int16] = []
    private var frames: [SpeechDetector.Frame] = []
    /// Less than one frame.
    private var rest: [Int16] = []

    init(pause: TimeInterval = 0.4) {
        pauseFrames = max(Self.frames(pause), 5)
    }

    private static func frames(_ duration: TimeInterval) -> Int {
        Int((duration / SpeechDetector.frameDuration).rounded())
    }

    /// Returns the parts that are complete with this sound.
    mutating func append(_ sound: [Int16]) -> [Part] {
        rest += sound
        var parts: [Part] = []
        var start = 0
        while rest.count - start >= SpeechDetector.frameLength {
            let end = start + SpeechDetector.frameLength
            if let part = add(rest[start..<end]) { parts.append(part) }
            start = end
        }
        rest.removeFirst(start)
        return parts
    }

    /// The last part, also if it is short. Nil if there is only silence.
    mutating func finish() -> Part? {
        let isSilent = frames.count { $0.kind != .silence } < 3
        defer {
            samples = []
            frames = []
            rest = []
        }
        guard !isSilent else { return nil }
        return Part(audio: SpeechAudio(samples: samples + rest), speech: speech(in: frames[...]), endsAtPause: true)
    }

    private mutating func add(_ sound: ArraySlice<Int16>) -> Part? {
        let frame = detector.add(sound)
        samples += sound
        frames.append(frame)
        for index in frames.indices.suffix(frame.noiseFrames) { frames[index].kind = .silence }

        if let part = cutAtPause() { return part }
        dropSilence()
        if frames.count >= Self.frames(Self.longestPart) { return cutAtQuietestPlace() }
        return nil
    }

    private func speech(in frames: ArraySlice<SpeechDetector.Frame>) -> TimeInterval {
        Double(frames.count { $0.kind == .speech }) * SpeechDetector.frameDuration
    }

    private mutating func cutAtPause() -> Part? {
        guard frames.suffix(pauseFrames).allSatisfy({ $0.kind != .speech }),
              let last = frames.lastIndex(where: { $0.kind == .speech }),
              speech(in: frames[...last]) >= Self.shortestSpeech
        else { return nil }
        let pause = frames[(last + 1)...]
        guard pause.count >= pauseFrames else { return nil }
        if pause.allSatisfy({ $0.kind == .silence }) {
            return cut(at: min(last + 1 + marginFrames, frames.count), endsAtPause: true)
        }
        // Something soft is in the pause. Nothing of it is dropped, and the cut goes where it hurts least.
        return cut(at: quietestPlace(in: last + 2..<frames.count, width: 3), endsAtPause: true)
    }

    /// Removes the middle of a long silence, or its beginning if nothing was said before it.
    private mutating func dropSilence() {
        let start = (frames.lastIndex { $0.kind != .silence } ?? -1) + 1
        let kept = start == 0 ? 0 : start + marginFrames
        let end = frames.count - marginFrames
        guard end > kept else { return }
        frames.removeSubrange(kept..<end)
        samples.removeSubrange(kept * SpeechDetector.frameLength..<end * SpeechDetector.frameLength)
    }

    private mutating func cutAtQuietestPlace() -> Part {
        let range = frames.count - Self.frames(Self.cutRange)..<frames.count
        return cut(at: quietestPlace(in: range, width: 5), endsAtPause: false)
    }

    /// The middle of the quietest `width` frames.
    private func quietestPlace(in range: Range<Int>, width: Int) -> Int {
        var best = range.lowerBound
        var lowest = Float.infinity
        for start in range.lowerBound...max(range.lowerBound, range.upperBound - width) {
            let level = frames[start..<min(start + width, range.upperBound)].map(\.level).max() ?? 0
            if level < lowest {
                lowest = level
                best = start
            }
        }
        return min(best + width / 2 + 1, frames.count)
    }

    private mutating func cut(at index: Int, endsAtPause: Bool) -> Part {
        let end = index * SpeechDetector.frameLength
        let part = Part(
            audio: SpeechAudio(samples: Array(samples[..<end])), speech: speech(in: frames[..<index]),
            endsAtPause: endsAtPause)
        samples.removeFirst(end)
        frames.removeFirst(index)
        return part
    }
}
