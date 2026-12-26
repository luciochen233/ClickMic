import Foundation

/// Measures one voice session by the audio it received, not by the clock.
/// Counting samples excludes waiting, pauses and wall-clock jumps.
struct VoiceSampleMeter {
    private static let sampleRate: Double = 16_000

    private var isActive = false
    private var sampleCount: UInt64 = 0

    /// A second start during a session keeps what was already counted.
    mutating func begin() {
        guard !isActive else { return }
        isActive = true
        sampleCount = 0
    }

    /// Called once per accepted 16 kHz PCM batch.
    mutating func add(samples count: Int) {
        guard isActive, count > 0 else { return }
        let (total, overflow) = sampleCount.addingReportingOverflow(UInt64(count))
        sampleCount = overflow ? .max : total
    }

    /// Ends the session and returns its length in seconds, rounded down to whole milliseconds.
    /// A caller without an active session can supply an already measured duration.
    mutating func finish(fallbackDuration: TimeInterval) -> TimeInterval {
        let duration = isActive ? Double(sampleCount) / Self.sampleRate : fallbackDuration
        isActive = false
        sampleCount = 0
        return Double(Self.wholeMilliseconds(duration)) / 1000
    }

    private static func wholeMilliseconds(_ duration: TimeInterval) -> UInt64 {
        guard duration.isFinite, duration > 0 else { return 0 }
        let value = duration * 1000
        if value >= Double(UInt64.max) { return .max }
        return UInt64(value.rounded(.down))
    }
}
