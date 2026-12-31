import Foundation

/// Tells speech from silence by loudness alone, 20 ms at a time.
///
/// It leans towards speech: sound is called silence only if it is no louder than the background.
struct SpeechDetector {
    static let frameLength = 320
    static let frameDuration = Double(frameLength) / Double(SpeechAudio.sampleRate)

    enum Kind: Equatable, Sendable {
        case speech
        /// Louder than the background, but much quieter than the speech around it: a breath, or a word said softly.
        case unclear
        case silence
    }

    struct Frame: Equatable, Sendable {
        var kind: Kind
        /// In decibels, 0 is the loudest possible sound.
        var level: Float
        /// So many frames, up to and including this one, turned out to be steady noise and not speech.
        var noiseFrames = 0
    }

    // All in decibels.
    /// The background until it is known. Speech can start with the first sample.
    private static let quietestFloor: Float = -76
    private static let speechStart: Float = 8
    private static let speechEnd: Float = 5
    private static let silenceLimit: Float = 4
    /// Sound this far below the loud speech around it does not keep a pause from being found.
    private static let speechRange: Float = 28
    /// Noise stays within this range, speech goes up and down with every syllable.
    private static let steadyRange: Float = 3

    /// Added to every level, for a microphone that is known to be quieter than usual.
    private let boost: Float

    private static let historyLength = 250
    private static let steadyLength = 30

    /// The background: the quietest sound of the last 5 seconds.
    private(set) var floor = Self.quietestFloor
    private var knowsFloor = false
    /// Levels averaged over 60 ms, the newest last.
    private var history: [Float] = []
    /// How much of the history counts for the background.
    private var floorLength = 0
    private var powers: [Float] = []
    private var isSpeaking = false
    private var filterInput: Float = 0
    private var filterOutput: Float = 0
    /// The last 40 ms without rumble, to tell a long vowel from noise.
    private var recent: [Float] = []

    init(boost: Float = 0) { self.boost = boost }

    /// Takes one frame of `frameLength` samples.
    mutating func add(_ samples: ArraySlice<Int16>) -> Frame {
        let level = measure(samples)
        let smooth = Self.decibels(powers.reduce(0, +) / Float(powers.count)) + boost
        history.append(smooth)
        if history.count > Self.historyLength { history.removeFirst() }
        floorLength = min(floorLength + 1, Self.historyLength)
        if floorLength == Self.historyLength { knowsFloor = true }
        updateFloor()

        var noiseFrames = 0
        if smooth > floor + Self.silenceLimit, isSteadyNoise() {
            floorLength = Self.steadyLength
            knowsFloor = true
            noiseFrames = Self.steadyLength
            isSpeaking = false
            updateFloor()
        }

        // Takes a little more to start than to go on.
        let margin = isSpeaking ? 0 : Self.speechStart - Self.speechEnd
        isSpeaking = level > floor + Self.speechEnd + margin && level > loudLevel() - Self.speechRange + margin
        // Noise can be louder for a moment, and after a word the average is still falling.
        let isLoud = min(level, smooth) > floor + Self.silenceLimit
        let kind: Kind = isSpeaking ? .speech : isLoud ? .unclear : .silence
        return Frame(kind: kind, level: level, noiseFrames: noiseFrames)
    }

    private static func decibels(_ power: Float) -> Float { 10 * log10(power + 1e-10) }

    /// The loudness without rumble below about 120 Hz and without a constant offset.
    private mutating func measure(_ samples: ArraySlice<Int16>) -> Float {
        if recent.count >= 2 * Self.frameLength { recent.removeFirst(recent.count - Self.frameLength) }
        var sum: Float = 0
        for sample in samples {
            let input = Float(sample) / 32_768
            filterOutput = 0.955 * (filterOutput + input - filterInput)
            filterInput = input
            sum += filterOutput * filterOutput
            recent.append(filterOutput)
        }
        let power = sum / Float(max(samples.count, 1))
        powers.append(power)
        if powers.count > 3 { powers.removeFirst() }
        return Self.decibels(power) + boost
    }

    private mutating func updateFloor() {
        let quietest = history.suffix(floorLength).min() ?? Self.quietestFloor
        floor = knowsFloor ? max(quietest, Self.quietestFloor) : Self.quietestFloor
    }

    /// How loud the louder tenth of the last seconds is, so that a single click does not count.
    private func loudLevel() -> Float {
        history.sorted()[history.count * 9 / 10]
    }

    private func isSteadyNoise() -> Bool {
        guard history.count >= Self.steadyLength else { return false }
        let last = history.suffix(Self.steadyLength)
        guard let low = last.min(), let high = last.max(), high - low <= Self.steadyRange else { return false }
        return !isVoiced()
    }

    /// A voice repeats itself 60 to 400 times a second, noise does not.
    func isVoiced() -> Bool {
        let length = 384
        guard recent.count >= length + 256 else { return true }
        return recent.withUnsafeBufferPointer { sound in
            for lag in stride(from: 40, through: 256, by: 2) {
                var product: Float = 0, first: Float = 0, second: Float = 0
                for index in stride(from: 0, to: length, by: 2) {
                    let one = sound[index], other = sound[index + lag]
                    product += one * other
                    first += one * one
                    second += other * other
                }
                if product > 0.5 * (first * second).squareRoot() { return true }
            }
            return false
        }
    }
}
