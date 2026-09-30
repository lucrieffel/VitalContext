// Theil–Sen slope estimation.
//
// ContextBuilders.swift:6 notes that the baseline builder "covers value/comparison well but
// leaves trend and extremum to a smarter builder". This is that.
//
// Theil–Sen rather than least squares for the same reason baselines use the median: it is the
// median of all pairwise slopes, so it tolerates up to ~29% outliers before breaking down,
// where one bad day can tilt an OLS line noticeably.

import Foundation
import HealthDataKit

public struct Trend: Codable, Sendable, Equatable {
    /// Change per day, in the metric's canonical unit.
    public let slopePerDay: Double
    /// Slope projected over the whole observed window — the number worth stating to a person.
    public let changeOverWindow: Double
    public let direction: AnswerDirection
    public let observationCount: Int
    public let windowDays: Int

    /// Below this, a "trend" is noise. Two points always fit a line perfectly.
    public static let minimumObservations = 5

    /// Slopes below this fraction of the median value per window read as flat rather than as a
    /// direction. Without it, every series trends somewhere.
    static let flatThresholdFraction = 0.02

    /// Builds a trend from dated observations. Returns nil below the floor.
    ///
    /// Observations are sorted by date first, so the result does not depend on bucket ordering.
    ///
    /// - Parameter minimumObservations: the degraded arm lowers this floor; everything else
    ///   uses the default.
    ///
    /// NOTE: the contract's `slope` qualifier specifies a least-squares slope, while this uses
    /// Theil–Sen. Which one the direction comes from is open joint decision **J04** and must be
    /// settled before the first scored run — the direction the pack states has to match the
    /// dataset's ground truth.
    public static func build(
        from observations: [(date: Date, value: Double)],
        minimumObservations: Int = Trend.minimumObservations
    ) -> Trend? {
        guard observations.count >= minimumObservations else { return nil }
        let sorted = observations.sorted { $0.date < $1.date }

        guard let first = sorted.first?.date, let last = sorted.last?.date else { return nil }
        let day = 86_400.0

        // Every pairwise slope, in days. Pairs sharing a date are skipped: an infinite slope
        // is not a measurement.
        var slopes: [Double] = []
        slopes.reserveCapacity(sorted.count * (sorted.count - 1) / 2)
        for i in sorted.indices {
            for j in sorted.index(after: i)..<sorted.endIndex {
                let deltaDays = (sorted[j].date.timeIntervalSince(sorted[i].date)) / day
                guard deltaDays > 0 else { continue }
                slopes.append((sorted[j].value - sorted[i].value) / deltaDays)
            }
        }
        guard !slopes.isEmpty else { return nil }

        let slope = Baseline.median(of: slopes)
        let windowDays = max(1, Int(((last.timeIntervalSince(first)) / day).rounded()))
        let change = slope * Double(windowDays)

        let typical = abs(Baseline.median(of: sorted.map(\.value)))
        let flatBand = typical * flatThresholdFraction
        let direction: AnswerDirection
        if abs(change) <= flatBand {
            direction = .unchanged
        } else {
            direction = change > 0 ? .increased : .decreased
        }

        return Trend(
            slopePerDay: slope,
            changeOverWindow: change,
            direction: direction,
            observationCount: sorted.count,
            windowDays: windowDays
        )
    }
}
