import Foundation
import Testing
import HealthDataKit
import SyntheticSource

/// A day boundary in the calendar every window is resolved in, not in UTC.
///
/// These were UTC midnights, which is how item 28 stayed hidden: the generator aligned its
/// buckets to UTC too, so a UTC-framed window over a UTC-framed source came out whole and the
/// tests agreed with themselves. Every REAL window is America/Los_Angeles, where the same
/// seven-day request straddled eight UTC days and produced eight buckets.
///
/// So the source now uses `ReferenceClock.calendar` and so does this file. A test that frames a
/// window differently from the system under test can only check the test. (item 28)
private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var comps = DateComponents()
    comps.year = year
    comps.month = month
    comps.day = day
    return ReferenceClock.calendar.date(from: comps)!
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

    // Item 28's exact symptom: "a 182-day window produces 183 buckets… a plain steps question
    // renders 'across 163 of 183 days' for a window that is 182 days long".
    @Test
    func aWindowGetsOneBucketPerDayOfItsOwnLength() async throws {
        let source = makeSyntheticSource(seed: 7)
        // 23 March to 20 September inclusive is 182 days, the window the 182-day questions use.
        let query = HealthQuery(
            metric: .stepCount,
            start: date(2026, 3, 23),
            end: date(2026, 9, 21),
            aggregation: .sum,
            granularity: .daily
        )
        let result = try await source.query(query, flags: .default)
        #expect(result.buckets.count == 182, "was 183: a partial bucket at each end")
        #expect(result.coverage.expectedBuckets == 182,
                "every coverage percentage on this source was off by one")
    }

    // WHY ITEM 28's FIX DOES NOT MOVE A SINGLE VALUE, checked rather than argued.
    //
    // The item warned that "`dayNumber` is derived from the bucket start, so moving the day
    // boundary changes which value every day gets, and every figure the generator has ever
    // produced moves with it". That would have made the fix a re-baselining exercise. It is not,
    // and the reason is arithmetic: `dayNumber` is `bucketStart.timeIntervalSince1970 / 86_400`,
    // an index from the epoch, and Los Angeles is ALWAYS behind UTC — so LA midnight on a date
    // (07:00Z or 08:00Z) and UTC midnight on that same date both fall inside the same UTC day
    // and floor to the same index.
    //
    // Checked across the whole record, both DST transitions included. If this ever fails, the
    // generator's values have moved and every figure from it needs re-baselining.
    @Test
    func movingTheDayBoundaryFromUtcToLosAngelesKeepsEveryDaySeed() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let la = ReferenceClock.calendar

        var day = date(2025, 8, 17)          // the record's first day
        let last = date(2026, 9, 21)
        var checked = 0
        while day < last {
            let parts = la.dateComponents([.year, .month, .day], from: day)
            let utcMidnight = utc.date(from: parts)!
            #expect(Int(day.timeIntervalSince1970 / 86_400)
                    == Int(utcMidnight.timeIntervalSince1970 / 86_400),
                    "\(parts.year!)-\(parts.month!)-\(parts.day!) changes day index")
            day = la.date(byAdding: .day, value: 1, to: day)!
            checked += 1
        }
        #expect(checked == 400, "the record is 400 days; checked \(checked)")
    }

    // The dataset's own DST days, which the contract names: 2026-03-08 is 23 hours long and
    // 2025-11-02 is 25. A calendar-aligned bucket is one DAY, not 86,400 seconds, so neither
    // may merge two days or split one.
    @Test
    func aDaylightSavingDayIsStillOneBucket() async throws {
        let source = makeSyntheticSource(seed: 7)
        for (start, end, days, note) in [
            ((2026, 3, 1), (2026, 3, 15), 14, "spring forward, 2026-03-08 is 23 hours"),
            ((2025, 11, 1), (2025, 11, 10), 9, "fall back, 2025-11-02 is 25 hours")
        ] as [((Int, Int, Int), (Int, Int, Int), Int, String)] {
            let query = HealthQuery(
                metric: .stepCount,
                start: date(start.0, start.1, start.2),
                end: date(end.0, end.1, end.2),
                aggregation: .sum,
                granularity: .daily
            )
            let result = try await source.query(query, flags: .default)
            #expect(result.buckets.count == days, "\(note)")
        }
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
