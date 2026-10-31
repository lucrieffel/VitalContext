// What "last week", "this month" and "last year" are measured against.
//
// A question that names a calendar unit without a number — "how did I sleep last week" — has
// two readings, and the difference is not small. Asked on Sunday 20 September 2026:
//
//     calendar, Monday first   14-20 September   (the week that just ended)
//     calendar, Sunday first   13-19 September
//     rolling 7 days           14-20 September   (the seven days up to and including today)
//
// Those happen to coincide here because the reference day is a Sunday. Asked on a Wednesday
// they are three different weeks, and a run that does not say which it used cannot be compared
// with one that chose differently. So the choice is a setting, recorded with the run, rather
// than a constant buried in the resolver.
//
// THE DEFAULT IS THE CALENDAR, AND EVALUATION USES THE DEFAULT. Monday-first weeks, calendar
// months, calendar years. That is the contract's own reading — R01 makes weeks Monday-first,
// and the reference_clock rule says "'last week' and 'last month' are the calendar week and
// month before the current one (R01, R03)" — and it is what the answer keys were computed
// against: SET-05-Q1's "in August" expects 1 to 31 August, the whole calendar month.
//
// WHAT THIS DOES NOT TOUCH. A phrase that states a NUMBER is a counted span and stays one,
// whatever this is set to: "the last 28 days" is 28 days, and "six months" is 182 days because
// the registry says so. The answer keys pin both. A phrase beginning "past" — "the past week",
// "the past month" — is also a span, because that is what the word means. Only "last <unit>"
// and "this <unit>" are calendar units, and only those are decided here. The spec in
// docs/PeriodBasisSpec.md sets this out phrase by phrase.

import Foundation

public struct PeriodBasis: Codable, Sendable, Equatable {

    /// What a week is.
    public enum Week: String, Codable, Sendable, CaseIterable {
        /// Monday to Sunday. The default, the contract's rule R01, and what the oracle uses.
        case calendarMondayFirst = "calendar-mon"
        /// Sunday to Saturday, which is the United States convention and the iOS default in
        /// some locales — so a device run can differ from an evaluation run without the person
        /// having chosen anything.
        case calendarSundayFirst = "calendar-sun"
        /// The seven days ending on the reference day. Not a calendar week at all.
        case rolling7 = "rolling-7"
    }

    /// What a month is.
    public enum Month: String, Codable, Sendable, CaseIterable {
        /// The 1st to the last day of the month. The default.
        case calendar = "calendar"
        /// Twenty-eight days ending on the reference day.
        case rolling4Weeks = "rolling-4-weeks"
        /// Thirty days ending on the reference day. What this resolver did before the setting
        /// existed, so it is the option that reproduces earlier runs.
        case rolling30 = "rolling-30"
    }

    /// What a year is.
    public enum Year: String, Codable, Sendable, CaseIterable {
        /// 1 January to 31 December. The default.
        case calendar = "calendar"
        /// Three hundred and sixty-four days, which is fifty-two whole weeks.
        case rolling52Weeks = "rolling-52-weeks"
        case rolling365 = "rolling-365"
    }

    public var week: Week
    public var month: Month
    public var year: Year

    public init(
        week: Week = .calendarMondayFirst,
        month: Month = .calendar,
        year: Year = .calendar
    ) {
        self.week = week
        self.month = month
        self.year = year
    }

    /// The default, and the one every evaluation run uses.
    ///
    /// Named rather than written out at each call site so that "is this run comparable with the
    /// answer keys" is one equality check, and so that changing the default is one edit.
    public static let evaluation = PeriodBasis()

    /// Whether this run can be compared with the answer keys and with every other default run.
    public var isEvaluationDefault: Bool { self == .evaluation }

    /// Which day a week starts on, in `Calendar.firstWeekday` terms, or nil when weeks are not
    /// calendar weeks under this setting.
    public var firstWeekday: Int? {
        switch week {
        case .calendarMondayFirst: return 2
        case .calendarSundayFirst: return 1
        case .rolling7: return nil
        }
    }

    /// One line for a banner, a run header or a log: "weeks calendar-mon · months calendar ·
    /// years calendar".
    public var summary: String {
        "weeks \(week.rawValue) · months \(month.rawValue) · years \(year.rawValue)"
    }

    /// A calendar whose week starts where this setting says, leaving the time zone alone.
    ///
    /// Every window is resolved in the reference calendar's zone, and only the week boundary
    /// moves — so this copies the calendar it is given rather than building one, which is how
    /// the America/Los_Angeles reference zone survives the change.
    public func calendar(basedOn calendar: Calendar) -> Calendar {
        guard let firstWeekday else { return calendar }
        var adjusted = calendar
        adjusted.firstWeekday = firstWeekday
        return adjusted
    }
}
