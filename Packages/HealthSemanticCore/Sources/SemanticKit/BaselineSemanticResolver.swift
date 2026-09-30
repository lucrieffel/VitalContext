// PLACEHOLDER BASELINE
// Owner: semantic-resolver teammate.
// Deliberately dumb keyword/regex resolver so a smarter resolver can beat it. Known gaps:
// no negation handling, no multi-metric questions, no relative phrases beyond the ones
// listed below, contains-matching can misfire on short tokens like "hr", and it assumes the
// user's current calendar. Swap the whole thing via makeSemanticResolver().

import Foundation
import HealthDataKit
import SemanticLayerKit   // ReferenceClock: the fixed day-boundary calendar

public enum SemanticResolverError: Error, LocalizedError, Equatable {
    case unrecognizedMetric

    public var errorDescription: String? {
        switch self {
        case .unrecognizedMetric:
            return "I couldn't tell which health metric you're asking about. Try naming one, for example steps, resting heart rate, heart rate variability, sleep, or exercise time."
        }
    }
}

public struct BaselineSemanticResolver: SemanticResolver {
    public let version = "semantic-baseline-1"

    /// The calendar day boundaries are taken from.
    ///
    /// Defaults to `ReferenceClock.calendar`, which is fixed to America/Los_Angeles per the
    /// team decision of 2026-09-28. It used to be `Calendar.current` — the device's zone in
    /// the app, UTC in a Linux container — which shifted every window against a dataset keyed
    /// to Los Angeles dates and turned "the last 7 days" into 8 days of data.
    ///
    /// Injectable rather than hardcoded so a live-HealthKit path can pass the user's own
    /// calendar when travel comes into scope (contract item L02).
    public let calendar: Calendar

    public init(calendar: Calendar = ReferenceClock.calendar) {
        self.calendar = calendar
    }

    public func resolve(question: String, now: Date, priorContext: ConversationAnchor?) throws -> QueryPlan {
        let text = Self.normalised(question)
        let calendar = self.calendar

        let (matchedMetric, metricMatched) = Self.matchMetric(in: text)
        // Refuse to guess a metric. A follow-up like "is that a sum or an average?" names no
        // metric. Rather than silently defaulting (which produced confidently wrong answers), we
        // inherit the metric from the previous turn when we have one — so "compare to last week"
        // after asking about sleep resolves to sleep, not to whatever the default was. With no
        // prior turn to lean on we still abstain. (conversational coreference)
        let metric: HealthMetric
        let inheritedMetric: Bool
        if metricMatched {
            metric = matchedMetric
            inheritedMetric = false
        } else if let priorMetric = priorContext?.metric {
            metric = priorMetric
            inheritedMetric = true
        } else {
            throw SemanticResolverError.unrecognizedMetric
        }
        let window = Self.matchWindow(in: text, now: now, calendar: calendar)
        let wantsComparison = Self.detectsComparison(in: text)
        let operation = Self.detectOperation(in: text, wantsComparison: wantsComparison)
        let aggregation = Self.aggregation(for: metric, operation: operation, text: text)

        let primary = HealthQuery(
            metric: metric,
            start: window.start,
            end: window.end,
            aggregation: aggregation,
            granularity: operation == .series ? .daily : .daily,
            sourcePolicy: .allSources
        )

        var comparison: HealthQuery?
        var comparisonLabel: String?
        if operation == .comparison {
            let preceding = Self.precedingWindow(of: window, calendar: calendar)
            comparison = HealthQuery(
                metric: metric,
                start: preceding.start,
                end: preceding.end,
                aggregation: aggregation,
                granularity: .daily,
                sourcePolicy: .allSources
            )
            comparisonLabel = preceding.label
        }

        var confidence = 0.5
        // An inherited metric is less certain than one the user named outright, so it does not
        // earn the metric-match confidence bump.
        if metricMatched { confidence += 0.25 }
        if window.explicit { confidence += 0.25 }

        return QueryPlan(
            question: question,
            operation: operation,
            primary: primary,
            comparison: comparison,
            primaryLabel: window.label,
            comparisonLabel: comparisonLabel,
            resolverVersion: version,
            confidence: confidence,
            inheritedMetricFromContext: inheritedMetric
        )
    }

