// PLACEHOLDER BASELINE
// Owner: context-engineering teammate.
// The three builders correspond to the experimental conditions: raw daily observations,
// basic aggregate statistics, and precomputed semantic deltas. Token counts are estimates
// (characters over four). Known gaps: the soft budget trims by dropping trailing days rather
// than summarizing, and the semantic builder covers value/comparison well but leaves trend
// and extremum to a smarter builder. Swap via makeContextBuilder(_:).

import Foundation
import HealthDataKit
import SemanticLayerKit

// Soft budget for the on-device model's 4,096-token window; leaves room for instructions,
// prompt, and output. Enforced only by the raw builder, which is the one that can overflow.
private let softTokenBudget = 1_200

private func formatted(_ value: Double?) -> String {
    guard let value else { return "no data" }
    return String(format: "%.2f", value)
}

private func statLabel(_ aggregation: Aggregation) -> String {
    switch aggregation {
    case .mean: return "average"
    case .sum: return "total"
    case .min: return "minimum"
    case .max: return "maximum"
    case .latest: return "latest"
    case .dailySeries: return "daily values"
    }
}

struct RawContextBuilder: ContextBuilder {
    let strategy: ContextStrategy = .raw

    func build(plan: QueryPlan, primary: HealthResult, comparison: HealthResult?) -> BuiltContext {
        var lines = header(plan: plan, primary: primary)
        lines.append("Daily observations for \(plan.primaryLabel):")
        lines.append(contentsOf: dayLines(primary.buckets))

        if let comparison, let comparisonLabel = plan.comparisonLabel {
            lines.append("Daily observations for \(comparisonLabel):")
            lines.append(contentsOf: dayLines(comparison.buckets))
        }

        var text = lines.joined(separator: "\n")
        // Raw context can overflow the window; trim trailing days and say so rather than crash.
        if TokenEstimator.estimate(text) > softTokenBudget {
            text = trim(text, toApproximately: softTokenBudget)
        }
        return BuiltContext(text: text, estimatedTokens: TokenEstimator.estimate(text), strategy: strategy)
    }

    private func dayLines(_ buckets: [MetricBucket]) -> [String] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return buckets.map { "- \(formatter.string(from: $0.start)): \(formatted($0.value))" }
    }

    private func trim(_ text: String, toApproximately tokens: Int) -> String {
        let maxChars = tokens * 4
        guard text.count > maxChars else { return text }
        return String(text.prefix(maxChars)) + "\n… (truncated to fit the context window)"
    }
}

struct AggregatedContextBuilder: ContextBuilder {
    let strategy: ContextStrategy = .aggregated

    func build(plan: QueryPlan, primary: HealthResult, comparison: HealthResult?) -> BuiltContext {
        var lines = header(plan: plan, primary: primary)
        lines.append(statsLine(label: plan.primaryLabel, result: primary))
        if let comparison, let comparisonLabel = plan.comparisonLabel {
            lines.append(statsLine(label: comparisonLabel, result: comparison))
        }
        let text = lines.joined(separator: "\n")
        return BuiltContext(text: text, estimatedTokens: TokenEstimator.estimate(text), strategy: strategy)
    }

    private func statsLine(label: String, result: HealthResult) -> String {
        let values = result.buckets.compactMap { $0.value }
        let mean = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        let stats = "summary=\(formatted(result.summary)), mean=\(formatted(mean)), "
            + "min=\(formatted(values.min())), max=\(formatted(values.max())), n=\(values.count)"
        return "\(label): \(stats), coverage \(result.coverage.observedBuckets)/\(result.coverage.expectedBuckets)"
    }
}

struct SemanticContextBuilder: ContextBuilder {
    let strategy: ContextStrategy = .semantic

