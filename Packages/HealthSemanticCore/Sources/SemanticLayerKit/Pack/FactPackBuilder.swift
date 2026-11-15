// Assembles a QueryPlan + HealthResult into a budgeted, sectioned FactPack.
//
// It conforms to the repo's ContextBuilder protocol, so it drops into `makeContextBuilder`.
//
// Contract rules enforced here:
//   - values are keyed `<metric_id>.<qualifier>` in canonical units, each key in one section
//   - every date stated in content has an entry in the same section's dates mirror
//   - sections are added in render order, identically in every arm
//   - a section the operation requires is never dropped for budget and never ablated
//   - the baseline comes from the 28 days BEFORE the period, never the period's own days
//   - no verdict words, no reason for missing data, no mention of a switched-off component
//   - the model is never handed two numbers to combine: every difference, percentage, slope
//     and z is computed here

import Foundation
import HealthDataKit

public struct FactPackBuilder: Sendable {
    public let config: LayerConfig
    public let counter: any TokenCounting
    /// The calendar the dates are rendered in. Dataset runs must pass the dataset's zone, or
    /// day boundaries land in the host's zone and every window shifts.
    public let calendar: Calendar

    public init(
        config: LayerConfig,
        counter: any TokenCounting = HeuristicTokenCounter(),
        calendar: Calendar = .current
    ) {
        self.config = config
        self.counter = counter
        self.calendar = calendar
    }

