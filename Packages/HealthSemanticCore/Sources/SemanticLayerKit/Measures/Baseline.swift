// Rolling baseline: median and median absolute deviation, not mean and standard deviation.
//
// Health distributions are heavy-tailed. One 10σ night — a watch left on the nightstand, a
// workout misattributed — should not shift a month of baseline. The median does not move;
// the mean does.
//
// This does not conflict with the repo's DECISION 3 (sample-count-weighted vs equal-weight
// mean). That decision governs how a single window's AGGREGATE is formed. This governs what
// "normal for this person" means across windows. No baseline exists in the repo today.

import Foundation
import HealthDataKit

public struct Baseline: Codable, Sendable, Equatable {
    public let median: Double
    /// Median absolute deviation, already scaled by 1.4826 to be comparable to a standard
    /// deviation for normally distributed data.
    public let scaledMAD: Double
    public let observationCount: Int

    /// How unusual a value is against this baseline. nil when the MAD is zero (a perfectly
    /// flat series), because the z-score would be infinite rather than meaningful.
    public func zScore(for value: Double) -> Double? {
        guard scaledMAD > 0 else { return nil }
        return (value - median) / scaledMAD
    }

    /// Plain-language band for a z-score, so the pack never asks the model to judge magnitude.
    public func descriptor(for value: Double) -> String {
        guard let z = zScore(for: value) else { return "typical" }
        switch abs(z) {
        case ..<1.0: return "typical"
        case ..<2.0: return z > 0 ? "somewhat above normal" : "somewhat below normal"
        default:     return z > 0 ? "well above normal" : "well below normal"
        }
    }

    /// Minimum observations before a baseline is reported at all. Below this the median is
    /// too unstable to call anything "normal".
    public static let minimumObservations = 14

    /// Builds a baseline from a daily series. Returns nil below `minimumObservations`.
    public static func build(from values: [Double]) -> Baseline? {
        guard values.count >= minimumObservations else { return nil }
        let med = median(of: values)
        let deviations = values.map { abs($0 - med) }
        return Baseline(
            median: med,
            scaledMAD: 1.4826 * median(of: deviations),
            observationCount: values.count
        )
    }

    /// Deterministic for any input, including even counts and ties (I10).
    static func median(of values: [Double]) -> Double {
        precondition(!values.isEmpty, "median of an empty series is undefined")
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count % 2 == 1 {
            return sorted[middle]
        }
        return (sorted[middle - 1] + sorted[middle]) / 2
    }
}
