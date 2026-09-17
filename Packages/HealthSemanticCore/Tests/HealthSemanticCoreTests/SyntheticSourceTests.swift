import Foundation
import Testing
import HealthDataKit
import SyntheticSource

private func utcCalendar() -> Calendar {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    return cal
}

private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var comps = DateComponents()
    comps.year = year
    comps.month = month
    comps.day = day
    return utcCalendar().date(from: comps)!
}

@Suite("SyntheticSource")
struct SyntheticSourceTests {
    // Phase 1 acceptance: build a HealthQuery, run it against SyntheticSource, get a
    // HealthResult, with no device and no HealthKit import.
    @Test
    func producesResultForDailyQuery() async throws {
        let source = makeSyntheticSource(seed: 7)
        let query = HealthQuery(
            metric: .restingHeartRate,
            start: date(2026, 1, 1),
            end: date(2026, 1, 8),
            aggregation: .mean,
            granularity: .daily
        )

        let result = try await source.query(query, flags: .default)

        #expect(result.metric == .restingHeartRate)
        #expect(result.unit == HealthMetric.restingHeartRate.canonicalUnit)
        #expect(result.buckets.count == 7)
        #expect(result.coverage.expectedBuckets == 7)
        #expect(result.summary != nil)
    }

    @Test
    func isDeterministicForSameSeed() async throws {
        let query = HealthQuery(
            metric: .stepCount,
            start: date(2026, 3, 1),
            end: date(2026, 3, 15),
            aggregation: .sum,
            granularity: .daily
        )

        let a = try await makeSyntheticSource(seed: 99).query(query, flags: .default)
        let b = try await makeSyntheticSource(seed: 99).query(query, flags: .default)

        #expect(a == b)
    }

    @Test
    func differsForDifferentSeed() async throws {
        let query = HealthQuery(
            metric: .heartRate,
            start: date(2026, 3, 1),
            end: date(2026, 3, 15),
            aggregation: .mean,
            granularity: .daily
        )

        let a = try await makeSyntheticSource(seed: 1).query(query, flags: .default)
        let b = try await makeSyntheticSource(seed: 2).query(query, flags: .default)

        #expect(a.summary != b.summary)
    }

    @Test
    func coverageIsPopulatedAndConsistent() async throws {
        let source = makeSyntheticSource(seed: 3)
        let query = HealthQuery(
            metric: .restingHeartRate,
            start: date(2026, 1, 1),
            end: date(2026, 2, 1),
            aggregation: .mean,
            granularity: .daily
        )

        let result = try await source.query(query, flags: .default)
        let observedFromBuckets = result.buckets.filter { $0.value != nil }.count

        #expect(result.coverage.observedBuckets == observedFromBuckets)
        #expect(result.coverage.missingDates.count == result.coverage.expectedBuckets - result.coverage.observedBuckets)
    }

    @Test
    func sumOfDiscreteMetricIsNil() async throws {
        let source = makeSyntheticSource(seed: 5)
        let query = HealthQuery(
            metric: .restingHeartRate,
            start: date(2026, 1, 1),
            end: date(2026, 1, 8),
            aggregation: .sum,
            granularity: .daily
        )

        let result = try await source.query(query, flags: .default)
        #expect(result.summary == nil)
    }
}
