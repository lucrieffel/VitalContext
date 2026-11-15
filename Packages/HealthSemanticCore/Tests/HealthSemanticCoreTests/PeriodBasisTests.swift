// What "last week", "this month" and "last year" resolve to, and what the setting changes.
//
// The reference day is 2026-09-20, which is a SUNDAY. That matters for every figure below, and
// it is also why the old trailing approximation looked right for so long: the seven days ending
// on a Sunday ARE Monday to Sunday, so "last week" and "the past 7 days" coincided on this one
// reference day and differed on every other.
//
// The dates here are arithmetic, not opinion: August 2026 has 31 days, 2026 to 20 September is
// 263 days, 2025 is 365. Each is written out so a wrong window shows up as a wrong number
// rather than as a passing test.

import Foundation
import Testing
import HealthDataKit
import SemanticLayerKit
@testable import SemanticKit

private let reference = ReferenceClock.datasetEnd
private let calendar = ReferenceClock.calendar

private func window(_ question: String, _ basis: PeriodBasis = .evaluation) throws -> QueryPlan {
    try BaselineSemanticResolver(calendar: calendar, periodBasis: basis)
        .resolve(question: question, now: reference)
}

private func iso(_ date: Date) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
}

/// A plan's window as "from → through, n days", with the END made INCLUSIVE, which is how every
/// expectation in this file and every answer key states a window.
private func span(_ plan: QueryPlan) -> String {
    let lastDay = calendar.date(byAdding: .day, value: -1, to: plan.primary.end)!
    let days = calendar.dateComponents([.day], from: plan.primary.start, to: plan.primary.end).day!
    return "\(iso(plan.primary.start)) → \(iso(lastDay)), \(days) days"
}

@Suite("PeriodBasis")
struct PeriodBasisTests {

    // MARK: The reference day

    @Test
    func theReferenceDayIsASunday() {
        // Every figure below depends on it, so it is asserted rather than assumed.
        #expect(calendar.component(.weekday, from: reference) == 1)
    }

    // MARK: Weeks

