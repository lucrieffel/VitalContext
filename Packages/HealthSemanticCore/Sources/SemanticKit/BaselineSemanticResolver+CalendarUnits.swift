// "Last week", "this month", "last year" — the phrases that name a calendar unit and no number.
//
// These used to be approximated as trailing windows: "last week" was the seven days up to the
// reference day, "last month" the last thirty. That is a different question from the one asked.
// Asked on Sunday 20 September 2026, "how did I sleep last week" meant 14-20 September, which
// IS that week only because the reference day happens to be a Sunday; asked on a Wednesday it
// answered about a week that had not finished. "Last month" was the last thirty days, which on
// 20 September is 22 August to 20 September — two thirds of one month and two thirds of
// another, reported as though it were a month.
//
// The contract always said otherwise ("'last week' and 'last month' are the calendar week and
// month before the current one", reference_clock, R01/R03), and this is the half of CTX-30 that
// was never implemented. It is now, and which calendar is a setting — see PeriodBasis.
//
// THE PHRASE CLASSES, which is the part worth disagreeing with:
//
//     "last <unit>"   the previous whole unit            PeriodBasis decides
//     "this <unit>"   the current unit so far, partial   PeriodBasis decides
//     "past <unit>"   a span back from the reference day  always rolling
//     "<n> <unit>"    a counted span                      always rolling
//
// "Past" means a span in ordinary English — "over the past week" is the last seven days, not
// Monday to Sunday — and the contract draws the same line between R04's "the last N days" and
// R01's "last week". A counted phrase stays counted because the answer keys pin it: "six
// months" is 182 days, not six calendar months, and SET-06-Q2 scores on that.

import Foundation
import HealthDataKit

extension BaselineSemanticResolver {

    /// Which unit a phrase names, and whether it means the previous one or the current one.
    enum CalendarUnitPhrase {
        case previousWeek, currentWeek
        case previousMonth, currentMonth
        case previousYear, currentYear
    }

    /// The phrases this reads, longest first so "last month or so" is never seen as "last
    /// month". An approximating phrase ("or so") is a span, not a calendar unit, and stays in
    /// the counted table.
    static let calendarUnitPhrases: [(phrase: String, unit: CalendarUnitPhrase)] = [
        ("the week before last", .previousWeek),
        ("last calendar week", .previousWeek),
        ("this calendar week", .currentWeek),
        ("last calendar month", .previousMonth),
        ("this calendar month", .currentMonth),
        ("last calendar year", .previousYear),
        ("this calendar year", .currentYear),
        ("last week", .previousWeek),
        ("this week", .currentWeek),
        ("last month", .previousMonth),
        ("this month", .currentMonth),
        ("last year", .previousYear),
        ("this year", .currentYear)
    ]

    /// Phrases that hedge the unit rather than name it, and so stay counted spans.
    ///
    /// "In the last month or so" is a request for roughly a month, and the counted table's
    /// thirty days is the honest reading of it.
    static let approximatePeriods = ["week or so", "month or so", "year or so"]

    /// Words that make a year phrase a narrower question than the year.
    ///
    /// "The first quarter of last year" names a quarter, not a year, and resolving it to all of
    /// last year answers something else. "Last year" was deliberately unrecognised before this
    /// for exactly that reason — as a substring it swallowed any question that merely mentioned
    /// it. Recognising it now means guarding it instead.
    static let narrowerThanAYear = ["quarter", "half of", "first half", "second half"]

