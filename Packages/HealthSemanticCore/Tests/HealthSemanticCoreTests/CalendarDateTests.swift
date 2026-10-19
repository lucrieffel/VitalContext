// Absolute dates in a question.
//
// Before this, the resolver read relative phrases only, and the relative matchers ran on the
// whole question. "How did average HRV during July 28-August 17 compare with the prior 21
// days?" contains "21 days", so the window became a trailing 21 days ending on the reference
// day — 31 August to 20 September, three weeks that are not the three weeks asked about, and
// the answer was reported with full confidence. (scorecard: "calendar dates aren't
// understood"; open items B26/B27)
//
// Dates are checked against ReferenceClock.datasetEnd, the benchmark's reference day
// (2026-09-20, America/Los_Angeles), so these read the same as the benchmark keys.

import Foundation
import Testing
import HealthDataKit
import SemanticKit

private let reference = ReferenceClock.datasetEnd
private let calendar = ReferenceClock.calendar

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var components = DateComponents()
    components.year = year
    components.month = month
    components.day = day
    return calendar.date(from: components)!
}

private func dayCount(_ from: Date, _ to: Date) -> Int {
    calendar.dateComponents([.day], from: from, to: to).day ?? -1
}

@Suite("CalendarDates")
struct CalendarDateTests {
    private let resolver = BaselineSemanticResolver()

    @Test
    func aRangeAcrossTwoMonthsBeatsATrailingDayCountInTheSameSentence() throws {
        // SET-03-Q1, verbatim. The "21 days" at the end is the decoy that used to win.
        let plan = try resolver.resolve(
            question: "How did average HRV during July 28-August 17 compare with the prior 21 days?",
            now: reference
        )
        #expect(plan.primary.metric == .heartRateVariabilitySDNN)
        #expect(plan.primary.start == day(2026, 7, 28))
        // End is exclusive, so the window runs through 17 August.
        #expect(plan.primary.end == day(2026, 8, 18))
        #expect(dayCount(plan.primary.start, plan.primary.end) == 21)
    }

    @Test
    func theComparisonIsTheTwentyOneDaysImmediatelyBefore() throws {
        // The key reads "prior 21 days: 42.7 ms (21/21 days)", so the comparison must abut
        // the primary and match its length rather than being another trailing window.
        let plan = try resolver.resolve(
            question: "How did average HRV during July 28-August 17 compare with the prior 21 days?",
            now: reference
        )
        #expect(plan.operation == .comparison)
        let comparison = try #require(plan.comparison)
        #expect(comparison.end == plan.primary.start)
        #expect(comparison.start == day(2026, 7, 7))
        #expect(dayCount(comparison.start, comparison.end) == 21)
    }

    @Test
    func twoDaysJoinedByAndBecomeATwoDayWindow() throws {
        // SET-10-Q1. The key is that neither day was recorded, which the layer can only say
        // if it looks at those two days.
        let plan = try resolver.resolve(
            question: "What was my resting heart rate on August 29 and 30?",
            now: reference
        )
        #expect(plan.primary.metric == .restingHeartRate)
        #expect(plan.primary.start == day(2026, 8, 29))
        #expect(plan.primary.end == day(2026, 8, 31))
        #expect(dayCount(plan.primary.start, plan.primary.end) == 2)
    }

    @Test
    func aHyphenatedRangeInsideOneMonthWithAYearIsRead() throws {
        // SET-09-Q2. normalised() has already replaced the hyphen with a space by the time
        // the window is matched, so the grammar has to read "june 15 20 2026".
        let plan = try resolver.resolve(
            question: "Which days are missing heart-rate data between June 15-20 2026?",
            now: reference
        )
        #expect(plan.primary.start == day(2026, 6, 15))
        #expect(plan.primary.end == day(2026, 6, 21))
        #expect(dayCount(plan.primary.start, plan.primary.end) == 6)
    }

    @Test
    func oneNamedDayIsASingleDay() throws {
        let plan = try resolver.resolve(question: "what was my resting heart rate on August 19", now: reference)
        #expect(plan.primary.start == day(2026, 8, 19))
        #expect(dayCount(plan.primary.start, plan.primary.end) == 1)
    }

    @Test
    func anOrdinalSuffixIsAccepted() throws {
        let plan = try resolver.resolve(question: "steps on August 29th", now: reference)
        #expect(plan.primary.start == day(2026, 8, 29))
        #expect(dayCount(plan.primary.start, plan.primary.end) == 1)
    }

    @Test
    func abareMonthAfterAPrepositionIsTheWholeMonth() throws {
        // Not clipped to the reference day: "how many days in August" asks about all 31.
        let plan = try resolver.resolve(question: "how many days in August had no steps", now: reference)
        #expect(plan.primary.start == day(2026, 8, 1))
        #expect(dayCount(plan.primary.start, plan.primary.end) == 31)
    }

    @Test
    func anUnnamedYearResolvesBackwardsNotForwards() throws {
        // December has not happened yet in 2026 as of the reference day, so it is 2025's.
        // Resolving forward would put the window past the end of the data, where an empty
        // result reads as an empty database rather than a misparse.
        let plan = try resolver.resolve(question: "average heart rate on December 5", now: reference)
        #expect(plan.primary.start == day(2025, 12, 5))
    }

    @Test
    func aRangeCrossingNewYearKeepsItsStartInTheEarlierYear() throws {
        let plan = try resolver.resolve(question: "steps from December 20 to January 5", now: reference)
        #expect(plan.primary.start == day(2025, 12, 20))
        #expect(plan.primary.end == day(2026, 1, 6))
        #expect(dayCount(plan.primary.start, plan.primary.end) == 17)
    }

    @Test
    func relativePhrasesStillWorkWhenNoDateIsNamed() throws {
        // The date matcher runs first, so it must stay out of the way of everything that
        // worked before.
        let plan = try resolver.resolve(question: "average heart rate over the past 14 days", now: reference)
        #expect(dayCount(plan.primary.start, plan.primary.end) == 14)
        #expect(plan.primary.end == calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: reference)))
    }

    @Test
    func aBareMonthWordWithNoPrepositionIsNotAWindow() throws {
        // "may" and "march" are ordinary words. Treating every month name as a period would
        // silently rewrite the window on sentences that name no date at all.
        let plan = try resolver.resolve(question: "steps over the last 7 days, if I may ask", now: reference)
        #expect(dayCount(plan.primary.start, plan.primary.end) == 7)
    }

    @Test
    func aNamedDateDisplacesTheDefaultWindow() throws {
        // The default is a trailing 7 days ending on the reference day. A named date must
        // replace it outright rather than shifting it.
        //
        // NOT asserted: that confidence differs. `trailing()` marks every window explicit,
        // including the defaulted one, so a question naming no period scores the same
        // confidence as one naming August 19. That predates this change and is left alone.
        let named = try resolver.resolve(question: "steps on August 19", now: reference)
        let defaulted = try resolver.resolve(question: "what are my steps", now: reference)
        #expect(named.primary.start == day(2026, 8, 19))
        #expect(defaulted.primary.start == day(2026, 9, 14))
        #expect(dayCount(defaulted.primary.start, defaulted.primary.end) == 7)
    }
}
