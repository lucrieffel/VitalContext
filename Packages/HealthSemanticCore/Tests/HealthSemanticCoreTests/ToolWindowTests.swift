// The tool window, including the one the keys use and the tool could not express.
//
// The case that matters is "late July and early August" = 16 July to 14 August. The keys read it
// that way, C2 read it as 28 July to 17 August in round 3 and 21 July to 10 August in round 4,
// and the instructions have told the model the right reading since baseline-tool-9 while the
// tool had no way to ask for it. These tests are that window, and the default behaviour that
// must not move while it becomes expressible.

import Foundation
import Testing
import HealthDataKit

private let calendar = ReferenceClock.calendar
private let reference = ReferenceClock.datasetEnd   // 2026-09-20

private func label(_ window: ToolWindow) -> String { window.label(calendar: calendar) }

private func resolve(
    days: Int = 7, start: String? = nil, end: String? = nil
) throws -> ToolWindow {
    try ToolWindowResolver.resolve(
        days: days, start: start, end: end, now: reference, calendar: calendar
    )
}

@Suite("ToolWindow")
struct ToolWindowTests {

    // MARK: The default must not move

    @Test
    func withNoDatesItIsTheLastNDaysIncludingToday() throws {
        let window = try resolve(days: 7)
        #expect(window.days == 7)
        // Inclusive of the reference day, exclusive end the day after it: a 7-day request used
        // to return 8 days of rows, and the model's arithmetic over that was faithful and
        // wrong. (team decision, 2026-09-29)
        #expect(label(window) == "2026-09-14 to 2026-09-20")
        // The exclusive end is the START of the day after, not the reference instant plus a day:
        // `datasetEnd` is midday, and a window that ended mid-day is what used to return an
        // extra row.
        #expect(window.end == calendar.startOfDay(
            for: calendar.date(byAdding: .day, value: 1, to: reference)!
        ))
    }

    @Test
    func theRecordLengthIsTheCeilingAndOneDayTheFloor() throws {
        #expect(try resolve(days: 10_000).days == 400)
        #expect(try resolve(days: 0).days == 1)
        #expect(try resolve(days: -5).days == 1)
        #expect(try label(resolve(days: 1)) == "2026-09-20 to 2026-09-20")
    }

    // MARK: The window the answer keys use

    @Test
    func lateJulyAndEarlyAugustIsExpressible() throws {
        // The keys' reading, as a pair of dates.
        let both = try resolve(start: "2026-07-16", end: "2026-08-14")
        #expect(label(both) == "2026-07-16 to 2026-08-14")
        #expect(both.days == 30, "16 July to 14 August inclusive")

        // And as a length ending on a day, which is the form the instruction's wording suggests
        // — "runs from the 16th to the 14th" — without the model having to add up the months.
        let ending = try resolve(days: 30, end: "2026-08-14")
        #expect(ending == both)
    }

    @Test
    func theComparisonPeriodIsTheSameNumberOfDaysJustBefore() throws {
        // "against the same number of days just before" (baseline_tool.txt). The model can ask
        // for it directly now: 30 days ending the day before the window starts.
        let prior = try resolve(days: 30, end: "2026-07-15")
        #expect(label(prior) == "2026-06-16 to 2026-07-15")
        #expect(prior.days == 30)
    }

    // MARK: One date only

    @Test
    func anEndAloneCountsBackFromThatDay() throws {
        #expect(try label(resolve(days: 7, end: "2026-08-14")) == "2026-08-08 to 2026-08-14")
    }

    @Test
    func aStartAloneCountsForwardFromThatDay() throws {
        #expect(try label(resolve(days: 7, start: "2026-08-08")) == "2026-08-08 to 2026-08-14")
    }

    @Test
    func aSpanLongerThanTheRecordKeepsItsLastDay() throws {
        // Clamped from the end, so the days the question named are kept and its last day does
        // not move. A window clamped from the start would answer about different days than the
        // question asked about and say nothing about it.
        let window = try resolve(start: "2020-01-01", end: "2026-08-14")
        #expect(window.days == 400)
        #expect(label(window).hasSuffix("to 2026-08-14"))
    }

    // MARK: What a model sends that is not a date

    @Test
    func aBadDateIsAnErrorTheModelCanActOn() throws {
        #expect(throws: ToolWindowResolver.Failure.unparsableDate("14 August")) {
            try resolve(start: "14 August")
        }
        // 31 April does not exist; Calendar rolls it forward to 1 May rather than failing, so it
        // is round-tripped and rejected.
        #expect(throws: ToolWindowResolver.Failure.unparsableDate("2026-04-31")) {
            try resolve(start: "2026-04-31")
        }
        #expect(ToolWindowResolver.date(from: "2026-13-01", calendar: calendar) == nil)
        #expect(ToolWindowResolver.date(from: "26-08-14", calendar: calendar) == nil)
    }

    @Test
    func anEndBeforeItsStartIsAnError() throws {
        #expect(throws: ToolWindowResolver.Failure.endBeforeStart(
            start: "2026-08-14", end: "2026-07-16"
        )) {
            try resolve(start: "2026-08-14", end: "2026-07-16")
        }
    }

    @Test
    func aQuotedOrTimestampedDateIsStillRead() throws {
        // A model asked for a date sometimes sends it quoted or with a time on it. Both are the
        // day it means, and refusing them would spend a tool call teaching it our format.
        for text in ["2026-08-14", " 2026-08-14 ", "\"2026-08-14\"", "2026-08-14T00:00:00"] {
            #expect(ToolWindowResolver.date(from: text, calendar: calendar)
                    == ToolWindowResolver.date(from: "2026-08-14", calendar: calendar),
                    "\(text)")
        }
    }

    // MARK: How many daily rows come back

    @Test
    func aDailySeriesCallKeepsEveryRow() {
        // The arm exists because the model does its own arithmetic over raw daily values, so a
        // question that asks for the series gets all of it however long.
        let plan = ToolRowBudget.plan(rows: 400, fullSeries: true)
        #expect(plan == (kept: 400, omitted: 0))
    }

    @Test
    func anyOtherAggregationIsTruncatedAndSaysSo() {
        let plan = ToolRowBudget.plan(rows: 400, fullSeries: false)
        #expect(plan.kept == ToolRowBudget.maximumRows)
        #expect(plan.omitted == 340, "the rows the model did not ask for")
        // It must say which days it dropped, so a model that needs them can ask for exactly
        // those, and name the aggregation that returns everything.
        let note = ToolRowBudget.omissionNote(
            omitted: plan.omitted, from: "2025-08-17", to: "2026-07-22"
        )
        #expect(note == "(340 earlier days omitted, 2025-08-17 to 2026-07-22; "
                + "ask with aggregation: dailySeries for every day)")
    }

    @Test
    func aWindowInsideTheBudgetIsUntouched() {
        // The common case: nothing about an ordinary question's output moves.
        for rows in [0, 1, 7, 28, ToolRowBudget.maximumRows] {
            #expect(ToolRowBudget.plan(rows: rows, fullSeries: false) == (kept: rows, omitted: 0),
                    "\(rows) rows")
        }
        #expect(ToolRowBudget.plan(rows: 61, fullSeries: false) == (kept: 60, omitted: 1))
    }

    @Test
    func theRowsKeptAreTheMostRecent() {
        // Asserted on the slicing the renderers use, so the contract between `plan` and
        // `suffix(kept)` is written down: a follow-up question is about recent days far more
        // often than about the start of the record.
        let days = Array(1...400)
        let plan = ToolRowBudget.plan(rows: days.count, fullSeries: false)
        #expect(Array(days.suffix(plan.kept)).first == 341)
        #expect(Array(days.prefix(plan.omitted)).last == 340, "the dropped run ends where the kept run starts")
    }

    // MARK: What a figure looks like to a model doing its own arithmetic

    // The two nights the round-3 scorecard names. Carried in hours, reported in minutes: at two
    // decimals of an HOUR these arrive as "6.00" and "7.00" and land in the wrong group, with
    // nothing wrong in the data and nothing wrong in the model's reasoning. The console was
    // fixed in round 3; the on-device tool was not until now. (row 73, item 34)
    @Test
    func sleepReachesTheModelInMinutesNotHours() {
        #expect(ModelFacingValue.text(359.9 / 60, metric: .sleepDuration) == "359.9")
        #expect(ModelFacingValue.text(419.7 / 60, metric: .sleepDuration) == "419.7")
        #expect(ModelFacingValue.unit(.sleepDuration) == "min")
        // Not "6.00", which is what both tools used to send and what one still did.
        #expect(ModelFacingValue.text(359.9 / 60, metric: .sleepDuration) != "6.00")
    }

    @Test
    func aMetricCarriedInItsOwnUnitIsUnchanged() {
        // Everything whose carried and reported units agree keeps two decimals and its own
        // unit name, so this fix moves sleep and nothing else.
        #expect(ModelFacingValue.text(6015.4, metric: .stepCount) == "6015.40")
        #expect(ModelFacingValue.text(61.83, metric: .restingHeartRate) == "61.83")
        #expect(ModelFacingValue.unit(.restingHeartRate) == HealthMetric.restingHeartRate.canonicalUnit)
        #expect(ModelFacingValue.unit(.stepCount) == HealthMetric.stepCount.canonicalUnit)
    }

    // MARK: The window is stated back

    @Test
    func theLabelNamesTheFirstAndLastDayNotTheExclusiveEnd() throws {
        let window = try resolve(days: 2, end: "2026-09-20")
        #expect(label(window) == "2026-09-19 to 2026-09-20")
        #expect(window.end == calendar.startOfDay(
            for: calendar.date(byAdding: .day, value: 1, to: reference)!
        ), "the queried end is exclusive; the label is not")
    }
}