    @Test
    func lastWeekIsTheCalendarWeekBefore() throws {
        // Was the seven days to 20 September, which is THIS week, not last. The contract has
        // always said the calendar week before the current one (reference_clock, R01).
        #expect(try span(window("what was my average sleep last week?"))
            == "2026-09-07 → 2026-09-13, 7 days")
    }

    @Test
    func thisWeekIsMondayToTheReferenceDay() throws {
        #expect(try span(window("what was my average sleep this week?"))
            == "2026-09-14 → 2026-09-20, 7 days")
    }

    @Test
    func aSundayFirstWeekMovesBothOfThem() throws {
        let basis = PeriodBasis(week: .calendarSundayFirst)
        // The reference day IS a Sunday, so under Sunday-first weeks "this week" is one day old.
        #expect(try span(window("what was my average sleep this week?", basis))
            == "2026-09-20 → 2026-09-20, 1 days")
        #expect(try span(window("what was my average sleep last week?", basis))
            == "2026-09-13 → 2026-09-19, 7 days")
    }

    @Test
    func theRollingOptionReproducesWhatTheResolverUsedToDo() throws {
        let basis = PeriodBasis(week: .rolling7)
        #expect(try span(window("what was my average sleep last week?", basis))
            == "2026-09-14 → 2026-09-20, 7 days")
        #expect(try span(window("what was my average sleep this week?", basis))
            == "2026-09-14 → 2026-09-20, 7 days")
    }

    // MARK: Months

    @Test
    func lastMonthIsTheCalendarMonthBefore() throws {
        // Was 22 August to 20 September: two thirds of each of two months, reported as a month.
        #expect(try span(window("what were my average steps last month?"))
            == "2026-08-01 → 2026-08-31, 31 days")
    }

    @Test
    func thisMonthRunsToTheReferenceDayAndSaysItIsNotFinished() throws {
        let plan = try window("what were my average steps this month?")
        #expect(span(plan) == "2026-09-01 → 2026-09-20, 20 days")
        #expect(plan.periodIsPartial == true)
    }

    @Test
    func aWholePeriodIsNeverMarkedPartial() throws {
        #expect(try window("what were my average steps last month?").periodIsPartial == nil)
        // This week ENDS on the reference day, because it is a Sunday, so it is whole too.
        #expect(try window("what was my average sleep this week?").periodIsPartial == nil)
    }

    @Test
    func theRollingMonthOptionsAreSpansEndingToday() throws {
        #expect(try span(window("steps last month?", PeriodBasis(month: .rolling4Weeks)))
            == "2026-08-24 → 2026-09-20, 28 days")
        #expect(try span(window("steps last month?", PeriodBasis(month: .rolling30)))
            == "2026-08-22 → 2026-09-20, 30 days")
    }

    // MARK: Years

    @Test
    func lastYearIsTheWholeCalendarYearAndNoLongerAbstains() throws {
        // It used to be left out of the table on purpose: it means the calendar year, which the
        // resolver could not express, and as a substring it swallowed any question mentioning
        // it. It can be expressed now, so it is read — and still guarded, below.
        #expect(try span(window("how many steps did I take last year?"))
            == "2025-01-01 → 2025-12-31, 365 days")
    }

    @Test
    func thisYearIsJanuaryToTheReferenceDay() throws {
        let plan = try window("how many steps did I take this year?")
        #expect(span(plan) == "2026-01-01 → 2026-09-20, 263 days")
        #expect(plan.periodIsPartial == true)
    }

    @Test
    func aQuestionAboutPartOfAYearIsNotAQuestionAboutTheYear() {
        // "The first quarter of last year" names a quarter. Answering it with all of last year
        // is the failure that kept "last year" out of the table in the first place.
        #expect(throws: SemanticResolverError.unresolvablePeriod) {
            try window("what were my steps in the first quarter of last year?")
        }
    }

    @Test
    func theRollingYearOptionsAreSpansEndingToday() throws {
        #expect(try span(window("steps last year?", PeriodBasis(year: .rolling52Weeks)))
            == "2025-09-22 → 2026-09-20, 364 days")
        #expect(try span(window("steps last year?", PeriodBasis(year: .rolling365)))
            == "2025-09-21 → 2026-09-20, 365 days")
    }

    // MARK: A named month with a year (the "October of 2026" case)

    @Test
    func anExplicitYearAfterAMonthIsTheYearMeant() throws {
        // "In September of 2025" used to resolve to September 2026: the bare-month path looked
        // only backwards for the most recent September, and 1 September 2026 is on or before the
        // reference day. The right name, the wrong twelve months.
        #expect(try span(window("how many steps did I take in september of 2025?"))
            == "2025-09-01 → 2025-09-30, 30 days")
        #expect(try span(window("how many steps did I take in october of 2026?"))
            == "2026-10-01 → 2026-10-31, 31 days")
        // Without "of" too.
        #expect(try span(window("how many steps did I take in october 2025?"))
            == "2025-10-01 → 2025-10-31, 31 days")
    }

    @Test
    func aBareMonthWithNoYearStillMeansTheMostRecentOne() throws {
        // SET-05-Q1 is scored on this: "in August" is 1 to 31 August 2026.
        #expect(try span(window("on how many days in august did the watch record no steps?"))
            == "2026-08-01 → 2026-08-31, 31 days")
    }

    // MARK: What the setting must NOT touch

    @Test
    func aCountedSpanIsStillASpan() throws {
        // Every one of these is pinned by an answer key. If the setting reached them, the keys
        // would stop matching: SET-06-Q2 scores "six months" as 182 days, not six months.
        for (question, expected) in [
            ("what is my six-month resting-heart-rate baseline?", "2026-03-23 → 2026-09-20, 182 days"),
            ("what was my average sleep efficiency over the last 28 days?", "2026-08-24 → 2026-09-20, 28 days"),
            ("how much active energy did I record in the last 7 days?", "2026-09-14 → 2026-09-20, 7 days"),
            ("what were my steps over the last 182 days?", "2026-03-23 → 2026-09-20, 182 days"),
            ("what were my steps in the last three months?", "2026-06-23 → 2026-09-20, 90 days")
        ] {
            #expect(try span(window(question)) == expected, "\(question)")
        }
    }

    @Test
    func aPastPhraseIsASpanBecauseThatIsWhatTheWordMeans() throws {
        // "Over the past week" is the last seven days; "last week" is the week that ended. The
        // contract draws the same line between R04 and R01, and this is the one judgement in
        // this feature most worth someone disagreeing with.
        #expect(try span(window("what was my average sleep over the past week?"))
            == "2026-09-14 → 2026-09-20, 7 days")
        #expect(try span(window("what were my steps over the past month?"))
            == "2026-08-22 → 2026-09-20, 30 days")
        #expect(try span(window("what were my steps over the past year?"))
            == "2025-09-21 → 2026-09-20, 365 days")
    }

    @Test
    func anApproximatedMonthIsNotACalendarMonth() throws {
        // Someone who says "or so" is not asking for the 1st to the 31st.
        #expect(try span(window("what were my steps in the last month or so?"))
            == "2026-08-22 → 2026-09-20, 30 days")
    }

    @Test
    func absoluteDatesAndMonthPartsAreUntouched() throws {
        #expect(try span(window("how did average HRV during july 28-august 17 compare with the prior 21 days?"))
            == "2026-07-28 → 2026-08-17, 21 days")
        #expect(try span(window("what were my steps in late july and early august?"))
            == "2026-07-16 → 2026-08-14, 30 days")
    }

    // MARK: The setting itself

    @Test
    func theDefaultIsTheCalendarAndEvaluationUsesIt() {
        #expect(PeriodBasis.evaluation.week == .calendarMondayFirst)
        #expect(PeriodBasis.evaluation.month == .calendar)
        #expect(PeriodBasis.evaluation.year == .calendar)
        #expect(PeriodBasis().isEvaluationDefault)
        #expect(PeriodBasis(week: .rolling7).isEvaluationDefault == false)
        #expect(BaselineSemanticResolver().periodBasis == .evaluation)
    }

    @Test
    func everyOptionHasAStableName() {
        // These strings are a flag value, a stored run field and a line in a spec Luc will read,
        // so renaming one silently is a break.
        #expect(PeriodBasis.Week.allCases.map(\.rawValue)
            == ["calendar-mon", "calendar-sun", "rolling-7"])
        #expect(PeriodBasis.Month.allCases.map(\.rawValue)
            == ["calendar", "rolling-4-weeks", "rolling-30"])
        #expect(PeriodBasis.Year.allCases.map(\.rawValue)
            == ["calendar", "rolling-52-weeks", "rolling-365"])
        #expect(PeriodBasis.evaluation.summary
            == "weeks calendar-mon · months calendar · years calendar")
    }

    @Test
    func onlyTheWeekBoundaryMovesWithTheSetting() {
        // The reference zone must survive: every window is resolved in America/Los_Angeles, and
        // a setting that rebuilt the calendar instead of copying it would quietly drop that.
        let adjusted = PeriodBasis(week: .calendarSundayFirst).calendar(basedOn: calendar)
        #expect(adjusted.timeZone == calendar.timeZone)
        #expect(adjusted.firstWeekday == 1)
        #expect(PeriodBasis(week: .rolling7).calendar(basedOn: calendar).firstWeekday
            == calendar.firstWeekday, "rolling weeks leave the calendar alone")
    }

    @Test
    func aPartialPeriodSaysSoInThePack() throws {
        // The figure is right for the days it covers; what would be wrong is letting twenty days
        // read as a month. (contract R02)
        let plan = try window("what were my average steps this month?")
        let days = (0..<20).map { offset -> MetricBucket in
            let start = calendar.date(byAdding: .day, value: offset, to: plan.primary.start)!
            return MetricBucket(
                start: start, end: calendar.date(byAdding: .day, value: 1, to: start)!,
                value: 9_000, sampleCount: 1, sourceNames: ["Watch"]
            )
        }
        let result = HealthResult(
            metric: .stepCount, unit: HealthMetric.stepCount.canonicalUnit, interval: plan.primary.interval,
            summary: nil, buckets: days,
            coverage: Coverage(expectedBuckets: 20, observedBuckets: 20, missingDates: []),
            sourceNames: ["Watch"], appliedNormalizationRules: []
        )
        let pack = FactPackBuilder(
            config: LayerConfig(representation: .full, referenceDate: reference),
            calendar: calendar
        ).build(plan: plan, primary: result, comparison: nil)
        let limitations = try #require(pack.section(.limitations))
        #expect(limitations.content.contains(
            "This month is still in progress, so its figures cover only the days so far."))
    }

    // MARK: What a caller that passes nothing gets

    // The app calls `makeSemanticResolver()` with no arguments (`PipelineRunner.swift:100`), so
    // these defaults are what the phone arms run on — the period basis AND the guardrail. That
    // makes them load-bearing in a way a default usually is not, and it is worth asserting
    // rather than assuming:
    //
    // Item 8b said "the app does not have this yet, so an app run and a console run now answer
    // the same question about different days". That was WRONG, and it was mine. The app has
    // calendar periods because the default is the calendar; what it lacks is only a Settings UI
    // to choose a different one, which evaluation never does.
    //
    // The opposite case is item 42, where a default of `.semantic` on the engine's arm silently
    // mislabelled every C1 run for four rounds. A default that is right saves a caller who
    // forgot; a default that is wrong hides from them. Both argue for pinning the ones that
    // decide what an experimental arm does.
    @Test
    func aResolverBuiltWithNoArgumentsIsTheEvaluationConfiguration() throws {
        // The factory returns `any SemanticResolver`, so the configuration is not observable
        // from its return type — which is the right shape for swapping the resolver out, and
        // the reason this needs a downcast to check at all.
        let resolver = try #require(makeSemanticResolver() as? BaselineSemanticResolver)
        #expect(resolver.periodBasis.isEvaluationDefault,
                "the app would answer 'last week' as a trailing 7 days")
        #expect(resolver.periodBasis.week == .calendarMondayFirst)
        #expect(resolver.periodBasis.month == .calendar)
        #expect(resolver.periodBasis.year == .calendar)
        #expect(resolver.guardrail.isEvaluationDefault,
                "the app would report figures for a medical judgment")
        #expect(resolver.guardrail == .refuseOnly)
    }
}
