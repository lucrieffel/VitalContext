// The A5 control arm: a deterministic answer assembled from the fact pack with no model at
// all.
//
// Its purpose is measurement, not product. A5 vs A6 isolates exactly what the language model
// contributes beyond deterministic assembly — if a template scores as well as the on-device
// model on a question class, the model is not earning its latency there.
//
// It also gives the console a zero-latency, zero-cost mode, and gives the grounding verifier
// something to fall back to in enforcement mode.

import Foundation
import HealthDataKit

public struct TemplateRenderer: Sendable {
    public init() {}

    /// One template per operation. Every case in the closed set is handled; there is no
    /// default branch, so adding an operation is a compile error rather than a silent fallthrough.
    public func render(pack: FactPack, plan: QueryPlan) -> String {
        let metric = plan.primary.metric
        let name = MetricRegistry.definition(for: metric).displayName.lowercased()
        let window = plan.primaryLabel
        let primary = pack.section(.primary)?.values
        let headline = primary?["headline"]

        guard let headline else {
            // A daily-representation pack (A2) carries the series but derives nothing from
            // it, so a missing headline is not missing data. Conflating the two would report
            // absence where there is 27 days of it — the exact I2 failure this layer exists
            // to prevent. No number is stated, because none was derived to state.
            if let primary, !primary.isEmpty {
                return "Your daily \(name) values for \(window) are listed in the context."
            }
            return "No \(name) data was recorded for \(window)."
        }
        let value = ValueFormatter.render(headline, metric: metric)
        let stat = FactPackBuilder.statLabel(plan.primary.aggregation)

        var sentence: String
        switch plan.operation {
        case .value:
            sentence = "Your \(name) \(stat) for \(window) was \(value)."

        case .comparison:
            sentence = "Your \(name) \(stat) for \(window) was \(value)."
            if let comparison = pack.section(.comparison)?.values,
               let difference = comparison["difference"],
               let percent = comparison["percentChange"],
               let label = plan.comparisonLabel {
                let direction = difference > 0 ? "up" : (difference < 0 ? "down" : "unchanged")
                sentence += difference == 0
                    ? " That is unchanged from \(label)."
                    : " That is \(direction) \(ValueFormatter.render(abs(difference), metric: metric)) (\(ValueFormatter.percent(percent))) from \(label)."
            }

        case .trend:
            sentence = "Your \(name) \(stat) for \(window) was \(value)."
            if let change = primary?["trendChangeOverWindow"] {
                let direction = change > 0 ? "rising" : (change < 0 ? "falling" : "flat")
                sentence += direction == "flat"
                    ? " It has been flat across the window."
                    : " It has been \(direction) by \(ValueFormatter.render(abs(change), metric: metric)) across the window."
            }

        case .extremum:
            sentence = "The \(stat) \(name) for \(window) was \(value)."

        case .series:
            sentence = "Here are your daily \(name) values for \(window)."
        }

        // Coverage is stated rather than implied, so an incomplete window is never presented
        // as a complete one (I2).
        if let coverage = pack.section(.coverage)?.values,
           let observed = coverage["observedDays"], let expected = coverage["expectedDays"],
           observed < expected {
            sentence += " Based on \(ValueFormatter.coverage(observed: Int(observed), expected: Int(expected)))."
        }

        if let baseline = pack.section(.baseline)?.values, let median = baseline["baselineMedian"] {
            sentence += " Your usual is \(ValueFormatter.render(median, metric: metric))."
        }

        return sentence
    }
}
