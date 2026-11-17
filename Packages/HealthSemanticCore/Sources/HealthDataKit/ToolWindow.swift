// The window a no-layer arm's data tool reads, including one that ends before today.
//
// WHY THIS EXISTS. `queryHealthData` took one window argument, `days`, "counting back from today
// and including today". So a calendar window that ENDS earlier than today could not be asked
// for at all. That is round-3 scorecard row 82 and round-4 row 113: the keys read "late July and
// early August" as 16 July to 14 August, C2 read it as 28 July to 17 August, and it cost three
// answers across the two rounds.
//
// baseline-tool-9 then added the rule — "'Late <month> and early <next month>' runs from the
// 16th to the 14th" — which made the position worse rather than better, because the only way to
// comply was the one the instructions already offer and which breaks the other arm: fetch the
// whole record and slice it mentally ("when the tool returns more days than the period asked
// about, leave the extra days out"). That is what put C1 over the on-device model's 8,192-token
// limit on three questions (round-3 row 81, tracker item 40).
//
// So the window is now expressible. `start` and `end` are optional and the default is exactly
// what it was, so every call written against the old argument list behaves identically.
//
// IT LIVES IN HealthDataKit, not in either tool, because the app's tool is inside
// `#if canImport(FoundationModels)` and cannot be compiled on Linux — where the tests run. Both
// tools call this, so the arithmetic that decides what a model is shown is covered by tests on
// every platform, and only the argument plumbing differs between them.

import Foundation

/// A resolved tool window: an inclusive span of days, and the half-open range to query with.
public struct ToolWindow: Equatable, Sendable {
    /// First day, at the start of the day.
    public let start: Date
    /// EXCLUSIVE end, as `HealthQuery` wants it: the day after the last day.
    public let end: Date
    /// How many days the window covers, inclusive of both ends.
    public let days: Int

    public init(start: Date, end: Date, days: Int) {
        self.start = start
        self.end = end
        self.days = days
    }

    /// "2026-07-16 to 2026-08-14", the window's own first and last day.
    ///
    /// Rendered into every tool result, because a model that cannot see which days it was given
    /// has to infer them from the rows — and when it inferred wrongly, as in row 113, the
    /// arithmetic that followed was faithful to the wrong window and read as a reasoning
    /// failure.
    public func label(calendar: Calendar) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: end) ?? end
        return "\(ToolWindowResolver.dateString(start, calendar: calendar)) to "
            + "\(ToolWindowResolver.dateString(last, calendar: calendar))"
    }
}

public enum ToolWindowResolver {

    /// The dataset holds a little over a year. A longer request is clamped rather than refused,
    /// as the previous 90-day cap was — except that cap silently truncated the 182-day and
    /// full-record questions and the model then summed a partial window.
    public static let maximumDays = 400

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case unparsableDate(String)
        case endBeforeStart(start: String, end: String)

