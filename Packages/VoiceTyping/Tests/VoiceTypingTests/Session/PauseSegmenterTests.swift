import Foundation
import Testing
@testable import VoiceTyping

@Suite struct PauseSegmenterTests {
    private func parts(_ sound: TestSound, pause: TimeInterval = 0.4, chunk: Int = 240) -> [PauseSegmenter.Part] {
        parts(sound.samples, pause: pause, chunk: chunk)
    }

    private func parts(_ samples: [Int16], pause: TimeInterval = 0.4, chunk: Int = 240) -> [PauseSegmenter.Part] {
        var segmenter = PauseSegmenter(pause: pause)
        var parts: [PauseSegmenter.Part] = []
        for start in stride(from: 0, to: samples.count, by: chunk) {
            parts += segmenter.append(Array(samples[start..<min(start + chunk, samples.count)]))
        }
        if let last = segmenter.finish() { parts.append(last) }
        return parts
    }

    private func words(_ parts: [PauseSegmenter.Part]) -> [[Int]] {
        parts.map { TestSound.numbers(in: $0.audio.samples) }
    }

    @Test func aPauseSeparatesTwoParts() {
        let sound = TestSound().silence(0.5).say(1, 2, 3).silence(0.6).say(4, 5, 6).silence(0.5)
        #expect(words(parts(sound)) == [[1, 2, 3], [4, 5, 6]])
    }

    @Test func aPartIsReadyAsSoonAsThePauseIsLongEnough() {
        var segmenter = PauseSegmenter(pause: 0.3)
        #expect(segmenter.append(TestSound().say(1, 2, 3).silence(0.2).samples).isEmpty)
        #expect(segmenter.append(TestSound().silence(0.15).samples).count == 1)
    }

    @Test func aShortGapBetweenWordsDoesNotSeparate() {
        let sound = TestSound().say(1, 2).silence(0.25).say(3, 4).silence(0.5)
        #expect(words(parts(sound)) == [[1, 2, 3, 4]])
    }

    @Test(arguments: [0.3, 0.4, 0.5]) func theLengthOfThePauseCanBeChosen(pause: TimeInterval) {
        #expect(parts(TestSound().say(1, 2).silence(pause - 0.06).say(3, 4), pause: pause).count == 1)
        #expect(parts(TestSound().say(1, 2).silence(pause + 0.06).say(3, 4), pause: pause).count == 2)
    }

    @Test func softBeginningsAndEndsBelongToThePart() throws {
        let part = try #require(parts(TestSound().silence(1).say(1, 2).silence(1)).first)
        #expect(part.audio.samples.prefix { abs(Int($0)) < 50 }.count >= 3_000)
        #expect(part.audio.samples.reversed().prefix { abs(Int($0)) < 50 }.count >= 3_000)
        #expect(part.audio.duration < 1.25)
        #expect(abs(part.speech - 0.7) < 0.1)
    }

    /// The remote's microphone: speech peaks at -40 dB, with some noise.
    @Test(arguments: [-90.0, -72, -66, -62]) func aQuietMicrophoneWorks(noise: Double) {
        let sound = TestSound().silence(0.8).say(1, 2, 3, peak: 328).silence(0.6).say(4, 5, 6, peak: 328).silence(0.5)
        #expect(words(parts(sound.noise(noise))) == [[1, 2, 3], [4, 5, 6]])
    }

    @Test(arguments: [-60.0, -50, -40, -32]) func pausesAreFoundInSteadyNoise(noise: Double) {
        let sound = TestSound().silence(1).say(1, 2, 3).silence(0.6).say(4, 5, 6).silence(0.6).say(7, 8).silence(0.5)
        let found = parts(sound.noise(noise))
        #expect(words(found) == [[1, 2, 3], [4, 5, 6], [7, 8]])
    }

    @Test func speechThatStartsAtOnceIsFoundInNoise() {
        let sound = TestSound().say(1, 2, 3, 4).silence(1).say(5, 6).silence(1).say(7, 8).silence(1)
        #expect(words(parts(sound.noise(-45))).flatMap(\.self) == Array(1...8))
    }

    @Test func noiseThatStartsLaterDoesNotKeepPausesFromBeingFound() {
        let sound = TestSound().say(1, 2, 3).silence(2).say(4, 5, 6).silence(0.7).say(7, 8, 9).silence(0.5)
        let found = parts(sound.noise(-42, from: 1.5))
        #expect(words(found).filter { !$0.isEmpty } == [[1, 2, 3], [4, 5, 6], [7, 8, 9]])
    }