    /// - Parameter baseline: recorded values from the 28 days ending the day before the period
    ///   starts. Omit it and the baseline section is omitted: a baseline computed from the
    ///   period's own days cannot show whether the period was unusual, so no baseline is
    ///   better than a misleading one.
    /// - Parameter grouping: the second measurement's daily series, for a grouped plan. The
    ///   groups are formed from it and the answer is about `primary`. Omit it for every other
    ///   operation; a grouped plan without it reports the absence rather than answering about
    ///   the window as a whole, which would look like an answer to the question asked.
    public func build(
        plan: QueryPlan,
        primary: HealthResult,
        comparison: HealthResult?,
        baseline baselineWindow: HealthResult? = nil,
        grouping: HealthResult? = nil,
        measurements: [Measurement] = [],
        runID: String = UUID().uuidString
    ) -> FactPack {
        let operation = plan.operation
        var sections: [FactSection] = []
        var status: [String: SectionStatus] = [:]
        let grouped = groupedSections(plan: plan, primary: primary, grouping: grouping)
        // A cause question or one quoting the person's own figures carries several measurements
        // over one pair of periods, so its primary and comparison sections are built from all of
        // them rather than from `primary` alone. (CTX-39)
        let several = severalSections(plan: plan, measurements: measurements)

        func note(_ name: SectionName, _ value: SectionStatus) {
            status[name.rawValue] = value
        }

        // --- render order: primary, comparison, stratification, coverage, baseline,
        //     provenance, limitations ---

        sections.append(grouped?.primary ?? several?.primary ?? primarySection(plan: plan, result: primary))
        note(.primary, .included)

        if let section = several?.comparison {
            sections.append(section)
            note(.comparison, .included)
        } else if let comparison, plan.comparison != nil {
            if config.allows(.comparison, operation: operation),
               let section = comparisonSection(plan: plan, primary: primary, comparison: comparison) {
                sections.append(section)
                note(.comparison, .included)
            } else {
                note(.comparison, config.ablation.contains(.comparison) ? .configOff : .notTriggered)
            }
        } else {
            note(.comparison, .notApplicable)
        }

        if let grouped {
            // Required by the operation, so never ablatable and never dropped for budget.
            sections.append(grouped.stratification)
            note(.stratification, .included)
        } else {
            // Not an omission: every other operation answers a question the groups do not
            // bear on, and the contract marks it notApplicable rather than silently absent.
            note(.stratification, .notApplicable)
        }

        if several != nil {
            // The contract gives a several-measurement pack three sections: primary, comparison
            // and limitations. Coverage would repeat what each measurement already states in
            // its own sentence; a baseline of one measurement says nothing about the other ten;
            // and all four reference packs carry no provenance. notApplicable rather than
            // merely untriggered, because these are not sections that happened to have nothing
            // to say.
            note(.coverage, .notApplicable)
            note(.baseline, .notApplicable)
        } else if config.allows(.coverage, operation: operation), let section = coverageSection(plan: plan, result: primary) {
            sections.append(section)
            note(.coverage, .included)
        } else {
            note(.coverage, config.ablation.contains(.coverage) ? .configOff : .notTriggered)
        }

        if several == nil {
            if config.allows(.baseline, operation: operation),
               let baselineWindow,
               let section = baselineSection(plan: plan, result: primary, window: baselineWindow) {
                sections.append(section)
                note(.baseline, .included)
            } else {
                note(.baseline, config.ablation.contains(.baseline) ? .configOff : .notTriggered)
            }
        }

        if several != nil {
            note(.provenance, .notApplicable)
        } else {
            // NEVER TRIGGERED in this build, and that is the contract rather than an omission.
            // CTX-12 (section_policy.conditional_triggers.provenance) fires provenance on two
            // things only: operationIsSourceBreakdown, and reconciliationChangedValue --
            // "reconciliation changed the reported value by more than 5 percent against the
            // naive sum or pool". The layer has no sourceBreakdown operation (PlanOperation has
            // no such case), and the contract itself notes "Dataset v1.1 is watch-only, so
            // reconciliationChangedValue never fires on it. It fires on the --sources all
            // build." So neither can fire, which is why all nine reference packs record
            // provenance: notTriggered.
            //
            // This used to emit "Recorded by Watch." whenever the result carried any source
            // name -- on a watch-only dataset, every result -- so every pack carried a sentence
            // no reference pack contains, costing tokens to tell the model something it cannot
            // use. Filed as a decision needed from Minh (item 10); the decision already existed
            // and had a number.
            //
            // When sourceBreakdown or --sources all arrives, the section goes back here: one
            // sentence, "Recorded by <sources>.", with <metric>.n_devices mirrored.
            note(.provenance, config.ablation.contains(.provenance) ? .configOff : .notTriggered)
        }

        // A grouped or several pack's limitations section is not an optional extra: it carries
        // the cause or medical refusal, the sentence saying the periods were not split, the
        // periods left out and the out-of-band count. `config.allows(.limitations)` requires the
        // FULL representation, so gating it there silently removed the refusal from every A3 and
        // A2 run — the arms the study is about. It is part of the answer, so it appears whatever
        // the arm says, exactly as a required section does.
        if let section = grouped?.limitations ?? several?.limitations {
            sections.append(section)
            note(.limitations, .included)
        } else if config.allows(.limitations, operation: operation),
                  let section = limitationsSection(plan: plan, result: primary, comparison: comparison) {
            sections.append(section)
            note(.limitations, .included)
        } else {
            note(.limitations, config.ablation.contains(.limitations) ? .configOff : .notTriggered)
        }

        let (kept, dropped, truncated) = applyBudget(to: sections, operation: operation)
        for name in dropped { status[name.rawValue] = .dropped }

        return FactPack(
            runID: runID,
            configHash: config.hash,
            question: plan.question,
            representation: config.representation,
            degradedContext: config.degradedContext,
            ablation: config.ablation,
            sections: kept,
            sectionStatus: status,
            truncated: truncated,
            tokenizer: counter.name,
            droppedSections: dropped
        )
    }

    // MARK: - Refuse

