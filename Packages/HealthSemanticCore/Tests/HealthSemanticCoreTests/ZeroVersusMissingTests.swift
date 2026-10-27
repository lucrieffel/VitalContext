// A recorded zero against a missing day.
//
// "In the last 28 days, is a zero workout duration the same as a missing workout duration?"
// cannot be answered from coverage, because coverage counts absences and a recorded 0m is
// present data that happens to be zero. VC-003 has 18 days with a zero workout and 7 with zero
// exercise minutes, which is the difference the question is about.
//
// The contract says how to RENDER such a zero — as a value, never as "no data", and the
// narrator "says none was recorded, never that nothing happened" (data_conditions
// recorded_zero, DC19/DC20) — but gives no counts and no wording for a question that asks
// about the distinction outright. So the three counts use the names the benchmark keys use and
// the sentence is written here; both are flagged for Minh.

import Foundation
import Testing
import HealthDataKit
import SemanticKit
import SemanticLayerKit

private let calendar = ReferenceClock.calendar
private let reference = ReferenceClock.datasetEnd
private let lastDay = calendar.startOfDay(for: reference)

private func day(_ offset: Int) -> Date {
    calendar.date(byAdding: .day, value: offset, to: lastDay)!
}

/// A 28-day series of workout minutes: `zeros` days recorded as 0, `positive` days above 0, and
/// the rest with no reading at all.
private func workoutSeries(zeros: Int, positive: Int, missing: Int) -> HealthResult {
    let total = zeros + positive + missing
    var buckets: [MetricBucket] = []
    for index in 0..<total {
        let value: Double?
        if index < zeros { value = 0 }
        else if index < zeros + positive { value = 30 }
        else { value = nil }
        let offset = -(total - 1) + index
        buckets.append(MetricBucket(
            start: day(offset), end: day(offset + 1), value: value,
            sampleCount: value == nil ? 0 : 1, sourceNames: ["Watch"]
        ))
    }
    return HealthResult(
        metric: .workoutDuration, unit: HealthMetric.workoutDuration.canonicalUnit,
        interval: DateInterval(start: day(-(total - 1)), end: day(1)),
        summary: nil, buckets: buckets,
        coverage: Coverage(
            expectedBuckets: total, observedBuckets: zeros + positive, missingDates: []
        ),
        sourceNames: ["Watch"], appliedNormalizationRules: []
    )
}

private func pack(_ result: HealthResult, asksAboutZeros: Bool) -> FactPack {
    let plan = QueryPlan(
        question: "q", operation: .value,
        primary: HealthQuery(
            metric: .workoutDuration, start: result.interval.start, end: result.interval.end,
            aggregation: .mean
        ),
        primaryLabel: "past 28 days", resolverVersion: "test", confidence: 1.0,
        reportsZeroAndMissing: asksAboutZeros ? true : nil
    )
    return FactPackBuilder(
        config: LayerConfig(representation: .full, referenceDate: reference), calendar: calendar
    ).build(plan: plan, primary: result, comparison: nil)
}

@Suite("ZeroVersusMissing")
struct ZeroVersusMissingTests {

    @Test
    func theThreeCountsAccountForEveryDayInThePeriod() throws {
        // VC-003's shape: 18 zero days, 8 with a workout, 2 with no reading.
        let section = try #require(pack(workoutSeries(zeros: 18, positive: 8, missing: 2),
                                        asksAboutZeros: true).section(.primary))
        #expect(section.values["workout_duration.recorded_zero_days"] == 18)
        #expect(section.values["workout_duration.recorded_positive_days"] == 8)
        #expect(section.values["workout_duration.missing_days"] == 2)
        #expect(section.values["workout_duration.n_days_in_period"] == 28)

        let zero = try #require(section.values["workout_duration.recorded_zero_days"] ?? nil)
        let positive = try #require(section.values["workout_duration.recorded_positive_days"] ?? nil)
        let missing = try #require(section.values["workout_duration.missing_days"] ?? nil)
        #expect(zero + positive + missing == 28, "every day is in exactly one of the three")
    }

    @Test
    func aRecordedZeroIsNotCountedAsMissing() throws {
        // The whole point. Coverage says 26 of 28 observed; a reading of the coverage figure
        // alone would put the 18 zero days on the wrong side of the question.
        let result = workoutSeries(zeros: 18, positive: 8, missing: 2)
        #expect(result.coverage.observedBuckets == 26)
        let section = try #require(pack(result, asksAboutZeros: true).section(.primary))
        #expect(section.values["workout_duration.missing_days"] == 2, "not 20")
    }

    @Test
    func theSentenceSaysTheZeroIsMeasuredRatherThanAbsent() throws {
        let section = try #require(pack(workoutSeries(zeros: 18, positive: 8, missing: 2),
                                        asksAboutZeros: true).section(.primary))
        #expect(section.content.contains("was recorded as zero on 18 of the 28 days"))
        #expect(section.content.contains("above zero on 8"))
        #expect(section.content.contains("has no reading on 2"))
        // The contract's rule, said outright: a measured zero is a value, not an absence.
        #expect(section.content.contains("A recorded zero is a measured value, not a missing day."))
        // And never the other thing: the narrator must not say nothing happened.
        #expect(section.content.lowercased().contains("did not exercise") == false)
    }

    @Test
    func theCountsAreAbsentWhenTheQuestionDoesNotAskForThem() throws {
        // A value the plan did not ask for is a builder defect, so these appear only on
        // request rather than on every cumulative metric.
        let section = try #require(pack(workoutSeries(zeros: 18, positive: 8, missing: 2),
                                        asksAboutZeros: false).section(.primary))
        #expect(section.values["workout_duration.recorded_zero_days"] == nil)
        #expect(section.values["workout_duration.missing_days"] == nil)
        #expect(section.content.contains("measured zero") == false)
    }

    @Test
    func aPeriodWithNoZeroDaysStillSaysSo() throws {
        // Zero is a real answer to "how many days read zero", and leaving the sentence out
        // would make the question look unanswerable.
        let section = try #require(pack(workoutSeries(zeros: 0, positive: 26, missing: 2),
                                        asksAboutZeros: true).section(.primary))
        #expect(section.values["workout_duration.recorded_zero_days"] == 0)
        #expect(section.content.contains("was recorded as zero on 0 of the 28 days"))
    }

    // MARK: The question reaches it

    @Test
    func theBenchmarkQuestionAsksForTheCounts() throws {
        let plan = try BaselineSemanticResolver().resolve(
            question: "In the last 28 days, is a zero workout duration the same as a missing "
                + "workout duration?",
            now: reference
        )
        #expect(plan.reportsZeroAndMissing == true)
        #expect(plan.primary.metric == .workoutDuration)
    }

    @Test
    func anOrdinaryQuestionDoesNotAskForThem() throws {
        let plan = try BaselineSemanticResolver().resolve(
            question: "How much workout time did I record in the last 28 days?", now: reference
        )
        #expect(plan.reportsZeroAndMissing == nil)
    }

    @Test
    func theCountsAreGroundedLikeAnyOtherFigure() {
        let built = pack(workoutSeries(zeros: 18, positive: 8, missing: 2), asksAboutZeros: true)
        let report = GroundingVerifier().verify(
            text: built.section(.primary)?.content ?? "", against: built
        )
        #expect(report.ungrounded.isEmpty, "ungrounded: \(report.ungrounded)")
    }
}
