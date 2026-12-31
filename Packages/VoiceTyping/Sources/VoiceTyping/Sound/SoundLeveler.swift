import Foundation

/// Makes speech equally loud, however far away the person is or how sensitive the microphone is.
///
/// First it takes out rumble, then it turns the sound up or down slowly, and at the end it keeps loud moments from
/// being cut off. Every piece of sound comes back at once and with the same length. It does not remove noise:
/// speech engines understand less after that.
public struct SoundLeveler: Sendable {
    struct Stages: OptionSet {
        let rawValue: Int
        static let lowCut = Self(rawValue: 1)
        static let level = Self(rawValue: 2)
        static let limiter = Self(rawValue: 4)
        static let all: Self = [.lowCut, .level, .limiter]
    }

    // Levels in decibels, 0 is the loudest possible sound.
    /// How loud a voice is at the end.
    static let target: Float = -25
    /// The background is not made louder than this.
    static let loudestBackground: Float = -50
    /// What the remote needs at arm's length, and the first gain for a microphone that is not known yet.
    public static let usualGain: Float = 15
    static let gainRange: ClosedRange<Float> = -12...30
    /// In decibels a second. Slow enough that nobody hears it, except at the start.
    static let speed: Float = 6
    static let firstSpeed: Float = 24
    static let ceiling: Float = 0.891  // -1 dB

    /// So many frames of a voice in a row are needed, so that the click of a button does not count.
    private static let framesInARow = 3
    /// The loudness is an average of about the last second of voice.
    private static let averageLength: Float = 50

    /// How much louder the sound is made, in decibels. Give it to the next leveler for the same microphone.
    public private(set) var gain: Float

    /// The loudness of the voice before, nil until somebody spoke.
    public var voiceLevel: Float? { voiceFrames > 0 ? 10 * log10(voicePower + 1e-10) : nil }
    /// The loudness of the background before.
    public var background: Float { detector.floor }

    private let stages: Stages
    private var detector = SpeechDetector()
    /// Less than one frame for the detector.
    private var rest: [Int16] = []
    private var row = 0
    private var voiceFrames: Float = 0
    private var voicePower: Float = 0
    private var isSpeaking = false
    private var lowCut = LowCut()
    private var limiter = Limiter()

    public init(gain: Float = Self.usualGain) { self.init(gain: gain, stages: .all) }

    init(gain: Float = Self.usualGain, stages: Stages) {
        self.stages = stages
        self.gain = stages.contains(.level) ? min(max(gain, Self.gainRange.lowerBound), Self.gainRange.upperBound) : 0
    }

    public mutating func process(_ samples: [Int16]) -> [Int16] {
        guard !samples.isEmpty else { return [] }
        var sound = samples.map { Float($0) / 32_768 }
        if stages.contains(.lowCut) { lowCut.process(&sound) }
        if stages.contains(.level) {
            listen(samples)
            let start = pow(10, gain / 20)
            moveGain(for: Float(samples.count) / Float(SpeechAudio.sampleRate))
            let step = (pow(10, gain / 20) - start) / Float(sound.count)
            for index in sound.indices { sound[index] *= start + step * Float(index + 1) }
        }
        if stages.contains(.limiter) { limiter.process(&sound) }
        return sound.map { Int16(min(max(($0 * 32_768).rounded(), -32_768), 32_767)) }
    }

    /// Measures the voice, not the pauses and not the clicks.
    private mutating func listen(_ samples: [Int16]) {
        rest += samples
        var start = 0
        while rest.count - start >= SpeechDetector.frameLength {
            let frame = detector.add(rest[start..<start + SpeechDetector.frameLength])
            start += SpeechDetector.frameLength
            row = frame.kind == .speech && detector.isVoiced() ? row + 1 : 0
            isSpeaking = row >= Self.framesInARow
            guard isSpeaking else { continue }
            voiceFrames = min(voiceFrames + 1, Self.averageLength)
            voicePower += (pow(10, frame.level / 10) - voicePower) / voiceFrames
        }
        rest.removeFirst(start)
    }

    private mutating func moveGain(for duration: Float) {
        guard let voiceLevel else { return }
        let limit = max(Self.loudestBackground - background, 0)
        let wanted = min(max(min(Self.target - voiceLevel, limit), Self.gainRange.lowerBound), Self.gainRange.upperBound)
        // In a pause, the sound only gets quieter.
        guard wanted < gain || isSpeaking else { return }
        let most = (voiceFrames < Self.averageLength ? Self.firstSpeed : Self.speed) * duration
        gain += min(max(wanted - gain, -most), most)
    }
}

/// Takes out everything below about 80 Hz: rumble, a hand on the microphone and a constant offset.
private struct LowCut {
    // Butterworth, second order, for 16 000 samples a second.
    private static let b0 = 0.978030479206560, a1 = -1.955578240315036, a2 = 0.956543676511203
    private var first = 0.0
    private var second = 0.0

    mutating func process(_ sound: inout [Float]) {
        for index in sound.indices {
            let input = Double(sound[index])
            let output = Self.b0 * input + first
            first = -2 * Self.b0 * input - Self.a1 * output + second
            second = Self.b0 * input - Self.a2 * output
            sound[index] = Float(output)
        }
    }
}

/// Turns the sound down for a moment before it would be cut off.
private struct Limiter {
    /// 5 ms down and 100 ms up again, as steps per sample.
    private static let attack: Float = 1 / 80
    private static let release: Float = 1 / 1_600
    private var gain: Float = 1

    mutating func process(_ sound: inout [Float]) {
        let peak = sound.reduce(0) { max($0, abs($1)) }
        guard peak > SoundLeveler.ceiling || gain < 1 else { return }
        var most = [Float](repeating: 1, count: sound.count)
        var next: Float = 1
        for index in sound.indices.reversed() {
            let size = abs(sound[index])
            next = min(next + Self.attack, size > SoundLeveler.ceiling ? SoundLeveler.ceiling / size : 1)
            most[index] = next
        }
        for index in sound.indices {
            gain = min(gain + Self.release, most[index])
            sound[index] *= gain
        }
    }
}
