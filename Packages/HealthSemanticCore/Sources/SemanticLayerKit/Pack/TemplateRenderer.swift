// The A5 control arm: a deterministic answer assembled from the fact pack with no model.
//
// Its purpose is measurement, not product. A5 against a narrated arm isolates what the
// language model contributes beyond deterministic assembly — if a template scores as well as
// the on-device model on a question class, the model is not earning its latency there.
//
// It reads only the values mirror, never the rendered prose, so it cannot state a number the
// pack did not emit. A test asserts its own output is fully grounded.

import Foundation
import HealthDataKit

public struct TemplateRenderer: Sendable {
    public init() {}

    /// One template per operation. Every case in the closed set is handled; there is no
    /// default branch, so adding an operation is a compile error rather than a silent
    /// fallthrough to something vague.
    public func render(pack: FactPack, plan: QueryPlan) -> String {
        let metric = plan.primary.metric
        let id = MetricID.id(for: metric)
        let name = MetricRegistry.definition(for: metric).displayName.lowercased()
        let noun = MetricID.countNoun(for: metric)
        let values = pack.allValues

        guard let current = values["\(id).current"] else {
            // A daily-representation pack derives no headline, so a missing one is not missing
            // data. Conflating the two would report absence where there is a full window.
            if pack.representation == .daily {
                return "Your daily \(name) values are listed in the context."
            }
            return "There is no \(name) data for the period asked about."
        }

        let rendered = ValueFormatter.render(current, metric: metric)
        var sentence: String

        switch plan.operation {
        case .value:
            sentence = "Your \(name) was \(rendered)."

        case .comparison:
            sentence = "Your \(name) was \(rendered)."
            if let prior = values["\(id).prior"], let delta = values["\(id).delta"] {
                let direction = delta > 0 ? "higher" : (delta < 0 ? "lower" : "unchanged")
                if delta == 0 {
                    sentence += " That is unchanged from \(ValueFormatter.render(prior, metric: metric))."
                } else {
                    sentence += " That is \(ValueFormatter.delta(delta, metric: metric)), \(direction)"
                    if let percent = values["\(id).delta_pct"] {
                        sentence += " (\(ValueFormatter.percentChange(percent)))"
                    }
                    sentence += ", against \(ValueFormatter.render(prior, metric: metric))."
                }
            }

        case .trend:
            sentence = "Your \(name) averaged \(rendered)."
            if let delta = values["\(id).delta"] {
                let direction = delta > 0 ? "upward" : (delta < 0 ? "downward" : "unchanged")
                sentence += delta == 0
                    ? " The direction across the window is unchanged."
                    : " The direction across the window is \(direction), \(ValueFormatter.delta(delta, metric: metric)) from first to last."
            }

        case .extremum:
            sentence = "The figure for \(name) was \(rendered)."

        case .series:
            sentence = "Your daily \(name) values are listed in the context."
        }

        if let observed = values["\(id).n_days"], let expected = values["\(id).n_days_in_period"], observed < expected {
            sentence += " That is based on \(Int(observed)) of \(Int(expected)) recorded \(noun)."
        }

        if let baseline = values["\(id).baseline"] {
            sentence += " This person's median over the preceding window is \(ValueFormatter.render(baseline, metric: metric))."
        }

        return sentence
    }
}
