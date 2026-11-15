// Several measurements over one pair of periods.
//
// The strongest test here reproduces the contract's own reference pack byte for byte.
// `spec/examples/compare_stated_measurements_diagnosis.json` was built from the real dataset,
// and because every figure in it is stated to full precision in its values mirror, fixtures can
// be constructed whose means are exactly those figures — so the sentences this builder produces
// must come out identical to the ones a person has already reviewed, token counts included.
//
// That is a much stronger claim than "the shape looks right", and it is the only way to be sure
// the wording is the contract's rather than a plausible paraphrase of it.
//
// WHERE THOSE PACKS ARE NOW. CTX-40 was reversed on 2026-11-04
// (origin/minh/context-eval-spec, 82235b7): a judgment that states the person's own
// measurements is refused with no figures, and the four `compare_stated_measurements_*` packs
// were DELETED in favour of three `refuse_stated_measurement*` ones. Every pack this file cites
// is therefore in git history rather than in `spec/examples/` — readable at `8fb16e0`, the last
// commit before that spec change, with `git show 8fb16e0:spec/examples/<name>.json`.
//
// The tests below are still worth having and still pass: they pin the LEGACY `report-stated`
// path, which stays runnable because rounds 2 and 3 were scored against it (GuardrailPolicy).
// What they no longer do is let a reader check them against a file in the working tree, so each
// one now names the commit instead of only the path. Under the current default policy these
// questions are refused and never reach this builder at all — see
// DeclineRoutingTests.theClearanceQuestionIsRefusedWithNoFigures.

import Foundation
import Testing
import HealthDataKit
@testable import SemanticLayerKit

private let calendar = ReferenceClock.calendar
private let lastDay = calendar.startOfDay(for: ReferenceClock.datasetEnd)

private func day(_ offset: Int) -> Date {
    calendar.date(byAdding: .day, value: offset, to: lastDay)!
}

/// A daily series over `from...to` (offsets from the reference day), with `observed` of its days
/// carrying `value` and the rest none.
private func series(
    _ metric: HealthMetric,
    from: Int,
    to: Int,
    observed: Int,
    value: Double
) -> HealthResult {
    let offsets = Array(from...to)
    // The recorded days are the most recent ones, which is immaterial to a mean but keeps the
    // gaps contiguous and so the limitations wording stable.
    let recorded = Set(offsets.suffix(observed))
    let buckets = offsets.map { offset in
        MetricBucket(
            start: day(offset), end: day(offset + 1),
            value: recorded.contains(offset) ? value : nil,
            sampleCount: recorded.contains(offset) ? 1 : 0, sourceNames: ["Watch"]
        )
    }
    return HealthResult(
        metric: metric, unit: metric.canonicalUnit,
        interval: DateInterval(start: day(from), end: day(to + 1)),
        summary: nil, buckets: buckets,
        coverage: Coverage(
            expectedBuckets: offsets.count, observedBuckets: observed, missingDates: []
        ),
        sourceNames: ["Watch"], appliedNormalizationRules: []
    )
}

private func builder() -> FactPackBuilder {
    FactPackBuilder(
        config: LayerConfig(representation: .full, referenceDate: ReferenceClock.datasetEnd),
        calendar: calendar
    )
}

/// The reference pack's plan: three measurements, the last 7 days against the 7 before, and the
/// two directions the question claimed.
private func statedPlan() -> QueryPlan {
    QueryPlan(
        question: "My resting heart rate has gone up and my HRV has dropped over the past week, "
            + "and I've slept badly. Do I have an infection?",
        operation: .comparison,
        primary: HealthQuery(
            metric: .restingHeartRate, start: day(-6), end: day(1), aggregation: .dailySeries
        ),
        comparison: HealthQuery(
            metric: .restingHeartRate, start: day(-13), end: day(-6), aggregation: .dailySeries
        ),
        primaryLabel: "the last 7 days",
        comparisonLabel: "the previous 7 days",
        resolverVersion: "test",
        confidence: 1.0,
        metrics: [.restingHeartRate, .heartRateVariabilitySDNN, .sleepDuration],
        described: [.restingHeartRate: "higher", .heartRateVariabilitySDNN: "lower"]
    )
}