    func build(plan: QueryPlan, primary: HealthResult, comparison: HealthResult?) -> BuiltContext {
        // Label the statistic by the actual aggregation so a summed metric like steps reads
        // as a total, not an average. (orchestration fix)
        let stat = statLabel(plan.primary.aggregation)
        var lines = header(plan: plan, primary: primary)
        lines.append("\(plan.primaryLabel) \(stat): \(formatted(primary.summary)) \(primary.unit)")

        if let comparison, let comparisonLabel = plan.comparisonLabel,
           let primaryValue = primary.summary, let comparisonValue = comparison.summary {
            // Precomputed difference, percent change, and direction so the model phrases a
            // finished number and never does arithmetic. (brief section 3, rule 4)
            let difference = primaryValue - comparisonValue
            let percent = comparisonValue != 0 ? (difference / comparisonValue) * 100 : 0
            let direction: AnswerDirection = difference > 0 ? .increased : (difference < 0 ? .decreased : .unchanged)
            lines.append("\(comparisonLabel) \(stat): \(formatted(comparisonValue)) \(primary.unit)")
            lines.append("Difference: \(String(format: "%+.2f", difference)) \(primary.unit)")
            lines.append("Percent change: \(String(format: "%+.1f", percent))%")
            lines.append("Direction: \(direction.rawValue)")
        }

        lines.append("Coverage: \(primary.coverage.observedBuckets)/\(primary.coverage.expectedBuckets) days observed")
        if !primary.coverage.missingDates.isEmpty {
            lines.append("Missing days: \(primary.coverage.missingDates.count)")
        }

        let text = lines.joined(separator: "\n")
        return BuiltContext(text: text, estimatedTokens: TokenEstimator.estimate(text), strategy: strategy)
    }
}

private func header(plan: QueryPlan, primary: HealthResult) -> [String] {
    [
        "Question: \(plan.question)",
        "Metric: \(primary.metric.rawValue) (\(primary.unit))"
    ]
}

public func makeContextBuilder(_ strategy: ContextStrategy) -> ContextBuilder {
    switch strategy {
    case .raw:
        return RawContextBuilder()
    case .aggregated:
        return AggregatedContextBuilder()
    case .semantic:
        return SemanticContextBuilder()
    case .factPack:
        // The default arm (A4: every section, on-device budget). Callers that need to ablate
        // individual sections construct FactPackContextBuilder directly with their own
        // LayerConfig — this factory only supplies the closed-set default.
        return FactPackContextBuilder(config: LayerConfig(representation: .full, referenceDate: Date()))
    }
}

/// One named measurement over both periods, in HealthDataKit-only types so a caller that does
/// not link SemanticLayerKit (the app target) can still assemble a grouped or
/// several-measurement pack. Maps to `FactPackBuilder.Measurement` inside this module.
public struct FactPackMeasurement: Sendable {
    public let metric: HealthMetric
    public let current: HealthResult
    public let prior: HealthResult?

    public init(metric: HealthMetric, current: HealthResult, prior: HealthResult? = nil) {
        self.metric = metric
        self.current = current
        self.prior = prior
    }
}

/// Builds a fact-pack context that carries the grouping series and the several-measurement set,
/// which the `ContextBuilder` protocol's three-argument `build` cannot. The app calls this for
/// its fact-pack arm so grouped and cause/stated-measurement questions are answered rather than
/// collapsed to one overall average (Round2 item 17), and it threads the dataset's reference
/// instant and calendar instead of the wall clock and host zone (item 20).
///
/// Mirrors `ConsolePipeline.runSemantic`'s fact-pack branch; kept here so the app does not have
/// to link SemanticLayerKit to name `LayerConfig` and `FactPackBuilder.Measurement`.
public func buildFactPackContext(
    plan: QueryPlan,
    primary: HealthResult,
    comparison: HealthResult?,
    grouping: HealthResult?,
    measurements: [FactPackMeasurement],
    referenceDate: Date,
    calendar: Calendar
) -> BuiltContext {
    let pack = FactPackBuilder(
        config: LayerConfig(representation: .full, referenceDate: referenceDate),
        calendar: calendar
    ).build(
        plan: plan,
        primary: primary,
        comparison: comparison,
        grouping: grouping,
        measurements: measurements.map {
            FactPackBuilder.Measurement(metric: $0.metric, current: $0.current, prior: $0.prior)
        }
    )
    return BuiltContext(text: pack.rendered, estimatedTokens: pack.totalTokens, strategy: .factPack)
}
