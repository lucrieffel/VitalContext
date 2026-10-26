import Foundation
import Testing
import HealthDataKit
import SemanticKit
import SyntheticSource

private let referenceNow = Date(timeIntervalSince1970: 1_780_000_000)

@Suite("BaselineResolver")
struct ResolverTests {
    private let resolver = BaselineSemanticResolver()

    @Test
    func longestSynonymWins() throws {
        // "resting heart rate" must beat the shorter "heart rate". (brief phase 5)
        let plan = try resolver.resolve(question: "what was my resting heart rate over the last 7 days", now: referenceNow)
        #expect(plan.primary.metric == .restingHeartRate)
    }

    @Test
    func plainHeartRateResolvesToHeartRate() throws {
        let plan = try resolver.resolve(question: "average heart rate last week", now: referenceNow)
        #expect(plan.primary.metric == .heartRate)
    }

    @Test
    func stepsAreCumulativeSumOverThirtyDays() throws {
        let plan = try resolver.resolve(question: "how many steps in the last 30 days", now: referenceNow)
        #expect(plan.primary.metric == .stepCount)
        #expect(plan.primary.aggregation == .sum)
        let days = Calendar.current.dateComponents([.day], from: plan.primary.start, to: plan.primary.end).day
        #expect(days == 30)
    }

    @Test
    func arbitraryDayCountIsParsed() throws {
        let plan = try resolver.resolve(question: "steps over the past 14 days", now: referenceNow)
        let days = Calendar.current.dateComponents([.day], from: plan.primary.start, to: plan.primary.end).day
        #expect(days == 14)
    }

    @Test
    func comparisonDerivesAnEqualPrecedingPeriod() throws {
        let plan = try resolver.resolve(
            question: "was my resting heart rate higher last week than the week before",
            now: referenceNow
        )
        #expect(plan.operation == .comparison)
        let comparison = try #require(plan.comparison)
        // The comparison ends exactly where the primary begins, and is the same length.
        #expect(comparison.end == plan.primary.start)
        let primaryDays = Calendar.current.dateComponents([.day], from: plan.primary.start, to: plan.primary.end).day
        let comparisonDays = Calendar.current.dateComponents([.day], from: comparison.start, to: comparison.end).day
        #expect(primaryDays == comparisonDays)
    }

    @Test
    func yesterdayIsASingleDay() throws {
        let plan = try resolver.resolve(question: "what was my heart rate yesterday", now: referenceNow)
        let days = Calendar.current.dateComponents([.day], from: plan.primary.start, to: plan.primary.end).day
        #expect(days == 1)
        #expect(plan.primaryLabel == "yesterday")
    }

    // Team decision, 2026-09-29: a trailing window ends ON the reference day.
    @Test
    func trailingWindowIncludesTheReferenceDay() throws {
        let calendar = BaselineSemanticResolver().calendar
        let plan = try resolver.resolve(question: "steps over the past 7 days", now: referenceNow)

        let today = calendar.startOfDay(for: referenceNow)
        let lastDay = calendar.date(byAdding: .day, value: -1, to: plan.primary.end)
        #expect(lastDay == today, "the window must end on the reference day, not the day before")

        let firstDay = calendar.date(byAdding: .day, value: -6, to: today)
        #expect(plan.primary.start == firstDay)
    }

