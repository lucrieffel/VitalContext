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
        let text = question.lowercased()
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

    private static func matchWindow(in text: String, now: Date, calendar: Calendar) -> Window {
        let today = calendar.startOfDay(for: now)

        func daysBack(_ n: Int, label: String) -> Window {
            let start = calendar.date(byAdding: .day, value: -n, to: today) ?? today
            return Window(start: start, end: today, days: n, label: label, explicit: true)
        }

        if text.contains("yesterday") {
            return daysBack(1, label: "yesterday")
        }
        if text.contains("last night") {
            return daysBack(1, label: "last night")
        }

        // "past 14 days", "last 21 days", etc.
        if let n = firstInteger(before: "day", in: text) {
            return daysBack(n, label: "past \(n) days")
        }

        if text.contains("90 days") || text.contains("three months") || text.contains("3 months") {
            return daysBack(90, label: "past 90 days")
        }
        if text.contains("30 days") || text.contains("last month") || text.contains("past month") {
            return daysBack(30, label: "past 30 days")
        }
        if text.contains("7 days") || text.contains("last week") || text.contains("past week") || text.contains("this week") {
            return daysBack(7, label: "past 7 days")
        }
        if text.contains("today") {
            return Window(start: today, end: now, days: 1, label: "today", explicit: true)
        }

        return daysBack(7, label: "past 7 days (default)")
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

    private static func detectOperation(in text: String, wantsComparison: Bool) -> PlanOperation {
        if wantsComparison { return .comparison }
        if text.contains("highest") || text.contains("lowest") || text.contains("peak")
            || text.contains("maximum") || text.contains("minimum") {
            return .extremum
        }
        if text.contains("each day") || text.contains("by day") || text.contains("daily")
            || text.contains("day by day") || text.contains("series") {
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
