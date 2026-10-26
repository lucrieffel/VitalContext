// The grouped answer's sections.
//
// Every sentence here is the contract's, taken verbatim from the nine reference packs in
// `spec/examples/stratified_*.json` rather than invented, because the renderings are scored
// against those. Where the contract leaves a case undefined it is marked.
//
// Sentence order inside the stratification section is fixed and not a style choice:
//
//     1. how the groups were formed
//     2. one line per group, lowest first
//     3. highest minus lowest, with its direction word
//     4. the pattern across the groups             (CTX-26, decided on the figures AS SHOWN)
//     5. "<measure> on each day is the night that ended that morning"   (sleepNightBefore)
//     6. "heart rate includes the readings taken during exercise..."    (CTX-32)
//     7. "This shows an association only..."       (invariant I9, verbatim, always last)

import Foundation
import HealthDataKit

extension FactPackBuilder {

    /// Everything a grouped answer contributes to the pack.
    struct GroupedSections {
        let primary: FactSection
        let stratification: FactSection
        let limitations: FactSection?
    }

    /// Builds the grouped sections, or nil when the plan is not a grouped one.
    ///
    /// A plan that asks for groups but has too little data still produces sections: the
    /// stratification section says the periods were not split and why. Reporting the absence is
    /// the contract's behaviour, and it is also the honest one — silently answering about the
    /// whole window instead would look like an answer to the question that was asked.
    func groupedSections(
        plan: QueryPlan,
        primary: HealthResult,
        grouping: HealthResult?
    ) -> GroupedSections? {
        guard plan.operation == .stratifiedCompare, let spec = plan.stratifyBy else { return nil }

        // A grouped plan whose grouping series was never fetched still reports the absence.
        // Returning nil here sent the pack down the ordinary primary path instead, which
        // answered a grouped question with one overall average over the whole window — the
        // exact failure the scorecard raised, and "silently answering about the whole window
        // would look like an answer to the question asked" is this function's own contract. A
        // caller that cannot supply the second measurement now gets a pack that says the groups
        // were not formed.
        let groupingSeries = grouping ?? HealthResult(
            metric: spec.metric,
            unit: spec.metric.canonicalUnit,
            interval: primary.interval,
            summary: nil,
            buckets: [],
            coverage: Coverage(expectedBuckets: 0, observedBuckets: 0, missingDates: []),
            sourceNames: [],
            appliedNormalizationRules: []
        )

        let grain = plan.grain ?? Self.defaultGrain(forDays: plan.primary.interval.dayCount(calendar: calendar))
        let periods = GroupedPeriods.build(
            target: primary,
            grouping: groupingSeries,
            grain: grain,
            lagDays: spec.lagDays,
            calendar: calendar
        )
        let built = Stratification.build(
            periods: periods,
            target: primary.metric,
            bands: spec.bands
        )

        let excluded = periods.filter { !$0.isGroupable }

        // `n_periods` below is the count of periods that HAVE both measurements, which is what
        // the primary sentence states. In band mode that is NOT the number of periods inside
        // the groups: a period with both measurements whose grouping value falls between the
        // question's cut-offs has the data and is still outside every group, and
        // `Stratification.groupedCount` counts only the grouped ones. The two numbers differ by
        // exactly the out-of-band count, which the limitations section states separately.
        //
        // The sentence and the key agree with each other, so neither is wrong — but the answer
        // keys' `n_paired` could mean either, and compare.py maps it onto this one. Raised for
        // the team rather than silently changed, because changing the figure would make a
        // correct sentence false.
        return GroupedSections(
            primary: groupedPrimarySection(
                plan: plan, target: primary.metric, groupingMetric: groupingSeries.metric,
                grain: grain, grouped: periods.count - excluded.count, inRange: periods.count
            ),
            stratification: stratificationSection(
                target: primary.metric, groupingMetric: groupingSeries.metric,
                grain: grain, stratification: built, bandBased: spec.isBandBased
            ),
            limitations: groupedLimitationsSection(
                target: primary.metric, groupingMetric: groupingSeries.metric,
                grain: grain, excluded: excluded, grouped: built != nil,
                outsideBands: built?.outsideBandsCount
            )
        )
    }

    /// Week grain at 105 days or more, day grain below. (contract CTX-33, CTX-07)
    ///
    /// Only used when the question names no grain; a named grain is honoured and never
    /// escalated, and the window is never stretched to reach one.
    static func defaultGrain(forDays days: Int) -> PeriodGrain {
        days >= 105 ? .week : .day
    }

    // MARK: Primary