    /// The window a calendar-unit phrase names, or nil when the question names none.
    ///
    /// Runs after absolute dates and month parts, which are more specific, and before the
    /// counted table, which would otherwise match "last month" as thirty days.
    static func calendarUnitWindow(
        in text: String,
        now: Date,
        basis: PeriodBasis,
        calendar: Calendar
    ) -> Window? {
        // An approximating phrase is a span, not a unit. This runs before the counted table, so
        // without the guard "the last month or so" matched "last month" here and came back as
        // the 1st to the 31st — which is the one thing someone saying "or so" does not mean.
        guard !approximatePeriods.contains(where: { text.contains($0) }) else { return nil }

        guard let match = calendarUnitPhrases.first(where: { text.contains($0.phrase) }) else {
            return nil
        }

        switch match.unit {
        case .previousYear, .currentYear:
            // A question naming a part of a year is not a question about the year.
            guard !narrowerThanAYear.contains(where: { text.contains($0) }) else { return nil }
        default:
            break
        }

        let weekCalendar = basis.calendar(basedOn: calendar)
        let today = calendar.startOfDay(for: now)

        switch match.unit {
        case .previousWeek:
            switch basis.week {
            case .calendarMondayFirst, .calendarSundayFirst:
                return previousUnit(.weekOfYear, from: today, label: "last week", calendar: weekCalendar)
            case .rolling7:
                return trailing(7, from: today, label: "past 7 days", calendar: calendar)
            }

        case .currentWeek:
            switch basis.week {
            case .calendarMondayFirst, .calendarSundayFirst:
                return currentUnit(.weekOfYear, from: today, label: "this week", calendar: weekCalendar)
            case .rolling7:
                return trailing(7, from: today, label: "past 7 days", calendar: calendar)
            }

        case .previousMonth:
            switch basis.month {
            case .calendar:
                return previousUnit(.month, from: today, label: "last month", calendar: calendar)
            case .rolling4Weeks:
                return trailing(28, from: today, label: "past 28 days", calendar: calendar)
            case .rolling30:
                return trailing(30, from: today, label: "past 30 days", calendar: calendar)
            }

        case .currentMonth:
            switch basis.month {
            case .calendar:
                return currentUnit(.month, from: today, label: "this month", calendar: calendar)
            case .rolling4Weeks:
                return trailing(28, from: today, label: "past 28 days", calendar: calendar)
            case .rolling30:
                return trailing(30, from: today, label: "past 30 days", calendar: calendar)
            }

        case .previousYear:
            switch basis.year {
            case .calendar:
                return previousUnit(.year, from: today, label: "last year", calendar: calendar)
            case .rolling52Weeks:
                return trailing(364, from: today, label: "past 364 days", calendar: calendar)
            case .rolling365:
                return trailing(365, from: today, label: "past 365 days", calendar: calendar)
            }

        case .currentYear:
            switch basis.year {
            case .calendar:
                return currentUnit(.year, from: today, label: "this year", calendar: calendar)
            case .rolling52Weeks:
                return trailing(364, from: today, label: "past 364 days", calendar: calendar)
            case .rolling365:
                return trailing(365, from: today, label: "past 365 days", calendar: calendar)
            }
        }
    }

    // MARK: Building the windows

    /// The whole unit before the one the reference day is in.
    ///
    /// Whole, so it never runs past the reference day and is never partial: the week before this
    /// one has finished by definition.
    static func previousUnit(
        _ component: Calendar.Component,
        from today: Date,
        label: String,
        calendar: Calendar
    ) -> Window? {
        guard let current = calendar.dateInterval(of: component, for: today),
              let dayBefore = calendar.date(byAdding: .day, value: -1, to: current.start),
              let previous = calendar.dateInterval(of: component, for: dayBefore) else { return nil }
        let days = calendar.dateComponents([.day], from: previous.start, to: previous.end).day ?? 0
        return Window(
            start: previous.start, end: previous.end, days: days,
            label: label, explicit: true, isPartial: false
        )
    }

    /// The unit the reference day is in, up to and including it.
    ///
    /// Partial by construction: "this month" on 20 September is twenty days, not thirty, and the
    /// pack has to say so or the figure reads as a month's worth. (contract R02, partialPeriod)
    static func currentUnit(
        _ component: Calendar.Component,
        from today: Date,
        label: String,
        calendar: Calendar
    ) -> Window? {
        guard let current = calendar.dateInterval(of: component, for: today),
              let end = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
        let days = calendar.dateComponents([.day], from: current.start, to: end).day ?? 0
        guard days > 0 else { return nil }
        // Partial unless the reference day is the unit's last day.
        let wholeDays = calendar.dateComponents([.day], from: current.start, to: current.end).day ?? 0
        return Window(
            start: current.start, end: end, days: days,
            label: label, explicit: true, isPartial: days < wholeDays
        )
    }

    /// `n` days ending on and including the reference day. (contract R04)
    static func trailing(_ n: Int, from today: Date, label: String, calendar: Calendar) -> Window? {
        guard let start = calendar.date(byAdding: .day, value: -(n - 1), to: today),
              let end = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
        return Window(start: start, end: end, days: n, label: label, explicit: true, isPartial: false)
    }
}