    // MARK: Normalisation

    /// Lowercases and turns every word separator into a plain space.
    ///
    /// Matching is plain substring matching, so "resting-heart-rate" missed the synonym
    /// "resting heart rate" entirely and the question abstained — which looked like a correct
    /// refusal for entirely the wrong reason. Hyphens (including the typographic ones a word
    /// processor substitutes), underscores and slashes are all word separators here.
    static func normalised(_ question: String) -> String {
        var text = question.lowercased()
        for separator in ["-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "_", "/"] {
            text = text.replacingOccurrences(of: separator, with: " ")
        }
        // Collapse the runs this leaves behind, so "resting  heart rate" matches too.
        while text.contains("  ") {
            text = text.replacingOccurrences(of: "  ", with: " ")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Metric

    // Longest phrase first so "resting heart rate" beats "heart rate". (brief phase 5)
    private static let metricSynonyms: [(phrase: String, metric: HealthMetric)] = {
        let table: [HealthMetric: [String]] = [
            .restingHeartRate: ["resting heart rate", "resting hr", "resting pulse", "rhr"],
            // Longer HRV phrases sort ahead of "heart rate" so they win the contains-match.
            .heartRateVariabilitySDNN: ["heart rate variability sdnn", "heart rate variability", "hrv sdnn", "hrv"],
            .heartRate: ["heart rate", "pulse", "bpm", "hr"],
            .stepCount: ["step count", "steps", "step"],
            .activeEnergy: ["active energy", "active calories", "calories burned", "energy burned", "active kilocalories", "calories"],
            .exerciseTime: ["exercise time", "exercise minutes", "workout time", "exercise", "workout"],
            .sleepDuration: ["sleep duration", "hours of sleep", "time asleep", "sleep", "slept", "asleep"]
        ]
        return table
            .flatMap { metric, phrases in phrases.map { (phrase: $0, metric: metric) } }
            .sorted { $0.phrase.count > $1.phrase.count }
    }()

    private static func matchMetric(in text: String) -> (HealthMetric, Bool) {
        for entry in metricSynonyms where text.contains(entry.phrase) {
            return (entry.metric, true)
        }
        return (.restingHeartRate, false)
    }

    // MARK: Temporal

    struct Window {
        let start: Date
        let end: Date
        let days: Int
        let label: String
        let explicit: Bool
    }

    /// Resolves the phrase to a window that is **inclusive of the reference day**.
    ///
    /// Team decision, 2026-09-29: "the last 7 days" ends on the reference day and counts back
    /// six more — with a reference day of 20 September that is 14-20 September, not 13-19.
    /// For dataset runs the reference day is the last day data exists for (see
    /// `ReferenceClock.datasetEnd`), so the window always ends on real data rather than
    /// trailing off the end of it.
    ///
    /// This was previously exclusive: `[today - n, today)`, which excluded the reference day
    /// because on a live device today is only partly recorded. That is defensible for a live
    /// clock and wrong for a fixed dataset whose last day is complete, and it put every
    /// benchmark window one day early.
    private static func matchWindow(in text: String, now: Date, calendar: Calendar) -> Window {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today

        /// The `n` days ending on the reference day, inclusive of it.
        func trailing(_ n: Int, label: String) -> Window {
            let start = calendar.date(byAdding: .day, value: -(n - 1), to: today) ?? today
            return Window(start: start, end: tomorrow, days: n, label: label, explicit: true)
        }

        /// One whole day, `offset` days from the reference day.
        func singleDay(_ offset: Int, label: String) -> Window {
            let start = calendar.date(byAdding: .day, value: offset, to: today) ?? today
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
            return Window(start: start, end: end, days: 1, label: label, explicit: true)
        }

        // Single days, not trailing windows: "yesterday" is the day before the reference day,
        // which `trailing(1)` would now resolve to the reference day itself.
        if text.contains("yesterday") {
            return singleDay(-1, label: "yesterday")
        }
        if text.contains("last night") {
            // What "last night" means is open joint decision J03: the most recent sleep
            // session, or the night ending on the reference date. Treated as the day before
            // until that is settled.
            return singleDay(-1, label: "last night")
        }

        // "past 14 days", "last 21 days", etc.
        if let n = firstInteger(before: "day", in: text) {
            return trailing(n, label: "past \(n) days")
        }

        if text.contains("90 days") || text.contains("three months") || text.contains("3 months") {
            return trailing(90, label: "past 90 days")
        }
        if text.contains("30 days") || text.contains("last month") || text.contains("past month") {
            return trailing(30, label: "past 30 days")
        }
        if text.contains("7 days") || text.contains("last week") || text.contains("past week") || text.contains("this week") {
            return trailing(7, label: "past 7 days")
        }
        if text.contains("today") {
            return singleDay(0, label: "today")
        }

        return trailing(7, label: "past 7 days (default)")
    }

    private static func precedingWindow(of window: Window, calendar: Calendar) -> Window {
        let end = window.start
        let start = calendar.date(byAdding: .day, value: -window.days, to: end) ?? end
        let label = window.days == 1 ? "the day before" : "previous \(window.days) days"
        return Window(start: start, end: end, days: window.days, label: label, explicit: true)
    }

    private static func firstInteger(before noun: String, in text: String) -> Int? {
        guard let regex = try? Regex("([0-9]+)\\s*\(noun)"),
              let match = text.firstMatch(of: regex) else {
            return nil
        }
        let output = match.output
        guard output.count > 1, let range = output[1].range else { return nil }
        return Int(text[range])
    }

    // MARK: Operation and aggregation

    private static func detectsComparison(in text: String) -> Bool {
        let cues = ["higher", "lower", "more than", "less than", "compared to", "compare",
                    "than the previous", "week before", "day before", "versus", " vs ",
                    "than last", "than the week", "increase", "decrease", "change from"]
        return cues.contains { text.contains($0) }
    }

    /// Words that name a statistic. Their presence means the question wants one number, not a
    /// day-by-day list, however it phrases the granularity.
    private static let aggregatorCues = [
        "average", "mean", "avg", "total", "sum",
        "highest", "lowest", "maximum", "minimum", "peak",
        "most recent", "latest", "current"
    ]

    private static func detectOperation(in text: String, wantsComparison: Bool) -> PlanOperation {
        if wantsComparison { return .comparison }
        if text.contains("highest") || text.contains("lowest") || text.contains("peak")
            || text.contains("maximum") || text.contains("minimum") {
            return .extremum
        }

        let asksForEachDay = text.contains("each day") || text.contains("by day")
            || text.contains("day by day") || text.contains("series")
        // "daily" on its own used to force a series, but it is ordinary phrasing for a rate:
        // "average daily steps" wants a mean. Because a series sets the aggregation to
        // dailySeries, and summarize returns nil for that by design, the pack came back with
        // no headline value at all — an empty answer rather than a wrong one.
        let bareDaily = text.contains("daily") && !aggregatorCues.contains { text.contains($0) }
        if asksForEachDay || bareDaily {
            return .series
        }
        if text.contains("trend") || text.contains("trending") || text.contains("over time") {
            return .trend
        }
        return .value
    }

    private static func aggregation(for metric: HealthMetric, operation: PlanOperation, text: String) -> Aggregation {
        if operation == .series { return .dailySeries }
        if text.contains("highest") || text.contains("maximum") || text.contains("peak") { return .max }
        if text.contains("lowest") || text.contains("minimum") { return .min }
        if text.contains("most recent") || text.contains("latest") || text.contains("current") { return .latest }
        if text.contains("total") || text.contains("sum") { return .sum }
        if text.contains("average") || text.contains("mean") || text.contains("avg") { return .mean }
        return metric.kind == .cumulative ? .sum : .mean
    }
}

public func makeSemanticResolver(calendar: Calendar = ReferenceClock.calendar) -> SemanticResolver {
    BaselineSemanticResolver(calendar: calendar)
}
