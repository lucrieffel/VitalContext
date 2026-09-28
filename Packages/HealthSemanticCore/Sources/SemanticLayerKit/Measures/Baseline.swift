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
    /// Median absolute deviation, **unscaled** — this is the contract's `mad` qualifier and
    /// the value that goes into the values mirror.
    public let mad: Double
    public let observationCount: Int

    /// `mad` multiplied by 1.4826, comparable to a standard deviation for normally distributed
    /// data. Used to compute z; never emitted as `mad`.
    public var scaledMAD: Double { 1.4826 * mad }

    /// How unusual a value is against this baseline. nil when the MAD is zero (a perfectly
    /// flat series), because the z-score would be infinite rather than meaningful.
    public func zScore(for value: Double) -> Double? {
        guard scaledMAD > 0 else { return nil }
        return (value - median) / scaledMAD
    }

    // NOTE: the verdict-word descriptor ("typical", "well above normal") was removed per the
    // context contract. The pack states the median and the z, and the model is forbidden from
    // judging health values — "normal" and "abnormal" are on the contract's `never` list.

    /// Minimum observations before a baseline is reported at all. Below this the median is
    /// too unstable to compare against.
    public static let minimumObservations = 14

    /// Builds a baseline from the recorded days of the **baseline window**, which is the 28
    /// days ending the day before the period starts — never the period's own days. A baseline
    /// built from the same days cannot show whether the period was unusual.
    public static func build(from values: [Double]) -> Baseline? {
        guard values.count >= minimumObservations else { return nil }
        let med = median(of: values)
        let deviations = values.map { abs($0 - med) }
        return Baseline(
            median: med,
            mad: median(of: deviations),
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
