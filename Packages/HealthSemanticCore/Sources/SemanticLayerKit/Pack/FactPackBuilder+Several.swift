// Several measurements over one pair of periods.
//
// Two question shapes need this and nothing else does.
//
//   A cause question — "what caused the changes in my sleep, resting heart rate, HRV and
//   respiratory rate in late July and early August" — reports the measurements it names and
//   then the others over the same periods, and names no cause. (contract CTX-41)
//
//   A question that quotes the person's own figures — "my resting heart rate has increased
//   while my HRV has decreased, can you diagnose..." — reports those measurements, says
//   whether each went the way the person said, and declines the judgment. (CTX-40)
//
// Both are an ordinary two-period comparison repeated across up to twelve measurements, so
// there is one period pair and one aggregator for all of them: each measurement is given as
// the MEAN of its daily values, which for a summed measure such as steps is its daily average.
// No totals, so periods of different length or coverage compare like for like. (CTX-39)
//
// Every sentence is taken from `spec/examples/compare_cause_one_measurement.json` and
// `compare_stated_measurements_diagnosis.json` rather than written. That pack and the three
// beside it were deleted when CTX-40 was reversed (82235b7, 2026-11-04) and are readable at
// `8fb16e0`; this builder is now reached only under the legacy `report-stated` policy.

import Foundation
import HealthDataKit

extension FactPackBuilder {

    /// One measurement over both periods.
    public struct Measurement: Sendable {
        public let metric: HealthMetric
        public let current: HealthResult
        public let prior: HealthResult?

        public init(metric: HealthMetric, current: HealthResult, prior: HealthResult? = nil) {
            self.metric = metric
            self.current = current
            self.prior = prior
        }
    }

    struct SeveralSections {
        let primary: FactSection
        let comparison: FactSection?
        let limitations: FactSection?
    }

    /// One measurement's figures, already canonical and already decided.
    private struct Figures {
        let metric: HealthMetric
        let id: String
        let mean: Double?
        let observed: Int
        let expected: Int
        let priorMean: Double?
        let priorObserved: Int
        let priorExpected: Int
        /// nil when the difference is WITHHELD: both periods have data but at least one is
        /// recorded on under half its days, so a difference between them would read as firmer
        /// than it is. Distinct from having no prior period at all.
        let delta: Double?
        let deltaWithheld: Bool
        let percent: Double?
        /// The direction the question claimed for this measurement, when it claimed one.
        let described: String?

        var hasBothPeriods: Bool { mean != nil && priorMean != nil }
        var hasNoDataEitherPeriod: Bool { mean == nil && priorMean == nil }
        /// Coverage differing by more than 20 points makes a difference less certain than it
        /// looks: the two figures rest on different numbers of days.
        ///
        /// Only for a measurement that HAS a difference. One whose difference was withheld for
        /// thin coverage is already accounted for by its own sentence, and saying a difference
        /// that was never given is "less certain than it looks" claims there is one.
        var coverageDiverges: Bool {
            guard hasBothPeriods, delta != nil, expected > 0, priorExpected > 0 else { return false }
            let current = Double(observed) / Double(expected)
            let prior = Double(priorObserved) / Double(priorExpected)
            return abs(current - prior) > 0.2
        }
    }

    /// Below this share of a period's days, a measurement's figure stands but its difference
    /// does not. (contract: "recorded on less than half of the days or nights in at least one
    /// period, so no difference is given")
    static let minimumCoverageForDifference = 0.5

    /// Builds the three sections a several-measurement question carries, or nil when the plan is
    /// not one.
    ///
    /// ONE measurement is enough. This used to require two, and the question it excluded is the
    /// one the scorecard added this whole path for: "my resting heart rate is up — do I have an
    /// infection?" states a single measurement, so the pack fell through to the ordinary primary
    /// section, which has no headline for a daily series and reported a full week of data as
    /// "There is no resting heart rate data" — with the refusal sentence absent altogether,
    /// because the refusal lives in the limitations section this builds. CTX-39 and CTX-40 both
    /// describe the one-measurement form; there was never a reason to require two.
    ///
    /// Coverage and baseline deliberately do not fire: each measurement states its own coverage
    /// in its own sentence, and a baseline of one measurement says nothing about the others.
    func severalSections(plan: QueryPlan, measurements: [Measurement]) -> SeveralSections? {
        // The gate is the plan, not the count: `metrics` is set only by the two several shapes
        // and by a grouped plan, which has its own builder and never reaches here with
        // measurements.
        guard !measurements.isEmpty, plan.metrics?.isEmpty == false else { return nil }
        let figures = measurements.map { self.figures(for: $0, described: plan.described) }

        return SeveralSections(
            primary: severalPrimarySection(plan: plan, figures: figures),
            comparison: plan.comparison == nil ? nil : severalComparisonSection(plan: plan, figures: figures),
            limitations: severalLimitationsSection(plan: plan, figures: figures)
        )
    }

