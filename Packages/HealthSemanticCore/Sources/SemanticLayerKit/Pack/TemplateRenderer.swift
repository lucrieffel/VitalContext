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
        // The contract's label, as the pack uses. The A5 control renders its answer FROM the
        // pack, so a template saying "sleep duration" over a pack saying "time asleep" makes the
        // deterministic arm disagree with its own context -- the same reason it follows the
        // sub-precision rule. (item 9)
        let name = MetricID.label(for: metric)
        let noun = MetricID.countNoun(for: metric)
        // statedValues: a withheld figure is not one the template may put in a sentence, and
        // reading it as a number would render "no difference given" as zero.
        let values = pack.statedValues

        // A grouped pack has no headline figure — its answer IS the groups — so this is
        // decided before the `current` guard below, which would otherwise call a full window
        // of data "no data".
        if plan.operation == .stratifiedCompare, let spec = plan.stratifyBy {
            return Self.groupedSentence(
                values: values, target: metric, grouping: spec.metric, name: name, noun: noun
            )
        }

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
                // The A5 control renders the same pack and must not disagree with it about
                // whether a measurement moved. (sub_precision, CTX-36)
                let shown = ValueFormatter.shownDelta(delta, metric: metric)
                let direction = shown > 0 ? "higher" : (shown < 0 ? "lower" : "unchanged")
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
                let direction = ValueFormatter.shownDelta(delta, metric: metric) > 0
                    ? "upward"
                    : (ValueFormatter.shownDelta(delta, metric: metric) < 0 ? "downward" : "unchanged")
                sentence += delta == 0
                    ? " The direction across the window is unchanged."
                    : " The direction across the window is \(direction), \(ValueFormatter.delta(delta, metric: metric)) from first to last."
            }

        case .extremum:
            sentence = "The figure for \(name) was \(rendered)."

        case .series:
            sentence = "Your daily \(name) values are listed in the context."

        case .stratifiedCompare:
            // Unreachable: a grouped plan returns from groupedSentence above, before the
            // headline guard. Spelled out rather than defaulted so that if the early return
            // is ever removed this reads as a sentence instead of a crash.
            sentence = "Your \(name) is reported by group in the context."
        }

        if let observed = values["\(id).n_days"], let expected = values["\(id).n_days_in_period"], observed < expected {
            sentence += " That is based on \(Int(observed)) of \(Int(expected)) recorded \(noun)."
        }

        if let baseline = values["\(id).baseline"] {
            sentence += " This person's median over the preceding window is \(ValueFormatter.render(baseline, metric: metric))."
        }

        return sentence
    }

    /// The deterministic sentence for a grouped pack.
    ///
    /// Only figures the pack actually stated are spoken: the grounding test holds the template
    /// to the same standard as the model, so an invented group size would fail it. Before the
    /// stratification section exists the keys are simply absent and this says so, which is the
    /// honest answer for a pack that carries no groups.
    static func groupedSentence(
        values: [String: Double],
        target: HealthMetric,
        grouping: HealthMetric,
        name: String,
        noun: String
    ) -> String {
        let id = MetricID.id(for: target)
        let groupingName = MetricID.label(for: grouping)

        // Three groups when terciles were formed, two when the question gave its own cut-offs.
        let highestKey = values["\(id).bucket3"] != nil ? "\(id).bucket3" : "\(id).bucket2"
        guard let lowest = values["\(id).bucket1"], let highest = values[highestKey] else {
            return "The \(noun) were not split into groups by \(groupingName)."
        }

        var sentence = "Grouped by \(groupingName), your \(name) averaged "
            + "\(ValueFormatter.render(lowest, metric: target)) in the lowest group and "
            + "\(ValueFormatter.render(highest, metric: target)) in the highest."

        if let delta = values["\(id).delta"] {
            let direction = delta > 0
                ? "higher in the highest group"
                : (delta < 0 ? "lower in the highest group" : "no difference between the groups")
            sentence += delta == 0
                ? " There is \(direction)."
                : " Highest minus lowest is \(ValueFormatter.delta(delta, metric: target)), \(direction)."
        }

        // Group sizes, only when the pack stated both of the ones named above.
        let highestCountKey = highestKey + ".n"
        if let lowCount = values["\(id).bucket1.n"], let highCount = values[highestCountKey] {
            sentence += " That is \(Int(lowCount)) \(noun) against \(Int(highCount))."
        }

        // Required by the contract on every grouped answer, verbatim, and last. (invariant I9)
        sentence += " This shows an association only."
            + " It does not show that one measurement caused the other."
        return sentence
    }

}
