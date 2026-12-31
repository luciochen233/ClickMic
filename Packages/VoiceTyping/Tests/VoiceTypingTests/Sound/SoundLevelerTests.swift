import Foundation
import Testing
@testable import VoiceTyping

@Suite struct SoundLevelerTests {
    private func level(_ samples: [Int16], with leveler: inout SoundLeveler, chunk: Int = 240) -> [Int16] {
        stride(from: 0, to: samples.count, by: chunk).flatMap {
            leveler.process(Array(samples[$0..<min($0 + chunk, samples.count)]))
        }
    }

    private func decibels(_ samples: some Collection<Int16>) -> Double {
        10 * log10(samples.reduce(0) { $0 + pow(Double($1) / 32_768, 2) } / Double(max(samples.count, 1)) + 1e-12)
    }

    private func peak(_ samples: some Sequence<Int16>) -> Int { samples.reduce(0) { max($0, abs(Int($1))) } }

    /// Six seconds of speech with small gaps.
    private func speech(peak: Double) -> TestSound {
        (1...5).reduce(TestSound()) { sound, _ in sound.say(1, 2, 3, peak: peak).silence(0.2) }
    }

    @Test func nearAndFarSoundTheSame() {
        let loudness = [200.0, 328, 1_000, 3_000, 9_000, 30_000].map { peak in
            var leveler = SoundLeveler()
            let sound = speech(peak: peak).noise(-85)
            return decibels(level(sound.samples, with: &leveler).suffix(32_000))
        }
        // They were 43 dB apart.
        #expect(loudness.max()! - loudness.min()! < 6, "\(loudness)")
    }

    @Test func theNextPressStartsWithTheRightGain() {
        var first = SoundLeveler()
        _ = level(speech(peak: 328).samples, with: &first)
        var next = SoundLeveler(gain: first.gain)
        let start = level(TestSound().say(1, 2, peak: 328).samples, with: &next)
        #expect(abs(decibels(start) - Double(SoundLeveler.target)) < 5)
    }

    @Test(arguments: [1, 160, 240, 341, 4_096]) func noSampleIsLateOrLost(chunk: Int) {
        var leveler = SoundLeveler()
        let sound = speech(peak: 1_000).samples
        #expect(level(sound, with: &leveler, chunk: chunk).count == sound.count)
        #expect(leveler.process([]).isEmpty)
    }

    @Test func aPauseDoesNotGetLouder() {
        var leveler = SoundLeveler()
        _ = level(speech(peak: 328).noise(-70).samples, with: &leveler)
        let gain = leveler.gain
        _ = level(TestSound().silence(5).noise(-70).samples, with: &leveler)
        #expect(leveler.gain <= gain + 0.5)
    }

    @Test func aRoomWithoutAVoiceDoesNotChangeTheGain() {
        var leveler = SoundLeveler()
        _ = level(TestSound().silence(8).noise(-45).samples, with: &leveler)
        #expect(leveler.voiceLevel == nil)
        #expect(leveler.gain == SoundLeveler.usualGain)
    }

    @Test func theBackgroundStaysQuiet() {
        var leveler = SoundLeveler()
        let sound = TestSound().silence(2).say(1, 2, 3, 4, 5, 6, peak: 328).silence(2).say(1, 2, 3, peak: 328).silence(2)
        let result = level(sound.noise(-58).samples, with: &leveler)
        #expect(decibels(result.suffix(16_000)) < Double(SoundLeveler.loudestBackground) + 3)
    }

    /// The remote hears its own button when the person lets go.
    @Test func theClickOfAButtonDoesNotMakeSpeechQuieter() {
        var leveler = SoundLeveler()
        var sound = speech(peak: 328).samples
        _ = level(sound, with: &leveler)
        let gain = leveler.gain
        sound = [Int16](repeating: 0, count: 1_600)
        for index in 800..<830 { sound[index] = index.isMultiple(of: 2) ? 21_000 : -21_000 }
        let result = level(sound, with: &leveler)
        #expect(abs(leveler.gain - gain) < 0.5)
        #expect(peak(result) <= Int(SoundLeveler.ceiling * 32_768) + 1)
    }

    @Test func nothingIsCutOff() {
        var leveler = SoundLeveler(gain: 20)
        let result = level(speech(peak: 30_000).samples, with: &leveler)
        #expect(peak(result) <= Int(SoundLeveler.ceiling * 32_768) + 1)
    }

    @Test func rumbleAndAnOffsetGoAwayAndTheVoiceStays() {
        func tone(_ frequency: Double) -> [Int16] {
            (0..<32_000).map { Int16(3_000 * sin(2 * .pi * frequency * Double($0) / 16_000)) }
        }
        func change(_ samples: [Int16]) -> Double {
            var leveler = SoundLeveler(stages: .lowCut)
            return decibels(level(samples, with: &leveler).suffix(16_000)) - decibels(samples.suffix(16_000))
        }
        #expect(change(tone(20)) < -20)
        #expect(change([Int16](repeating: 500, count: 32_000)) < -40)
        #expect(abs(change(tone(80)) + 3) < 0.3)
        #expect(change(tone(150)) > -0.5)
        #expect(abs(change(tone(4_000))) < 0.1)
    }

    /// The gain moves while somebody speaks. Pauses have to be found where they are without it.
    @Test(arguments: [328.0, 3_000]) func pausesAreFoundAsBefore(peak: Double) {
        let sound = TestSound().silence(0.3).say(1, 2, 3, peak: peak).silence(0.6).say(4, 5, 6, peak: peak)
            .silence(0.6).say(7, 8, 9, peak: peak).silence(0.45).say(1, 2, 3, peak: peak).silence(0.5).noise(-66).samples
        var before = PauseSegmenter(), after = PauseSegmenter(), leveler = SoundLeveler()
        var plain: [PauseSegmenter.Part] = [], leveled: [PauseSegmenter.Part] = []
        for start in stride(from: 0, to: sound.count, by: 240) {
            let piece = Array(sound[start..<min(start + 240, sound.count)])
            plain += before.append(piece)
            leveled += after.append(leveler.process(piece), original: piece)
        }
        plain += [before.finish()].compactMap(\.self)
        leveled += [after.finish()].compactMap(\.self)
        #expect(plain.count == 4)
        #expect(leveled.map(\.audio.samples.count) == plain.map(\.audio.samples.count))
    }

    /// Too quiet to be told from silence, if it is not known that this microphone is so quiet.
    @Test func aVeryQuietMicrophoneIsHeard() {
        let sound = TestSound().silence(0.5).say(1, 2, 3, peak: 12).silence(0.6).say(4, 5, 6, peak: 12).silence(0.5).samples
        func parts(boost: Float) -> Int {
            var segmenter = PauseSegmenter(boost: boost)
            return segmenter.append(sound).count + (segmenter.finish() == nil ? 0 : 1)
        }
        #expect(parts(boost: 0) == 0)
        #expect(parts(boost: SoundLeveler.gainRange.upperBound - SoundLeveler.usualGain) == 2)
    }
}