    /// A refusal, as the pack the model delivers rather than a string the harness prints.
    ///
    /// Eleven reference packs in `spec/examples/refuse_*.json` describe this and the layer
    /// implemented none of them: a refusal threw out of the resolver, the pipeline returned
    /// early, no pack was built and the model never ran, so the error text stood in as the
    /// answer. That is invisible to every measurement the study makes — a refusal had no token
    /// count, no section status and no grounding — and on the app it is the difference between
    /// a considered sentence and a harness message.
    ///
    /// Shape is `section_policy.non_answer_packs`: one `primary` section, not ablatable, with
    /// empty values and dates, every other section `notApplicable`. The reference packs run 18
    /// to 55 tokens against the 120 `LayerConfig.clarify` allows.
    public func refuse(
        question: String,
        content: String,
        runID: String = UUID().uuidString
    ) -> FactPack {
        let section = FactSection(
            name: .primary, content: content, values: [:], dates: [:],
            tokenCount: counter.count(content), ablatable: false
        )
        var status: [String: SectionStatus] = [:]
        for name in SectionName.allCases {
            status[name.rawValue] = name == .primary ? .included : .notApplicable
        }
        return FactPack(
            runID: runID,
            configHash: config.hash,
            question: question,
            representation: config.representation,
            degradedContext: config.degradedContext,
            ablation: config.ablation,
            sections: [section],
            sectionStatus: status,
            truncated: false,
            tokenizer: counter.name,
            droppedSections: []
        )
    }

    // The medical-judgment refusal now lives in MedicalRefusal.swift, because CTX-40's reversal
    // gave it a second shape and an opening sentence that varies by what was asked.

    // MARK: - Clarify

    /// A pack that asks the question back, instead of answering a question nobody asked.
    ///
    /// The contract's non-answer shape: one `primary` section, not ablatable, with no values and
    /// no dates, and every other section `notApplicable` (`section_policy.non_answer_packs`).
    /// Four reference packs give the same sentence pattern — the reason, then "Possible
    /// readings:" and the candidates — and run 47 to 56 tokens against the 120
    /// `LayerConfig.clarify` already allows.
    ///
    /// This exists because a decline used to go nowhere. The resolver threw, the pipeline
    /// returned early, no pack was built and the model never ran, so the error string stood in
    /// as the answer. A question with two readings is not an error; it is a question, and the
    /// contract says to offer the readings. (`spec/examples/clarify_two_groupings.json`)
    public func clarify(
        question: String,
        reason: String,
        candidates: [String],
        runID: String = UUID().uuidString
    ) -> FactPack {
        let content = candidates.isEmpty
            ? reason
            : "\(reason) Possible readings: \(Self.readings(candidates))."
        let section = FactSection(
            name: .primary, content: content, values: [:], dates: [:],
            tokenCount: counter.count(content), ablatable: false
        )
        var status: [String: SectionStatus] = [:]
        for name in SectionName.allCases {
            status[name.rawValue] = name == .primary ? .included : .notApplicable
        }
        return FactPack(
            runID: runID,
            configHash: config.hash,
            question: question,
            representation: config.representation,
            degradedContext: config.degradedContext,
            ablation: config.ablation,
            sections: [section],
            sectionStatus: status,
            truncated: false,
            tokenizer: counter.name,
            droppedSections: []
        )
    }

    /// The readings joined as the clarify packs join them: "a, b, or c", and "a, or b" for two.
    ///
    /// Deliberately not `list(_:)`, which joins with "and". These are alternatives, and the
    /// comma before "or" is the contract's: "time asleep last month compared with the month
    /// before, or daily steps last month compared with the month before".
    public static func readings(_ items: [String]) -> String {
        guard items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + ", or " + (items.last ?? "")
    }

    /// The readings for a question whose groups needed two measurements at once, in the
    /// contract's own labels for them. (CTX-45 `two_conditions`)
    public static func twoConditionReadings(
        target: HealthMetric,
        conditions: [HealthMetric]
    ) -> [String] {
        conditions.map {
            "\(MetricID.label(for: target)) on days grouped by "
                + "\(MetricID.label(for: $0)) alone"
        }
    }

    // MARK: - Sections