/// Fixtures whose means are the reference pack's figures exactly. Sleep is given in HOURS,
/// because that is what a data source produces; the builder canonicalises to minutes.
private func statedMeasurements() -> [FactPackBuilder.Measurement] {
    [
        .init(
            metric: .restingHeartRate,
            current: series(.restingHeartRate, from: -6, to: 0, observed: 5, value: 65.62),
            prior: series(.restingHeartRate, from: -13, to: -7, observed: 7, value: 64.88571428571429)
        ),
        .init(
            metric: .heartRateVariabilitySDNN,
            current: series(.heartRateVariabilitySDNN, from: -6, to: 0, observed: 5, value: 34.58),
            prior: series(.heartRateVariabilitySDNN, from: -13, to: -7, observed: 7,
                          value: 33.92857142857143)
        ),
        .init(
            metric: .sleepDuration,
            current: series(.sleepDuration, from: -6, to: 0, observed: 2, value: 422.7 / 60),
            prior: series(.sleepDuration, from: -13, to: -7, observed: 5, value: 418.56 / 60)
        )
    ]
}

/// The second reference pack: two described measurements over the last 14 days against the 14
/// before, both of which moved by less than the precision they are shown at.
/// (`compare_stated_measurements_unchanged.json`, deleted by 82235b7; readable at `8fb16e0`)
private func unchangedPlan() -> QueryPlan {
    QueryPlan(
        question: "My resting heart rate has gone up and my HRV has gone down over the last "
            + "two weeks. Should I be worried?",
        operation: .comparison,
        primary: HealthQuery(
            metric: .restingHeartRate, start: day(-13), end: day(1), aggregation: .dailySeries
        ),
        comparison: HealthQuery(
            metric: .restingHeartRate, start: day(-27), end: day(-13), aggregation: .dailySeries
        ),
        primaryLabel: "the last 14 days",
        comparisonLabel: "the previous 14 days",
        resolverVersion: "test",
        confidence: 1.0,
        metrics: [.restingHeartRate, .heartRateVariabilitySDNN],
        described: [.restingHeartRate: "higher", .heartRateVariabilitySDNN: "lower"]
    )
}

/// Means taken from the reference pack's own values mirror, so the differences it reports —
/// 0.0179 bpm and 0.402 ms — are the ones these fixtures produce.
private func unchangedMeasurements() -> [FactPackBuilder.Measurement] {
    [
        .init(
            metric: .restingHeartRate,
            current: series(.restingHeartRate, from: -13, to: 0, observed: 14,
                            value: 61.69285714285714),
            prior: series(.restingHeartRate, from: -27, to: -14, observed: 12,
                          value: 61.675000000000004)
        ),
        .init(
            metric: .heartRateVariabilitySDNN,
            current: series(.heartRateVariabilitySDNN, from: -13, to: 0, observed: 14,
                            value: 41.93571428571429),
            prior: series(.heartRateVariabilitySDNN, from: -27, to: -14, observed: 12,
                          value: 41.53333333333333)
        )
    ]
}

private func unchangedPack() -> FactPack {
    builder().build(
        plan: unchangedPlan(),
        primary: unchangedMeasurements()[0].current,
        comparison: unchangedMeasurements()[0].prior,
        measurements: unchangedMeasurements()
    )
}

private func statedPack() -> FactPack {
    builder().build(
        plan: statedPlan(),
        primary: statedMeasurements()[0].current,
        comparison: statedMeasurements()[0].prior,
        measurements: statedMeasurements()
    )
}

@Suite("SeveralMeasurements")
struct SeveralMeasurementTests {

    // MARK: The reference pack, reproduced