    private func groupedPrimarySection(
        plan: QueryPlan,
        target: HealthMetric,
        groupingMetric: HealthMetric,
        grain: PeriodGrain,
        grouped: Int,
        inRange: Int
    ) -> FactSection {
        let id = MetricID.id(for: target)
        let window = windowPhrase(plan.primaryLabel, from: plan.primary.start, to: plan.primary.end)
        // "Over THE past six months", as the contract renders it, but not "over the 28 July to
        // 17 August": the article belongs to the relative labels only. Every label the resolver
        // produces is either a "past N days" form, a single day, or a calendar range.
        let article = plan.primaryLabel.hasPrefix("past ") ? "the " : ""
        let periodNoun = Self.grainNoun(grain, plural: inRange != 1)
        // "1 of the 26 weeks HAS", "23 of the 26 weeks HAVE": the verb follows the first number.
        let verb = grouped == 1 ? "has" : "have"

        let sentence: String
        switch grain {
        case .day:
            sentence = "Over \(article)\(window), \(grouped) of the \(inRange) \(periodNoun) "
                + "\(verb) both \(MetricID.label(for: target)) and \(MetricID.label(for: groupingMetric))."
        case .week, .month:
            // At week or month grain the two conditions differ, so the sentence names them
            // separately: the grouping measurement on EVERY day, the target on any. (CTX-42)
            sentence = "Over \(article)\(window), \(grouped) of the \(inRange) \(periodNoun) "
                + "\(verb) \(MetricID.label(for: groupingMetric)) recorded on every day "
                + "and \(MetricID.label(for: target)) data."
        }

        return FactSection(
            name: .primary,
            content: sentence,
            values: ["\(id).n_periods": Double(grouped), "\(id).n_periods_in_range": Double(inRange)],
            dates: periodDates(id: id, prefix: "period", from: plan.primary.start, to: plan.primary.end),
            tokenCount: counter.count(sentence)
        )
    }

    // MARK: Stratification

    private func stratificationSection(
        target: HealthMetric,
        groupingMetric: HealthMetric,
        grain: PeriodGrain,
        stratification: Stratification?,
        bandBased: Bool
    ) -> FactSection {
        var lines: [String] = []
        var values: [String: Double?] = [:]
        let targetID = MetricID.id(for: target)
        let groupingID = MetricID.id(for: groupingMetric)
        let periodNoun = Self.grainNoun(grain, plural: true)
        let groupingPhrase = Self.groupingPhrase(groupingMetric, grain: grain)

        guard let groups = stratification else {
            // Below the floor. The contract's wording is the week-grain one; the day-grain
            // sentence is not specified anywhere, so it mirrors the day-grain primary sentence
            // instead of borrowing wording about days being recorded that does not apply.
            // FLAG FOR MINH: no day-grain below-floor example exists.
            let reason: String
            switch grain {
            case .day:
                reason = "too few \(periodNoun) have both \(MetricID.label(for: target)) "
                    + "and \(MetricID.label(for: groupingMetric))"
            case .week, .month:
                reason = "too few \(periodNoun) have \(MetricID.label(for: groupingMetric)) "
                    + "recorded on every day and \(MetricID.label(for: target)) data"
            }
            // "thirds" or "groups", for the same reason as the sentence above: a question that
            // named its own cut-offs was never asking for thirds.
            let sentence = "The \(periodNoun) were not split into "
                + "\(bandBased ? "groups" : "thirds"), because \(reason)."
            return FactSection(
                name: .stratification, content: sentence, values: [:],
                tokenCount: counter.count(sentence), ablatable: false
            )
        }

        // "thirds" only for actual terciles. Three NAMED BANDS are not thirds, and this used to
        // decide on the count alone, so a question naming three cut-offs was reported as having
        // been split into thirds and its groups labelled "Lowest/Middle/Highest third" — a
        // ranking the question never asked for.
        let splitWord = groups.isBandBased ? "groups" : "thirds"
        lines.append("\(Self.grainNoun(grain, plural: true, capitalised: true)) were split into "
            + "\(splitWord) by \(groupingPhrase).")

        // One line per group, lowest first.
        let labels = Self.groupLabels(count: groups.buckets.count, bandBased: groups.isBandBased)
        for (index, bucket) in groups.buckets.enumerated() {
            let number = index + 1
            values["\(targetID).bucket\(number)"] = bucket.mean
            values["\(targetID).bucket\(number).n"] = Double(bucket.count)
            values["\(groupingID).bucket\(number).min"] = bucket.groupingMin
            values["\(groupingID).bucket\(number).max"] = bucket.groupingMax

            let edges = "\(ValueFormatter.render(bucket.groupingMin, metric: groupingMetric)) to "
                + "\(ValueFormatter.render(bucket.groupingMax, metric: groupingMetric))"
                + Self.basisSuffix(groupingMetric, grain: grain)
            let count = "\(bucket.count) \(Self.grainNoun(grain, plural: bucket.count != 1))"
            let figure = ValueFormatter.render(bucket.mean, metric: target)
                + Self.basisSuffix(target, grain: grain)
            lines.append("\(labels[index]), \(edges), \(count): "
                + "\(MetricID.label(for: target)) averaged \(figure).")
        }

        values["\(targetID).delta"] = groups.delta
        let direction = Self.directionWord(groups.delta)
        lines.append("Highest minus lowest: \(ValueFormatter.delta(groups.delta, metric: target)), \(direction).")
        lines.append(Self.patternSentence(groups, target: target))

        // "Time asleep on each day is the night that ended that morning."
        //
        // Sleep is dated by the morning it ends, so at day grain a daytime measurement is being
        // grouped by the night BEFORE it. Said plainly, because a reader would otherwise assume
        // the night after. Only when the grouping metric is a sleep one and the target is not.
        if grain == .day, Self.isSleepMeasure(groupingMetric), !Self.isSleepMeasure(target) {
            lines.append("\(MetricID.sentenceLabel(for: groupingMetric)) on each day "
                + "is the night that ended that morning.")
        }

        // All-day heart rate includes the readings taken while exercising, so the association
        // can be an artefact of the measurement rather than of the person. Not for resting
        // heart rate or HRV, which the watch measures at rest. (CTX-32)
        if Self.exerciseInHeartRateApplies(target: target, grouping: groupingMetric) {
            lines.append("Heart rate includes the readings taken during exercise, so "
                + "\(periodNoun) with more activity can show a higher heart rate for that reason alone.")
        }

        // Verbatim, and last, on every grouped answer that ran. (invariant I9)
        lines.append("This shows an association only. "
            + "It does not show that one measurement caused the other.")

        let content = lines.joined(separator: " ")
        return FactSection(
            name: .stratification, content: content, values: values,
            tokenCount: counter.count(content), ablatable: false
        )
    }

