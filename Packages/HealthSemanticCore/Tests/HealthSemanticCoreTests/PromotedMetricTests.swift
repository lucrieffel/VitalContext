// Sleep efficiency, respiratory rate and sleep onset.
//
// The benchmark asks about all three. None had a HealthMetric case, so every question naming
// one was skipped in all four configurations rather than answered.
// (scorecard: "missing metrics: sleep efficiency, respiratory rate, sleep onset")
//
// Sleep onset is the one with a trap in it. The dataset stores a bedtime as SIGNED minutes
// from midnight (-600...900), so 11:12 p.m. is -48 and 1:12 a.m. is +72. That makes a mean
// bedtime an ordinary arithmetic mean rather than a circular one — but it also means the
// value renders as a clock time while a DIFFERENCE between two of them renders as a duration.

import Foundation
import Testing
import HealthDataKit
import SemanticKit
import SemanticLayerKit
import SyntheticSource

private let reference = ReferenceClock.datasetEnd

@Suite("PromotedMetrics")
struct PromotedMetricTests {
    private let resolver = BaselineSemanticResolver()

    // MARK: Resolution

    @Test
    func sleepEfficiencyBeatsThePlainSleepSynonym() throws {
        // "sleep efficiency" contains "sleep". Longest-match ordering is what keeps this from
        // resolving to sleepDuration.
        let plan = try resolver.resolve(
            question: "What was my average sleep efficiency over the last 28 days?",
            now: reference
        )
        #expect(plan.primary.metric == .sleepEfficiency)
        #expect(plan.primary.aggregation == .mean)
    }

    @Test
    func respiratoryRateResolvesAcrossACalendarRange() throws {
        // SET-03-Q2, verbatim: the metric and the absolute range both had to land.
        let plan = try resolver.resolve(
            question: "How did average respiratory rate during July 28-August 17 compare with the prior 21 days?",
            now: reference
        )
        #expect(plan.primary.metric == .respiratoryRate)
        #expect(plan.operation == .comparison)
        let comparison = try #require(plan.comparison)
        #expect(comparison.end == plan.primary.start)
    }

    @Test
    func sleepOnsetBeatsThePlainSleepSynonym() throws {
        let plan = try resolver.resolve(question: "what was my average sleep onset last week", now: reference)
        #expect(plan.primary.metric == .sleepOnsetTime)
    }

    @Test
    func bedtimeIsASynonymForSleepOnset() throws {
        let plan = try resolver.resolve(question: "what was my average bedtime last week", now: reference)
        #expect(plan.primary.metric == .sleepOnsetTime)
    }

    @Test
    func plainSleepStillResolvesToDuration() throws {
        // The three new synonyms must not capture the ordinary sleep question.
        let plan = try resolver.resolve(question: "how much sleep did I get last week", now: reference)
        #expect(plan.primary.metric == .sleepDuration)
    }

    // MARK: Rendering

    @Test
    func aNegativeOnsetIsAnEveningClockTime() {
        #expect(ValueFormatter.render(-48, metric: .sleepOnsetTime) == "11:12pm")
    }

    @Test
    func aPositiveOnsetIsAnEarlyMorningClockTime() {
        #expect(ValueFormatter.render(72, metric: .sleepOnsetTime) == "1:12am")
    }

    @Test
    func midnightAndNoonDoNotRenderAsZeroOClock() {
        #expect(ValueFormatter.render(0, metric: .sleepOnsetTime) == "12:00am")
        #expect(ValueFormatter.render(720, metric: .sleepOnsetTime) == "12:00pm")
    }

    @Test
    func anOnsetOutsideTheDayWrapsIntoIt() {
        // A mean can land outside -720...720; it must still be a real time of day.
        // +1512 is 72 past the following midnight; -1488 is 48 before the preceding one.
        #expect(ValueFormatter.render(1_512, metric: .sleepOnsetTime) == "1:12am")
        #expect(ValueFormatter.render(-1_488, metric: .sleepOnsetTime) == "11:12pm")
    }

    @Test
    func aDifferenceBetweenBedtimesIsADurationNotAClockTime() {
        // The key for SET-04-Q1 reads "120.1 minutes later". Rendering the delta through
        // render() would print "2:00am", which reads as a bedtime and is wrong.
        #expect(ValueFormatter.delta(120, metric: .sleepOnsetTime) == "+2h00m")
        #expect(ValueFormatter.delta(-45, metric: .sleepOnsetTime) == "-45m")
    }

    @Test
    func efficiencyAndRespiratoryRateCarryTheirUnits() {
        #expect(ValueFormatter.render(94.7, metric: .sleepEfficiency) == "95%")
        #expect(ValueFormatter.render(16.2, metric: .respiratoryRate) == "16.2 breaths/min")
    }

    // MARK: Registry and ids

    @Test
    func theContractIdsMatchTheDatasetVariableIds() {
        // These strings are the join to dataset_variable.variable_id; a typo here reads as an
        // empty dataset rather than an error.
        #expect(MetricID.id(for: .sleepEfficiency) == "sleep_efficiency")
        #expect(MetricID.id(for: .respiratoryRate) == "respiratory_rate")
        #expect(MetricID.id(for: .sleepOnsetTime) == "sleep_onset_time")
    }

    @Test
    func sleepDerivedMetricsAreCountedInNights() {
        // All three are blank when no sleep was recorded, so "27 of 28 days" would misstate
        // the denominator.
        #expect(MetricID.countNoun(for: .sleepEfficiency) == "nights")
        // Breathing rate is NOT one of the contract's sleep metrics -- those are the six
        // sleep_* ids plus deep and REM sleep -- so it counts in days, as its own reference
        // pack does ("across 2 of 7 days"). This file previously said nights.
        #expect(MetricID.countNoun(for: .respiratoryRate) == "days")
        #expect(MetricID.countNoun(for: .sleepOnsetTime) == "nights")
        #expect(MetricID.countNoun(for: .stepCount) == "days")
    }

    @Test
    func noneOfThemCanBeSummed() {
        // A total of a percentage, a rate or a bedtime is meaningless.
        for metric in [HealthMetric.sleepEfficiency, .respiratoryRate, .sleepOnsetTime] {
            #expect(metric.kind == .discrete)
            #expect(!MetricRegistry.definition(for: metric).validStatistics.contains(.sum))
        }
    }

    @Test
    func theyStayOutOfTheGenerableSet() {
        // Registered and queryable, but not widened into the on-device guided-decoding enum:
        // that is an app-side decision, not a consequence of the dataset having the column.
        #expect(GenerableMetric(.sleepEfficiency) == nil)
        #expect(GenerableMetric(.respiratoryRate) == nil)
        #expect(GenerableMetric(.sleepOnsetTime) == nil)
    }

    @Test
    func syntheticValuesFallInsideTheRegistrysPlausibleRange() async throws {
        for metric in [HealthMetric.sleepEfficiency, .respiratoryRate, .sleepOnsetTime] {
            let range = try #require(MetricRegistry.definition(for: metric).plausibleRange)
            let start = Calendar.current.date(byAdding: .day, value: -30, to: reference) ?? reference
            let query = HealthQuery(metric: metric, start: start, end: reference, aggregation: .mean)
            let result = try await makeSyntheticSource(seed: 17).query(query, flags: .default)
            for value in result.buckets.compactMap(\.value) {
                #expect(range.contains(value), "\(metric.rawValue) produced \(value), outside \(range)")
            }
        }
    }
}
