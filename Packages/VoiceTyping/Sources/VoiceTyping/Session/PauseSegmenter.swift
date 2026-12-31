import Foundation

/// Cuts speech into parts at its pauses, without a model.
///
/// Every sample ends up in exactly one part, except for long clear silence.
struct PauseSegmenter {
    struct Part: Equatable, Sendable {
        var audio: SpeechAudio
        /// How much of the sound is speech, in seconds.
        var speech: TimeInterval
        /// The silence between the speech of the part before this one and the speech of this one, in seconds.
        var pauseBefore: TimeInterval = 0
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

    private struct Frame {
        var kind: SpeechDetector.Kind
        var level: Float
        /// Counts from the start of the sound.
        var number: Int
    }

    private let pauseFrames: Int
    private let marginFrames = Self.frames(Self.margin)
    private var detector: SpeechDetector
    /// The sound that is not in a part yet, in whole frames.
    private var samples: [Int16] = []
    private var frames: [Frame] = []
    private var frameCount = 0
    /// The last speech that is in a part.
    private var lastSpeech: Int?
    /// Less than one frame.
    private var rest: [Int16] = []
    /// The same moment, as the microphone heard it.
    private var originalRest: [Int16] = []

    init(pause: TimeInterval = 0.4, boost: Float = 0) {
        detector = SpeechDetector(boost: boost)
        pauseFrames = max(Self.frames(pause), 5)
    }

    private static func frames(_ duration: TimeInterval) -> Int {
        Int((duration / SpeechDetector.frameDuration).rounded())
    }

    /// Returns the parts that are complete with this sound. `meter` gets the loudness of the sound and of the
    /// background for every frame. For sound from a `SoundLeveler`, `original` is the sound before it. Pauses are found
    /// in that, because the background changes with the gain.
    mutating func append(
        _ sound: [Int16], original: [Int16]? = nil, meter: (Float, Float) -> Void = { _, _ in }
    ) -> [Part] {
        rest += sound
        originalRest += original ?? sound
        var parts: [Part] = []
        var start = 0
        while rest.count - start >= SpeechDetector.frameLength {
            let end = start + SpeechDetector.frameLength
            if let part = add(rest[start..<end], original: originalRest[start..<end], meter: meter) { parts.append(part) }
            start = end
        }
        rest.removeFirst(start)
        originalRest.removeFirst(start)
        return parts
    }

    /// How much speech is in the sound that is not in a part yet, in seconds.
    var openSpeech: TimeInterval { speech(in: frames[...]) }

    /// The sound that is not in a part yet, as if it were cut here. It stays for the next part.
    var openPart: Part { part(of: frames.count, endsAtPause: false) }

    /// The last part, also if it is short. Nil if there is only silence.
    mutating func finish() -> Part? {
        let isSilent = frames.count { $0.kind != .silence } < 3
        defer {
            samples = []
            frames = []
            rest = []
            originalRest = []
        }
        guard !isSilent else { return nil }
        var part = part(of: frames.count, endsAtPause: true)
        part.audio.samples += rest
        return part
    }

    private mutating func add(
        _ sound: ArraySlice<Int16>, original: ArraySlice<Int16>, meter: (Float, Float) -> Void
    ) -> Part? {
        let frame = detector.add(original)
        meter(frame.level, detector.floor)
        samples += sound
        frames.append(Frame(kind: frame.kind, level: frame.level, number: frameCount))
        frameCount += 1
        for index in frames.indices.suffix(frame.noiseFrames)
        where frames[index].number >= frameCount - frame.noiseFrames { frames[index].kind = .silence }

        if let part = cutAtPause() { return part }
        dropSilence()
        if frames.count >= Self.frames(Self.longestPart) { return cutAtQuietestPlace() }
        return nil
    }

    private func speech(in frames: ArraySlice<Frame>) -> TimeInterval {
        Double(frames.count { $0.kind == .speech }) * SpeechDetector.frameDuration
    }

    private mutating func cutAtPause() -> Part? {
        // By number, since the middle of a long silence is not in `frames` any more.
        guard let last = frames.lastIndex(where: { $0.kind == .speech }),
              frameCount - 1 - frames[last].number >= pauseFrames,
              speech(in: frames[...last]) >= Self.shortestSpeech
        else { return nil }
        if frames[(last + 1)...].allSatisfy({ $0.kind == .silence }) {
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
        let part = part(of: index, endsAtPause: endsAtPause)
        lastSpeech = frames[..<index].last { $0.kind == .speech }?.number ?? lastSpeech
        samples.removeFirst(index * SpeechDetector.frameLength)
        frames.removeFirst(index)
        return part
    }

    /// The first `count` frames.
    private func part(of count: Int, endsAtPause: Bool) -> Part {
        let first = frames[..<count].first { $0.kind == .speech }?.number ?? frameCount
        return Part(
            audio: SpeechAudio(samples: Array(samples[..<(count * SpeechDetector.frameLength)])),
            speech: speech(in: frames[..<count]),
            pauseBefore: Double(first - 1 - (lastSpeech ?? first - 1)) * SpeechDetector.frameDuration,
            endsAtPause: endsAtPause)
    }
}
