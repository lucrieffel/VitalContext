// Pairing two measurements into the periods a grouped answer is computed over.
//
// A grouping question needs two series over one window — "how did my sleep differ between the
// weeks I exercised most and least" needs sleep AND workout time — and `HealthResult` carries
// one metric. Nothing in the repo aligns two results, so this does it, in the fixed reference
// calendar rather than the host's.
//
// Week grain is assembled from DAILY buckets, never from a weekly `HealthQuery`. A weekly
// query returns one figure per week and so destroys exactly the per-day presence that the
// completeness rule depends on: a week is grouped only when the grouping measurement is
// recorded on every one of its days, and a weekly aggregate cannot say whether that held.
// (contract CTX-42)

import Foundation
import HealthDataKit

/// One period — a day, a week or a month — with both measurements as they stand for it.
public struct GroupedPeriod: Sendable, Equatable {
    /// First day of the period, at the start of the day in the reference calendar.
    public let start: Date
    /// Last day of the period, inclusive. Equal to `start` at day grain.
    public let endInclusive: Date
    /// The measurement being reported, aggregated over the period. nil when it has no value.
    public let target: Double?
    /// The measurement forming the groups. nil when it has no value.
    public let grouping: Double?
    /// Days in the period that lie inside the asked-for window.
    public let dayCount: Int
    /// Days on which the grouping measurement has a value.
    public let groupingDaysObserved: Int
    /// Days on which the target has a value.
    public let targetDaysObserved: Int

    public init(
        start: Date,
        endInclusive: Date,
        target: Double?,
        grouping: Double?,
        dayCount: Int,
        groupingDaysObserved: Int,
        targetDaysObserved: Int
    ) {
        self.start = start
        self.endInclusive = endInclusive
        self.target = target
        self.grouping = grouping
        self.dayCount = dayCount
        self.groupingDaysObserved = groupingDaysObserved
        self.targetDaysObserved = targetDaysObserved
    }

    /// Whether this period may be grouped. (contract CTX-42, R20)
    ///
    /// At week or month grain the grouping measurement must be recorded on EVERY day and the
    /// target on at least one. A week with days missing for the grouping measurement ranks
    /// lower than it really was — its exercise minutes are totalled over fewer days — so
    /// including it would put the week in the wrong third.
    ///
    /// At day grain the period is one day, so "every day" and "at least one" coincide: both
    /// measurements simply have to have a value.
    public var isGroupable: Bool {
        guard target != nil, grouping != nil else { return false }
        return groupingDaysObserved == dayCount && targetDaysObserved >= 1
    }

    /// True when the reason this period cannot be grouped is the grouping measurement, which
    /// the limitations sentence distinguishes from a missing target. (CTX-42)
    public var missesGroupingDays: Bool {
        groupingDaysObserved < dayCount
    }

    /// True when the target is recorded on less than half this period's days. (`n_periods_thin`)
    ///
    /// A week whose sleep was recorded on three of seven nights is still groupable — the rule
    /// asks only for at least one — but its figure rests on three nights, and the limitations
    /// section says how many such periods there are. Only the TARGET counts here: a period
    /// whose grouping measurement has a gap was already left out. (CTX-42 `thin_periods`)
    public var isThinlyRecorded: Bool {
        dayCount > 0 && targetDaysObserved * 2 < dayCount
    }
}

public enum GroupedPeriods {
    /// Pairs two daily series into periods at the given grain.
    ///
    /// Both results are expected over the same window at daily granularity. Days are keyed by
    /// the start of the day in `calendar`, so a bucket whose `start` is mid-day still lands on
    /// the right day, and the two series need not carry the same days: a day present in one and
    /// absent from the other is a day with one measurement, which is what the exclusion rules
    /// are about.
    ///
    /// - Parameter lagDays: how far the GROUPING measurement is offset from the target. 0 pairs
    ///   them on the same calendar day. Several benchmark questions pair different days —
    ///   "resting heart rate on days following nights with less than 6 hours of sleep" is a
    ///   target on day D against a grouping value dated D, because sleep is dated by the morning
    ///   it ends; "sleep on nights following days with exercise" is a target dated D+1 against a
    ///   grouping value dated D, which is `lagDays: -1`.
    public static func build(
        target: HealthResult,
        grouping: HealthResult,
        grain: PeriodGrain,
        lagDays: Int = 0,
        calendar: Calendar
    ) -> [GroupedPeriod] {
        let targetByDay = dailyValues(target, calendar: calendar)
        let groupingByDay = dailyValues(grouping, calendar: calendar)

        // The window is the target's, since that is the measurement being reported.
        let days = windowDays(target.interval, calendar: calendar)
        guard !days.isEmpty else { return [] }

        func groupingValue(forDayAt date: Date) -> Double? {
            guard let shifted = calendar.date(byAdding: .day, value: lagDays, to: date) else {
                return nil
            }
            return groupingByDay[shifted] ?? nil
        }

        switch grain {
        case .day:
            return days.map { day in
                let targetValue = targetByDay[day] ?? nil
                let groupingValue = groupingValue(forDayAt: day)
                return GroupedPeriod(
                    start: day,
                    endInclusive: day,
                    target: targetValue,
                    grouping: groupingValue,
                    dayCount: 1,
                    groupingDaysObserved: groupingValue == nil ? 0 : 1,
                    targetDaysObserved: targetValue == nil ? 0 : 1
                )
            }

        case .week, .month:
            let component: Calendar.Component = grain == .week ? .weekOfYear : .month
            // Grouped by the period each day falls in, so a window that starts mid-week keeps
            // its first partial period rather than silently dropping those days. A partial
            // period is still judged by the completeness rule against the days it actually has
            // inside the window.
            let groups = Dictionary(grouping: days) { day -> Date in
                calendar.dateInterval(of: component, for: day)?.start ?? day
            }
            return groups.keys.sorted().map { periodStart in
                let periodDays = (groups[periodStart] ?? []).sorted()
                let targetValues = periodDays.compactMap { targetByDay[$0] ?? nil }
                let groupingValues = periodDays.compactMap { groupingValue(forDayAt: $0) }
                return GroupedPeriod(
                    start: periodDays.first ?? periodStart,
                    endInclusive: periodDays.last ?? periodStart,
                    target: aggregate(targetValues, metric: target.metric),
                    grouping: aggregate(groupingValues, metric: grouping.metric),
                    dayCount: periodDays.count,
                    groupingDaysObserved: groupingValues.count,
                    targetDaysObserved: targetValues.count
                )
            }
        }
    }