    // MARK: Limitations

    private func groupedLimitationsSection(
        target: HealthMetric,
        groupingMetric: HealthMetric,
        grain: PeriodGrain,
        excluded: [GroupedPeriod],
        grouped: Bool,
        outsideBands: Int?
    ) -> FactSection? {
        var lines: [String] = []
        var values: [String: Double?] = [:]
        var dates: [String: String] = [:]
        let id = MetricID.id(for: target)

        if !excluded.isEmpty {
            values["\(id).n_periods_excluded"] = Double(excluded.count)
            let noun = Self.grainNoun(grain, plural: excluded.count != 1)
            let allMissGrouping = excluded.allSatisfy(\.missesGroupingDays)

            // The two wordings are not interchangeable: one says the grouping measurement had a
            // gap, the other that either measurement might have. (CTX-42)
            let reason: String
            if grain != .day, allMissGrouping {
                reason = "\(excluded.count) \(noun) had a day without "
                    + "\(MetricID.label(for: groupingMetric)) data and were left out"
            } else {
                reason = "\(excluded.count) \(noun) lacked one or both measurements and were left out"
            }

            // The runs are listed only when there are at most four; beyond that the sentence
            // gives the count alone and mirrors no dates, because thirty dates is not a
            // sentence anyone reads. (CTX-35)
            let runs = GroupedPeriods.runs(of: excluded, calendar: calendar)
            if runs.count <= 4 {
                let phrases = runs.map { run -> String in
                    run.from == run.to
                        ? dayPhrase(run.from)
                        : "\(dayPhrase(run.from)) to \(dayPhrase(run.to))"
                }
                for (index, run) in runs.enumerated() {
                    dates["\(id).excluded\(index + 1)_from"] = ValueFormatter.isoDate(run.from, calendar: calendar)
                    dates["\(id).excluded\(index + 1)_to"] = ValueFormatter.isoDate(run.to, calendar: calendar)
                }
                lines.append("\(reason) (\(phrases.joined(separator: "; "))).")
            } else {
                lines.append("\(reason).")
            }
        }

        // Periods that HAVE both measurements but fall in neither band the question named.
        // Not a data gap: the question asked about two bands and these days are evidence about
        // neither, so they are stated rather than swept into the nearest group.
        // FLAG FOR MINH: the contract has no sentence for this, because it has no band mode.
        if let outsideBands, outsideBands > 0 {
            let noun = Self.grainNoun(grain, plural: outsideBands != 1)
            lines.append("\(outsideBands) \(noun) fell outside both groups and were left out.")
        }

        if !grouped {
            lines.append("There were too few \(Self.grainNoun(grain, plural: true)) with data "
                + "for this, so it was not computed.")
        }

        guard !lines.isEmpty else { return nil }
        let content = lines.joined(separator: " ")
        return FactSection(
            name: .limitations, content: content, values: values, dates: dates,
            tokenCount: counter.count(content)
        )
    }

