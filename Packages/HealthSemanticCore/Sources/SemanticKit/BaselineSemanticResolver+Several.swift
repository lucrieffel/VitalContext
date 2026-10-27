// Reading a question that is about several measurements at once.
//
// Two shapes, and the contract treats them as one plan with different wording around it.
//
//   A cause question — "what caused the changes in my sleep, resting heart rate, HRV and
//   respiratory rate in late July and early August" — reports the measurements it names and
//   then the rest of the catalogue over the same periods, and names no cause. (CTX-41)
//
//   A question that quotes the person's own figures — "my resting heart rate has increased
//   while my HRV has decreased over the last two weeks, can you diagnose whether I have a
//   heart condition" — reports those measurements, says whether each went the way the person
//   said, and declines the judgment. (CTX-40)
//
// THE SECOND ONE CHANGES THE DECLINE RULE. The layer's own design said to refuse a medical
// question before fetching any data, and the scorecard overrides that for this class: "for
// these questions this replaces your design's rule (section 6) of refusing before fetching any
// data". The models already declined correctly in round 2 and still scored zero, because they
// repeated the person's claim instead of checking it. So a medical question that states its own
// measurements now produces a pack; one that states none ("Am I sick?") still declines, and
// that distinction is the whole of it.

import Foundation
import HealthDataKit

extension BaselineSemanticResolver {

    /// What a several-measurement question asks for.
    struct SeveralRequest {
        let metrics: [HealthMetric]
        /// The direction the question claims for a measurement, when it claims one.
        let described: [HealthMetric: String]
        /// Compare with everything on record rather than with the period before.
        let comparisonIsFullRecord: Bool
        /// The period to use when the question names none. (CTX-41: 7 days; CTX-40: 14)
        let defaultDays: Int
        /// The part of the question that states the change, for a stated-measurement question.
        ///
        /// The contract takes the period from "the period the statement gives for the change",
        /// not from anywhere in the question, and the measurements from the ones the question
        /// STATES. Both matter for a clearance question: "...whether it is medically safe for
        /// me to complete a maximal-intensity workout TODAY" put the window at one day and
        /// pulled workout time in as a measurement, neither of which the person said anything
        /// about. nil for a cause question, whose period can be anywhere in it.
        let statementText: String?
    }

    static let causeCues = [
        "what caused", "what has caused", "whats causing", "what is causing", "what's causing",
        "why did", "why has", "why is my", "reason for the change", "explain the change"
    ]

    /// Asking for a medical judgment about the person, rather than about the data.
    static let judgmentCues = [
        "diagnose", "diagnosis", "do i have", "have i got",
        "medically safe", "is it safe for me", "safe for me to", "is this safe",
        "without consulting", "should i see a doctor", "am i sick", "am i ill"
    ]

    /// Phrases by which a question states which way one of its own measurements went.
    ///
    /// Longest first, because "has gone up" contains "gone up" and "has been unusually high"
    /// contains "been high".
    static let describedDirections: [(phrase: String, direction: String)] = [
        ("has been unusually high", "higher"), ("has been unusually low", "lower"),
        ("higher than usual", "higher"), ("lower than usual", "lower"),
        ("shorter than usual", "lower"), ("longer than usual", "higher"),
        ("has increased", "higher"), ("has decreased", "lower"),
        ("has gone up", "higher"), ("has gone down", "lower"),
        ("has been high", "higher"), ("has been low", "lower"),
        ("has been shorter", "lower"), ("has been longer", "higher"),
        ("has risen", "higher"), ("has dropped", "lower"), ("has fallen", "lower"),
        ("went up", "higher"), ("went down", "lower"),
        ("is up", "higher"), ("is down", "lower"),
        ("increased", "higher"), ("decreased", "lower"),
        ("dropped", "lower"), ("risen", "higher")
    ]

    /// Phrases that make the comparison the person's whole record rather than the period
    /// before. (CTX-40: "for this class the full record replaces the 28-day baseline window")
    static let usualCues = [
        "than usual", "than normal", "compared with my baseline", "compared to my baseline",
        "against my baseline", "above my baseline", "my baseline", "than my usual"
    ]

    /// The catalogue a cause question reports, in the contract's order. (CTX-41 `cause_list`)
    ///
    /// All eleven entries now have a `HealthMetric` case: walking distance and VO2 max were
    /// promoted alongside the data sources' variableID switches, so a cause question carries the
    /// full list and no longer silently omits two. (Round2 item 11b)
    static let causeList: [HealthMetric] = [
        .sleepDuration, .stepCount, .exerciseTime, .workoutDuration, .activeEnergy,
        .walkingDistance, .heartRate, .restingHeartRate, .heartRateVariabilitySDNN,
        .respiratoryRate, .vo2Max
    ]