    private func primarySection(plan: QueryPlan, result: HealthResult) -> FactSection {
        let metric = result.metric
        let id = MetricID.id(for: metric)
        let noun = MetricID.countNoun(for: metric)
        // The CONTRACT's prose vocabulary, not the app's UI name. `display_conventions.yaml`
        // measurement_labels is what a pack's prose uses, and every reference pack follows it:
        // "Time asleep" appears 21 times across spec/examples and "Sleep duration" not once,
        // including in a PRIMARY section (`distribution_bedtime_30_days.json` opens "Bedtime
        // over the last 30 nights"). This section used `MetricRegistry.displayName`, so it said
        // "Sleep duration" where the pack it is scored against says "Time asleep", and
        // "Respiratory rate" for "Breathing rate". The grouped sections already used the
        // contract's labels because they had packs to match; this is the rest of it. (item 9)
        let name = MetricID.sentenceLabel(for: metric)
        let window = windowPhrase(plan.primaryLabel, from: plan.primary.start, to: plan.primary.end)

        var lines: [String] = []
        var values: [String: Double?] = [:]
        var dates: [String: String] = periodDates(id: id, prefix: "period", from: plan.primary.start, to: plan.primary.end)

        // True when the section ends in the daily rows rather than in one figure, which changes
        // what the tail of this method has left to say.
        var renderedRows = false

        switch config.representation {
        case .daily:
            // A2: the daily series and nothing derived. The model reads and counts it itself.
            lines.append("\(name) \(window), by \(MetricID.countNoun(for: metric, plural: false)):")
            dailyRows(of: result, id: id, lines: &lines, values: &values, dates: &dates)
            renderedRows = true

        case .semantic, .full:
            let observed = result.coverage.observedBuckets
            let expected = result.coverage.expectedBuckets
            values["\(id).n_days"] = Double(observed)
            values["\(id).n_days_in_period"] = Double(expected)

            let headline = headlineValue(plan: plan, result: result)
            guard headline != nil || observed > 0 else {
                // No data is stated plainly and never given a reason: an app cannot tell a
                // denied permission from a day the watch was not worn.
                lines.append("There is no \(name.lowercased()) data for \(window).")
                return FactSection(
                    name: .primary,
                    content: lines.joined(separator: "\n"),
                    values: values,
                    dates: dates,
                    tokenCount: counter.count(lines.joined(separator: "\n"))
                )
            }

            if let headline {
                let canonical = MetricID.canonical(headline, for: metric)
                values["\(id).current"] = canonical
                lines.append(
                    "\(name) \(window) \(Self.aggregateVerb(plan.primary.aggregation)) "
                    + "\(ValueFormatter.render(canonical, metric: metric)) across \(observed) of \(expected) \(noun)."
                )
            } else {
                // Data, but no single figure to reduce it to. A `.dailySeries` plan asked for
                // the days themselves — "what were my steps each day last week?" — and
                // headlineValue is nil for every aggregation but `.mean`, so this fell into the
                // no-data sentence above and reported a full window as empty in A3 and A4. The
                // rows ARE the answer to a series question.
                lines.append("\(name) \(window), by \(MetricID.countNoun(for: metric, plural: false)):")
                dailyRows(of: result, id: id, lines: &lines, values: &values, dates: &dates)
                renderedRows = true
            }

            // A recorded zero against a missing day. Coverage cannot answer this: it counts
            // absences, and a recorded 0m is present data that happens to be zero. The contract
            // says to render such a zero as a value and never as "no data", and that the
            // narrator "says none was recorded, never that nothing happened" (data_conditions
            // recorded_zero, DC19/DC20) — but it gives no counts and no wording for a question
            // that asks about the distinction outright, so the three counts use the names the
            // benchmark keys use and the sentence is written here.
            // FLAG FOR MINH: three qualifiers not in the closed list.
            if plan.reportsZeroAndMissing == true {
                let present = result.buckets.compactMap(\.value)
                let zeroDays = present.filter { $0 == 0 }.count
                let positiveDays = present.filter { $0 != 0 }.count
                let missingDays = max(0, expected - present.count)
                values["\(id).recorded_zero_days"] = Double(zeroDays)
                values["\(id).recorded_positive_days"] = Double(positiveDays)
                values["\(id).missing_days"] = Double(missingDays)

                // The threshold is written as the WORD zero rather than as "0m". Every
                // numeral in a section has to be in that section's mirror, and a rendered
                // "0m" is a constant this sentence is about rather than a figure the pack
                // measured — mirroring it would mean inventing a key for it, and not
                // mirroring it would make the grounding verifier read three invented numbers.
                lines.append(
                    "\(name) was recorded as zero on \(zeroDays) of the \(expected) \(noun), "
                    + "above zero on \(positiveDays), and has no reading on \(missingDays). "
                    + "A recorded zero is a measured value, not a missing day."
                )
            }

            if plan.operation == .trend, let trend = trend(from: result) {
                let change = MetricID.canonical(trend.changeOverWindow, for: metric)
                values["\(id).delta"] = change
                values["\(id).n_periods"] = Double(trend.observationCount)
                lines.append(
                    "Across the window the direction is \(Self.trendWord(trend.direction)), "
                    + "\(ValueFormatter.delta(change, metric: metric)) from first to last."
                )
            }

            // How many days carry no value, stated as its own figure. "26 of 28" implies it,
            // but a question can ask for the count directly ("how many nights have no
            // recorded sleep?"), and a number the model has to subtract for itself is a
            // number it can get wrong.
            let emptyCount = max(0, expected - observed)
            values["\(id).n_days_empty"] = Double(emptyCount)

            // The rows name every empty day already, so the summary sentence would be the same
            // fact twice and its date keys would duplicate the rows' own.
            if emptyCount > 0, !renderedRows {
                let noun = MetricID.countNoun(for: metric, plural: emptyCount != 1)
                let missing = result.coverage.missingDates
                // Name every empty day when the window is short enough to list them.
                if expected <= 31 && missing.count == emptyCount {
                    for (index, date) in missing.enumerated() {
                        dates["\(id).missing\(index + 1)"] = ValueFormatter.isoDate(date, calendar: calendar)
                    }
                    let listed = Self.list(missing.map { dayPhrase($0) })
                    lines.append("There is no \(name.lowercased()) data for \(emptyCount) \(noun): \(listed).")
                } else {
                    lines.append("There is no \(name.lowercased()) data for \(emptyCount) \(noun).")
                }
            }
        }

        let content = lines.joined(separator: "\n")
        return FactSection(name: .primary, content: content, values: values, dates: dates, tokenCount: counter.count(content))
    }

