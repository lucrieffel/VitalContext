// Assembles a QueryPlan + HealthResult into a budgeted, sectioned FactPack.
//
// It conforms to the repo's own ContextBuilder protocol, so transferring this work is the
// one-line factory swap ARCHITECTURE.md already anticipates:
//
//     public func makeContextBuilder(_ strategy: ContextStrategy) -> ContextBuilder
//
// Every number reaching the model is formatted by ValueFormatter (I4) and mirrored into
// `values` (so grounding never parses prose). The model is never handed two numbers it is
// expected to combine (I3) — differences, percentages, slopes and z-scores are all computed
// here.

import Foundation
import HealthDataKit

public struct FactPackBuilder: Sendable {
    public let config: LayerConfig
    public let counter: any TokenCounting

    public init(config: LayerConfig, counter: any TokenCounting = HeuristicTokenCounter()) {
        self.config = config
        self.counter = counter
    }

    public func build(
        plan: QueryPlan,
        primary: HealthResult,
        comparison: HealthResult?,
        runID: String = UUID().uuidString
    ) -> FactPack {
        var sections: [FactSection] = []

        sections.append(primarySection(plan: plan, result: primary))

        if config.allows(.comparison), let comparison {
            if let section = comparisonSection(plan: plan, primary: primary, comparison: comparison) {
                sections.append(section)
            }
        }
        if config.allows(.baseline), let section = baselineSection(result: primary) {
            sections.append(section)
        }
        if config.allows(.coverage), let section = coverageSection(result: primary) {
            sections.append(section)
        }
        if config.allows(.provenance), let section = provenanceSection(result: primary) {
            sections.append(section)
        }
        if config.allows(.limitations), let section = limitationsSection(plan: plan, result: primary) {
            sections.append(section)
        }

        let (kept, dropped, truncated) = applyBudget(to: sections)

        return FactPack(
            runID: runID,
            configHash: config.hash,
            question: plan.question,
            sections: kept,
            truncated: truncated,
            tokenizer: counter.name,
            droppedSections: dropped
        )
    }

    // MARK: - Sections

    private func primarySection(plan: QueryPlan, result: HealthResult) -> FactSection {
        let metric = result.metric
        let definition = MetricRegistry.definition(for: metric)
        var lines = ["Metric: \(definition.displayName) over \(plan.primaryLabel)."]
        var values: [String: Double] = [:]

        switch config.representation {
        case .daily:
            // A2: the daily series and nothing derived. The model does its own reading.
            lines.append("Daily values:")
            for bucket in result.buckets {
                let day = Self.dayString(bucket.start)
                guard let value = bucket.value else {
                    lines.append("  \(day): no data")
                    continue
                }
                lines.append("  \(day): \(ValueFormatter.render(value, metric: metric))")
                values[day] = value
            }

        case .semantic, .full:
            if let headline = headlineValue(plan: plan, result: result) {
                let label = Self.statLabel(plan.primary.aggregation)
                lines.append("\(label.capitalizedFirst): \(ValueFormatter.render(headline, metric: metric)).")
                values["headline"] = headline
            } else {
                lines.append("No data was recorded for this window.")
            }

            if plan.operation == .trend, let trend = trend(from: result) {
                lines.append(
                    "Trend: \(ValueFormatter.renderDelta(trend.changeOverWindow, metric: metric)) "
                    + "across \(trend.windowDays) days (\(trend.direction.rawValue)), "
                    + "from \(trend.observationCount) observations."
                )
                // Every number the sentence states is mirrored, including the window length
                // and observation count — otherwise a model that repeats them back reads as
                // ungrounded.
                values["trendChangeOverWindow"] = trend.changeOverWindow
                values["trendSlopePerDay"] = trend.slopePerDay
                values["trendWindowDays"] = Double(trend.windowDays)
                values["trendObservations"] = Double(trend.observationCount)
            }
        }

        return FactSection(
            name: .primary,
            content: lines.joined(separator: "\n"),
            values: values,
            tokenCount: counter.count(lines.joined(separator: "\n"))
        )
    }

