// Grouping: the arithmetic, before any prose.
//
// The strongest assertions here are not mine. `spec/examples/stratified_*.json` holds nine
// reference packs the contract's author built from the real dataset, and the tercile rule is
// checkable against them without needing the dataset: the group sizes, their sum, and the
// difference between the highest and lowest group all have to come out of the same formula
// this file implements. Those nine packs cover five distinct splits (170, 103, 26, 25 and 23
// periods), so a rounding or remainder error in the split has nowhere to hide.

import Foundation
import Testing
import HealthDataKit
import SemanticLayerKit

private let calendar = ReferenceClock.calendar
private let reference = ReferenceClock.datasetEnd

/// A period with both measurements present, so it is groupable.
private func period(_ dayOffset: Int, target: Double, grouping: Double, days: Int = 1) -> GroupedPeriod {
    let start = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: reference))!
    let end = calendar.date(byAdding: .day, value: days - 1, to: start)!
    return GroupedPeriod(
        start: start, endInclusive: end, target: target, grouping: grouping,
        dayCount: days, groupingDaysObserved: days, targetDaysObserved: days
    )
}

/// A period that cannot be grouped, because the grouping measurement misses days.
private func incomplete(_ dayOffset: Int, days: Int = 7, groupingDays: Int = 6) -> GroupedPeriod {
    let start = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: reference))!
    let end = calendar.date(byAdding: .day, value: days - 1, to: start)!
    return GroupedPeriod(
        start: start, endInclusive: end, target: 400, grouping: 20,
        dayCount: days, groupingDaysObserved: groupingDays, targetDaysObserved: days
    )
}

/// `count` groupable periods whose grouping value ascends, so the split is predictable.
private func ascending(_ count: Int) -> [GroupedPeriod] {
    (0..<count).map { period(-$0, target: Double(60 + $0), grouping: Double($0)) }
}

@Suite("Stratification")
struct StratificationTests {

    // MARK: The tercile split

    @Test
    func theRemainderGoesToTheLowestGroupThenTheMiddle() throws {
        // The contract's rule, and the five splits the spec's own reference packs exercise.
        let expected: [Int: [Int]] = [
            170: [57, 57, 56],
            103: [35, 34, 34],
            26: [9, 9, 8],
            25: [9, 8, 8],
            23: [8, 8, 7]
        ]
        for (count, sizes) in expected {
            let built = try #require(Stratification.build(periods: ascending(count), target: .restingHeartRate))
            #expect(built.buckets.map(\.count) == sizes, "\(count) periods split wrongly")
            #expect(built.buckets.map(\.count).reduce(0, +) == count)
            #expect(built.groupedCount == count)
        }
    }

    @Test
    func theLowestGroupIsFirstAndTheDeltaIsHighestMinusLowest() throws {
        let built = try #require(Stratification.build(periods: ascending(30), target: .restingHeartRate))
        let means = built.buckets.map(\.mean)
        #expect(means[0] < means[1] && means[1] < means[2], "groups must be ordered lowest first")
        #expect(abs(built.delta - (means[2] - means[0])) < 1e-9)
        // The edges are an OUTPUT: the observed range of the grouping measurement per group.
        #expect(built.buckets[0].groupingMin == 0)
        #expect(built.buckets[2].groupingMax == 29)
    }

    @Test
    func tiesBreakByDateSoTheSplitDoesNotDependOnInputOrder() throws {
        // Every period has the same grouping value, so only the tie-break decides the groups.
        let flat = (0..<18).map { period(-$0, target: Double(60 + $0), grouping: 10) }
        let forward = try #require(Stratification.build(periods: flat, target: .restingHeartRate))
        let reversed = try #require(Stratification.build(periods: flat.reversed(), target: .restingHeartRate))
        #expect(forward == reversed)
    }

    // MARK: The floors

    @Test
    func fewerThanFifteenPeriodsDoesNotGroup() {
        #expect(Stratification.build(periods: ascending(14), target: .restingHeartRate) == nil)
        #expect(Stratification.build(periods: ascending(15), target: .restingHeartRate) != nil)
    }

