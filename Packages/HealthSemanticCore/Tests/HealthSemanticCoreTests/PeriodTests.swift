// The periods the contract names, and the ones it refuses to guess at.
//
// Two scorecard rows: "late July and early August" and "across my full record" both silently
// became the DEFAULT last seven days, so the layer answered a question about three weeks in
// summer with a week in September and reported it with full confidence.
//
// The phrase vocabulary asserted here is the contract's own `period_tokens.registry_phrases` —
// "past six months" is 182 days because the registry says so.

import Foundation
import Testing
import HealthDataKit
import SemanticKit

private let reference = ReferenceClock.datasetEnd   // 2026-09-20, America/Los_Angeles
private let calendar = ReferenceClock.calendar
private let resolver = BaselineSemanticResolver()

private func day(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth))!
}

private func plan(_ question: String, recordStart: Date? = nil) throws -> QueryPlan {
    try resolver.resolve(
        question: question, now: reference, priorContext: nil, recordStart: recordStart
    )
}

private func span(_ built: QueryPlan) -> Int {
    calendar.dateComponents([.day], from: built.primary.start, to: built.primary.end).day ?? 0
}

@Suite("Periods")
struct PeriodTests {

    // MARK: Month parts (CTX-43)

    @Test
    func lateOneMonthAndEarlyTheNextIsOneRange() throws {
        // The scorecard's example, and the contract's: 16 July to 14 August.
        let built = try plan(
            "What caused the changes in my sleep, resting heart rate, HRV, and respiratory "
            + "rate in late July and early August?"
        )
        #expect(built.primary.start == day(2026, 7, 16))
        #expect(span(built) == 30, "16 July to 14 August inclusive is 30 days")
        #expect(built.primaryLabel == "late July and early August")
    }

    @Test
    func lateAMonthIsItsSixteenthToItsLastDay() throws {
        let built = try plan("what were my steps in late August")
        #expect(built.primary.start == day(2026, 8, 16))
        #expect(span(built) == 16, "16 to 31 August inclusive")
    }

    @Test
    func earlyAMonthIsItsFirstToItsFourteenth() throws {
        let built = try plan("what were my steps in early August")
        #expect(built.primary.start == day(2026, 8, 1))
        #expect(span(built) == 14)
    }

    @Test
    func theFifteenthBelongsToNeitherHalf() throws {
        // The contract's choice, not a rounding slip: early ends on the 14th and late starts
        // on the 16th.
        let early = try plan("steps in early August")
        let late = try plan("steps in late August")
        let earlyEnd = calendar.date(byAdding: .day, value: -1, to: early.primary.end)!
        #expect(earlyEnd == day(2026, 8, 14))
        #expect(late.primary.start == day(2026, 8, 16))
    }

    @Test
    func aMonthPartThatHasNotFinishedYetIsLastYears() throws {
        // Asked on 20 September 2026, "late September" cannot be this year's: it has not
        // happened. Guessing forward would put the window past the end of the data, where it
        // reads as an empty database rather than as a question about the future.
        let built = try plan("steps in late September")
        #expect(built.primary.start == day(2025, 9, 16))
        #expect(span(built) == 15, "16 to 30 September inclusive")
    }

    @Test
    func aMonthPartPairCanCrossNewYear() throws {
        let built = try plan("steps in late December and early January")
        #expect(built.primary.start == day(2025, 12, 16))
        let lastDay = calendar.date(byAdding: .day, value: -1, to: built.primary.end)!
        #expect(lastDay == day(2026, 1, 14))
    }

    @Test
    func aBareMonthIsStillTheWholeMonth() throws {
        // Month parts must not swallow the existing bare-month behaviour.
        let built = try plan("how many days in August had no steps")
        #expect(built.primary.start == day(2026, 8, 1))
        #expect(span(built) == 31)
    }

    // MARK: The contract's relative phrases

