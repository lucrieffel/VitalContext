// Weekdays against weekends, end to end. (contract CTX-46)
//
// Two round-2 questions are of this shape and both were skipped, because a grouping was a
// ranking of a SECOND measurement and these name only one: the groups come from the calendar.
// Minh's CTX-46 settles the form, and this pins it — the plan, the arithmetic and the wording.
//
// The question texts are Frank's, copied exactly from the benchmark files rather than
// paraphrased, because what had to be proved is that these very strings no longer resolve to an
// ordinary two-period comparison of 182 days against the preceding 182.
//
// The window figures are the contract's own: CTX-46's `why` gives VC-003's bedtime as "11:36pm
// on 52 weekend nights against 11:26pm on 130 weekday nights", and a 182-day window ending on
// the dataset's last day is exactly 26 weeks, so 130 and 52 are what the split must produce.

import Foundation
import Testing
import HealthDataKit
import SemanticLayerKit
@testable import SemanticKit

private let calendar = ReferenceClock.calendar
private let lastDay = calendar.startOfDay(for: ReferenceClock.datasetEnd)
private let resolver = BaselineSemanticResolver()

private func day(_ offset: Int) -> Date {
    calendar.date(byAdding: .day, value: offset, to: lastDay)!
}

/// A series whose value depends only on whether the day is a weekend, so the grouping is
/// checked without this test having to know which dates are Saturdays.
private func splitSeries(
    _ metric: HealthMetric,
    days: Int,
    weekday: Double?,
    weekend: Double?
) -> HealthResult {
    let offsets = Array((-(days - 1))...0)
    let buckets = offsets.map { offset -> MetricBucket in
        let date = day(offset)
        let component = calendar.component(.weekday, from: date)
        let value = (component == 1 || component == 7) ? weekend : weekday
        return MetricBucket(
            start: date, end: day(offset + 1), value: value,
            sampleCount: value == nil ? 0 : 1, sourceNames: ["Watch"]
        )
    }
    return HealthResult(
        metric: metric, unit: metric.canonicalUnit,
        interval: DateInterval(start: day(-(days - 1)), end: day(1)),
        summary: nil, buckets: buckets,
        coverage: Coverage(
            expectedBuckets: days,
            observedBuckets: buckets.count { $0.value != nil },
            missingDates: []
        ),
        sourceNames: ["Watch"], appliedNormalizationRules: []
    )
}

private func dayOfWeekPlan(_ metric: HealthMetric, days: Int) -> QueryPlan {
    QueryPlan(
        question: "q",
        operation: .stratifiedCompare,
        primary: HealthQuery(
            metric: metric, start: day(-(days - 1)), end: day(1), aggregation: .dailySeries
        ),
        primaryLabel: "past \(days) days",
        resolverVersion: "test",
        confidence: 1.0,
        metrics: [metric],
        stratifyBy: StratificationSpec(metric: metric, buckets: 2, dayOfWeek: true),
        grain: .day
    )
}

private func pack(_ metric: HealthMetric, days: Int, weekday: Double?, weekend: Double?) -> FactPack {
    let target = splitSeries(metric, days: days, weekday: weekday, weekend: weekend)
    return FactPackBuilder(
        config: LayerConfig(representation: .full, referenceDate: ReferenceClock.datasetEnd),
        calendar: calendar
    ).build(plan: dayOfWeekPlan(metric, days: days), primary: target, comparison: nil)
}

@Suite("DayOfWeek")
struct DayOfWeekTests {

    // MARK: The plan

    @Test
    func theBedtimeQuestionPlansWeekdaysAgainstWeekends() throws {
        let built = try resolver.resolve(
            question: "Over the last 182 days, how did my average sleep onset on weekends "
                + "compare with weekdays?",
            now: ReferenceClock.datasetEnd
        )
        #expect(built.operation == .stratifiedCompare)
        #expect(built.primary.metric == .sleepOnsetTime)
        #expect(built.stratifyBy?.dayOfWeek == true)
        #expect(built.stratifyBy?.buckets == 2)
        #expect(built.stratifyBy?.bands.isEmpty == true, "the calendar names no bands")
        #expect(built.grain == .day, "CTX-46 is always day grain")
        // The one that mattered: "compare with" is a comparison cue, and this question used to
        // resolve to 182 days against the preceding 182 — the wrong comparison, answered with
        // full confidence. CTX-46 puts the day-of-week reading first for exactly this reason.
        #expect(built.comparison == nil)
        #expect(built.primary.aggregation == .dailySeries)
    }