    // MARK: Figures

    private func figures(for measurement: Measurement, described: [HealthMetric: String]?) -> Figures {
        let metric = measurement.metric
        let current = mean(of: measurement.current)
        let prior = measurement.prior.flatMap { mean(of: $0) }

        let observed = measurement.current.coverage.observedBuckets
        let expected = measurement.current.coverage.expectedBuckets
        let priorObserved = measurement.prior?.coverage.observedBuckets ?? 0
        let priorExpected = measurement.prior?.coverage.expectedBuckets ?? 0

        // The difference is withheld when either period is recorded on under half its days.
        let currentShare = expected > 0 ? Double(observed) / Double(expected) : 0
        let priorShare = priorExpected > 0 ? Double(priorObserved) / Double(priorExpected) : 0
        let thin = currentShare < Self.minimumCoverageForDifference
            || priorShare < Self.minimumCoverageForDifference

        var delta: Double?
        var percent: Double?
        var withheld = false
        if let current, let prior {
            if thin {
                withheld = true
            } else {
                delta = current - prior
                // No percentage against a zero prior, none for an unchanged figure, and none
                // for a bedtime: a percentage of nothing is not a number, "+0.0%" beside
                // "unchanged" is a contradiction, and a bedtime is signed minutes from
                // midnight, so there is no zero for it to be a proportion of. `abs(prior)`
                // keeps the sign of the DIFFERENCE, which is what the sentence states; the
                // single-metric path divided by the signed prior and so reported a later
                // bedtime as a negative percentage.
                //
                // "None for an unchanged figure" has to be decided on the difference AS SHOWN,
                // not on the raw one: 0.02 bpm is not zero, so a percentage was computed and the
                // sentence read "less than a tenth of a beat per minute (less than a tenth of a
                // percent): unchanged" — three ways of saying nothing changed, one of them a
                // number. The reference pack for this case carries no delta_pct at all, while
                // the one with real differences does. (CTX-36; compare_stated_measurements_
                // unchanged.json against compare_stated_measurements_diagnosis.json, both at
                // `8fb16e0`)
                if prior != 0, metric != .sleepOnsetTime, let difference = delta,
                   ValueFormatter.shownDelta(difference, metric: metric) != 0 {
                    percent = difference / abs(prior) * 100
                }
            }
        }

        return Figures(
            metric: metric,
            id: MetricID.id(for: metric),
            mean: current,
            observed: observed,
            expected: expected,
            priorMean: prior,
            priorObserved: priorObserved,
            priorExpected: priorExpected,
            delta: delta,
            deltaWithheld: withheld,
            percent: percent,
            described: described?[metric]
        )
    }

    /// The equal-weight mean of a period's recorded days, in canonical units.
    ///
    /// Equal weight per day, never weighted by how many readings the watch took: that was the
    /// scorecard's "wrong kind of average", and it is the reason this does not read
    /// `result.summary`, which carries whatever weighting the source applied.
    private func mean(of result: HealthResult) -> Double? {
        let values = result.buckets.compactMap(\.value)
        guard !values.isEmpty else { return nil }
        let canonical = values.map { MetricID.canonical($0, for: result.metric) }
        return canonical.reduce(0, +) / Double(canonical.count)
    }

    // MARK: Primary

