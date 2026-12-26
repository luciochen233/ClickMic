import Foundation
import Testing
@testable import RemoteMic

@Suite struct VoiceSampleMeterTests {
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private func store() -> UserDefaults { TestUserDefaults(suiteName: "VoiceSampleMeterTests.\(UUID())")! }
    private func finish(_ meter: inout VoiceSampleMeter, fallback: TimeInterval) -> TimeInterval {
        meter.finish(fallbackDuration: fallback)
    }

    @Test func sessionLengthComesFromReceivedAudioAndNotFromTheFallback() {
        var meter = VoiceSampleMeter()
        meter.begin()
        meter.add(samples: 16_000)
        meter.add(samples: 16_000)
        #expect(finish(&meter, fallback: 100) == 2)
    }

    @Test func emptySessionAndRepeatedStartDoNotFabricateDuration() {
        var meter = VoiceSampleMeter()
        meter.begin()
        meter.begin()
        #expect(finish(&meter, fallback: 30) == 0)
    }

    @Test func repeatedStartKeepsTheAudioAlreadyCounted() {
        var meter = VoiceSampleMeter()
        meter.begin()
        meter.add(samples: 16_000)
        meter.begin()
        meter.add(samples: 16_000)
        #expect(finish(&meter, fallback: 5) == 2)
    }

    @Test func samplesOutsideASessionAreIgnored() {
        var meter = VoiceSampleMeter()
        meter.add(samples: 16_000)
        #expect(finish(&meter, fallback: 0) == 0)

        meter.add(samples: 16_000)
        meter.begin()
        meter.add(samples: 8_000)
        #expect(finish(&meter, fallback: 5) == 0.5)
    }

    @Test func emptyAndNegativeBatchesAreIgnored() {
        var meter = VoiceSampleMeter()
        meter.begin()
        meter.add(samples: 0)
        meter.add(samples: -16_000)
        meter.add(samples: 16_000)
        #expect(finish(&meter, fallback: 5) == 1)
    }

    @Test func conservesSubMillisecondSamplesAcrossBatches() {
        var meter = VoiceSampleMeter()
        meter.begin()
        for _ in 1...16 { meter.add(samples: 1) }
        #expect(finish(&meter, fallback: 2) == 0.001)
    }

    @Test func partialMillisecondsAreRoundedDown() {
        var meter = VoiceSampleMeter()
        meter.begin()
        meter.add(samples: 31)
        #expect(finish(&meter, fallback: 2) == 0.001)

        meter.begin()
        meter.add(samples: 15)
        #expect(finish(&meter, fallback: 2) == 0)
    }

    @Test func fallbackIsUsedWithoutASessionAndFollowsTheSameRules() {
        var meter = VoiceSampleMeter()
        #expect(finish(&meter, fallback: 1.2345) == 1.234)
        #expect(finish(&meter, fallback: 0.0004) == 0)
        for invalid in [0, -3, Double.nan, .infinity, -.infinity] {
            #expect(finish(&meter, fallback: invalid) == 0)
        }
    }

    @Test func hugeValuesSaturateInsteadOfOverflowing() {
        var meter = VoiceSampleMeter()
        #expect(finish(&meter, fallback: .greatestFiniteMagnitude) == Double(UInt64.max) / 1000)

        meter.begin()
        for _ in 1...3 { meter.add(samples: .max) }
        let saturatedMilliseconds = (Double(UInt64.max) / 16_000 * 1000).rounded(.down)
        #expect(finish(&meter, fallback: 0) == saturatedMilliseconds / 1000)
    }

    @Test func eachSessionStartsFromZero() {
        var meter = VoiceSampleMeter()
        for _ in 1...2 {
            meter.begin()
            meter.add(samples: 16_000)
            #expect(finish(&meter, fallback: 5) == 1)
        }
        // The finished session is closed, so the next call uses its fallback again.
        #expect(finish(&meter, fallback: 7) == 7)
    }

    @Test func settingsRecordEffectiveAudioOnTopOfStoredTotals() throws {
        let defaults = store(), start = date("2026-10-19T01:00:00Z")
        defaults.set(180.0, forKey: "usage.totalVoiceDuration")
        let settings = AppSettings(defaults: defaults)
        settings.beginLocalVoiceUsage(at: start)
        settings.recordLocalVoiceSamples(16_000, endingAt: start.addingTimeInterval(30))
        settings.recordLocalVoiceSamples(16_000, endingAt: start.addingTimeInterval(90))
        let end = start.addingTimeInterval(100)
        settings.recordVoiceDuration(100, startedAt: start, at: end)
        #expect(settings.totalVoiceDuration == 182)
        #expect(settings.usageStatistics(for: .today, at: end).voiceDuration == 2)
        #expect(settings.usageMetadata(for: .today, at: end).voiceSessionCount == 1)
        #expect(settings.voiceSessionRanking.map(\.duration) == [2])

        let restored = AppSettings(defaults: defaults)
        #expect(restored.totalVoiceDuration == 182)
        #expect(restored.usageStatistics(for: .today, at: end).voiceDuration == 2)
    }

    @Test func settingsDoNotCountAnEmptySession() {
        let settings = AppSettings(defaults: store()), start = date("2026-10-19T01:00:00Z")
        settings.beginLocalVoiceUsage(at: start)
        settings.recordVoiceDuration(30, startedAt: start, at: start.addingTimeInterval(30))
        #expect(settings.totalVoiceDuration == 0)
        #expect(settings.usageMetadata(for: .total).voiceSessionCount == 0)
        #expect(settings.voiceSessionRanking.isEmpty)
    }

    @Test func settingsUseTheGivenDurationWithoutASession() {
        let settings = AppSettings(defaults: store()), end = date("2026-10-19T01:00:00Z")
        settings.recordVoiceDuration(12.3456, at: end)
        #expect(settings.totalVoiceDuration == 12.345)
    }
}