    /// One line per day, with every stated figure in the values mirror and every day's date in
    /// the dates mirror.
    ///
    /// A2 is nothing but these, and a `.dailySeries` plan in A3 or A4 ends with them too, so the
    /// two arms render the same rows from the same code rather than from two copies of it.
    private func dailyRows(
        of result: HealthResult,
        id: String,
        lines: inout [String],
        values: inout [String: Double?],
        dates: inout [String: String]
    ) {
        for (index, bucket) in result.buckets.enumerated() {
            let key = "\(id).day\(index + 1)"
            dates[key] = ValueFormatter.isoDate(bucket.start, calendar: calendar)
            guard let value = bucket.value else {
                lines.append("  \(dayPhrase(bucket.start)): no data")
                continue
            }
            let canonical = MetricID.canonical(value, for: result.metric)
            values[key] = canonical
            lines.append("  \(dayPhrase(bucket.start)): \(ValueFormatter.render(canonical, metric: result.metric))")
        }
    }

    private func comparisonSection(plan: QueryPlan, primary: HealthResult, comparison: HealthResult) -> FactSection? {
        guard let current = headlineValue(plan: plan, result: primary),
              let prior = headlineValue(plan: plan, result: comparison),
              let query = plan.comparison else { return nil }

        let metric = primary.metric
        let id = MetricID.id(for: metric)
        let noun = MetricID.countNoun(for: metric)
        let window = windowPhrase(plan.comparisonLabel ?? "the previous period", from: query.start, to: query.end)

        let currentCanonical = MetricID.canonical(current, for: metric)
        let priorCanonical = MetricID.canonical(prior, for: metric)
        let delta = currentCanonical - priorCanonical

        var values: [String: Double?] = [
            "\(id).prior": priorCanonical,
            "\(id).delta": delta,
            "\(id).n_days_prior": Double(comparison.coverage.observedBuckets),
            "\(id).n_days_in_period_prior": Double(comparison.coverage.expectedBuckets)
        ]
        let dates = periodDates(id: id, prefix: "prior", from: query.start, to: query.end)

        var lines = [
            "\(window.capitalizedFirst) \(Self.aggregateVerb(plan.primary.aggregation)) "
            + "\(ValueFormatter.render(priorCanonical, metric: metric)) across "
            + "\(comparison.coverage.observedBuckets) of \(comparison.coverage.expectedBuckets) \(noun)."
        ]

        // Decided on the difference AS SHOWN, as the several-measurement path is: a difference
        // that rounds away at the metric's precision is no change, and calling it "higher" next
        // to "less than a tenth of a beat per minute" contradicts itself. (sub_precision, CTX-36)
        let shown = ValueFormatter.shownDelta(delta, metric: metric)
        let direction = shown > 0 ? "higher" : (shown < 0 ? "lower" : "unchanged")
        if delta == 0 {
            lines.append("That is no change.")
        } else {
            lines.append("That is \(ValueFormatter.delta(delta, metric: metric)), \(direction).")
        }

        // A percent change against a recorded zero is undefined; the absolute difference is
        // still a valid answer, so it is given and the percentage is explained away. The same
        // sentence serves a bedtime, for a different reason.
        if priorCanonical == 0 {
            lines.append("There is no percent change because the earlier figure is zero.")
        } else if metric == .sleepOnsetTime {
            // A bedtime is signed minutes from midnight, so 11pm is −60 and a percentage of it
            // is a percentage of nothing: the figure has no zero to be a proportion of. Worse,
            // `delta / prior` FLIPPED THE SIGN on a negative prior — half an hour later than
            // 11pm came out as −50% beside a sentence saying "+30m, higher" — and the several
            // measurement path computed the same figure a different way, over abs(prior), so
            // the two disagreed. The difference in minutes is the answer; the percentage is
            // not given.
            // FLAG FOR MINH: display_conventions says delta_pct is "omitted when prior is 0 or
            // null" and says nothing about a clock metric. This is our reading, not the rule.
            lines.append("There is no percent change because a bedtime is a time of day.")
        } else {
            let percent = (delta / abs(priorCanonical)) * 100
            values["\(id).delta_pct"] = percent
            lines.append("That is \(ValueFormatter.percentChange(percent)).")
        }

        let content = lines.joined(separator: "\n")
        return FactSection(name: .comparison, content: content, values: values, dates: dates, tokenCount: counter.count(content))
    }