        public var description: String {
            switch self {
            case .unparsableDate(let text):
                return "\"\(text)\" is not a date. Use yyyy-mm-dd, for example 2026-08-14."
            case .endBeforeStart(let start, let end):
                return "start \(start) is after end \(end)."
            }
        }
    }

    /// The window for one tool call.
    ///
    /// - `start` and `end` both absent: the last `days` days, ending today and including it.
    ///   This is the original behaviour and the default.
    /// - both present: that span, inclusive of both days. `days` is ignored.
    /// - `end` only: `days` days ending on `end`, inclusive — the form "late July and early
    ///   August" needs, as 30 days ending 2026-08-14.
    /// - `start` only: `days` days beginning on `start`, inclusive.
    public static func resolve(
        days requestedDays: Int,
        start requestedStart: String? = nil,
        end requestedEnd: String? = nil,
        now: Date,
        calendar: Calendar
    ) throws -> ToolWindow {
        let days = max(1, min(maximumDays, requestedDays))
        let today = calendar.startOfDay(for: now)

        func parse(_ text: String) throws -> Date {
            guard let date = date(from: text, calendar: calendar) else {
                throw Failure.unparsableDate(text)
            }
            return date
        }

        let startDay = try requestedStart.map(parse)
        let lastDay = try requestedEnd.map(parse)

        switch (startDay, lastDay) {
        case (nil, nil):
            return window(lastDay: today, days: days, calendar: calendar)
        case (let first?, let last?):
            guard first <= last else {
                throw Failure.endBeforeStart(
                    start: dateString(first, calendar: calendar),
                    end: dateString(last, calendar: calendar)
                )
            }
            let span = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
            // Clamped from the END, so a span longer than the record keeps the days the
            // question asked about rather than silently moving its last day.
            return window(lastDay: last, days: min(maximumDays, max(1, span)), calendar: calendar)
        case (nil, let last?):
            return window(lastDay: last, days: days, calendar: calendar)
        case (let first?, nil):
            let last = calendar.date(byAdding: .day, value: days - 1, to: first) ?? first
            return window(lastDay: last, days: days, calendar: calendar)
        }
    }

    /// `days` days ending on `lastDay` inclusive, as a half-open range.
    ///
    /// The end is the day AFTER the last day, and the start includes the last day in the count:
    /// this was once `[today - days, now)`, which excluded the reference day and left `now`
    /// mid-day, so a 7-day request returned 8 days of rows (team decision, 2026-09-29).
    private static func window(lastDay: Date, days: Int, calendar: Calendar) -> ToolWindow {
        let last = calendar.startOfDay(for: lastDay)
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: last) ?? last
        let end = calendar.date(byAdding: .day, value: 1, to: last) ?? last
        return ToolWindow(start: start, end: end, days: days)
    }

    /// `yyyy-mm-dd` in the window's own calendar, with no time zone of the device's in it.
    public static func dateString(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// A `yyyy-mm-dd` date, or nil. Tolerant of surrounding space and a trailing time, because a
    /// model asked for a date sometimes sends "2026-08-14T00:00:00" or quotes it.
    public static func date(from text: String, calendar: Calendar) -> Date? {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'"))
        let dayPart = trimmed.split(separator: "T").first.map(String.init) ?? trimmed
        let fields = dayPart.split(separator: "-", omittingEmptySubsequences: false)
        guard fields.count == 3,
              let year = Int(fields[0]), let month = Int(fields[1]), let day = Int(fields[2]),
              fields[0].count == 4, (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        guard let date = calendar.date(from: parts) else { return nil }
        // Reject 31 April and friends: Calendar rolls them forward rather than failing.
        let round = calendar.dateComponents([.year, .month, .day], from: date)
        guard round.year == year, round.month == month, round.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }
}

/// How many daily rows a tool result renders, and what it says about the rest.
///
/// Every daily value used to come back on every call whatever the aggregation, so `mean` over
/// the full record returned 400 dated rows the model had not asked for: roughly 2,400 tokens on
/// top of ~2,774 of instructions, against an on-device window of 8,192. That is round-3
/// scorecard row 81, where the phone model without the layer passed its own limit on three
/// questions — 9,201 and 11,128 tokens — and scored 0 on all three. (tracker item 40)
///
/// TRUNCATED, NOT SUPPRESSED, and that distinction is the design. Item 40 originally proposed
/// returning daily rows only for `dailySeries`. That would have been wrong: this arm exists as
/// the study's control precisely BECAUSE the model does its own arithmetic over raw daily
/// values, and a question that groups days by a second measurement needs them. Suppressing them
/// would measure a restriction of our tool rather than a limit of the model. So a `dailySeries`
/// call still returns everything, and every other aggregation keeps the most recent
/// `maximumRows` and SAYS how many it dropped and how to get them — the model is never left
/// reasoning over a silently partial series.
public enum ToolRowBudget {

    /// Enough for a month-long question to arrive whole. A 400-day `mean` call drops about 340
    /// rows, roughly 2,000 tokens.
    public static let maximumRows = 60

    /// How many rows to render, and how many to drop.
    ///
    /// `fullSeries` means the model asked for `dailySeries`: it wants every row, and gets them.
    public static func plan(rows count: Int, fullSeries: Bool) -> (kept: Int, omitted: Int) {
        guard !fullSeries, count > maximumRows else { return (count, 0) }
        return (maximumRows, count - maximumRows)
    }

    /// What the result says in place of the rows it dropped.
    ///
    /// Names the days it dropped, so a model that needs them can ask for exactly those, and
    /// names the aggregation that returns all of them.
    public static func omissionNote(omitted: Int, from first: String, to last: String) -> String {
        "(\(omitted) earlier days omitted, \(first) to \(last); "
            + "ask with aggregation: dailySeries for every day)"
    }
}

/// How a figure reaches a model that is doing its own arithmetic over it.
///
/// WHY THIS IS NOT JUST `String(format:)`. The pipeline CARRIES sleep in hours and the contract
/// REPORTS it in minutes. Printing two decimals of the carried unit hands the model 36-second
/// buckets: VC-003's 359.9-minute night arrives as "6.00" and the model, reading its own number
/// correctly, does not count it as under six hours; VC-005's 419.7-minute night arrives as
/// "7.00" and is counted as at least seven. Two of C2's round-3 misses were this rendering, with
/// nothing wrong in the data and nothing wrong in the model's reasoning — which is the worst
/// shape of bug, because it reads as a reasoning failure. (round-3 scorecard row 73)
///
/// The console was fixed in round 3 and the on-device tool was not, so until now the same night
/// reached C2 as "359.9 min" and C1 as "6.00 hr". Scorecard row 73 asked for minutes in BOTH
/// tools — "Bryce and Luc: pass sleep in minutes, not hours, in the data tools and the semantic
/// layer" — so this is one implementation in the shared target rather than two that can drift,
/// for the same reason `ToolWindowResolver` is. (tracker item 34)
public enum ModelFacingValue {

    /// The value in the unit the CONTRACT reports, not the one the pipeline carries.
    ///
    /// Two decimals where the carried and reported units are the same, one where they differ:
    /// a tenth of a minute is already finer than any question asks about, and the extra digit
    /// only invites the model to repeat spurious precision back.
    public static func text(_ value: Double, metric: HealthMetric) -> String {
        let scaled = value * metric.canonicalScale
        return metric.canonicalScale == 1
            ? String(format: "%.2f", scaled)
            : String(format: "%.1f", scaled)
    }

    /// The unit label that goes with `text`, so the number and its name cannot disagree.
    public static func unit(_ metric: HealthMetric) -> String {
        metric == .sleepDuration ? "min" : metric.canonicalUnit
    }
}
