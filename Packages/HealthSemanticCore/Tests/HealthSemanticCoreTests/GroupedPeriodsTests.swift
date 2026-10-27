// Pairing two measurements into the periods a grouped answer is computed over.
//
// This is the part of grouping with no spec example to check against, because the reference
// packs show the finished figures and not the alignment that produced them. It is also the
// part most likely to be wrong in a way that still looks plausible: an off-by-one in the day
// pairing moves every value one night, and the answer stays well-formed while being about
// different days.

import Foundation
import Testing
import HealthDataKit
import SemanticLayerKit

private let calendar = ReferenceClock.calendar
private let lastDay = calendar.startOfDay(for: ReferenceClock.datasetEnd)

private func day(_ offset: Int) -> Date {
    calendar.date(byAdding: .day, value: offset, to: lastDay)!
}

/// A daily result over `days` days ending on the reference day. `value` returns nil for a day
/// with no reading, which is how a non-wear day arrives.
private func result(
    _ metric: HealthMetric,
    days: Int,
    value: (Int) -> Double?
) -> HealthResult {
    // offset -(days-1) ... 0, so the series ends on the reference day.
    let offsets = Array((-(days - 1))...0)
    let buckets = offsets.map { offset in
        MetricBucket(
            start: day(offset),
            end: day(offset + 1),
            value: value(offset),
            sampleCount: value(offset) == nil ? 0 : 1,
            sourceNames: ["test"]
        )
    }
    let observed = buckets.filter { $0.value != nil }.count
    return HealthResult(
        metric: metric,
        unit: metric.canonicalUnit,
        interval: DateInterval(start: day(-(days - 1)), end: day(1)),
        summary: nil,
        buckets: buckets,
        coverage: Coverage(expectedBuckets: days, observedBuckets: observed, missingDates: []),
        sourceNames: ["test"],
        appliedNormalizationRules: []
    )
}

@Suite("GroupedPeriods")
struct GroupedPeriodsTests {

    // MARK: Day grain

    @Test
    func dayGrainPairsTheTwoMeasurementsOnTheSameDay() {
        let target = result(.restingHeartRate, days: 5) { Double(60 - $0) }   // 60...64
        let grouping = result(.stepCount, days: 5) { Double(1_000 * -$0) }    // 4000...0
        let periods = GroupedPeriods.build(
            target: target, grouping: grouping, grain: .day, calendar: calendar
        )
        #expect(periods.count == 5)
        // Newest day last, and each day's pair is its own.
        let newest = periods.last!
        #expect(newest.start == lastDay)
        #expect(newest.target == 60)
        #expect(newest.grouping == 0)
        #expect(newest.dayCount == 1)
        #expect(newest.isGroupable)
    }

    @Test
    func aDayMissingEitherMeasurementIsNotGroupable() {
        let target = result(.restingHeartRate, days: 4) { $0 == -2 ? nil : 62 }
        let grouping = result(.stepCount, days: 4) { $0 == 0 ? nil : 5_000 }
        let periods = GroupedPeriods.build(
            target: target, grouping: grouping, grain: .day, calendar: calendar
        )
        #expect(periods.count == 4)
        #expect(periods.filter(\.isGroupable).count == 2)
        // The day with no target is not reported as missing a GROUPING day, because the
        // limitations sentence words those two cases differently.
        let noTarget = periods.first { $0.start == day(-2) }!
        #expect(noTarget.isGroupable == false)
        #expect(noTarget.missesGroupingDays == false)
        let noGrouping = periods.first { $0.start == lastDay }!
        #expect(noGrouping.missesGroupingDays)
    }

    @Test
    func aLagPairsTheNightAfterTheDayRatherThanTheSameDay() {
        // "sleep on nights following days with exercise": the sleep dated D belongs to the
        // night that ENDED on D, so the exercise it follows is dated D-1. Off by one here and
        // every pairing is one night out while the answer still looks well-formed.
        // Hours in, as a data source gives them; canonical minutes out.
        let sleep = result(.sleepDuration, days: 4) { 6.0 + Double(abs($0)) / 10 }  // 6.0 ... 6.3 h
        let workout = result(.workoutDuration, days: 4) { Double(10 * abs($0)) }    // -3:30 ... 0:0

        let sameDay = GroupedPeriods.build(
            target: sleep, grouping: workout, grain: .day, calendar: calendar
        )
        #expect(sameDay.last?.grouping == 0)

        let nightAfter = GroupedPeriods.build(
            target: sleep, grouping: workout, grain: .day, lagDays: -1, calendar: calendar
        )
        // The sleep dated the reference day is now paired with the previous day's workout.
        #expect(nightAfter.last?.target == 360, "6.0 hours must arrive as 360 canonical minutes")
        #expect(nightAfter.last?.grouping == 10)
        // And the oldest day has no preceding workout to pair with, so it drops out.
        #expect(nightAfter.first?.grouping == nil)
        #expect(nightAfter.first?.isGroupable == false)
    }