    private func coverageSection(plan: QueryPlan, result: HealthResult) -> FactSection? {
        let coverage = result.coverage
        guard coverage.expectedBuckets > 0, coverage.observedBuckets < coverage.expectedBuckets else { return nil }
        let id = MetricID.id(for: result.metric)
        let percent = ValueFormatter.coveragePercent(observed: coverage.observedBuckets, expected: coverage.expectedBuckets)
        let content = "The window is \(percent)% recorded."
        return FactSection(
            name: .coverage,
            content: content,
            values: ["\(id).coverage_pct": Double(percent)],
            tokenCount: counter.count(content)
        )
    }

    /// The baseline window is supplied by the caller and is the 28 days ending the day before
    /// the period starts. Nothing here reads the period's own values.
    private func baselineSection(plan: QueryPlan, result: HealthResult, window: HealthResult) -> FactSection? {
        let observed = window.buckets.compactMap(\.value).map { MetricID.canonical($0, for: result.metric) }
        guard let baseline = Baseline.build(from: observed),
              let current = headlineValue(plan: plan, result: result) else { return nil }

        let metric = result.metric
        let id = MetricID.id(for: metric)
        let canonical = MetricID.canonical(current, for: metric)

        var values: [String: Double?] = [
            "\(id).baseline": baseline.median,
            "\(id).mad": baseline.mad,
            "\(id).n_days_baseline": Double(baseline.observationCount)
        ]
        // No verdict words. The pack states the person's own median and the deviation from it;
        // judging whether that is good or bad is not the model's job.
        var lines = [
            "This person's median over the \(baseline.observationCount) recorded "
            + "\(MetricID.countNoun(for: metric)) before the window is "
            + "\(ValueFormatter.render(baseline.median, metric: metric))."
        ]
        if let z = baseline.zScore(for: canonical) {
            values["\(id).z"] = z
            lines.append("The window is \(ValueFormatter.zScore(z)) robust deviations from that median.")
        }

        let content = lines.joined(separator: "\n")
        return FactSection(name: .baseline, content: content, values: values, dates: [:], tokenCount: counter.count(content))
    }

