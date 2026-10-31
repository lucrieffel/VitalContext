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
    ///
    /// The edges are optional because day-of-week groups have none: weekdays and weekends are
    /// days of the calendar, not a range of a second measurement, and CTX-46 says the
    /// `bucketN.min` and `bucketN.max` of a grouping measurement are not emitted. Optional
    /// rather than zero, so a group with no edges cannot render as a group whose edges are 0.
    public struct Bucket: Codable, Sendable, Equatable {
        public let mean: Double
        /// Periods in the group with a value for the target. (`bucketN.n`)
        public let count: Int
        public let groupingMin: Double?
        public let groupingMax: Double?
        /// Periods of the group inside the window, with a value or without.
        /// (`bucketN.n_in_period`, day-of-week groups only — CTX-46)
        public let daysInWindow: Int?

        public init(
            mean: Double,
            count: Int,
            groupingMin: Double? = nil,
            groupingMax: Double? = nil,
            daysInWindow: Int? = nil
        ) {
            self.mean = mean
            self.count = count
            self.groupingMin = groupingMin
            self.groupingMax = groupingMax
            self.daysInWindow = daysInWindow
        }
    }

    /// One of the question's named groups that holds too few periods to carry a figure.
    ///
    /// Reported rather than swallowed. A named band can come out EMPTY — nobody slept past
    /// 5 a.m. — and the whole Stratification used to become nil for it, so the answer lost the
    /// group that did have data along with the one that did not: all 400 of VC-003's nights have
    /// both a bedtime and a time asleep, and the pack said "too few days have both" and gave no
    /// figure at all. The group that cleared the floor is now kept and this says what happened
    /// to the other one.
    ///
    /// Extends `operations.compare.one_sided` from two periods to two named groups: keep the
    /// recorded side, state the empty one, give no difference.
    public struct ShortGroup: Codable, Sendable, Equatable {
        /// Position among the question's named bands, 0-based, so this group's label and its
        /// `bucketN` key are the ones the question's own order gives it.
        public let bandIndex: Int
        /// Periods that fell in it — 0 when the band is empty.
        public let count: Int

        public init(bandIndex: Int, count: Int) {
            self.bandIndex = bandIndex
            self.count = count
        }
    }

    /// How the groups were formed, which is what the section's wording and keys turn on.
    ///
    /// Three named bands are not thirds, and weekdays are neither: calling any of them "the
    /// lowest third" claims a ranking the question never asked for. This used to be inferred
    /// from whether `outsideBandsCount` was nil, which worked only while there were two modes.
    public enum Basis: String, Codable, Sendable, Equatable {
        /// Ranked into three by the grouping measurement. (rule R14)
        case terciles
        /// The groups the question named by its own cut-offs. (CTX-45)
        case bands
        /// Monday to Friday against Saturday and Sunday. (CTX-46)
        case dayOfWeek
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

    /// Lowest group first. Three for terciles, two for named cut-offs — and FEWER than the
    /// question named when one of its groups was too short to carry a figure, in which case
    /// `bucketBandIndices` says which of the named groups these are.
    public let buckets: [Bucket]
    /// Highest group minus lowest. (display_conventions: `delta` under stratifiedCompare)
    ///
    /// Meaningless, and 0, when `deltaIsWithheld`: a difference needs two groups with figures.
    /// Every reader must check that flag first and mirror the value as an explicit null.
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
    /// How the groups were formed.
    public let basis: Basis
    /// Grouped periods whose target is recorded on less than half their days. (`n_periods_thin`)
    ///
    /// The contract carried two readings of this — one counting each metric separately with
    /// left-out periods included, the other counting the grouped periods only — and no
    /// reference pack emitted it, so there was no tiebreaker. CTX-42's `thin_periods` now
    /// settles it: "the grouped periods whose target is recorded on less than half their days;
    /// a left-out period is not counted again." Always 0 at day grain, where a period is one
    /// day and a grouped day has a value by definition. (Round2 item 5)
    public let thinPeriodCount: Int
    /// The question's named groups that hold too few periods to carry a figure, in the
    /// question's own order. Always empty for terciles, which are formed from the ranking and
    /// so cannot come out short without the whole split failing CTX-05's floor.
    public let shortGroups: [ShortGroup]
    /// Which of the question's named groups each entry in `buckets` is, 0-based.
    ///
    /// `[0, 1, 2]` in the ordinary case, and `[0]` when the question named two groups and the
    /// upper one was empty — which is what keeps `bucket1` meaning "the question's first named
    /// group" instead of "whichever group happened to survive".
    public let bucketBandIndices: [Int]
    /// How many groups the question named, whether or not each one carries a figure.
    public let namedGroupCount: Int

    /// Whether the groups came from the question's own cut-offs rather than from ranking.
    public var isBandBased: Bool { basis == .bands }
    /// Whether the groups are days of the calendar rather than a measurement. (CTX-46)
    public var isDayOfWeek: Bool { basis == .dayOfWeek }

    /// Whether a difference may be stated at all.
    ///
    /// Two reasons, both of them the contract's, and both already meaning "the figures stand but
    /// the difference between them does not": a named group with too few periods to have a
    /// figure (`one_sided`, extended to groups), and a group whose figure rests on less than
    /// half its days (CTX-46 `coverage`, CTX-22).
    public var deltaIsWithheld: Bool {
        buckets.count < 2 || !shortGroups.isEmpty || coverageTooLowToCompare
    }

    /// Fewer periods than this and the thirds are not worth forming. (contract CTX-05)
    public static let minimumPeriods = 15
    /// And each third needs this many, which is what rules out 15 periods split 5/5/5 being
    /// the floor for a two-group split too. Bands and day-of-week groups keep this floor and
    /// drop the 15-period one. (CTX-45, CTX-46)
    public static let minimumPerBucket = 5
    /// Below this share of a group's days, its figure is given but no difference is.
    /// (CTX-46 `coverage`; min_coverage_pct is 50 for every metric it applies to)
    public static let minimumCoveragePercent = 50.0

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
        var short: [ShortGroup] = []
        var bandIndices: [Int]
        var named: Int
        if bands.isEmpty {
            guard groupable.count >= minimumPeriods,
                  groupable.count / 3 >= minimumPerBucket else { return nil }
            groups = terciles(of: groupable)
            bandIndices = [0, 1, 2]
            named = 3
        } else {
            // A named band can come out EMPTY — nobody slept past 5 a.m. — or hold fewer than
            // the per-group floor. Either way it carries no figure, and a comparison between a
            // group and nothing is not a comparison.
            //
            // What is NOT true is that the rest of the answer goes with it. This used to return
            // nil for the whole split, so the group that did have data lost its figure too: all
            // 400 of VC-003's nights have both a bedtime and a time asleep, and the answer said
            // "too few days have both" and gave nothing. The contract already rules this for two
            // periods (operations.compare.one_sided: keep the recorded side, state the empty one,
            // delta null) and the same reading applies to two named groups.
            //
            // The 15-period floor still does not apply here: the question asked about specific
            // bands, not about the shape of the distribution.
            let assigned = assign(groupable, to: bands)
            outside = assigned.outside.count
            named = bands.count

            var kept: [[GroupedPeriod]] = []
            var keptIndices: [Int] = []
            for (index, periods) in assigned.groups.enumerated() {
                if periods.count >= minimumPerBucket, bucket(from: periods) != nil {
                    kept.append(periods)
                    keptIndices.append(index)
                } else {
                    short.append(ShortGroup(bandIndex: index, count: periods.count))
                }
            }
            // Nil only when NO named group can carry a figure: there is then nothing to report
            // and the pack says the groups were not compared.
            guard !kept.isEmpty else { return nil }
            groups = kept
            bandIndices = keptIndices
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
            outsideBandsCount: outside,
            basis: bands.isEmpty ? .terciles : .bands,
            thinPeriodCount: groups.flatMap { $0 }.count(where: \.isThinlyRecorded),
            shortGroups: short,
            bucketBandIndices: bandIndices,
            namedGroupCount: named
        )
    }

    /// Weekdays against weekends, for a question with one measurement. (contract CTX-46)
    ///
    /// Unlike every other grouping this needs no second series: the groups are Monday to Friday
    /// and Saturday and Sunday, whatever `week_start` is. Each value is grouped by the day of
    /// the week of the date it carries, and because the dataset dates a night's sleep by the
    /// morning it ends (rule G1), a weekend night is simply one carried on a Saturday or Sunday
    /// — no shifting, only a sentence saying so.
    ///
    /// `delta` is weekends minus weekdays, which is the order the answer keys use
    /// (`delta: 120.1` for VC-004's +72 weekend against -48 weekday bedtime), and the opposite
    /// of the tercile convention of highest minus lowest.
    ///
    /// Returns nil when either group has fewer than `minimumPerBucket` days with a value. The
    /// 15-period floor does not apply: the question asked about two specific sets of days.
    ///
    /// - Parameter periods: one period per day of the window, with the target's value or nil.
    ///   Their `grouping` is unused.
    public static func buildDayOfWeek(
        periods: [GroupedPeriod],
        target: HealthMetric,
        calendar: Calendar
    ) -> Stratification? {
        let split = Dictionary(grouping: periods) { Self.isWeekend($0.start, calendar: calendar) }
        let weekdays = split[false] ?? []
        let weekends = split[true] ?? []

        guard let lower = dayOfWeekBucket(from: weekdays),
              let upper = dayOfWeekBucket(from: weekends),
              lower.count >= minimumPerBucket,
              upper.count >= minimumPerBucket else { return nil }

        // bucket1 is weekdays and bucket2 weekends, so the difference runs weekends minus
        // weekdays — the only grouping mode where delta is not highest minus lowest.
        let difference = upper.mean - lower.mean
        let shown = [lower, upper].map { ValueFormatter.displayRounded($0.mean, metric: target) }

        return Stratification(
            buckets: [lower, upper],
            delta: difference,
            pattern: shown[1] > shown[0] ? .up : (shown[1] < shown[0] ? .down : .tie),
            middleExtreme: nil,
            groupedCount: lower.count + upper.count,
            periodsInRange: periods.count,
            excludedCount: periods.count - (lower.count + upper.count),
            allExclusionsMissGroupingDays: false,
            outsideBandsCount: nil,
            basis: .dayOfWeek,
            thinPeriodCount: 0,
            // Weekdays and weekends are days of the calendar, so neither can be "too short" in
            // the sense a named band can: a 182-day window always holds both. A group with no
            // recorded values is caught by the floor guard above instead.
            shortGroups: [],
            bucketBandIndices: [0, 1],
            namedGroupCount: 2
        )
    }

    /// Saturday or Sunday in the reference calendar, whatever the week starts on. (CTX-46)
    static func isWeekend(_ day: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: day)
        return weekday == 1 || weekday == 7
    }

    /// One day-of-week group: the mean of its recorded days, and how many days it holds either way.
    static func dayOfWeekBucket(from periods: [GroupedPeriod]) -> Bucket? {
        guard !periods.isEmpty else { return nil }
        let values = periods.compactMap(\.target)
        guard !values.isEmpty else {
            return Bucket(mean: 0, count: 0, daysInWindow: periods.count)
        }
        return Bucket(
            mean: values.reduce(0, +) / Double(values.count),
            count: values.count,
            daysInWindow: periods.count
        )
    }

    /// Whether this group's figures rest on too few of its days to carry a difference. (CTX-46)
    public var coverageTooLowToCompare: Bool {
        buckets.contains { bucket in
            guard let inWindow = bucket.daysInWindow, inWindow > 0 else { return false }
            return Double(bucket.count) / Double(inWindow) * 100 < Self.minimumCoveragePercent
        }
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
    ///
    /// Returns ONE SLOT PER BAND, in the question's own order, including bands nothing fell in.
    /// It used to drop the empty ones, which lost the band's identity: with two bands and the
    /// upper one empty, the caller could not tell whether the surviving group was the question's
    /// first or its second, and the `bucketN` keys and labels would have renumbered around the
    /// gap.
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
        return (buckets, outside)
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