    @Test
    func theSleepDurationQuestionPlansTheSameWay() throws {
        let built = try resolver.resolve(
            question: "Over the last 182 days, how did average sleep duration on weekends "
                + "compare with weekdays?",
            now: ReferenceClock.datasetEnd
        )
        #expect(built.operation == .stratifiedCompare)
        #expect(built.primary.metric == .sleepDuration)
        #expect(built.stratifyBy?.dayOfWeek == true)
        #expect(built.comparison == nil)
    }

    @Test
    func theGroupingMetricIsTheTargetSoNoCallerFetchesSomethingElse() throws {
        // The contract says metric is absent in this mode. It cannot be: `stratifyBy.metric` is
        // read outside this package, including by the app, and optional would stop those builds.
        // Set to the target, a caller that fetches it gets a second copy of a series the pack
        // ignores — a wasted query, never a wrong answer.
        let built = try resolver.resolve(
            question: "Over the last 182 days, how did average sleep duration on weekends "
                + "compare with weekdays?",
            now: ReferenceClock.datasetEnd
        )
        #expect(built.stratifyBy?.metric == .sleepDuration)
        #expect(built.metrics == [.sleepDuration], "one measurement, not two")
    }

    @Test
    func anOtherDaySetIsDeclinedRatherThanAnsweredAsSomethingElse() {
        // CTX-46 `not_built`: other day sets clarify. Declining is this resolver's clarify, and
        // the message names what IS available.
        #expect(throws: SemanticResolverError.dayGroupingUnsupported) {
            try resolver.resolve(
                question: "Over the last 182 days, how did my steps on Mondays compare with "
                    + "Fridays?",
                now: ReferenceClock.datasetEnd
            )
        }
        #expect(throws: SemanticResolverError.dayGroupingUnsupported) {
            try resolver.resolve(
                question: "What were my average steps for each day of the week?",
                now: ReferenceClock.datasetEnd
            )
        }
    }

    @Test
    func namingTwoDaysOnTheWeekendSideIsStillBuilt() throws {
        // "Saturdays and Sundays" names two days of the week and is the weekend side, so the
        // unbuilt-day-set check must run after the pair has been looked for, not before.
        let built = try resolver.resolve(
            question: "Over the last 182 days, how did my steps on Saturdays and Sundays "
                + "compare with the rest of the week?",
            now: ReferenceClock.datasetEnd
        )
        #expect(built.operation == .stratifiedCompare)
        #expect(built.stratifyBy?.dayOfWeek == true)
    }

    @Test
    func aQuestionGroupingByTwoMeasurementsAtOnceIsDeclined() {
        // CTX-45 `two_conditions`. The band reader takes the first cut-off of each direction, so
        // without this guard the sleep cut-offs built two bands and the exercise ones were
        // dropped in silence: a wrong answer wearing the shape of a right one.
        #expect(throws: SemanticResolverError.self) {
            try resolver.resolve(
                question: "Over the last 182 days, how did my resting heart rate differ between "
                    + "nights with at least 7 hours of sleep and at least 30 minutes of "
                    + "exercise, against nights with less than 6 hours of sleep and less than "
                    + "15 minutes of exercise?",
                now: ReferenceClock.datasetEnd
            )
        }
    }

    // SET-04-Q2's VERBATIM text, both people's. The test above was written from the contract's
    // description of the shape; this one is the question the round-3 scorecard actually lost, so
    // nothing stands between the wording that failed and the guard that now catches it.
    @Test
    func theBenchmarksOwnTwoConditionQuestionIsDeclinedAndOffersItsReadings() throws {
        var thrown: SemanticResolverError?
        do {
            _ = try resolver.resolve(
                question: "Over the last 84 days, compare my average resting heart rate on days "
                    + "following at least 7 hours of sleep and at least 30 minutes of exercise "
                    + "on the previous day against days following less than 6 hours of sleep "
                    + "and less than 15 minutes of exercise on the previous day. How large was "
                    + "the difference, and how many valid observations were available in each "
                    + "group?",
                now: ReferenceClock.datasetEnd
            )
        } catch let error as SemanticResolverError {
            thrown = error
        }

        let error = try #require(thrown)
        let clarifiable = try #require(error.clarifiableAs)
        #expect(clarifiable.target == .restingHeartRate)
        // Both conditions are offered, so the person can pick the one they meant rather than
        // being told to rephrase. The target is not among them.
        #expect(clarifiable.conditions.contains(.sleepDuration))
        #expect(clarifiable.conditions.contains(.restingHeartRate) == false)
        #expect(clarifiable.conditions.count >= 2)
    }

    @Test
    func anOrdinaryBandedQuestionIsNotCaughtByThatGuard() throws {
        // The guard compares cut-offs stated against bands built, and the window's own number
        // must not count as a cut-off: "over 182 days" states no group (CTX-45).
        let built = try resolver.resolve(
            question: "Over the last 182 days, how did my resting heart rate differ between "
                + "days following nights with less than 6 hours of sleep and days following "
                + "nights with at least 7 hours?",
            now: ReferenceClock.datasetEnd
        )
        #expect(built.stratifyBy?.bands.count == 2)
        #expect(BaselineSemanticResolver.statedBoundCount(in: "over 182 days") == 0)
    }

    // MARK: The arithmetic

    @Test
    func theWindowSplitsIntoTheContractsOwnCounts() throws {
        // 182 days ending on the dataset's last day is 26 whole weeks, so CTX-46's own figures
        // apply: 130 weekdays and 52 weekend days.
        //
        // The series carries sleep in HOURS, as the pipeline does, and the groups come out in
        // minutes, as the contract does: `dailyPeriods` canonicalises at the boundary. Supplying
        // VC-004's 443.5 and 466.3 directly gave groups of 26,610 and 27,978 — the unit trap
        // this conversion exists to close, so the fixture states the hours and expects minutes.
        let target = splitSeries(
            .sleepDuration, days: 182, weekday: 443.5 / 60, weekend: 466.3 / 60
        )
        let periods = GroupedPeriods.dailyPeriods(target: target, calendar: calendar)
        let built = try #require(Stratification.buildDayOfWeek(
            periods: periods, target: .sleepDuration, calendar: calendar
        ))
        #expect(built.basis == .dayOfWeek)
        #expect(built.buckets.count == 2)
        #expect(built.buckets[0].daysInWindow == 130, "weekdays are bucket1")
        #expect(built.buckets[1].daysInWindow == 52, "weekends are bucket2")
        #expect(abs(built.buckets[0].mean - 443.5) < 0.001)
        #expect(abs(built.buckets[1].mean - 466.3) < 0.001)
        // Weekends minus weekdays, not highest minus lowest: the only mode where delta runs
        // this way, and the order the answer keys use.
        #expect(abs(built.delta - 22.8) < 0.001)
        #expect(built.buckets[0].groupingMin == nil, "no grouping measurement, so no edges")
    }

    @Test
    func aGroupWithTooFewRecordedDaysIsNotCompared() throws {
        // Fewer than five recorded days in a group and there is nothing to compare it with.
        let target = splitSeries(.sleepDuration, days: 30, weekday: 440, weekend: nil)
        let periods = GroupedPeriods.dailyPeriods(target: target, calendar: calendar)
        #expect(Stratification.buildDayOfWeek(
            periods: periods, target: .sleepDuration, calendar: calendar
        ) == nil)
    }

    @Test
    func theFifteenPeriodFloorDoesNotApply() throws {
        // CTX-46 keeps the per-group floor of 5 and drops the 15-period one: the question asked
        // about two specific sets of days, not about the shape of a distribution. Three weeks
        // gives 15 weekdays and 6 weekend days.
        let target = splitSeries(.stepCount, days: 21, weekday: 8_000, weekend: 4_000)
        let periods = GroupedPeriods.dailyPeriods(target: target, calendar: calendar)
        let built = try #require(Stratification.buildDayOfWeek(
            periods: periods, target: .stepCount, calendar: calendar
        ))
        #expect(built.buckets[0].count == 15)
        #expect(built.buckets[1].count == 6)
    }

    // MARK: The wording

    @Test
    func theSectionFollowsTheContractsTemplate() throws {
        let built = pack(.sleepDuration, days: 182, weekday: 443.5, weekend: 466.3)
        let section = try #require(built.section(.stratification))
        // "Weekdays, {n} of {N} {noun}: {measure} averaged {bucket1}. Weekends, ... Weekends
        // minus weekdays: {delta}, {direction}."
        #expect(section.content.contains("Weekdays, 130 of 130 nights: time asleep averaged "))
        #expect(section.content.contains("Weekends, 52 of 52 nights: time asleep averaged "))
        #expect(section.content.contains("Weekends minus weekdays: "))
        #expect(section.content.contains("higher on weekends"))
        #expect(section.ablatable == false, "the groups are the answer")
    }

    @Test
    func theSectionCarriesNoPatternAndNoAssociationSentence() throws {
        // Both would be wrong rather than merely absent. The pattern sentence describes a shape
        // across three groups; the association sentence exists because a tercile split invites a
        // causal reading of one measurement against another, and "this shows an association
        // only" about the days of the week says nothing. (CTX-46 `pattern`)
        let built = pack(.sleepDuration, days: 182, weekday: 443.5, weekend: 466.3)
        let section = try #require(built.section(.stratification))
        #expect(section.content.contains("association only") == false)
        #expect(section.content.contains("goes up from each group") == false)
        #expect(section.content.contains("across the groups") == false)
        #expect(section.content.contains("third") == false)
    }

    @Test
    func aBedtimeMovesLaterRatherThanHigher() throws {
        // A difference between two times of day is an amount of time, and its direction is later
        // or earlier: "+2h00m, higher on weekends" about a bedtime reads as a quantity of
        // bedtime. VC-004's key says "120.1 minutes later".
        let built = pack(.sleepOnsetTime, days: 182, weekday: -48, weekend: 72)
        let section = try #require(built.section(.stratification))
        #expect(section.content.contains("later on weekends"))
        #expect(section.content.contains("higher on weekends") == false)
        #expect(section.values["sleep_onset_time.delta"] == 120)
    }

    @Test
    func aSleepMeasureSaysWhichNightsCountAsTheWeekend() throws {
        // Sleep is dated by the morning it ends, so a reader cannot tell whether the weekend
        // means Friday and Saturday nights or Saturday and Sunday ones. (CTX-46 `sleep`)
        let built = pack(.sleepDuration, days: 182, weekday: 443.5, weekend: 466.3)
        let section = try #require(built.section(.stratification))
        #expect(section.content.contains(
            "is the night that ended that morning, so a weekend night is one that ended on a "
            + "Saturday or Sunday morning."))
    }

    @Test
    func aDaytimeMeasureDoesNotCarryThatSentence() throws {
        let built = pack(.stepCount, days: 182, weekday: 9_000, weekend: 6_000)
        let section = try #require(built.section(.stratification))
        #expect(section.content.contains("ended that morning") == false)
        #expect(section.content.contains("lower on weekends"))
    }

    // CTX-46 `coverage`: a group recorded on less than half its days gives its figure but no
    // difference. The sentence was right; the MIRROR was not.
    //
    // `values["...delta"] = nil` on a dictionary whose values are themselves optional REMOVES
    // the key instead of storing a null — the distinction FactSection.values exists to keep and
    // documents in its own comment. So the pack said "no difference or direction is given" and
    // then carried no delta key at all, which a verifier reads as "never looked" rather than
    // "looked and withheld it".
    @Test
    func aThinlyRecordedGroupWithholdsTheDifferenceAsAnExplicitNull() throws {
        // Weekdays recorded throughout; weekends recorded on one day in three, so the weekend
        // group's coverage is a third of its days and below the 50% floor.
        let offsets = Array((-181)...0)
        let buckets = offsets.map { offset -> MetricBucket in
            let date = day(offset)
            let component = calendar.component(.weekday, from: date)
            let isWeekend = component == 1 || component == 7
            let value: Double? = isWeekend ? (abs(offset) % 3 == 0 ? 466.3 : nil) : 443.5
            return MetricBucket(
                start: date, end: day(offset + 1), value: value,
                sampleCount: value == nil ? 0 : 1, sourceNames: ["Watch"]
            )
        }
        let target = HealthResult(
            metric: .sleepDuration, unit: HealthMetric.sleepDuration.canonicalUnit,
            interval: DateInterval(start: day(-181), end: day(1)),
            summary: nil, buckets: buckets,
            coverage: Coverage(
                expectedBuckets: 182,
                observedBuckets: buckets.count { $0.value != nil },
                missingDates: []
            ),
            sourceNames: ["Watch"], appliedNormalizationRules: []
        )
        let built = FactPackBuilder(
            config: LayerConfig(representation: .full, referenceDate: ReferenceClock.datasetEnd),
            calendar: calendar
        ).build(plan: dayOfWeekPlan(.sleepDuration, days: 182), primary: target, comparison: nil)

        let section = try #require(built.section(.stratification))
        // Both groups still state their figures.
        #expect(section.values["sleep_duration.bucket1"] != nil)
        #expect(section.values["sleep_duration.bucket2"] != nil)
        // And the difference is present-with-no-figure, not absent.
        #expect(section.values.keys.contains("sleep_duration.delta"))
        #expect(section.values["sleep_duration.delta"] == .some(nil))
        #expect(section.content.contains("Weekends minus weekdays") == false)

        let limitations = try #require(built.section(.limitations))
        #expect(limitations.content.contains("too little data to compare"))
    }

    @Test
    func theKeysAreTheOnesCTX46Names() throws {
        let built = pack(.sleepDuration, days: 182, weekday: 443.5, weekend: 466.3)
        let section = try #require(built.section(.stratification))
        for key in ["bucket1", "bucket2", "bucket1.n", "bucket2.n",
                    "bucket1.n_in_period", "bucket2.n_in_period", "delta"] {
            #expect(section.values["sleep_duration.\(key)"] != nil, "missing \(key)")
        }
        // Not a third group, and not the edges of a grouping measurement that does not exist.
        #expect(section.values["sleep_duration.bucket3"] == nil)
        #expect(section.values["sleep_duration.bucket1.min"] == nil)
        #expect(section.values["sleep_duration.bucket1.max"] == nil)
    }

    @Test
    func thePrimarySentenceCountsTheRecordedDays() throws {
        let built = pack(.sleepDuration, days: 182, weekday: 443.5, weekend: nil)
        let section = try #require(built.section(.primary))
        #expect(section.content.contains("130 of the 182 nights have time asleep data."))
        #expect(section.values["sleep_duration.n_periods"] == 130)
        #expect(section.values["sleep_duration.n_periods_in_range"] == 182)
    }

    @Test
    func tooLittleDataSaysSoInTheContractsWords() throws {
        let built = pack(.sleepDuration, days: 30, weekday: 440, weekend: nil)
        let section = try #require(built.section(.stratification))
        #expect(section.content == "Weekdays and weekends were not compared, because too few "
            + "nights in one of them have time asleep data.")
        let limitations = try #require(built.section(.limitations))
        #expect(limitations.content.contains("so it was not computed."))
    }

    @Test
    func everyFigureInTheSectionIsGrounded() throws {
        // The verifier reads the mirror, so a count stated in the prose and left out of the
        // mirror reads to it as a number the model invented. The clock times of a bedtime
        // answer are the case this most easily breaks.
        for metric in [HealthMetric.sleepDuration, .sleepOnsetTime, .stepCount] {
            let built = pack(metric, days: 182, weekday: metric == .sleepOnsetTime ? -48 : 9_000,
                             weekend: metric == .sleepOnsetTime ? 72 : 6_000)
            let section = try #require(built.section(.stratification))
            let report = GroundingVerifier().verify(text: section.content, against: built)
            #expect(report.ungrounded.isEmpty, "\(metric): ungrounded \(report.ungrounded)")
        }
    }
}