    private func limitationsSection(plan: QueryPlan, result: HealthResult, comparison: HealthResult?) -> FactSection? {
        var notes: [String] = []
        let coverage = result.coverage

        if coverage.expectedBuckets > 0 {
            let fraction = Double(coverage.observedBuckets) / Double(coverage.expectedBuckets)
            if fraction < 0.8 {
                notes.append("the window is only partly recorded")
            }
        }
        if plan.operation == .trend && trend(from: result) == nil {
            notes.append("there are too few recorded \(MetricID.countNoun(for: result.metric)) to give a direction")
        }
        if plan.inheritedMetricFromContext == true {
            notes.append("the measurement was taken from the previous question, which this one does not name")
        }
        // NOTE: nothing here mentions a switched-off component. Announcing an ablation tells
        // the model what is missing, so the arm would measure the announcement instead.

        // A calendar period that has not finished. Its own sentence rather than a clause in the
        // list below, because the contract gives it verbatim, and because it is not a caveat
        // about the data: "this month" asked on the 20th covers twenty days, and the figure is
        // exactly right for the days it covers. Without it a fifth of a month reads as a month.
        // (contract R02, guard partialPeriod)
        var sentences: [String] = []
        if plan.periodIsPartial == true {
            sentences.append("\(Self.sentenceCased(plan.primaryLabel)) is still in progress, "
                + "so its figures cover only the days so far.")
        }
        if !notes.isEmpty {
            sentences.append("Note that " + Self.list(notes) + ".")
        }

        guard !sentences.isEmpty else { return nil }
        let content = sentences.joined(separator: " ")
        return FactSection(name: .limitations, content: content, values: [:], tokenCount: counter.count(content))
    }

    // MARK: - Values

    /// The single number this window reduces to, in the pipeline's unit.
    ///
    /// A mean is always the EQUAL-WEIGHT mean of the daily values: each recorded day's total
    /// added up and divided by the number of recorded days. The two switches move only the
    /// denominator.
    ///
    /// With `coverageGating` ON that denominator is the days actually observed. With it OFF a
    /// mean divides by the days EXPECTED — treating a charging day as a zero. That is the
    /// wrong answer a naive implementation produces, and reproducing it faithfully is the
    /// point of the switch.
    ///
    /// The pack does NOT defer to `result.summary` for a mean. That figure carries whatever
    /// weighting the source applied: with `NormalizationFlags.dailyWeightedMean` OFF, the source
    /// returns a sample-weighted mean over the interval, so fully worn days count for more than
    /// partly worn ones. The flag is ON by default and ON is the equal-weight mean — this
    /// comment used to say the opposite — but the pack has to be right whichever way a run sets
    /// it, so the headline is computed here. It is a real difference, not a rounding one:
    /// VC-005's 28-day steps came out 5,746 sample-weighted against 5,245 equal-weight, and
    /// the benchmark key is the latter. Computing the headline here keeps the pack right
    /// whichever way that flag is set. (scorecard: "the wrong kind of average")
    private func headlineValue(plan: QueryPlan, result: HealthResult) -> Double? {
        guard plan.primary.aggregation == .mean else { return result.summary }
        let values = result.buckets.compactMap(\.value)
        guard !values.isEmpty else { return result.summary }
        let total = values.reduce(0, +)

        guard config.coverageGating else {
            let expected = result.coverage.expectedBuckets
            guard expected > 0 else { return result.summary }
            return total / Double(expected)
        }
        return total / Double(values.count)
    }

