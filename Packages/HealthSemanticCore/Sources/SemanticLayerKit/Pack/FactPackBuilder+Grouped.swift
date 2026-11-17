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

        // Weekdays against weekends needs no second series and reads nothing from one, so it
        // takes its own path rather than threading "there is no grouping metric" through every
        // sentence below. (CTX-46)
        if spec.dayOfWeek { return dayOfWeekSections(plan: plan, primary: primary) }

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
                grain: grain, stratification: built, bandBased: spec.isBandBased,
                lagDays: spec.lagDays
            ),
            limitations: groupedLimitationsSection(
                target: primary.metric, groupingMetric: groupingSeries.metric,
                grain: grain, excluded: excluded, stratification: built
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

    // MARK: Weekdays against weekends (contract CTX-46)

    /// The three sections for a question that compares one measurement across the calendar.
    ///
    /// Always at day grain, and always two groups, so none of the tercile path's machinery
    /// applies: there is no grouping measurement to rank by, no group edges to report, no
    /// pattern across three groups, and — the one that would be wrong rather than merely absent
    /// — no association-only sentence. That sentence exists because a tercile split invites a
    /// causal reading of one measurement against another. Weekdays and weekends are days of the
    /// calendar, and "this shows an association only" about the days of the week says nothing.
    ///
    /// `delta` runs weekends minus weekdays, not highest minus lowest.
    func dayOfWeekSections(plan: QueryPlan, primary: HealthResult) -> GroupedSections {
        let target = primary.metric
        let id = MetricID.id(for: target)
        let periods = GroupedPeriods.dailyPeriods(target: primary, calendar: calendar)
        let groups = Stratification.buildDayOfWeek(
            periods: periods, target: target, calendar: calendar
        )

        let inRange = periods.count
        let recorded = groups?.groupedCount ?? periods.count { $0.target != nil }
        let noun = MetricID.countNoun(for: target, plural: inRange != 1)

        // "Over the past 182 days, 178 of the 182 nights have time asleep data." The window
        // prefix is not in CTX-46's template, which gives the sentence from "{n}" — but every
        // other primary section in the pack opens with it, and the window has to be stated
        // somewhere for the figures to mean anything.
        let window = windowPhrase(plan.primaryLabel, from: plan.primary.start, to: plan.primary.end)
        let article = plan.primaryLabel.hasPrefix("past ") ? "the " : ""
        let verb = recorded == 1 ? "has" : "have"
        let primarySentence = "Over \(article)\(window), \(recorded) of the \(inRange) \(noun) "
            + "\(verb) \(MetricID.label(for: target)) data."

        return GroupedSections(
            primary: FactSection(
                name: .primary,
                content: primarySentence,
                values: [
                    "\(id).n_periods": Double(recorded),
                    "\(id).n_periods_in_range": Double(inRange)
                ],
                dates: periodDates(id: id, prefix: "period",
                                   from: plan.primary.start, to: plan.primary.end),
                tokenCount: counter.count(primarySentence)
            ),
            stratification: dayOfWeekStratificationSection(target: target, groups: groups),
            limitations: dayOfWeekLimitationsSection(target: target, groups: groups)
        )
    }

    private func dayOfWeekStratificationSection(
        target: HealthMetric,
        groups: Stratification?
    ) -> FactSection {
        let id = MetricID.id(for: target)
        let measure = MetricID.label(for: target)

        guard let groups, groups.buckets.count == 2 else {
            let sentence = "Weekdays and weekends were not compared, because too few "
                + "\(MetricID.countNoun(for: target, plural: true)) in one of them have "
                + "\(measure) data."
            return FactSection(
                name: .stratification, content: sentence, values: [:],
                tokenCount: counter.count(sentence), ablatable: false
            )
        }

        var lines: [String] = []
        var values: [String: Double?] = [:]

        for (index, bucket) in groups.buckets.enumerated() {
            let number = index + 1
            let inWindow = bucket.daysInWindow ?? bucket.count
            values["\(id).bucket\(number)"] = bucket.mean
            values["\(id).bucket\(number).n"] = Double(bucket.count)
            values["\(id).bucket\(number).n_in_period"] = Double(inWindow)
            lines.append("\(Self.dayOfWeekLabels[index]), \(bucket.count) of \(inWindow) "
                + "\(MetricID.countNoun(for: target, plural: inWindow != 1)): "
                + "\(measure) averaged \(ValueFormatter.render(bucket.mean, metric: target)).")
        }

        // A group recorded on less than half its days gives its figure but not a difference,
        // exactly as a two-period compare does: the difference would rest on whichever days
        // happened to be worn. (CTX-46 `coverage`, CTX-22)
        if groups.deltaIsWithheld {
            values.updateValue(nil, forKey: "\(id).delta")
        } else {
            values["\(id).delta"] = groups.delta
            lines.append("Weekends minus weekdays: "
                + "\(ValueFormatter.delta(groups.delta, metric: target)), "
                + "\(Self.dayOfWeekDirection(groups.delta, metric: target)).")
        }

        // Sleep is dated by the morning it ends, so which nights count as the weekend is not
        // obvious and the contract says it outright rather than leaving the reader to assume
        // Friday and Saturday nights. (CTX-46 `sleep`)
        if Self.isSleepMeasure(target) {
            lines.append("\(MetricID.sentenceLabel(for: target)) on each day is the night that "
                + "ended that morning, so a weekend night is one that ended on a Saturday or "
                + "Sunday morning.")
        }

        let content = lines.joined(separator: " ")
        return FactSection(
            name: .stratification, content: content, values: values,
            tokenCount: counter.count(content), ablatable: false
        )
    }

    private func dayOfWeekLimitationsSection(
        target: HealthMetric,
        groups: Stratification?
    ) -> FactSection? {
        var lines: [String] = []

        if let groups, groups.coverageTooLowToCompare {
            lines.append("At least one period has too little data to compare, so no difference "
                + "or direction is given.")
        }
        if groups == nil {
            lines.append("There were too few \(MetricID.countNoun(for: target, plural: true)) "
                + "with data for this, so it was not computed.")
        }

        guard !lines.isEmpty else { return nil }
        let content = lines.joined(separator: " ")
        return FactSection(
            name: .limitations, content: content, values: [:],
            tokenCount: counter.count(content)
        )
    }

    /// The direction of weekends minus weekdays.
    ///
    /// A bedtime moves later or earlier, not higher or lower: "+2h00m, higher on weekends"
    /// about a time of day reads as a quantity of bedtime. The answer key for VC-004 says
    /// "120.1 minutes later". (CTX-46, display_conventions on clock times)
    static func dayOfWeekDirection(_ delta: Double, metric: HealthMetric) -> String {
        if delta == 0 { return "no difference between weekdays and weekends" }
        if metric == .sleepOnsetTime {
            return delta > 0 ? "later on weekends" : "earlier on weekends"
        }
        return delta > 0 ? "higher on weekends" : "lower on weekends"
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
        bandBased: Bool,
        lagDays: Int
    ) -> FactSection {
        var lines: [String] = []
        var values: [String: Double?] = [:]
        let targetID = MetricID.id(for: target)
        let groupingID = MetricID.id(for: groupingMetric)
        let periodNoun = Self.grainNoun(grain, plural: true)
        let groupingPhrase = Self.groupingPhrase(groupingMetric, grain: grain)

        guard let groups = stratification else {
            // Below the floor. Three sentences now, one per mode, all three the contract's:
            // CTX-42's `below_floor` gained a day-grain wording (the day-grain case this used to
            // mirror by hand) and a bands wording, which says the groups were not COMPARED
            // rather than not split — a question that named its own cut-offs did not ask for a
            // split, so "not split into groups" described something it never wanted.
            let sentence: String
            if bandBased {
                sentence = "The groups were not compared, because too few \(periodNoun) "
                    + "fall in each group."
            } else {
                let reason: String
                switch grain {
                case .day:
                    reason = "too few \(periodNoun) have both \(MetricID.label(for: target)) "
                        + "and \(MetricID.label(for: groupingMetric))"
                case .week, .month:
                    reason = "too few \(periodNoun) have \(MetricID.label(for: groupingMetric)) "
                        + "recorded on every day and \(MetricID.label(for: target)) data"
                }
                sentence = "The \(periodNoun) were not split into thirds, because \(reason)."
            }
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

        // One line per group the QUESTION named, in the question's own order, whether or not
        // each one carries a figure. Keyed and labelled by the group's position among the named
        // bands rather than by this loop's counter: with two bands and the upper one empty, the
        // surviving group is still the question's FIRST, and numbering around the gap would have
        // mirrored the lower group's figure as `bucket1` in one question and `bucket2` in
        // another with the same wording.
        let labels = Self.groupLabels(count: groups.namedGroupCount, bandBased: groups.isBandBased)
        var bucketByGroup: [Int: Stratification.Bucket] = [:]
        for (slot, bucket) in groups.buckets.enumerated() {
            bucketByGroup[groups.bucketBandIndices[slot]] = bucket
        }
        let shortByGroup = Dictionary(
            uniqueKeysWithValues: groups.shortGroups.map { ($0.bandIndex, $0) }
        )

        for index in 0..<groups.namedGroupCount {
            let number = index + 1
            guard let bucket = bucketByGroup[index] else {
                // A named group with too few periods to have a figure. Stated, with its count,
                // and its figure mirrored as an explicit null — "we looked and will not give a
                // figure" rather than "we never looked". The group that DOES have one is still
                // reported below, which is the whole of the fix. (one_sided, extended to groups)
                guard let missing = shortByGroup[index] else { continue }
                values.updateValue(nil, forKey: "\(targetID).bucket\(number)")
                values["\(targetID).bucket\(number).n"] = Double(missing.count)
                let noun = Self.grainNoun(grain, plural: missing.count != 1)
                lines.append(missing.count == 0
                    ? "\(labels[index]): no \(Self.grainNoun(grain, plural: true)) fall in it."
                    : "\(labels[index]), \(missing.count) \(noun): too few to give a figure, "
                        + "which needs at least \(Stratification.minimumPerBucket).")
                continue
            }
            values["\(targetID).bucket\(number)"] = bucket.mean
            values["\(targetID).bucket\(number).n"] = Double(bucket.count)
            // A group's edges are the grouping measurement's observed range, so they exist in
            // both of this path's modes. Unwrapped rather than forced because the type now
            // admits a group with none — day-of-week groups, which never reach here.
            let count = "\(bucket.count) \(Self.grainNoun(grain, plural: bucket.count != 1))"
            let figure = ValueFormatter.render(bucket.mean, metric: target)
                + Self.basisSuffix(target, grain: grain)
            if let low = bucket.groupingMin, let high = bucket.groupingMax {
                values["\(groupingID).bucket\(number).min"] = low
                values["\(groupingID).bucket\(number).max"] = high
                let edges = "\(ValueFormatter.render(low, metric: groupingMetric)) to "
                    + "\(ValueFormatter.render(high, metric: groupingMetric))"
                    + Self.basisSuffix(groupingMetric, grain: grain)
                lines.append("\(labels[index]), \(edges), \(count): "
                    + "\(MetricID.label(for: target)) averaged \(figure).")
            } else {
                lines.append("\(labels[index]), \(count): "
                    + "\(MetricID.label(for: target)) averaged \(figure).")
            }
        }

        // The floor the short sentence quotes, mirrored so a verifier can check the number in
        // the prose rather than trust it. (CTX-48)
        //
        // Only when a short band actually holds periods. An empty band's sentence states no
        // number at all — "Upper group: no days fall in it" — so it mirrors none, and
        // `stratified_bands_empty_group` carries no `min_per_bucket` where
        // `stratified_bands_short_group` does. `shortGroups` is empty on the tercile path by
        // construction, so this is a bands-only key without needing to ask whether it is.
        if groups.shortGroups.contains(where: { $0.count > 0 }) {
            values["\(targetID).min_per_bucket"] = Double(Stratification.minimumPerBucket)
        }

        // A difference needs two groups with figures. When one of the question's groups has
        // none, the figure that does exist stands and the difference is withheld — mirrored as
        // an explicit null, with the limitations section saying which group and why. This is the
        // same treatment the day-of-week path already gives a thinly recorded group, and the
        // same the contract gives a one-sided compare.
        if groups.deltaIsWithheld {
            values.updateValue(nil, forKey: "\(targetID).delta")
        } else {
            values["\(targetID).delta"] = groups.delta
            let direction = Self.directionWord(groups.delta, metric: target)
            lines.append("Highest minus lowest: \(ValueFormatter.delta(groups.delta, metric: target)), \(direction).")
        }
        // The pattern is a statement about a shape across THREE groups: "goes up from each
        // group to the next" says nothing a two-group difference has not already said, and with
        // two named bands the contract asks for the difference and its direction only.
        // (CTX-26, CTX-45 `pattern`)
        if groups.buckets.count >= 3 {
            lines.append(Self.patternSentence(groups, target: target))
        }

        // "Time asleep on each day is the night that ended that morning."
        //
        // Sleep is dated by the morning it ends, so at day grain a daytime measurement is being
        // grouped by the night BEFORE it. Said plainly, because a reader would otherwise assume
        // the night after. Only when the grouping metric is a sleep one and the target is not.
        if grain == .day, Self.isSleepMeasure(groupingMetric), !Self.isSleepMeasure(target) {
            lines.append("\(MetricID.sentenceLabel(for: groupingMetric)) on each day "
                + "is the night that ended that morning.")
        }

        // The mirror of the sentence above, for a question that groups a NIGHT by the day
        // before it: "compare my average sleep duration on nights following days with at least
        // 30 minutes of recorded exercise".
        //
        // The layer pairs these correctly — that is what `lagDays: -1` is — but said nothing,
        // and the model then described the pairing as same-day and would not stand behind
        // figures that were right. (VC-005 SET-03-Q2; round-3 scorecard row 77)
        //
        // FLAG FOR MINH: `operations.stratifiedCompare.grain.pairing` has no sentence for this
        // shape because it routes it to clarify instead, on the grounds that "the data cannot
        // yet line up exercise on a day with the night that follows". It can now, and a question
        // that says "nights following days" has already said which night, so there is nothing to
        // clarify. The wording below follows sleepNightBefore's pattern and needs ratifying.
        if grain == .day, lagDays == -1, Self.isSleepMeasure(target),
           !Self.isSleepMeasure(groupingMetric) {
            lines.append("\(MetricID.sentenceLabel(for: target)) on each night is paired with "
                + "\(MetricID.label(for: groupingMetric)) on the day before it.")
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
        stratification: Stratification?
    ) -> FactSection? {
        let grouped = stratification != nil
        let outsideBands = stratification?.outsideBandsCount
        let thinPeriods = stratification?.thinPeriodCount ?? 0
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
        //
        // Both the sentence and the key are the contract's now. The sentence was mine — "fell
        // outside both groups", which silently assumed two — and CTX-45 words it for any number
        // of bands. The key was emitted nowhere at all: the figure was stated in prose and
        // mirrored by nothing, so no verifier could check it. (CTX-45 `outside`)
        if let outsideBands, outsideBands > 0 {
            values["\(id).n_periods_outside"] = Double(outsideBands)
            let noun = Self.grainNoun(grain, plural: outsideBands != 1)
            lines.append("\(outsideBands) \(noun) fell outside the groups the question names "
                + "and were left out.")
        }

        // Grouped periods whose target is recorded on less than half their days. (CTX-42,
        // guard thinPeriods; Round2 item 5, which could not be implemented while the contract
        // gave two readings of what it counted.)
        if thinPeriods > 0 {
            values["\(id).n_periods_thin"] = Double(thinPeriods)
            lines.append("\(thinPeriods) \(Self.grainNoun(grain, plural: thinPeriods != 1)) "
                + "in the window were under half recorded.")
        }

        // A named group the question asked about that cannot carry a figure, and so why no
        // difference is given. Named, with its count, instead of the old blanket "too few
        // periods have both measurements" — which for VC-003's bedtime question was simply
        // false: all 400 nights have both a bedtime and a time asleep, and the group that was
        // empty was empty because nobody went to bed after 5 a.m.
        //
        // Proposed wording for CTX-45 `one_sided`, modelled on compareWindowEmpty. The figures
        // it refers to are in the stratification section; this says what is missing and why.
        if let stratification, !stratification.shortGroups.isEmpty {
            let labels = Self.groupLabels(
                count: stratification.namedGroupCount, bandBased: stratification.isBandBased
            )
            // The count THIS section states, mirrored on the band it belongs to. Separate from
            // the stratification section's `bucketN.n` because the two sections are ablatable
            // independently: a reader given only limitations still has the number its sentence
            // quotes. An empty band's reason states no number — "no days fall in the upper
            // group" — so it mirrors nothing. (CTX-48 `limitations`)
            for short in stratification.shortGroups where short.count > 0 {
                values["\(id).bucket\(short.bandIndex + 1).n_short"] = Double(short.count)
            }
            let phrases = stratification.shortGroups.map { short -> String in
                let noun = Self.grainNoun(grain, plural: short.count != 1)
                let name = labels[short.bandIndex].lowercased()
                return short.count == 0
                    ? "no \(Self.grainNoun(grain, plural: true)) fall in the \(name)"
                    : "the \(name) holds only \(short.count) \(noun)"
            }
            lines.append("\(Self.sentenceCased(Self.list(phrases))), so no difference between "
                + "the groups is given.")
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
    /// Both sets of labels are the contract's now. CTX-45 ratified "Lower group" and "Upper
    /// group" and settled the three-band case as "Middle group" between them — where this used
    /// to number them ("Group 1", "Group 2", "Group 3") on the reasoning that a named band
    /// carries no claim about being lowest. The bands are sorted by where they start, so the
    /// ordering the labels claim is one the question itself gave.
    static func groupLabels(count: Int, bandBased: Bool) -> [String] {
        if !bandBased && count == 3 { return ["Lowest third", "Middle third", "Highest third"] }
        if count == 2 { return ["Lower group", "Upper group"] }
        if count == 3 { return ["Lower group", "Middle group", "Upper group"] }
        return (1...max(count, 1)).map { "Group \($0)" }
    }

    /// Weekdays first, then weekends: `bucket1` and `bucket2`. (CTX-46 `labels`)
    static let dayOfWeekLabels = ["Weekdays", "Weekends"]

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
    ///
    /// On the difference AS SHOWN: a gap that rounds away at the metric's precision is no
    /// difference, and `ValueFormatter.delta` already renders it with no numeral, so without
    /// this the line read "less than a tenth of a beat per minute, higher in the highest group".
    /// (sub_precision, CTX-36)
    static func directionWord(_ delta: Double, metric: HealthMetric) -> String {
        let shown = ValueFormatter.shownDelta(delta, metric: metric)
        if shown > 0 { return "higher in the highest group" }
        if shown < 0 { return "lower in the highest group" }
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