    private func comparisonSection(plan: QueryPlan, primary: HealthResult, comparison: HealthResult) -> FactSection? {
        guard let current = headlineValue(plan: plan, result: primary),
              let previous = headlineValue(plan: plan, result: comparison),
              let label = plan.comparisonLabel else { return nil }

        let metric = primary.metric
        let difference = current - previous
        let percent = previous != 0 ? (difference / previous) * 100 : 0
        let direction: AnswerDirection = difference > 0 ? .increased : (difference < 0 ? .decreased : .unchanged)

        let content = [
            "Compared with \(label): \(ValueFormatter.render(previous, metric: metric)).",
            "Difference: \(ValueFormatter.renderDelta(difference, metric: metric)) (\(ValueFormatter.percent(percent))), \(direction.rawValue)."
        ].joined(separator: "\n")

        return FactSection(
            name: .comparison,
            content: content,
            values: ["previous": previous, "difference": difference, "percentChange": percent],
            tokenCount: counter.count(content)
        )
    }

    private func baselineSection(result: HealthResult) -> FactSection? {
        let observed = result.buckets.compactMap(\.value)
        guard let baseline = Baseline.build(from: observed),
              let latest = result.summary else { return nil }

        let metric = result.metric
        let descriptor = baseline.descriptor(for: latest)
        var content = "Normal for this person: \(ValueFormatter.render(baseline.median, metric: metric)) "
            + "(median of \(baseline.observationCount) days). This window reads \(descriptor)."
        var values: [String: Double] = [
            "baselineMedian": baseline.median,
            "baselineObservations": Double(baseline.observationCount)
        ]
        if let z = baseline.zScore(for: latest) {
            content += " Deviation: \(ValueFormatter.decimal(z, places: 1)) MAD."
            values["zScore"] = z
        }

        return FactSection(name: .baseline, content: content, values: values, tokenCount: counter.count(content))
    }

    private func coverageSection(result: HealthResult) -> FactSection? {
        let coverage = result.coverage
        guard coverage.expectedBuckets > 0 else { return nil }
        let content = "Coverage: \(ValueFormatter.coverage(observed: coverage.observedBuckets, expected: coverage.expectedBuckets))."
        return FactSection(
            name: .coverage,
            content: content,
            values: [
                "observedDays": Double(coverage.observedBuckets),
                "expectedDays": Double(coverage.expectedBuckets),
                // The rendered string states a percentage, so the percentage is emitted too.
                "coveragePercent": (Double(coverage.observedBuckets) / Double(coverage.expectedBuckets) * 100).rounded()
            ],
            tokenCount: counter.count(content)
        )
    }

    private func provenanceSection(result: HealthResult) -> FactSection? {
        guard !result.sourceNames.isEmpty else { return nil }
        var content = "Sources: \(result.sourceNames.joined(separator: ", "))."
        if !result.appliedNormalizationRules.isEmpty {
            content += " Rules applied: \(result.appliedNormalizationRules.joined(separator: ", "))."
        }
        return FactSection(
            name: .provenance,
            content: content,
            values: ["sourceCount": Double(result.sourceNames.count)],
            tokenCount: counter.count(content)
        )
    }

    private func limitationsSection(plan: QueryPlan, result: HealthResult) -> FactSection? {
        var notes: [String] = []
        let coverage = result.coverage

        if coverage.expectedBuckets > 0 {
            let fraction = Double(coverage.observedBuckets) / Double(coverage.expectedBuckets)
            if fraction < 0.8 {
                notes.append("\(coverage.expectedBuckets - coverage.observedBuckets) of \(coverage.expectedBuckets) days have no data, so this window is incompletely observed")
            }
        }
        if plan.operation == .trend && trend(from: result) == nil {
            notes.append("too few observations to estimate a trend")
        }
        if config.allows(.baseline) && Baseline.build(from: result.buckets.compactMap(\.value)) == nil {
            notes.append("fewer than \(Baseline.minimumObservations) days observed, so no baseline is available")
        }
        if plan.inheritedMetricFromContext == true {
            notes.append("the metric was inferred from the previous question, not named in this one")
        }
        if !config.coverageGating {
            notes.append("missing days were counted as zero")
        }

        guard !notes.isEmpty else { return nil }
        let content = "Limitations: " + notes.joined(separator: "; ") + "."
        return FactSection(name: .limitations, content: content, values: [:], tokenCount: counter.count(content))
    }