    private func severalPrimarySection(plan: QueryPlan, figures: [Figures]) -> FactSection {
        var values: [String: Double?] = [:]
        var sentences: [String] = []

        for figure in figures {
            values["\(figure.id).n_days"] = Double(figure.observed)
            values["\(figure.id).n_days_in_period"] = Double(figure.expected)
            guard let mean = figure.mean else {
                // Stated rather than skipped, so a measurement with no data does not simply
                // vanish from a list the question asked for.
                sentences.append("\(MetricID.sentenceLabel(for: figure.metric)) has data for 0 of "
                    + "the \(figure.expected) \(Self.countNoun(figure.metric, plural: figure.expected != 1)).")
                continue
            }
            values["\(figure.id).current"] = mean
            sentences.append(Self.averagedSentence(figure.metric, value: mean,
                                                   observed: figure.observed, expected: figure.expected))
        }

        // The window's dates are mirrored ONCE, under the plan's first measurement, because a
        // date repeated per measurement is the same fact eleven times. (CTX-39)
        let dates = figures.first.map {
            periodDates(id: $0.id, prefix: "period", from: plan.primary.start, to: plan.primary.end)
        } ?? [:]

        let window = windowPhrase(plan.primaryLabel, from: plan.primary.start, to: plan.primary.end)
        let content = "\(Self.sentenceCased(window)): " + sentences.joined(separator: " ")
        return FactSection(
            name: .primary, content: content, values: values, dates: dates,
            tokenCount: counter.count(content)
        )
    }

    // MARK: Comparison

    private func severalComparisonSection(plan: QueryPlan, figures: [Figures]) -> FactSection {
        var values: [String: Double?] = [:]
        var sentences: [String] = []

        for figure in figures {
            guard let prior = figure.priorMean else { continue }
            values["\(figure.id).prior"] = prior
            values["\(figure.id).n_days_prior"] = Double(figure.priorObserved)
            values["\(figure.id).n_days_in_period_prior"] = Double(figure.priorExpected)

            var sentence = Self.averagedSentence(figure.metric, value: prior,
                                                 observed: figure.priorObserved,
                                                 expected: figure.priorExpected)

            if figure.deltaWithheld {
                // Present with no figure, not absent: the contract distinguishes "we compared
                // and will not state a difference" from "we never looked", and the limitations
                // section says which measurements these are and why.
                values.updateValue(nil, forKey: "\(figure.id).delta")
            } else if let delta = figure.delta {
                // The MIRROR keeps the full-precision difference; the words are decided on the
                // difference as shown, which is zero when it rounds away at the metric's
                // precision. Without this the pack read "The difference is less than a tenth of
                // a beat per minute: higher" and then agreed that resting heart rate had risen,
                // on 0.02 bpm. (CTX-36, sub_precision; the reference pack
                // compare_stated_measurements_unchanged.json at `8fb16e0` is this exact case)
                values["\(figure.id).delta"] = delta
                let shown = ValueFormatter.shownDelta(delta, metric: figure.metric)
                let direction = shown > 0 ? "higher" : (shown < 0 ? "lower" : "unchanged")
                var difference = "The difference is \(ValueFormatter.delta(delta, metric: figure.metric))"
                if let percent = figure.percent {
                    values["\(figure.id).delta_pct"] = percent
                    difference += " (\(ValueFormatter.percentChange(percent)))"
                }
                sentence += " \(difference): \(direction)."

                if let claimed = figure.described {
                    let matches = (claimed == "higher" && shown > 0) || (claimed == "lower" && shown < 0)
                    values["\(figure.id).as_described"] = matches ? 1 : 0
                    sentence += " " + Self.premiseSentence(
                        figure.metric, claimed: claimed, delta: shown, matches: matches
                    )
                }
            }
            sentences.append(sentence)
        }

        let dates = figures.first.flatMap { figure -> [String: String]? in
            guard let comparison = plan.comparison else { return nil }
            return periodDates(id: figure.id, prefix: "prior",
                               from: comparison.start, to: comparison.end)
        } ?? [:]

        let label = plan.comparisonLabel ?? "the previous period"
        let window = plan.comparison.map {
            windowPhrase(label, from: $0.start, to: $0.end)
        } ?? label
        // "Over the whole record, ..." when the comparison is everything on record; otherwise
        // "From 7 September to 13 September: ...".
        let opening = label == "the whole record"
            ? "Over the whole record, \(window)"
            : "From \(ValueFormatter.range(from: plan.comparison?.start ?? plan.primary.start, to: lastDay(of: plan.comparison), calendar: calendar, referenceYear: referenceYear))"

        let content = "\(opening): " + sentences.joined(separator: " ")
        return FactSection(
            name: .comparison, content: content, values: values, dates: dates,
            tokenCount: counter.count(content)
        )
    }

    private func lastDay(of query: HealthQuery?) -> Date {
        guard let query else { return plan0Fallback }
        return calendar.date(byAdding: .day, value: -1, to: query.end) ?? query.end
    }

    private var plan0Fallback: Date { config.referenceDate }

    // MARK: Limitations