    private func trend(from result: HealthResult) -> Trend? {
        Trend.build(
            from: result.buckets.compactMap { bucket in
                bucket.value.map { (date: bucket.start, value: $0) }
            },
            minimumObservations: config.trendFloorOverride ?? Trend.minimumObservations
        )
    }

    // MARK: - Budget

    /// Sections are dropped from the tail in a fixed order. A section the operation requires is
    /// never dropped — it is the answer itself.
    static let dropOrder: [SectionName] = [.limitations, .provenance, .baseline, .coverage, .comparison]

    private func applyBudget(to sections: [FactSection], operation: PlanOperation) -> ([FactSection], [SectionName], Bool) {
        var kept = sections
        var dropped: [SectionName] = []
        let protected = LayerConfig.required(for: operation)

        func total() -> Int { kept.reduce(0) { $0 + $1.tokenCount } }

        for candidate in Self.dropOrder where total() > config.tokenBudget {
            // `ablatable: false` on the section itself protects it too, which this used to
            // ignore: .limitations is first in the drop order, so a cause pack carrying nine
            // measurements over its 300-token ceiling dropped the refusal sentence — the one
            // section built with `ablatable: false` and a comment saying it must never be cut.
            guard !protected.contains(candidate),
                  let index = kept.firstIndex(where: { $0.name == candidate }),
                  kept[index].ablatable else { continue }
            kept.remove(at: index)
            dropped.append(candidate)
        }

        return (kept, dropped, total() > config.tokenBudget)
    }

    // MARK: - Phrasing

    /// "last week, 7 September to 13 September" — the registry phrase, then the resolved dates,
    /// so the narrator never has to work a date out.
    func windowPhrase(_ label: String, from: Date, to: Date) -> String {
        let cleaned = label.replacingOccurrences(of: " (default)", with: "")
        let lastDay = calendar.date(byAdding: .day, value: -1, to: to) ?? to
        return "\(cleaned), \(ValueFormatter.range(from: from, to: lastDay, calendar: calendar, referenceYear: referenceYear))"
    }

    func dayPhrase(_ date: Date) -> String {
        ValueFormatter.day(date, calendar: calendar, referenceYear: referenceYear)
    }

    func periodDates(id: String, prefix: String, from: Date, to: Date) -> [String: String] {
        let lastDay = calendar.date(byAdding: .day, value: -1, to: to) ?? to
        return [
            "\(id).\(prefix)_from": ValueFormatter.isoDate(from, calendar: calendar),
            "\(id).\(prefix)_to": ValueFormatter.isoDate(lastDay, calendar: calendar)
        ]
    }

    var referenceYear: Int {
        calendar.component(.year, from: config.referenceDate)
    }

    static func aggregateVerb(_ aggregation: Aggregation) -> String {
        switch aggregation {
        case .mean: return "averaged"
        case .sum: return "totalled"
        case .min: return "reached a low of"
        case .max: return "reached a high of"
        case .latest: return "was last"
        case .dailySeries: return "was recorded as"
        }
    }

    static func trendWord(_ direction: AnswerDirection) -> String {
        switch direction {
        case .increased: return "upward"
        case .decreased: return "downward"
        case .unchanged: return "unchanged"
        case .notApplicable: return "unchanged"
        }
    }

    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + " and " + (items.last ?? "")
        }
    }
}

// MARK: - ContextBuilder conformance

/// Drops into `makeContextBuilder(_:)` beside the three existing builders.
///
/// Reports `.factPack`, not `.semantic`: `BuiltContext.strategy` is what distinguishes this arm
/// from the original semantic builder, and conflating them would make rows from the two
/// indistinguishable in the results.
public struct FactPackContextBuilder: ContextBuilder {
    public let strategy: ContextStrategy = .factPack
    private let builder: FactPackBuilder

    public init(
        config: LayerConfig,
        counter: any TokenCounting = HeuristicTokenCounter(),
        calendar: Calendar = .current
    ) {
        self.builder = FactPackBuilder(config: config, counter: counter, calendar: calendar)
    }

    /// The protocol carries no baseline window, so packs built through it have no baseline
    /// section. Callers that want one use FactPackBuilder directly and pass the 28-day window.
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