    @Test
    func fifteenPeriodsIsTheTercileBoundaryAndTheBucketFloorCannotBiteThere() {
        // RENAMED in round 4. This was `aGroupOfFewerThanFiveDoesNotGroup`, and item 26 flagged
        // it as a test named for behaviour it does not check. Working out why is the useful part:
        //
        // the per-bucket floor is UNREACHABLE on the tercile path. `build` requires
        // `groupable.count >= minimumPeriods` (15) and `groupable.count / 3 >= minimumPerBucket`
        // (5), and with the remainder going to the lowest group first, the smallest tercile of n
        // periods is floor(n/3) — which is at least 5 for every n >= 15. So the second guard can
        // never fail when the first one passes, and no tercile split can produce a group of four.
        //
        // That makes this the boundary test it should have been all along: 15 periods is exactly
        // 5/5/5 and must group. Where the floor DOES bite is the band path, which has no
        // 15-period floor and where a band can hold one period — VC-005 SET-03-Q1's single night
        // under six hours. That is covered by the `shortGroups` tests below, which is where the
        // behaviour this test used to claim actually lives.
        let fifteen = Stratification.build(periods: ascending(15), target: .restingHeartRate)
        #expect(fifteen?.buckets.map(\.count) == [5, 5, 5])
        #expect(Stratification.build(periods: ascending(14), target: .restingHeartRate) == nil,
                "14 fails on the period floor, not the bucket floor")
        // The arithmetic above, asserted rather than trusted: no n at or above the period floor
        // can give a tercile under the per-bucket floor.
        for n in Stratification.minimumPeriods...40 {
            let built = Stratification.build(periods: ascending(n), target: .restingHeartRate)
            let smallest = built?.buckets.map(\.count).min() ?? 0
            #expect(smallest >= Stratification.minimumPerBucket,
                    "\(n) periods gave a tercile of \(smallest)")
        }
    }

    // MARK: Exclusions

    @Test
    func periodsThatCannotBeGroupedAreCountedButNotGrouped() throws {
        let periods = ascending(20) + [incomplete(-30), incomplete(-40)]
        let built = try #require(Stratification.build(periods: periods, target: .restingHeartRate))
        #expect(built.groupedCount == 20)
        #expect(built.periodsInRange == 22)
        #expect(built.excludedCount == 2)
        #expect(built.buckets.map(\.count).reduce(0, +) == 20)
        // n_periods + n_periods_excluded == n_periods_in_range, which holds in every reference pack.
        #expect(built.groupedCount + built.excludedCount == built.periodsInRange)
        #expect(built.allExclusionsMissGroupingDays)
    }

    @Test
    func aWeekMissingOneGroupingDayIsNotGrouped() {
        // The reason the rule exists: a week with six recorded days of exercise ranks lower
        // than it was, so it would land in the wrong third.
        let full = GroupedPeriod(
            start: reference, endInclusive: reference, target: 400, grouping: 30,
            dayCount: 7, groupingDaysObserved: 7, targetDaysObserved: 5
        )
        let short = GroupedPeriod(
            start: reference, endInclusive: reference, target: 400, grouping: 30,
            dayCount: 7, groupingDaysObserved: 6, targetDaysObserved: 7
        )
        let noTarget = GroupedPeriod(
            start: reference, endInclusive: reference, target: nil, grouping: 30,
            dayCount: 7, groupingDaysObserved: 7, targetDaysObserved: 0
        )
        #expect(full.isGroupable)        // target on at least one day is enough
        #expect(short.isGroupable == false)
        #expect(short.missesGroupingDays)
        #expect(noTarget.isGroupable == false)
        #expect(noTarget.missesGroupingDays == false)
    }

    // MARK: The pattern, decided on the figures as shown

    @Test
    func twoGroupsShowingTheSameFigureAreATieNotADecline() throws {
        // VC-005's real case: 64.93, 64.88, 64.81 bpm renders as 64.9, 64.9, 64.8. Decided on
        // the unrounded values this would be a steady decline, which the figures do not show.
        let periods =
            (0..<6).map { period(-$0, target: 64.93, grouping: 1) } +
            (0..<6).map { period(-10 - $0, target: 64.88, grouping: 2) } +
            (0..<6).map { period(-20 - $0, target: 64.81, grouping: 3) }
        let built = try #require(Stratification.build(periods: periods, target: .restingHeartRate))
        #expect(built.pattern == .tie)
        #expect(built.middleExtreme == nil)
    }

    @Test
    func aSteadyRiseIsUpAndASteadyFallIsDown() throws {
        let up = try #require(Stratification.build(periods: ascending(18), target: .restingHeartRate))
        #expect(up.pattern == .up)

        let descending = (0..<18).map { period(-$0, target: Double(90 - $0), grouping: Double($0)) }
        let down = try #require(Stratification.build(periods: descending, target: .restingHeartRate))
        #expect(down.pattern == .down)
    }

    @Test
    func aMiddleGroupOutsideBothOthersIsNotAStraightLine() throws {
        let periods =
            (0..<6).map { period(-$0, target: 70.0, grouping: 1) } +
            (0..<6).map { period(-10 - $0, target: 80.0, grouping: 2) } +
            (0..<6).map { period(-20 - $0, target: 72.0, grouping: 3) }
        let built = try #require(Stratification.build(periods: periods, target: .restingHeartRate))
        #expect(built.pattern == .neither)
        #expect(built.middleExtreme == "highest")
    }

    // MARK: Named bands

    @Test
    func namedBandsFormTwoGroupsUsingTheSameVocabulary() throws {
        // "less than 6 hours against at least 7 hours" -- canonical units, so minutes.
        let under6 = GroupBand(upper: 360)
        let over7 = GroupBand(lower: 420)
        let short = (0..<8).map { period(-$0, target: 68.0, grouping: 300) }
        let long = (0..<8).map { period(-20 - $0, target: 62.0, grouping: 450) }
        let built = try #require(
            Stratification.build(periods: short + long, target: .restingHeartRate, bands: [under6, over7])
        )
        #expect(built.buckets.count == 2)
        #expect(built.buckets[0].count == 8)
        #expect(built.buckets[1].count == 8)
        #expect(abs(built.delta - (62.0 - 68.0)) < 1e-9)
        #expect(built.pattern == .down)
        #expect(built.outsideBandsCount == 0)
    }

    @Test
    func periodsInTheGapBetweenTwoBandsAreLeftOutNotAssignedToEither() throws {
        // The failure this prevents, and the reason bands are not thresholds: "under 6 hours
        // against at least 7 hours" leaves an hour between the bands. Six and a half hours is
        // evidence about neither group. Treating the cut-offs as dividing lines would add a
        // third group the question never asked about and report it as though it had.
        let under6 = GroupBand(upper: 360)
        let over7 = GroupBand(lower: 420)
        let short = (0..<8).map { period(-$0, target: 68.0, grouping: 300) }
        let middle = (0..<9).map { period(-20 - $0, target: 65.0, grouping: 390) }   // 6h30m
        let long = (0..<8).map { period(-40 - $0, target: 62.0, grouping: 450) }

        let built = try #require(
            Stratification.build(
                periods: short + middle + long, target: .restingHeartRate, bands: [under6, over7]
            )
        )
        #expect(built.buckets.count == 2, "the gap must not become a third group")
        #expect(built.buckets.map(\.count) == [8, 8])
        #expect(built.outsideBandsCount == 9)
        // The middle nights are not in the groups, so they are not in the grouped count either.
        #expect(built.groupedCount == 16)
        // And they are not an exclusion: they have both measurements.
        #expect(built.excludedCount == 0)
        #expect(built.periodsInRange == 25)
    }

    // VC-005 SET-03-Q1's shape, and the round-3 scorecard's largest single loss.
    //
    // This test used to assert the opposite — that the whole split returns nil — which is the
    // defect: four nights under six hours cannot be compared against anything, but the TWENTY
    // nights over seven hours have a perfectly good figure, and it was thrown away with them.
    // The answer key still compares the short group; whether a four-night group should be
    // compared is Frank and Minh's call. Either way the figure that exists is reported.
    @Test
    func aBandWithTooFewPeriodsKeepsTheGroupThatHasAFigure() throws {
        let short = (0..<4).map { period(-$0, target: 68.0, grouping: 300) }
        let long = (0..<20).map { period(-20 - $0, target: 62.0, grouping: 450) }
        let built = try #require(
            Stratification.build(
                periods: short + long, target: .restingHeartRate,
                bands: [GroupBand(upper: 360), GroupBand(lower: 420)]
            )
        )

        // One figure, and it is the long group's — the question's SECOND named group, which is
        // what bucketBandIndices has to say so the key does not renumber around the gap.
        #expect(built.buckets.count == 1)
        #expect(built.buckets[0].count == 20)
        #expect(built.buckets[0].mean == 62.0)
        #expect(built.bucketBandIndices == [1])
        #expect(built.namedGroupCount == 2)

        // And the short group is reported, with its real count, rather than disappearing.
        #expect(built.shortGroups == [Stratification.ShortGroup(bandIndex: 0, count: 4)])
        #expect(built.deltaIsWithheld)
    }

    // The other half of the same rule: a named group nothing fell in at all. This is VC-003 and
    // VC-005 SET-01-Q2 — no night began after 5 a.m., so that group is empty, and the nights
    // before 2 a.m. must still get their figure.
    @Test
    func anEmptyNamedGroupStillLeavesTheOtherGroupItsFigure() throws {
        let early = (0..<30).map { period(-$0, target: 437.57, grouping: -60) }
        let built = try #require(
            Stratification.build(
                periods: early, target: .sleepDuration,
                bands: [GroupBand(upper: 120), GroupBand(lower: 300)]
            )
        )

        #expect(built.buckets.count == 1)
        #expect(built.buckets[0].count == 30)
        #expect(built.bucketBandIndices == [0], "the surviving group is the question's first")
        #expect(built.shortGroups == [Stratification.ShortGroup(bandIndex: 1, count: 0)])
        #expect(built.deltaIsWithheld)
    }

    // Nil only when NO named group can carry a figure: there is then nothing to report.
    @Test
    func noNamedGroupWithAFigureIsStillNoGroups() {
        let few = (0..<3).map { period(-$0, target: 68.0, grouping: 300) }
        #expect(
            Stratification.build(
                periods: few, target: .restingHeartRate,
                bands: [GroupBand(upper: 360), GroupBand(lower: 420)]
            ) == nil
        )
    }

    @Test
    func aBandIsInclusiveBelowAndExclusiveAboveSoBandsCannotBothClaimAValue() {
        let lower = GroupBand(lower: 0, upper: 30)
        let upper = GroupBand(lower: 30)
        #expect(lower.contains(0))
        #expect(lower.contains(29.9))
        #expect(lower.contains(30) == false)
        #expect(upper.contains(30))
        #expect(upper.contains(29.9) == false)
        // Unbounded ends.
        #expect(GroupBand(upper: 10).contains(-100))
        #expect(GroupBand(lower: 10).contains(1_000_000))
    }

    @Test
    func aZeroAgainstSomeBandPairKeepsThemApart() throws {
        // "at least 30 minutes of recorded exercise against days with no recorded exercise":
        // the two bands are exactly zero, and thirty or more. Days of 1 to 29 minutes are in
        // neither.
        let zeroBand = GroupBand(lower: 0, upper: 1)
        let thirtyPlus = GroupBand(lower: 30)
        let zeros = (0..<7).map { period(-$0, target: 430.0, grouping: 0) }
        let small = (0..<6).map { period(-20 - $0, target: 425.0, grouping: 12) }
        let big = (0..<7).map { period(-40 - $0, target: 445.0, grouping: 45) }

        let built = try #require(
            Stratification.build(
                periods: zeros + small + big, target: .sleepDuration, bands: [zeroBand, thirtyPlus]
            )
        )
        #expect(built.buckets.map(\.count) == [7, 7])
        #expect(built.outsideBandsCount == 6)
        #expect(built.buckets[0].groupingMax == 0)
        #expect(built.buckets[1].groupingMin == 45)
    }

    @Test
    func tercilesReportNoOutsideCountBecauseEveryPeriodBelongsSomewhere() throws {
        let built = try #require(Stratification.build(periods: ascending(21), target: .restingHeartRate))
        #expect(built.outsideBandsCount == nil)
    }

    // MARK: Display rounding must agree with rendering

    @Test
    func displayRoundingAgreesWithRender() {
        // The pattern is decided on displayRounded; the person reads render. If the two
        // disagree for any metric, a grouped answer can state a pattern its own figures
        // contradict -- the exact failure CTX-36 exists to prevent.
        let samples = [0.0, 0.04, 0.5, 1.449, 9.96, 10.04, 16.249, 64.93, 64.88, 359.6, 6_727.5]
        for metric in HealthMetric.allCases {
            for value in samples {
                let rounded = ValueFormatter.displayRounded(value, metric: metric)
                #expect(
                    ValueFormatter.render(rounded, metric: metric) == ValueFormatter.render(value, metric: metric),
                    "\(metric.rawValue) at \(value): rounded renders differently"
                )
            }
        }
    }
}
