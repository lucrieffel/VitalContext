// One measurement reported across groups formed from a second measurement.
//
// "How did my sleep differ between the third of weeks with the most exercise and the third
// with the least." The groups are the answer, so this computes them and nothing else: no
// correlation coefficient and no significance test, which the contract excludes deliberately
// (spec 2.3). It states what the figures were, never what they mean.
//
// Two ways of forming groups:
//
//   terciles   The contract's form. Rank the periods by the grouping measurement and cut into
//              three, lowest first. The cut-offs are an OUTPUT — the observed edges of each
//              third — not something the question supplied.
//
//   bands      The groups the question itself names: "less than 6 hours against at least 7
//              hours", "at least 8,000 steps compared with fewer than 4,000". Four round-2
//              benchmark questions are of this shape and terciles cannot express them.
//
//              These bands do NOT partition the range. "Under 6 hours against at least 7
//              hours" leaves an hour between them, and a night of six and a half belongs
//              to neither group: the question asked about two bands, not about everything
//              in between. Periods outside every band are reported as left out rather
//              than swept into the nearest group.
//
//              FLAG FOR MINH: StratificationSpec.buckets is "const": 3 in the schema, so
//              this mode needs ratifying. It deliberately reuses the tercile key
//              vocabulary (bucket1, bucket2, .n, .min, .max, delta) so that nothing new
//              enters the contract's closed qualifier list.

import Foundation
import HealthDataKit

public struct Stratification: Codable, Sendable, Equatable {

    /// One group: the target's figure over the periods in it, and the grouping measurement's
    /// observed range, which is what the section reports as the group's edges.
    public struct Bucket: Codable, Sendable, Equatable {
        public let mean: Double
        public let count: Int
        public let groupingMin: Double
        public let groupingMax: Double
    }

    /// How the target moves across the groups, decided on the figures AS SHOWN. (CTX-26, CTX-36)
    public enum Pattern: String, Codable, Sendable, Equatable {
        case up
        case down
        /// The middle group is strictly above or below both others.
        case neither
        /// Two groups show the same figure, so neither is above the other.
        case tie
    }

    /// Lowest group first. Three for terciles, two for named cut-offs.
    public let buckets: [Bucket]
    /// Highest group minus lowest. (display_conventions: `delta` under stratifiedCompare)
    public let delta: Double
    public let pattern: Pattern
    /// For `.neither`, whether the middle group is the highest or the lowest of the three.
    public let middleExtreme: String?
    /// Periods that were grouped. (`n_periods`)
    public let groupedCount: Int
    /// Periods of this grain inside the window, grouped or not. (`n_periods_in_range`)
    public let periodsInRange: Int
    /// Periods left out. (`n_periods_excluded`)
    public let excludedCount: Int
    /// Whether every left-out period was left out for the GROUPING measurement, which the
    /// limitations sentence words differently from a missing target. (CTX-42)
    public let allExclusionsMissGroupingDays: Bool
    /// Periods with both measurements whose grouping value falls in none of the question's
    /// named bands. Nil for terciles, where every period belongs to a group by construction.
    ///
    /// Counted apart from `excludedCount`: having no data and being outside the bands the
    /// question named are different facts, and the limitations sentence says different
    /// things about them.
    public let outsideBandsCount: Int?

    /// Whether the groups came from the question's own cut-offs rather than from ranking.
    ///
    /// The MODE, not the count, is what the section's wording turns on: three named bands are
    /// not thirds, and calling them "the lowest third" claims a ranking the question never
    /// asked for. Computed, so nothing stored changes.
    public var isBandBased: Bool { outsideBandsCount != nil }

    /// Fewer periods than this and the thirds are not worth forming. (contract CTX-05)
    public static let minimumPeriods = 15
    /// And each third needs this many, which is what rules out 15 periods split 5/5/5 being
    /// the floor for a two-group split too.
    public static let minimumPerBucket = 5