    // MARK: - Values

    /// The single number this window reduces to.
    ///
    /// With `coverageGating` ON this is the source's own summary, which divides by the days
    /// actually observed. With it OFF, a mean is recomputed dividing by the days EXPECTED —
    /// treating a charging day as a zero. That is the wrong answer a naive implementation
    /// produces, and reproducing it faithfully is the entire point of the switch (IV.3): an
    /// ablation that disables a component while preserving correct behavior measures nothing.
    private func headlineValue(plan: QueryPlan, result: HealthResult) -> Double? {
        guard !config.coverageGating else { return result.summary }
        guard plan.primary.aggregation == .mean else { return result.summary }
        let expected = result.coverage.expectedBuckets
        guard expected > 0 else { return result.summary }
        let total = result.buckets.compactMap(\.value).reduce(0, +)
        return total / Double(expected)
    }

    private func trend(from result: HealthResult) -> Trend? {
        Trend.build(from: result.buckets.compactMap { bucket in
            bucket.value.map { (date: bucket.start, value: $0) }
        })
    }

    // MARK: - Budget

    /// Sections are dropped from the tail in a fixed order. `primary` is never dropped; if it
    /// alone exceeds the budget the pack is marked truncated and logged rather than mangled.
    static let dropOrder: [SectionName] = [.limitations, .provenance, .baseline, .coverage, .comparison]

    private func applyBudget(to sections: [FactSection]) -> ([FactSection], [SectionName], Bool) {
        var kept = sections
        var dropped: [SectionName] = []

        func total() -> Int { kept.reduce(0) { $0 + $1.tokenCount } }

        for candidate in Self.dropOrder where total() > config.tokenBudget {
            guard let index = kept.firstIndex(where: { $0.name == candidate }) else { continue }
            kept.remove(at: index)
            dropped.append(candidate)
        }

        return (kept, dropped, total() > config.tokenBudget)
    }

    // MARK: - Helpers

    /// Built per call rather than cached: ISO8601DateFormatter is a mutable class and so not
    /// Sendable, and this type must stay Sendable to sit behind the ContextBuilder protocol.
    static func dayString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: date)
    }

    static func statLabel(_ aggregation: Aggregation) -> String {
        switch aggregation {
        case .mean: return "average"
        case .sum: return "total"
        case .min: return "minimum"
        case .max: return "maximum"
        case .latest: return "latest"
        case .dailySeries: return "daily values"
        }
    }
}

// MARK: - ContextBuilder conformance

/// Drops into `makeContextBuilder(_:)` beside the three existing builders.
///
/// Reports `.factPack`, not `.semantic`: `BuiltContext.strategy` is what distinguishes this
/// arm from the one the original SemanticContextBuilder produces, and conflating them would
/// make rows from the two indistinguishable in the results.
public struct FactPackContextBuilder: ContextBuilder {
    public let strategy: ContextStrategy = .factPack
    private let builder: FactPackBuilder

    public init(config: LayerConfig, counter: any TokenCounting = HeuristicTokenCounter()) {
        self.builder = FactPackBuilder(config: config, counter: counter)
    }

    public func build(plan: QueryPlan, primary: HealthResult, comparison: HealthResult?) -> BuiltContext {
        let pack = builder.build(plan: plan, primary: primary, comparison: comparison)
        return BuiltContext(text: pack.rendered, estimatedTokens: pack.totalTokens, strategy: strategy)
    }
}

extension String {
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