    @Test(arguments: [-90.0, -65, -48, -35]) func noiseAloneIsNotSpeech(level: Double) {
        #expect(parts(TestSound().silence(8).noise(level)).isEmpty)
    }

    @Test func silenceIsNotSpeech() {
        #expect(parts([Int16](repeating: 0, count: 80_000)).isEmpty)
        #expect(parts([Int16](repeating: 900, count: 80_000)).allSatisfy { $0.speech < 0.1 })
        #expect(parts([]).isEmpty)
    }

    @Test func aVeryShortPartWaitsForTheNextOne() {
        let sound = TestSound().say(1, seconds: 0.16).silence(3).say(2, 3).silence(0.6).say(4, 5)
        let found = parts(sound)
        #expect(words(found) == [[1, 2, 3], [4, 5]])
        // The silence after the first word is not sent along.
        #expect((found.first?.audio.duration ?? 9) < 1.8)
    }

    @Test func aVeryShortPartAtTheEndIsNotForgotten() {
        #expect(words(parts(TestSound().silence(1).say(1, seconds: 0.12).silence(2))) == [[1]])
        #expect(words(parts(TestSound().say(1, 2).silence(1).say(3, seconds: 0.12))) == [[1, 2], [3]])
    }

    @Test func speechWithoutPausesIsCutAtItsQuietestPlace() {
        // A short gap at 17.7 seconds, and nothing else to cut at.
        let sound = TestSound().say((0..<50).map { $0 % 20 }).silence(0.14).say((0..<30).map { $0 % 20 })
        let samples = sound.samples
        let found = parts(samples)
        #expect(words(found) == [(0..<50).map { $0 % 20 }, (0..<30).map { $0 % 20 }])
        #expect(found.map(\.endsAtPause) == [false, true])
        #expect(found.allSatisfy { $0.audio.duration <= 20 })
        #expect(found.flatMap(\.audio.samples) == samples)
    }

    @Test func theSizeOfThePiecesDoesNotMatter() {
        let samples = TestSound().say(1, 2, 3).silence(0.7).say(4, 5, 6).silence(0.4).noise(-50).samples
        let expected = parts(samples)
        #expect(parts(samples, chunk: 1) == expected)
        #expect(parts(samples, chunk: 777) == expected)
        #expect(parts(samples, chunk: samples.count) == expected)
    }

    @Test func theSilenceBetweenTwoPartsIsMeasured() throws {
        let found = parts(TestSound().silence(2).say(1, 2).silence(3).say(3, 4).silence(0.5).say(5, 6))
        try #require(found.count == 3)
        #expect(found[0].pauseBefore == 0)
        #expect(abs(found[1].pauseBefore - 3) < 0.1)
        #expect(abs(found[2].pauseBefore - 0.5) < 0.1)
    }

    /// Words of any loudness next to each other, with any pauses: each one comes out once, and in order.
    @Test(arguments: 0..<24) func noWordIsLost(seed: Int) {
        var random = SplitMix(seed: UInt64(seed))
        let noise = Double.random(in: -74 ... -50, using: &random)
        // At least 12 dB louder than the noise. A listener hears those words.
        let quietest = 32_768 * pow(10, (noise + 12) / 20) * 3
        var sound = TestSound().silence(.random(in: 0...1.5, using: &random))
        for word in 0..<20 {
            let peak = quietest * pow(10, .random(in: 0...1.2, using: &random))
            sound = sound
                .say(word, seconds: .random(in: 0.12...0.6, using: &random), peak: min(peak, 32_000))
                .silence(Double.random(in: 0...1, using: &random) < 0.5 ? 0 : .random(in: 0...1.5, using: &random))
        }
        #expect(words(parts(sound.noise(noise))).flatMap(\.self) == Array(0..<20))
    }

    @Test func softWordsBetweenLoudOnesAreKept() {
        // 34 dB quieter than the words around it.
        let sound = TestSound().say(1, 2, 3, peak: 20_000).silence(0.3).say(4, 5, peak: 400).silence(0.3)
            .say(6, 7, peak: 20_000).silence(0.6)
        #expect(words(parts(sound.noise(-80))).flatMap(\.self) == Array(1...7))
    }
}