    @Test
    func yesterdayIsStillTheDayBefore() throws {
        // trailing(1) now resolves to the reference day, so "yesterday" needs its own path.
        let calendar = BaselineSemanticResolver().calendar
        let plan = try resolver.resolve(question: "heart rate yesterday", now: referenceNow)
        let expected = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: referenceNow))
        #expect(plan.primary.start == expected)
    }

    // "average daily steps" is ordinary phrasing for a mean, not a request for a day-by-day
    // list. It used to resolve to a series, whose aggregation returns no summary at all.
    @Test
    func dailyWithAnAggregatorIsNotASeries() throws {
        let plan = try resolver.resolve(question: "what was my average daily step count over the last 28 days", now: referenceNow)
        #expect(plan.operation != .series)
        #expect(plan.primary.aggregation == .mean)
    }

    @Test
    func bareDailyStillAsksForASeries() throws {
        let plan = try resolver.resolve(question: "show me my daily steps for the last 30 days", now: referenceNow)
        #expect(plan.operation == .series)
        #expect(plan.primary.aggregation == .dailySeries)
    }

    @Test
    func hyphenatedMetricNamesResolve() throws {
        for phrasing in ["resting-heart-rate", "resting_heart_rate", "resting  heart  rate"] {
            let plan = try resolver.resolve(question: "what is my \(phrasing) baseline over the last 30 days", now: referenceNow)
            #expect(plan.primary.metric == .restingHeartRate, "failed on \(phrasing)")
        }
    }

    @Test
    func questionWithNoMetricThrows() {
        // A follow-up that names no metric must not silently default to a metric. (orchestration)
        #expect(throws: SemanticResolverError.unrecognizedMetric) {
            try resolver.resolve(question: "is that a gross sum or an average per day?", now: referenceNow)
        }
    }

    @Test
    func metriclessFollowUpInheritsThePriorTopic() throws {
        // "compare to last week" names no metric; with a prior turn about sleep it must resolve to
        // sleep — the most recent topic — not the old default. (conversational coreference)
        let anchor = ConversationAnchor(metric: .sleepDuration, windowLabel: "past 7 days")
        let plan = try resolver.resolve(question: "compare to last week", now: referenceNow, priorContext: anchor)
        #expect(plan.primary.metric == .sleepDuration)
        #expect(plan.operation == .comparison)
        #expect(plan.inheritedMetricFromContext == true)
    }

    @Test
    func namedMetricIgnoresThePriorTopic() throws {
        // When the question names its own metric, the anchor must not override it, and the run is
        // not flagged as inherited.
        let anchor = ConversationAnchor(metric: .sleepDuration)
        let plan = try resolver.resolve(question: "what were my steps last week", now: referenceNow, priorContext: anchor)
        #expect(plan.primary.metric == .stepCount)
        #expect(plan.inheritedMetricFromContext == false)
    }
}

@Suite("ContextStrategies")
struct ContextStrategyTests {
    @Test
    func strategiesProduceDifferentTextAndTokenCounts() async throws {
        let resolver = BaselineSemanticResolver()
        let plan = try resolver.resolve(question: "resting heart rate last 30 days", now: referenceNow)
        let primary = try await makeSyntheticSource(seed: 4).query(plan.primary, flags: .default)

        let raw = makeContextBuilder(.raw).build(plan: plan, primary: primary, comparison: nil)
        let aggregated = makeContextBuilder(.aggregated).build(plan: plan, primary: primary, comparison: nil)
        let semantic = makeContextBuilder(.semantic).build(plan: plan, primary: primary, comparison: nil)

        // Changing strategy changes both the string and the logged token count. (brief phase 5)
        #expect(raw.text != aggregated.text)
        #expect(aggregated.text != semantic.text)
        #expect(raw.estimatedTokens != semantic.estimatedTokens)
    }

    @Test
    func summedMetricIsLabelledTotalNotAverage() async throws {
        // "How many steps" resolves to a sum; the context must say "total", not "average".
        let resolver = BaselineSemanticResolver()
        let plan = try resolver.resolve(question: "how many steps did I take in the last 7 days", now: referenceNow)
        #expect(plan.primary.aggregation == .sum)
        let primary = try await makeSyntheticSource(seed: 3).query(plan.primary, flags: .default)
        let context = makeContextBuilder(.semantic).build(plan: plan, primary: primary, comparison: nil)
        #expect(context.text.contains("total:"))
        #expect(!context.text.contains("average:"))
    }

    @Test
    func semanticContextPrecomputesDifferenceAndDirection() async throws {
        let resolver = BaselineSemanticResolver()
        let plan = try resolver.resolve(
            question: "was resting heart rate higher last week than the week before",
            now: referenceNow
        )
        let source = makeSyntheticSource(seed: 8)
        let primary = try await source.query(plan.primary, flags: .default)
        let comparison = try await source.query(try #require(plan.comparison), flags: .default)

        let context = makeContextBuilder(.semantic).build(plan: plan, primary: primary, comparison: comparison)
        #expect(context.text.contains("Difference:"))
        #expect(context.text.contains("Direction:"))
        #expect(context.text.contains("Percent change:"))
    }
}
