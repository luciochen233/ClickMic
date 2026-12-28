import Foundation

/// Turns loudness into a value from 0 to 1 that moves with the voice, also with a quiet microphone.
struct LevelMeter {
    private(set) var value: Double = 0

    /// `level` and `floor` (the background) in decibels, every 20 ms.
    mutating func add(level: Float, floor: Float) {
        let low = max(Double(floor) + 4, -62)
        let high = max(low + 15, -25)
        // The curve lifts quiet speech.
        let target = pow(min(max((Double(level) - low) / (high - low), 0), 1), 0.6)
        value += (target - value) * (target > value ? 0.5 : 0.15)
        if value < 0.001 { value = 0 }
    }
}