    // MARK: Week grain

    @Test
    func weekGrainGathersDaysIntoWeeksAndAveragesThem() {
        let target = result(.sleepDuration, days: 28) { _ in 7.0 }   // hours
        let grouping = result(.workoutDuration, days: 28) { _ in 30 }
        let periods = GroupedPeriods.build(
            target: target, grouping: grouping, grain: .week, calendar: calendar
        )
        // 28 days spanning five calendar weeks, since the window does not start on a Monday.
        #expect(periods.count >= 4)
        // 7 hours is 420 canonical minutes: the conversion happens once, at this boundary.
        #expect(periods.allSatisfy { $0.target == 420 })
        #expect(periods.allSatisfy { $0.grouping == 30 })
        #expect(periods.map(\.dayCount).reduce(0, +) == 28)
        // Ordered oldest first, and no day counted twice.
        #expect(periods.map(\.start) == periods.map(\.start).sorted())
    }

    @Test
    func aWeekMissingOneGroupingDayIsNotGroupable() {
        // The completeness rule: a week whose exercise is recorded on six of seven days has
        // its exercise totalled over fewer days, so it ranks lower than it was. (CTX-42)
        let target = result(.sleepDuration, days: 28) { _ in 7.0 }   // hours
        let grouping = result(.workoutDuration, days: 28) { $0 == -10 ? nil : 30 }
        let periods = GroupedPeriods.build(
            target: target, grouping: grouping, grain: .week, calendar: calendar
        )
        let holed = periods.first { $0.start <= day(-10) && day(-10) <= $0.endInclusive }!
        #expect(holed.isGroupable == false)
        #expect(holed.missesGroupingDays)
        // Every other week is unaffected.
        #expect(periods.filter { !$0.isGroupable }.count == 1)
    }

    @Test
    func aCumulativeMeasureIsPerRecordedDayAtWeekGrainButNotAtDayGrain() {
        // R25: a week with six recorded days and one with seven are not comparable as totals.
        #expect(GroupedPeriods.isPerRecordedDay(metric: .stepCount, grain: .week))
        #expect(GroupedPeriods.isPerRecordedDay(metric: .workoutDuration, grain: .month))
        #expect(GroupedPeriods.isPerRecordedDay(metric: .stepCount, grain: .day) == false)
        // A discrete measure is a mean either way, so it is never described that way.
        #expect(GroupedPeriods.isPerRecordedDay(metric: .restingHeartRate, grain: .week) == false)
        #expect(GroupedPeriods.isPerRecordedDay(metric: .sleepDuration, grain: .week) == false)
    }

    // MARK: Runs of left-out periods

    @Test
    func consecutiveLeftOutDaysMergeIntoRuns() {
        // CTX-35: thirty single dates is not a readable sentence, and the contract lists runs
        // only when there are at most four.
        let target = result(.restingHeartRate, days: 12) { _ in 62 }
        let grouping = result(.stepCount, days: 12) { [-10, -9, -8, -4, -1].contains($0) ? nil : 5_000 }
        let periods = GroupedPeriods.build(
            target: target, grouping: grouping, grain: .day, calendar: calendar
        )
        let excluded = periods.filter { !$0.isGroupable }
        #expect(excluded.count == 5)

        let runs = GroupedPeriods.runs(of: excluded, calendar: calendar)
        #expect(runs.count == 3, "three runs: a three-day one and two single days")
        #expect(runs[0].from == day(-10))
        #expect(runs[0].to == day(-8))
        #expect(runs[1].from == day(-4))
        #expect(runs[1].to == day(-4))
        #expect(runs[2].from == day(-1))
    }

    @Test
    func runsOfOneDayStayOneDay() {
        let target = result(.restingHeartRate, days: 5) { _ in 62 }
        let grouping = result(.stepCount, days: 5) { $0 == -2 ? nil : 5_000 }
        let periods = GroupedPeriods.build(
            target: target, grouping: grouping, grain: .day, calendar: calendar
        )
        let runs = GroupedPeriods.runs(of: periods.filter { !$0.isGroupable }, calendar: calendar)
        #expect(runs.count == 1)
        #expect(runs[0].from == runs[0].to)
    }
}
