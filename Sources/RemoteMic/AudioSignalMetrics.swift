import Foundation

/// Peak and loudness figures for a run of 16-bit samples, used in voice diagnostics.
struct AudioSignalMetrics: Equatable {
    private(set) var sampleCount = 0
    private(set) var nonZeroSampleCount = 0
    private(set) var peak = 0
    private(set) var squaredSampleSum: UInt64 = 0

    init() {}

    var rms: Int {
        guard sampleCount > 0 else { return 0 }
        return Int(sqrt(Double(squaredSampleSum) / Double(sampleCount)))
    }

    mutating func append(_ samples: [Int16]) {
        for sample in samples {
            let magnitude = abs(Int(sample))
            sampleCount += 1
            if sample != 0 { nonZeroSampleCount += 1 }
            peak = max(peak, magnitude)
            squaredSampleSum += UInt64(magnitude * magnitude)
        }
    }
}