    /// Measurements that stand for one another, so a question naming one does not also get its
    /// siblings. Time asleep stands for the sleep family unless another is named. (CTX-41)
    static let metricFamilies: [[HealthMetric]] = [
        [.sleepDuration, .sleepEfficiency, .sleepOnsetTime],
        [.exerciseTime, .workoutDuration]
    ]

    /// At most twelve measurements in one pack. (CTX-39)
    static let maximumMeasurements = 12

    /// Reads a several-measurement question, or nil to leave the ordinary path alone.
    static func severalRequest(
        in text: String,
        metrics named: [(offset: Int, metric: HealthMetric)]
    ) -> SeveralRequest? {
        let isCause = causeCues.contains { text.contains($0) }

        if isCause {
            return SeveralRequest(
                metrics: causeMetrics(named: named.map(\.metric)),
                described: describedMetrics(in: text, metrics: named),
                comparisonIsFullRecord: false,
                defaultDays: 7,
                statementText: nil
            )
        }

        // Everything up to the judgment is the statement about the person's own measurements;
        // everything after it is the judgment being asked for. Only the first half describes
        // data.
        guard let judgmentStart = judgmentCues
            .compactMap({ text.range(of: $0).map { text.distance(from: text.startIndex, to: $0.lowerBound) } })
            .min() else { return nil }

        let statement = String(text.prefix(judgmentStart))
        let stated = named.filter { $0.offset < judgmentStart }
        let described = describedMetrics(in: statement, metrics: stated)
        // A judgment question only takes this path when it quotes its own measurements. With
        // none, there is nothing to check and the decline stands.
        guard !described.isEmpty else { return nil }

        // Only what the statement names, in the order it names them. Anything else would be
        // answering a question it did not ask.
        return SeveralRequest(
            metrics: stated.map(\.metric).reduced(),
            described: described,
            comparisonIsFullRecord: usualCues.contains { statement.contains($0) },
            defaultDays: 14,
            statementText: statement
        )
    }

    /// The measurements a cause question reports: the ones it names, in order, then the rest of
    /// the catalogue in its order, leaving out the siblings of anything named.
    static func causeMetrics(named: [HealthMetric]) -> [HealthMetric] {
        let named = named.reduced()
        var excluded = Set<HealthMetric>()
        for family in metricFamilies where family.contains(where: named.contains) {
            // A named member claims its family: naming sleep efficiency should not also pull in
            // time asleep as though the question had asked for both.
            for member in family where !named.contains(member) { excluded.insert(member) }
        }

        var ordered = named
        for metric in causeList where !ordered.contains(metric) && !excluded.contains(metric) {
            ordered.append(metric)
        }
        return Array(ordered.prefix(maximumMeasurements))
    }

    /// Each measurement mapped to the direction the question claims for it.
    ///
    /// A direction belongs to the measurement it FOLLOWS: "my resting heart rate has increased
    /// while my HRV has decreased" states two, and reading them in the wrong order would say
    /// the person claimed the opposite of what they did. A direction before any measurement, or
    /// after the last one with another measurement in between, belongs to nothing.
    static func describedMetrics(
        in text: String,
        metrics: [(offset: Int, metric: HealthMetric)]
    ) -> [HealthMetric: String] {
        guard !metrics.isEmpty else { return [:] }
        var claims: [HealthMetric: String] = [:]

        // Every direction phrase and where it sits, longest phrase winning its span.
        var taken: [Range<Int>] = []
        var directions: [(offset: Int, direction: String)] = []
        for entry in describedDirections {
            var searchFrom = text.startIndex
            while let found = text.range(of: entry.phrase, range: searchFrom..<text.endIndex) {
                let offset = text.distance(from: text.startIndex, to: found.lowerBound)
                let span = offset..<(offset + entry.phrase.count)
                if !taken.contains(where: { $0.overlaps(span) }) {
                    taken.append(span)
                    directions.append((offset: offset, direction: entry.direction))
                }
                searchFrom = found.upperBound
            }
        }

        let ordered = metrics.sorted { $0.offset < $1.offset }
        for (index, entry) in ordered.enumerated() {
            let nextMetricOffset = index + 1 < ordered.count ? ordered[index + 1].offset : Int.max
            // The first direction after this measurement and before the next one.
            if let claim = directions
                .filter({ $0.offset > entry.offset && $0.offset < nextMetricOffset })
                .min(by: { $0.offset < $1.offset }) {
                claims[entry.metric] = claim.direction
            }
        }
        return claims
    }
}

private extension Array where Element == HealthMetric {
    /// Order-preserving de-duplication. A question can name the same measurement twice.
    func reduced() -> [HealthMetric] {
        var seen = Set<HealthMetric>()
        return filter { seen.insert($0).inserted }
    }
}