    // MARK: Wording helpers

    /// One label per group, lowest first, for any number of groups.
    ///
    /// This was a two-element array indexed by the loop counter, with "Lowest/Middle/Highest
    /// third" substituted when the count happened to be three. `StratificationSpec.bands` is a
    /// public array and the resolver already admits three bands, so four named cut-offs — a
    /// perfectly expressible question — indexed past the end and TRAPPED. Nothing in the type
    /// limited the count; only the labels did.
    ///
    /// The tercile labels are the contract's. The band labels are not: the contract has no band
    /// mode (FLAG FOR MINH), so the two-band pair is kept as it was and anything wider is
    /// numbered rather than ranked, since a named band carries no claim about being "lowest".
    static func groupLabels(count: Int, bandBased: Bool) -> [String] {
        if !bandBased && count == 3 { return ["Lowest third", "Middle third", "Highest third"] }
        if count == 2 { return ["Lower group", "Upper group"] }
        return (1...max(count, 1)).map { "Group \($0)" }
    }

    static func grainNoun(_ grain: PeriodGrain, plural: Bool, capitalised: Bool = false) -> String {
        let word: String
        switch grain {
        case .day: word = plural ? "days" : "day"
        case .week: word = plural ? "weeks" : "week"
        case .month: word = plural ? "months" : "month"
        }
        return capitalised ? word.prefix(1).uppercased() + word.dropFirst() : word
    }

    /// How the grouping measurement is described in "... were split into thirds by X".
    ///
    /// A cumulative measurement at week or month grain is ranked per recorded day rather than
    /// as a total, and the sentence says so: a week with six recorded days would otherwise
    /// rank below an identical week with seven. (R25)
    static func groupingPhrase(_ metric: HealthMetric, grain: PeriodGrain) -> String {
        GroupedPeriods.isPerRecordedDay(metric: metric, grain: grain)
            ? "\(MetricID.label(for: metric)) per recorded day"
            : MetricID.label(for: metric)
    }

    /// The " a night" or " a day" that follows a figure, naming what it is an average of.
    static func basisSuffix(_ metric: HealthMetric, grain: PeriodGrain) -> String {
        if isSleepMeasure(metric) { return " a night" }
        if GroupedPeriods.isPerRecordedDay(metric: metric, grain: grain) { return " a day" }
        return ""
    }

    /// Recorded once per night, so counted and described in nights.
    static func isSleepMeasure(_ metric: HealthMetric) -> Bool {
        MetricID.countNoun(for: metric, plural: false) == "night"
    }

    /// (display_conventions: direction_words.stratified, on the sign of highest minus lowest)
    static func directionWord(_ delta: Double) -> String {
        if delta > 0 { return "higher in the highest group" }
        if delta < 0 { return "lower in the highest group" }
        return "no difference between the groups"
    }

    static func patternSentence(_ groups: Stratification, target: HealthMetric) -> String {
        let name = MetricID.sentenceLabel(for: target)
        switch groups.pattern {
        case .up:
            return "\(name) goes up from each group to the next."
        case .down:
            return "\(name) goes down from each group to the next."
        case .neither:
            let extreme = groups.middleExtreme ?? "highest"
            return "\(name) does not go up or down steadily across the groups: "
                + "it is \(extreme) in the middle group."
        case .tie:
            return "\(name) does not go up or down steadily across the groups."
        }
    }

    /// All-day heart rate against an activity measure, either way round, at any grain.
    /// Never resting heart rate or HRV, which are measured at rest. (CTX-32)
    static func exerciseInHeartRateApplies(target: HealthMetric, grouping: HealthMetric) -> Bool {
        let activity: Set<HealthMetric> = [.exerciseTime, .workoutDuration, .stepCount, .activeEnergy]
        return (target == .heartRate && activity.contains(grouping))
            || (grouping == .heartRate && activity.contains(target))
    }
}

extension DateInterval {
    /// Whole days spanned, in the given calendar. `end` is exclusive, as it is everywhere here.
    func dayCount(calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}
