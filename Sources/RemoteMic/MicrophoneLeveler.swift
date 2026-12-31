import Foundation
import VoiceTyping

/// Makes every microphone equally loud, so that near and far away sound the same to voice typing.
///
/// Until the app quits, it remembers how much each microphone needs. The first word of the next press is then right too.
final class MicrophoneLeveler {
    private var gains: [String: Float] = [:]
    private var current: (microphone: String, leveler: SoundLeveler, firstGain: Float)?

    /// The gain it starts with, for the voice typing.
    var firstGain: Float? { current?.firstGain }

    func start(_ microphone: String) {
        stop()
        let gain = gains[microphone] ?? SoundLeveler.usualGain
        current = (microphone, SoundLeveler(gain: gain), gain)
    }

    /// The same number of samples, at once. Before `start` and after `stop`, the sound stays as it is.
    func process(_ samples: [Int16]) -> [Int16] {
        current?.leveler.process(samples) ?? samples
    }

    /// Returns figures for the log, nil if nobody spoke.
    @discardableResult
    func stop() -> String? {
        guard let (microphone, leveler, firstGain) = current else { return nil }
        current = nil
        // Without a voice, the gain is still the first one.
        guard let voice = leveler.voiceLevel else { return nil }
        gains[microphone] = leveler.gain
        return String(
            format: "voice_dbfs=%.0f background_dbfs=%.0f first_gain_db=%.1f gain_db=%.1f",
            voice, leveler.background, firstGain, leveler.gain)
    }
}