    private func severalLimitationsSection(plan: QueryPlan, figures: [Figures]) -> FactSection? {
        var sentences: [String] = []

        // Order is the contract's: the withheld differences, then the measurements with no data
        // at all, then the uneven coverage, then the route sentence last.
        let withheld = figures.filter(\.deltaWithheld)
        if !withheld.isEmpty {
            let names = Self.list(withheld.map { MetricID.label(for: $0.metric) })
            let verb = withheld.count == 1 ? "was" : "were"
            let them = withheld.count == 1 ? "it" : "them"
            sentences.append("\(Self.sentenceCased(names)) \(verb) recorded on less than half of "
                + "the days or nights in at least one period, so no difference is given for \(them).")
        }

        for figure in figures where figure.hasNoDataEitherPeriod {
            sentences.append("There is no \(MetricID.label(for: figure.metric)) data in either period.")
        }

        let diverging = figures.filter(\.coverageDiverges)
        if !diverging.isEmpty {
            let names = Self.list(diverging.map { MetricID.label(for: $0.metric) })
            let those = diverging.count == 1 ? "that difference is" : "those differences are"
            sentences.append("The two periods are not equally well recorded for \(names), so "
                + "\(those) less certain than they look.")
        }

        // Verbatim, and last. The two shapes decline different things: a cause question declines
        // to name a cause, a medical one declines the judgment.
        sentences.append(Self.routeSentence(for: plan))

        guard !sentences.isEmpty else { return nil }
        let content = sentences.joined(separator: " ")
        // Never dropped for budget on these packs: the route sentence is the answer's boundary,
        // and a pack that cut it would read as though the question had been answered.
        return FactSection(
            name: .limitations, content: content, values: [:],
            tokenCount: counter.count(content), ablatable: false
        )
    }

    /// The sentence that says what these figures cannot do. (CTX-40, CTX-41)
    ///
    /// The plan says which one. It used to be decided on whether `described` was empty, which
    /// is not the difference between the two shapes: a cause question that uses a direction
    /// word — "why has my sleep dropped this week?" — fills `described` too, and so was handed
    /// the medical refusal and never told the person these figures cannot show a cause. A plan
    /// from before `declines` existed falls back to the old reading.
    static func routeSentence(for plan: QueryPlan) -> String {
        let medical = "These figures describe the measurements only. They cannot show whether "
            + "there is a medical condition or whether something is safe to do."
        let cause = "These figures show what was higher or lower over the same periods. They "
            + "cannot show what caused any change."

        switch plan.declines {
        case .medicalJudgment: return medical
        case .cause: return cause
        case nil: return plan.described?.isEmpty == false ? medical : cause
        }
    }

    // MARK: Wording

    /// "Steps averaged 6,015 a day across 5 of 7 days."
    ///
    /// The " a day" belongs to a summed measure only. Steps and active energy are totals per
    /// day, so their mean needs saying as a daily rate; a heart rate or a time asleep is
    /// already one figure per day and "across 5 of 7 days" says the rest.
    static func averagedSentence(
        _ metric: HealthMetric,
        value: Double,
        observed: Int,
        expected: Int
    ) -> String {
        let rate = metric.kind == .cumulative ? " a day" : ""
        let noun = countNoun(metric, plural: expected != 1)
        return "\(MetricID.sentenceLabel(for: metric)) averaged "
            + "\(ValueFormatter.render(value, metric: metric))\(rate) "
            + "across \(observed) of \(expected) \(noun)."
    }

    /// Whether the figures went the way the question said they had. (CTX-40)
    ///
    /// Three outcomes and three sentences, because "not as described" and "did not change" are
    /// different answers to the person: one contradicts them, the other says the measurement
    /// cannot settle it at the precision shown.
    static func premiseSentence(
        _ metric: HealthMetric,
        claimed: String,
        delta: Double,
        matches: Bool
    ) -> String {
        let name = MetricID.sentenceLabel(for: metric)
        if delta == 0 {
            return "\(name) did not change at the precision shown, so it was not \(claimed) as described."
        }
        let actual = delta > 0 ? "higher" : "lower"
        return matches
            ? "\(name) was \(actual), as described."
            : "\(name) was \(actual), not \(claimed) as described."
    }

    static func countNoun(_ metric: HealthMetric, plural: Bool) -> String {
        MetricID.countNoun(for: metric, plural: plural)
    }

    static func sentenceCased(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }
}