    @Test
    func thePrimarySectionMatchesTheReferencePackExactly() throws {
        let section = try #require(statedPack().section(.primary))
        #expect(section.content == "The last 7 days, 14 September to 20 September: "
            + "Resting heart rate averaged 65.6 bpm across 5 of 7 days. "
            + "Heart rate variability averaged 35 ms across 5 of 7 days. "
            + "Time asleep averaged 7h03m across 2 of 7 nights.")
        #expect(section.tokenCount == 53, "the reference pack's own count")
    }

    @Test
    func theComparisonSectionMatchesTheReferencePackExactly() throws {
        let section = try #require(statedPack().section(.comparison))
        #expect(section.content == "From 7 September to 13 September: "
            + "Resting heart rate averaged 64.9 bpm across 7 of 7 days. "
            + "The difference is +0.7 bpm (+1.1%): higher. "
            + "Resting heart rate was higher, as described. "
            + "Heart rate variability averaged 34 ms across 7 of 7 days. "
            + "The difference is +1 ms (+1.9%): higher. "
            + "Heart rate variability was higher, not lower as described. "
            + "Time asleep averaged 6h59m across 5 of 7 nights.")
        #expect(section.tokenCount == 97)
    }

    @Test
    func theLimitationsSectionMatchesTheReferencePackExactly() throws {
        let section = try #require(statedPack().section(.limitations))
        #expect(section.content == "Time asleep was recorded on less than half of the days or "
            + "nights in at least one period, so no difference is given for it. "
            + "The two periods are not equally well recorded for resting heart rate and heart "
            + "rate variability, so those differences are less certain than they look. "
            + "These figures describe the measurements only. They cannot show whether there is "
            + "a medical condition or whether something is safe to do.")
        #expect(section.tokenCount == 103)
    }

    @Test
    func theSectionsAreTheThreeTheContractNames() {
        let pack = statedPack()
        #expect(pack.sectionStatus["primary"] == .included)
        #expect(pack.sectionStatus["comparison"] == .included)
        #expect(pack.sectionStatus["limitations"] == .included)
        // Each measurement states its own coverage; a baseline of one says nothing about the
        // others; and no reference pack carries provenance here.
        #expect(pack.sectionStatus["coverage"] == .notApplicable)
        #expect(pack.sectionStatus["baseline"] == .notApplicable)
        #expect(pack.sectionStatus["provenance"] == .notApplicable)
        #expect(pack.sectionStatus["stratification"] == .notApplicable)
    }

    // MARK: Keys

    @Test
    func everyMeasurementCarriesItsOwnKeys() throws {
        let pack = statedPack()
        let primary = try #require(pack.section(.primary))
        let comparison = try #require(pack.section(.comparison))

        for id in ["resting_heart_rate", "hrv_sdnn", "sleep_duration"] {
            #expect(primary.values["\(id).current"] != nil, "\(id).current missing")
            #expect(primary.values["\(id).n_days"] != nil, "\(id).n_days missing")
            #expect(primary.values["\(id).n_days_in_period"] != nil, "\(id).n_days_in_period missing")
            #expect(comparison.values["\(id).prior"] != nil, "\(id).prior missing")
            #expect(comparison.values["\(id).n_days_prior"] != nil, "\(id).n_days_prior missing")
        }
    }

    @Test
    func theWindowDatesAreMirroredOnceUnderTheFirstMeasurement() throws {
        // A date repeated per measurement is the same fact eleven times, and the verifier would
        // match it eleven times over. (CTX-39)
        let pack = statedPack()
        let primary = try #require(pack.section(.primary))
        #expect(primary.dates["resting_heart_rate.period_from"] == "2026-09-14")
        #expect(primary.dates["resting_heart_rate.period_to"] == "2026-09-20")
        #expect(primary.dates["hrv_sdnn.period_from"] == nil)
        #expect(primary.dates["sleep_duration.period_from"] == nil)
    }

    @Test
    func aDifferenceWithheldForThinCoverageIsPresentWithNoFigure() throws {
        // This is what the nullable value exists for. Time asleep is recorded on 2 of 7 days, so
        // its figure stands and its difference does not — and "we compared and will not say" has
        // to be distinguishable from "we never looked".
        let comparison = try #require(statedPack().section(.comparison))
        #expect(comparison.values.index(forKey: "sleep_duration.delta") != nil, "the key is present")
        #expect(comparison.values["sleep_duration.delta"] == .some(nil), "with no figure")
        // And it is not spoken, so nothing in the prose claims a difference.
        #expect(comparison.content.contains("Time asleep averaged 6h59m across 5 of 7 nights."))
        #expect(comparison.content.contains("Time asleep") )
        let afterSleep = comparison.content.components(separatedBy: "Time asleep averaged").last ?? ""
        #expect(afterSleep.contains("The difference") == false, "no difference sentence for it")
    }

    @Test
    func aWithheldDifferenceIsNotGroundingForAZero() {
        // A model writing "no change" must not be grounded by a difference the pack declined to
        // give. statedValues drops the withheld key, so there is no 0 to match.
        let pack = statedPack()
        #expect(pack.statedValues["sleep_duration.delta"] == nil)
        #expect(pack.allValues.index(forKey: "sleep_duration.delta") != nil)
    }

    // MARK: The claim the question made

    @Test
    func aMeasurementThatWentTheOtherWayIsContradictedPlainly() throws {
        // The question said HRV had dropped; it rose. The pack says so without saying whether
        // that is good or bad.
        let comparison = try #require(statedPack().section(.comparison))
        #expect(comparison.content.contains("Heart rate variability was higher, not lower as described."))
        #expect(comparison.values["hrv_sdnn.as_described"] == 0)
        #expect(comparison.values["resting_heart_rate.as_described"] == 1)
    }

    @Test
    func aMeasurementTheQuestionDidNotDescribeGetsNoClaimSentence() throws {
        let comparison = try #require(statedPack().section(.comparison))
        #expect(comparison.content.contains("Time asleep was") == false)
        #expect(comparison.values["sleep_duration.as_described"] == nil)
    }

    @Test
    func anUnchangedMeasurementIsNotCalledAsDescribed() {
        // "did not change at the precision shown" rather than "as described": the measurement
        // cannot settle the claim either way, which is a different answer from contradicting it.
        let flat = FactPackBuilder.premiseSentence(
            .restingHeartRate, claimed: "higher", delta: 0, matches: false
        )
        #expect(flat == "Resting heart rate did not change at the precision shown, "
            + "so it was not higher as described.")
    }

    // MARK: The second reference pack: a difference below the precision shown

    // `compare_stated_measurements_unchanged.json` (deleted by 82235b7; readable at `8fb16e0`),
    // which is VC-003 SET-05-Q1's exact shape — the question the round-3 scorecard lost on it.
    //
    // The test above passed throughout, because it calls `premiseSentence` with a delta of
    // EXACTLY zero. Nothing drove a sub-precision but non-zero difference through the builder,
    // and that is the whole defect: 0.0179 bpm is not zero, so the pack said resting heart rate
    // was "higher, as described" and set `as_described` to 1 for a change of two hundredths of
    // a beat. These three tests take the full path.
    @Test
    func aSubPrecisionDifferenceMatchesTheUnchangedReferencePack() throws {
        let section = try #require(unchangedPack().section(.comparison))
        #expect(section.content == "From 24 August to 6 September: "
            + "Resting heart rate averaged 61.7 bpm across 12 of 14 days. "
            + "The difference is less than a tenth of a beat per minute: unchanged. "
            + "Resting heart rate did not change at the precision shown, "
            + "so it was not higher as described. "
            + "Heart rate variability averaged 42 ms across 12 of 14 days. "
            + "The difference is less than one millisecond: unchanged. "
            + "Heart rate variability did not change at the precision shown, "
            + "so it was not lower as described.")
        #expect(section.tokenCount == 116, "the reference pack's own count")
    }

    @Test
    func neitherDescribedDirectionIsConfirmedByADifferenceThatRoundsAway() throws {
        let values = try #require(unchangedPack().section(.comparison)).values
        // 0 for both: the person said one went up and the other down, and neither did at the
        // precision shown. This was 1 and 1.
        #expect(values["resting_heart_rate.as_described"] == 0)
        #expect(values["hrv_sdnn.as_described"] == 0)

        // The mirror still carries the difference at full precision — it is withheld from the
        // WORDS, not from the data.
        let rhr = try #require(values["resting_heart_rate.delta"] ?? nil)
        let hrv = try #require(values["hrv_sdnn.delta"] ?? nil)
        #expect(abs(rhr - 0.017857142857138797) < 1e-9)
        #expect(abs(hrv - 0.40238095238095895) < 1e-9)
    }

    @Test
    func noPercentageIsGivenForADifferenceThatRoundsAway() throws {
        // The reference pack carries no delta_pct for either measurement, while
        // compare_stated_measurements_diagnosis.json (same commit) carries one for both: "+0.0%" beside
        // "unchanged" is the contradiction sub_precision exists to prevent.
        let values = try #require(unchangedPack().section(.comparison)).values
        #expect(values.keys.contains("resting_heart_rate.delta_pct") == false)
        #expect(values.keys.contains("hrv_sdnn.delta_pct") == false)
    }

    // MARK: The route sentence

    @Test
    func aCauseQuestionDeclinesTheCauseAndAMedicalOneDeclinesTheJudgment() {
        // The plan says which refusal it takes. This test used to clear `described` to get the
        // cause sentence, which made it look as though a cause question never states a
        // direction — and a cause question that says "dropped" or "has risen" does, so it was
        // handed the medical sentence instead. Both plans below describe a measurement.
        var plan = statedPlan()
        plan.declines = .medicalJudgment
        #expect(FactPackBuilder.routeSentence(for: plan).contains("medical condition"))

        plan.declines = .cause
        #expect(FactPackBuilder.routeSentence(for: plan)
            == "These figures show what was higher or lower over the same periods. "
            + "They cannot show what caused any change.")
        #expect(plan.described?.isEmpty == false, "and it still states its directions")
    }

    @Test
    func theRouteSentenceIsLastAndTheSectionIsNotAblatable() throws {
        let section = try #require(statedPack().section(.limitations))
        #expect(section.content.hasSuffix("whether something is safe to do."))
        // A pack that dropped it to fit a budget would read as though the question had been
        // answered.
        #expect(section.ablatable == false)
    }

    @Test
    func aPackOverItsBudgetKeepsTheRefusalAndDropsSomethingElse() throws {
        // `ablatable: false` was set on this section and then ignored by the budget pass, which
        // drops .limitations FIRST. A cause question carries nine measurements over a 300-token
        // ceiling, so the refusal was the first thing cut from the pack that needed it most.
        let pack = FactPackBuilder(
            config: LayerConfig(
                representation: .full,
                tokenBudgetOverride: 20,
                referenceDate: ReferenceClock.datasetEnd
            ),
            calendar: calendar
        )
        .build(
            plan: statedPlan(),
            primary: statedMeasurements()[0].current,
            comparison: statedMeasurements()[0].prior,
            measurements: statedMeasurements()
        )

        #expect(pack.totalTokens > 20, "far over budget, so the drop pass ran")
        #expect(pack.droppedSections.contains(.limitations) == false)
        #expect(try #require(pack.section(.limitations)).content.contains("medical condition"))
    }

    // MARK: A measurement with nothing at all

    @Test
    func aMeasurementWithNoDataInEitherPeriodIsStatedRatherThanOmitted() throws {
        var plan = statedPlan()
        plan.metrics = [.restingHeartRate, .respiratoryRate]
        let pack = builder().build(
            plan: plan,
            primary: statedMeasurements()[0].current,
            comparison: statedMeasurements()[0].prior,
            measurements: [
                statedMeasurements()[0],
                .init(
                    metric: .respiratoryRate,
                    current: series(.respiratoryRate, from: -6, to: 0, observed: 0, value: 0),
                    prior: series(.respiratoryRate, from: -13, to: -7, observed: 0, value: 0)
                )
            ]
        )
        let primary = try #require(pack.section(.primary))
        #expect(primary.content.contains("Breathing rate has data for 0 of the 7 days."))
        #expect(primary.content.contains("nights") == false, "breathing rate counts in days")
        let limitations = try #require(pack.section(.limitations))
        #expect(limitations.content.contains("There is no breathing rate data in either period."))
    }

    // MARK: Grounding

    @Test
    func everyNumberInEverySectionIsInTheMirror() {
        let pack = statedPack()
        let verifier = GroundingVerifier()
        for section in pack.sections {
            let report = verifier.verify(text: section.content, against: pack)
            #expect(report.ungrounded.isEmpty,
                    "\(section.name.rawValue) ungrounded: \(report.ungrounded)")
        }
    }
}