    /// Builds the groups, or returns nil when there is too little to group.
    ///
    /// `nil` is not an error: the contract still carries a stratification section saying the
    /// periods were not split and why, so the caller reports the absence rather than hiding it.
    ///
    /// - Parameters:
    ///   - periods: every period of the grain inside the window, groupable or not. The count of
    ///     these is `n_periods_in_range`, so periods that cannot be grouped must be included.
    ///   - target: the measurement being reported, for rounding to its display precision.
    ///   - bands: the groups the question named outright, ascending, in canonical units.
    ///     Empty forms terciles. A period in no band is left out, not moved to the nearest.
    public static func build(
        periods: [GroupedPeriod],
        target: HealthMetric,
        bands: [GroupBand] = []
    ) -> Stratification? {
        let groupable = periods.filter(\.isGroupable)
        let excluded = periods.filter { !$0.isGroupable }

        let shared = (
            inRange: periods.count,
            excluded: excluded.count,
            allMissGrouping: !excluded.isEmpty && excluded.allSatisfy(\.missesGroupingDays)
        )

        let groups: [[GroupedPeriod]]
        var outside: Int?
        if bands.isEmpty {
            guard groupable.count >= minimumPeriods,
                  groupable.count / 3 >= minimumPerBucket else { return nil }
            groups = terciles(of: groupable)
        } else {
            let assigned = assign(groupable, to: bands)
            groups = assigned.groups
            outside = assigned.outside.count
            // A named band can come out empty - nobody slept under six hours - and a
            // comparison between a group and nothing is not a comparison. The per-group
            // floor still applies; the 15-period floor does not, because the question asked
            // about two specific bands rather than about the shape of the distribution.
            guard groups.count >= 2,
                  groups.allSatisfy({ $0.count >= minimumPerBucket }) else { return nil }
        }

        let built = groups.compactMap { bucket(from: $0) }
        guard built.count == groups.count, let lowest = built.first, let highest = built.last else {
            return nil
        }

        let difference = highest.mean - lowest.mean
        let (shape, extreme) = Self.pattern(of: built, target: target)

        return Stratification(
            buckets: built,
            delta: difference,
            pattern: shape,
            middleExtreme: extreme,
            groupedCount: groups.reduce(0) { $0 + $1.count },
            periodsInRange: shared.inRange,
            excludedCount: shared.excluded,
            allExclusionsMissGroupingDays: shared.allMissGrouping,
            outsideBandsCount: outside
        )
    }

    // MARK: Forming the groups

    /// Thirds, lowest first, with the remainder going to the lowest group and then the middle.
    ///
    /// `n//3 + (1 if i < n % 3 else 0)`, which is the contract's rule (R14) and reproduces every
    /// split in the spec's nine reference packs: 170 -> 57/57/56, 103 -> 35/34/34, 25 -> 9/8/8,
    /// 26 -> 9/9/8, 23 -> 8/8/7.
    ///
    /// Ties break by date, so the result does not depend on the order the periods arrived in.
    /// Two periods with the same grouping value can therefore land either side of a boundary,
    /// which is why adjacent groups' edges may touch.
    static func terciles(of periods: [GroupedPeriod]) -> [[GroupedPeriod]] {
        let ranked = periods.sorted {
            let left = $0.grouping ?? 0
            let right = $1.grouping ?? 0
            if left != right { return left < right }
            return $0.start < $1.start
        }
        let n = ranked.count
        var groups: [[GroupedPeriod]] = []
        var cursor = 0
        for index in 0..<3 {
            let size = n / 3 + (index < n % 3 ? 1 : 0)
            groups.append(Array(ranked[cursor..<(cursor + size)]))
            cursor += size
        }
        return groups
    }

    /// Puts each period in the first band that contains it, and reports the rest.
    ///
    /// A period in no band is NOT swept into the nearest one. "Under 6 hours against at
    /// least 7 hours" asked about two bands; a night of six and a half hours is evidence
    /// about neither, and moving it into one would answer a question nobody asked.
    static func assign(
        _ periods: [GroupedPeriod],
        to bands: [GroupBand]
    ) -> (groups: [[GroupedPeriod]], outside: [GroupedPeriod]) {
        var buckets: [[GroupedPeriod]] = Array(repeating: [], count: bands.count)
        var outside: [GroupedPeriod] = []
        for period in periods {
            guard let value = period.grouping else { continue }
            if let index = bands.firstIndex(where: { $0.contains(value) }) {
                buckets[index].append(period)
            } else {
                outside.append(period)
            }
        }
        return (buckets.filter { !$0.isEmpty }, outside)
    }

    static func bucket(from periods: [GroupedPeriod]) -> Bucket? {
        let targets = periods.compactMap(\.target)
        let groupings = periods.compactMap(\.grouping)
        guard !targets.isEmpty, let low = groupings.min(), let high = groupings.max() else {
            return nil
        }
        return Bucket(
            mean: targets.reduce(0, +) / Double(targets.count),
            count: periods.count,
            groupingMin: low,
            groupingMax: high
        )
    }

    // MARK: The pattern

    /// The shape across the groups, decided on the figures the person will READ. (CTX-36)
    ///
    /// VC-005's resting heart rate by time asleep shows 64.9, 64.9 and 64.8 bpm. Decided on the
    /// unrounded 64.93 / 64.88 / 64.81 the sentence would say it goes down from each group to
    /// the next — a steady decline the figures on the page do not support. So each group is
    /// rounded to its display precision first, and two groups showing the same figure are
    /// neither above nor below each other.
    static func pattern(of buckets: [Bucket], target: HealthMetric) -> (Pattern, String?) {
        let shown = buckets.map { ValueFormatter.displayRounded($0.mean, metric: target) }
        guard shown.count >= 2 else { return (.tie, nil) }

        if shown.count == 2 {
            if shown[0] < shown[1] { return (.up, nil) }
            if shown[0] > shown[1] { return (.down, nil) }
            return (.tie, nil)
        }

        let (low, middle, high) = (shown[0], shown[1], shown[2])
        if low < middle, middle < high { return (.up, nil) }
        if low > middle, middle > high { return (.down, nil) }
        if middle > low, middle > high { return (.neither, "highest") }
        if middle < low, middle < high { return (.neither, "lowest") }
        return (.tie, nil)
    }
}