    /// One period per day of the window, carrying the target alone. (contract CTX-46)
    ///
    /// A day-of-week question has no grouping measurement to pair with — "how did my average
    /// sleep onset on weekends compare with weekdays?" names one — so `build` cannot be used:
    /// it keys every period on having both. The groups come from the dates themselves, and a
    /// day with no value is left out of its group and counted, which needs the day present in
    /// the list rather than dropped from it.
    ///
    /// `grouping` is nil throughout, so these periods are deliberately never `isGroupable`:
    /// nothing here should reach the tercile or band path.
    public static func dailyPeriods(target: HealthResult, calendar: Calendar) -> [GroupedPeriod] {
        let byDay = dailyValues(target, calendar: calendar)
        return windowDays(target.interval, calendar: calendar).map { day in
            let value = byDay[day] ?? nil
            return GroupedPeriod(
                start: day,
                endInclusive: day,
                target: value,
                grouping: nil,
                dayCount: 1,
                groupingDaysObserved: 0,
                targetDaysObserved: value == nil ? 0 : 1
            )
        }
    }

    /// How a period's figure is formed from its days. (contract R25)
    ///
    /// A cumulative measurement at week or month grain is given PER RECORDED DAY, not as a
    /// total: a week with six recorded days and a week with seven are otherwise not comparable,
    /// and the week with fewer days would rank lower for having been worn less. Everything else
    /// is the mean of its days, which for a discrete measurement is what it already was.
    ///
    /// Both come out as a mean here; the distinction is in the wording the section uses
    /// ("per recorded day"), which is why the metric is passed in.
    static func aggregate(_ values: [Double], metric: HealthMetric) -> Double? {
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }

    /// True when the section must say "per recorded day" for this metric at this grain. (R25)
    public static func isPerRecordedDay(metric: HealthMetric, grain: PeriodGrain) -> Bool {
        metric.kind == .cumulative && grain != .day
    }

    /// Every day of the interval, at the start of the day, in order.
    static func windowDays(_ interval: DateInterval, calendar: Calendar) -> [Date] {
        var days: [Date] = []
        var cursor = calendar.startOfDay(for: interval.start)
        // `end` is exclusive everywhere in the repo, so a day starting exactly on it is out.
        let limit = interval.end
        while cursor < limit {
            days.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return days
    }

    /// The result's buckets keyed by the start of their day, in CANONICAL units.
    ///
    /// Canonicalising here rather than at emit time is what keeps the grouping honest. The
    /// pipeline carries sleep in hours while the contract carries minutes, so a mean of 7.2
    /// left raw would render as "7m" instead of "7h12m" — and worse, a question's own cut-off
    /// ("less than 6 hours") has to be compared against the same scale as the values it is
    /// cutting. Converting once, at the boundary, means everything downstream — the ranking,
    /// the bands, the group edges, the means, the difference and the values mirror — is in one
    /// unit and the mirror is canonical by construction.
    ///
    /// The value stays optional, because a present bucket with no value is a recorded non-wear
    /// day and not the same as an absent one — though for grouping both are "no value".
    static func dailyValues(_ result: HealthResult, calendar: Calendar) -> [Date: Double?] {
        var byDay: [Date: Double?] = [:]
        for bucket in result.buckets {
            byDay[calendar.startOfDay(for: bucket.start)] =
                bucket.value.map { MetricID.canonical($0, for: result.metric) }
        }
        return byDay
    }

    /// Left-out periods merged into runs of consecutive days. (contract CTX-35)
    ///
    /// Thirty single dates is not a readable sentence, and the contract lists the runs only
    /// when there are at most four. Returns them in order so the caller can count before
    /// deciding whether to name them.
    public static func runs(of periods: [GroupedPeriod], calendar: Calendar) -> [(from: Date, to: Date)] {
        let sorted = periods.sorted { $0.start < $1.start }
        var merged: [(from: Date, to: Date)] = []
        for period in sorted {
            if let last = merged.last,
               let dayAfterLast = calendar.date(byAdding: .day, value: 1, to: last.to),
               calendar.startOfDay(for: period.start) <= calendar.startOfDay(for: dayAfterLast) {
                merged[merged.count - 1] = (from: last.from, to: max(last.to, period.endInclusive))
            } else {
                merged.append((from: period.start, to: period.endInclusive))
            }
        }
        return merged
    }
}