    @Test
    func theRegistryPhrasesResolveToTheirDays() throws {
        let expected: [(String, Int)] = [
            ("what were my steps over the past six months", 182),
            ("what were my steps over the last half year", 182),
            ("what were my steps over the last three months", 90),
            ("what were my steps last quarter", 90),
            ("what were my steps over the last two weeks", 14),
            ("how have my steps been lately", 14),
            ("how have my steps been recently", 14),
            ("what were my steps over the past year", 365),
            ("what were my steps over the last 12 months", 365)
        ]
        for (question, days) in expected {
            let built = try plan(question)
            #expect(span(built) == days, "\(question) gave \(span(built)) days, expected \(days)")
        }
    }

    @Test
    func sixMonthsIsRecognisedRatherThanDefaulted() throws {
        // SET-06-Q2 asks for a six-month baseline. It used to become the default seven days,
        // so the question being answered was not the one asked.
        let built = try plan("what is my six month resting heart rate baseline")
        #expect(span(built) == 182)
    }

    @Test
    func anArbitraryDayCountStillWorks() throws {
        // The generic matcher is untouched: any "N days" resolves without being in the table.
        #expect(span(try plan("steps over the last 56 days")) == 56)
        #expect(span(try plan("steps over the last 84 days")) == 84)
        #expect(span(try plan("steps over the last 182 days")) == 182)
    }

    // MARK: The whole record

    @Test
    func theFullRecordRunsFromItsFirstDayToTheReferenceDay() throws {
        let recordStart = day(2025, 8, 17)   // VC-003's first day, 400 days of record
        let built = try plan("what was my resting heart rate across my full record",
                             recordStart: recordStart)
        #expect(built.primary.start == recordStart)
        #expect(span(built) == 400)
        #expect(built.primaryLabel == "the whole record")
    }

    @Test
    func theFullRecordDeclinesWhenNothingSaysWhereItStarts() {
        // The data source knows the extent; the clock does not. Answering about some other
        // window instead is the failure this prevents.
        #expect(throws: SemanticResolverError.recordExtentUnknown) {
            try plan("what was my resting heart rate across my whole record")
        }
    }

    @Test
    func aNamedPeriodBeatsAMentionOfTheWholeRecord() throws {
        // SET-07-Q1, verbatim. The record is the thing being compared AGAINST here, not the
        // period being reported. Trying fullRecord first made this resolve to the whole record
        // as its primary window and then compare it with the 400 days BEFORE the data begins -
        // worse than the bug it replaced, and only visible by running the real question.
        let recordStart = day(2025, 8, 17)
        let built = try plan(
            "How did my average resting heart rate in the last 28 days compare with my "
            + "full-record average?",
            recordStart: recordStart
        )
        #expect(span(built) == 28, "the named period wins")
        #expect(built.primaryLabel == "past 28 days")

        // And a question that mentions ONLY the record still reaches it.
        let whole = try plan("what was my resting heart rate across my full record",
                             recordStart: recordStart)
        #expect(whole.primaryLabel == "the whole record")
        #expect(span(whole) == 400)
    }

    // MARK: No guessing

    @Test
    func aQuestionNamingNoPeriodDeclines() {
        // The contract: "A phrase outside the registry table produces a clarify plan. The
        // planner never guesses a window."
        for question in [
            "what are my steps",
            "how is my sleep",
            "what was my resting heart rate"
        ] {
            #expect(throws: SemanticResolverError.unresolvablePeriod) {
                try plan(question)
            }
        }
    }

    @Test
    func aPeriodThisResolverCannotPlaceDeclinesRatherThanApproximating() {
        // "the first quarter of last year" is a real period and not one this resolver knows.
        // Declining says so; a trailing seven days would not.
        #expect(throws: SemanticResolverError.unresolvablePeriod) {
            try plan("what were my steps in the first quarter of last year")
        }
    }

    @Test
    func theRefusalSaysWhatWouldWork() throws {
        // A decline that does not say what to try instead is a dead end for the person asking.
        let message = try #require(SemanticResolverError.unresolvablePeriod.errorDescription)
        #expect(message.contains("last 7 days"))
        #expect(message.contains("full record"))
    }
}
