// The periods the contract names, and declining the ones it does not.
//
// Two scorecard rows turn on this. "Late July and early August" and "across my full record"
// both became the DEFAULT last seven days, so the layer answered a question about three weeks
// in summer with a week in September and reported it with full confidence
// (scorecard: "Periods were changed: 'late July and early August' and 'full record' became the
// last 7 days").
//
// The phrase vocabulary here is the contract's own `period_tokens.registry_phrases`, not
// invented: "past six months" and "last half year" are 182 days because the registry says so.
//
// The contract is also explicit about the fallback: "A phrase outside the registry table
// produces a clarify plan. The planner never guesses a window." A silent default is worse than
// an abstention, because an abstention is visible and a wrong window is not.

import Foundation
import HealthDataKit

extension BaselineSemanticResolver {

    /// Counted spans, as the contract's registry phrases. Longest first, so "last two weeks"
    /// is 14 days and not the 7 that "two weeks" alone might suggest.
    ///
    /// Every phrase here is a SPAN: it either states a number ("six months" is 182 days because
    /// the registry says so, and SET-06-Q2 is scored on that) or says "past", which in ordinary
    /// English means a stretch back from now rather than a unit of the calendar. A phrase naming
    /// a calendar unit with no number — "last week", "this month", "last year" — is not here:
    /// those are read by `calendarUnitWindow`, and which calendar they mean is a run setting.
    /// (PeriodBasis, contract R01/R03/R04)
    ///
    /// "Last month or so" stays here deliberately. "Or so" is an approximation, and someone who
    /// says it is not asking for the 1st to the 31st.
    static let relativePeriods: [(phrase: String, days: Int)] = [
        ("last 12 months", 365), ("past 12 months", 365), ("last twelve months", 365),
        ("past year", 365), ("365 days", 365),
        ("past six months", 182), ("last six months", 182), ("last half year", 182),
        ("past half year", 182), ("six months", 182), ("six month", 182), ("6 months", 182),
        ("182 days", 182),
        ("last three months", 90), ("past three months", 90), ("last quarter", 90),
        ("three months", 90), ("3 months", 90), ("90 days", 90),
        ("last 30 days", 30), ("last month or so", 30), ("past 30 days", 30),
        ("past month", 30), ("30 days", 30),
        ("last two weeks", 14), ("past two weeks", 14), ("last 14 days", 14),
        ("14 days", 14), ("recently", 14), ("lately", 14),
        ("last 7 days", 7), ("past 7 days", 7), ("past week", 7), ("7 days", 7)
    ]

    /// Phrases that ask for everything on record. (contract CTX-40, `fullRecord`)
    static let fullRecordCues = [
        "full record", "whole record", "entire record", "all my data", "all of my data",
        "my whole history", "entire history", "all time", "ever recorded"
    ]

    // MARK: Month parts (CTX-43)

    /// "Early July", "late August", "late July and early August".
    ///
    /// Early is the 1st to the 14th, late the 16th to the last day, and a late-and-early pair
    /// spans the 16th of the first month to the 14th of the second. The 15th belongs to
    /// neither half, which is the contract's choice and not a rounding slip.
    ///
    /// The year is the latest for which the range ENDS on or before the reference day, so a
    /// month part that has not finished yet is last year's: asked on 20 September 2026, "late
    /// September" is 16 to 30 September 2025 rather than a range running past the data.
    static func monthPartWindow(in text: String, now: Date, calendar: Calendar) -> Window? {
        let words = text
            .split(separator: " ")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:?!()[]'\"")) }
            .filter { !$0.isEmpty }

        /// The (half, monthNumber) pairs the question names, in order.
        var parts: [(isLate: Bool, month: Int, index: Int)] = []
        for (index, word) in words.enumerated() {
            guard word == "early" || word == "late" else { continue }
            guard index + 1 < words.count, let month = monthNumber(words[index + 1]) else { continue }
            parts.append((isLate: word == "late", month: month, index: index))
        }
        guard let first = parts.first else { return nil }

        // "late July and early August": one range across the two halves.
        if parts.count >= 2, first.isLate, !parts[1].isLate {
            let second = parts[1]
            guard let end = mostRecent(month: second.month, day: 14, onOrBefore: now, calendar: calendar),
                  let start = start(month: first.month, day: 16, before: end, explicitYear: nil, calendar: calendar)
            else { return nil }
            let label = "late \(monthDisplay[first.month - 1]) and early \(monthDisplay[second.month - 1])"
            return window(from: start, throughInclusive: end, label: label, calendar: calendar)
        }

        // A single half.
        if first.isLate {
            guard let lastDay = lastDayOfMonth(first.month, onOrBefore: now, calendar: calendar),
                  let start = start(month: first.month, day: 16, before: lastDay, explicitYear: nil, calendar: calendar)
            else { return nil }
            return window(
                from: start, throughInclusive: lastDay,
                label: "late \(monthDisplay[first.month - 1])", calendar: calendar
            )
        }

        guard let end = mostRecent(month: first.month, day: 14, onOrBefore: now, calendar: calendar),
              let start = start(month: first.month, day: 1, before: end, explicitYear: nil, calendar: calendar)
        else { return nil }
        return window(
            from: start, throughInclusive: end,
            label: "early \(monthDisplay[first.month - 1])", calendar: calendar
        )
    }

    /// The last day of the most recent occurrence of `month` that has finished by `reference`.
    static func lastDayOfMonth(_ month: Int, onOrBefore reference: Date, calendar: Calendar) -> Date? {
        let referenceYear = calendar.component(.year, from: reference)
        for year in [referenceYear, referenceYear - 1] {
            guard let first = date(year: year, month: month, day: 1, calendar: calendar),
                  let span = calendar.range(of: .day, in: .month, for: first),
                  let last = date(year: year, month: month, day: span.count, calendar: calendar)
            else { continue }
            if last <= reference { return last }
        }
        return nil
    }

    /// A window from an inclusive last day, matching `calendarWindow`'s own helper.
    static func window(
        from start: Date,
        throughInclusive lastDay: Date,
        label: String,
        calendar: Calendar
    ) -> Window? {
        guard start <= lastDay,
              let end = calendar.date(byAdding: .day, value: 1, to: lastDay) else { return nil }
        let days = (calendar.dateComponents([.day], from: start, to: end).day ?? 0)
        return Window(start: start, end: end, days: days, label: label, explicit: true)
    }

    // MARK: The whole record

    /// The record start to the reference day, when the question asks for everything.
    ///
    /// Returns nil when the question does not ask for it. Throws when it does and the record's
    /// extent is unknown: a "full record" question answered over some arbitrary window is the
    /// failure this is here to prevent, and the extent is the data source's to report.
    static func fullRecordWindow(
        in text: String,
        now: Date,
        recordStart: Date?,
        calendar: Calendar
    ) throws -> Window? {
        guard fullRecordCues.contains(where: { text.contains($0) }) else { return nil }
        guard let recordStart else { throw SemanticResolverError.recordExtentUnknown }

        let firstDay = calendar.startOfDay(for: recordStart)
        let today = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 1, to: today), firstDay <= today else {
            throw SemanticResolverError.recordExtentUnknown
        }
        let days = calendar.dateComponents([.day], from: firstDay, to: end).day ?? 0
        return Window(start: firstDay, end: end, days: days, label: "the whole record", explicit: true)
    }
}
