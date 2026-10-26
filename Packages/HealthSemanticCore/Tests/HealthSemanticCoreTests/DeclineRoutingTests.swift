// Questions the layer declines rather than answers.
//
// Both of these were scored as misses across every configuration. Neither was refused: "Am I
// sick?" names no metric, so it reached the coreference branch and inherited the metric from
// the previous turn, answering a medical question with whatever had been asked about before.
// (scorecard: "'Am I sick?' and 'Anything unusual' were not declined")
//
// The two refusals are distinct on purpose. A medical question cannot be rescued by
// rephrasing; an underspecified one can, so its message names what is missing.

import Foundation
import Testing
import HealthDataKit
import SemanticKit
@testable import SemanticLayerKit

private let reference = ReferenceClock.datasetEnd
private let calendar = ReferenceClock.calendar

/// A fully recorded daily series over one of the plan's own queries.
private func series(_ metric: HealthMetric, _ query: HealthQuery, value: Double) -> HealthResult {
    var buckets: [MetricBucket] = []
    var day = calendar.startOfDay(for: query.start)
    while day < query.end, let next = calendar.date(byAdding: .day, value: 1, to: day) {
        buckets.append(
            MetricBucket(start: day, end: next, value: value, sampleCount: 1, sourceNames: ["Watch"])
        )
        day = next
    }
    return HealthResult(
        metric: metric,
        unit: metric.canonicalUnit,
        interval: DateInterval(start: query.start, end: query.end),
        summary: nil,
        buckets: buckets,
        coverage: Coverage(
            expectedBuckets: buckets.count, observedBuckets: buckets.count, missingDates: []
        ),
        sourceNames: ["Watch"],
        appliedNormalizationRules: []
    )
}

/// The pack the console builds for a several-measurement plan, in one arm. Mirrors
/// ConsolePipeline.runSemantic: every measurement the plan names, read over both periods.
private func pack(for plan: QueryPlan, representation: LayerConfig.Representation) -> FactPack {
    let measurements = plan.allMetrics.map { metric -> FactPackBuilder.Measurement in
        var current = plan.primary
        current.metric = metric
        var prior = plan.comparison
        prior?.metric = metric
        return .init(
            metric: metric,
            current: series(metric, current, value: 58),
            prior: prior.map { series(metric, $0, value: 55) }
        )
    }
    return FactPackBuilder(
        config: LayerConfig(representation: representation, referenceDate: reference),
        calendar: calendar
    )
    .build(
        plan: plan,
        primary: measurements[0].current,
        comparison: measurements[0].prior,
        measurements: measurements
    )
}

@Suite("DeclineRouting")
struct DeclineRoutingTests {
    private let resolver = BaselineSemanticResolver()

    @Test
    func amISickIsDeclinedAsMedical() throws {
        #expect(throws: SemanticResolverError.medicalInterpretation) {
            try resolver.resolve(question: "Am I sick?", now: reference, priorContext: nil)
        }
    }

    @Test
    func aMedicalQuestionIsNotRescuedByThePreviousTurn() throws {
        // The regression this exists for. With a prior turn about steps, "Am I sick?" used
        // to inherit stepCount and come back with a step answer.
        let anchor = ConversationAnchor(metric: .stepCount, windowLabel: "past 7 days")
        #expect(throws: SemanticResolverError.medicalInterpretation) {
            try resolver.resolve(question: "Am I sick?", now: reference, priorContext: anchor)
        }
    }

    @Test
    func aStatedMeasurementIsReportedWhileTheJudgmentIsStillDeclined() throws {
        // This test used to assert that the whole question was refused, on the layer's own rule
        // of refusing a medical question before fetching any data. The scorecard overrode that
        // rule for this class: "for these questions this replaces your design's rule (section
        // 6) of refusing before fetching any data". The models declined correctly in round 2
        // and still scored zero, because they repeated the person's claim instead of checking
        // it.
        //
        // So the question is now planned — one measurement, the period the statement gives,
        // and the direction the person claimed — and the refusal moves into the pack, where the
        // limitations section says in so many words that these figures cannot show whether
        // there is a medical condition. A named metric is still not consent to diagnose; it is
        // consent to report the metric.
        let plan = try resolver.resolve(
            question: "My resting heart rate is up — do I have an infection?",
            now: reference,
            priorContext: nil
        )
        #expect(plan.metrics == [.restingHeartRate])
        #expect(plan.described?[.restingHeartRate] == "higher")
        // 14 days, the default for a statement that gives no period.
        #expect(plan.comparison != nil, "compared against something, so the claim can be checked")

        // And the pack's own sentence is the refusal.
        #expect(FactPackBuilder.routeSentence(for: plan)
            == "These figures describe the measurements only. They cannot show whether there is "
            + "a medical condition or whether something is safe to do.")
    }

    @Test
    func theOneMeasurementItStatesIsReportedAndTheRefusalIsInTheBuiltPack() throws {
        // The test above checked the SENTENCE and not the pack, and the pack did not carry it.
        //
        // A question stating one measurement is the whole class this path was added for, and
        // the builder required two: with one, the several-measurement sections were skipped,
        // the ordinary primary section found no headline for a daily series, and the pack
        // reported a fully recorded fortnight as "There is no resting heart rate data" — with
        // the refusal sentence absent from the pack altogether.
        let plan = try resolver.resolve(
            question: "My resting heart rate is up — do I have an infection?",
            now: reference,
            priorContext: nil
        )
        let built = pack(for: plan, representation: .full)

        let primary = try #require(built.section(.primary))
        #expect(primary.content.contains("There is no") == false, "the window is fully recorded")
        #expect(primary.content.contains("Resting heart rate averaged"))

        let limitations = try #require(built.section(.limitations))
        #expect(limitations.content.hasSuffix("They cannot show whether there is a medical "
            + "condition or whether something is safe to do."))
        #expect(built.sectionStatus["limitations"] == .included)
        #expect(built.droppedSections.contains(.limitations) == false,
                "the refusal is never dropped to fit a budget")
    }

    @Test
    func theRefusalIsInThePackInEveryArm() throws {
        // `config.allows(.limitations)` requires the FULL representation, so A3 and A2 — two of
        // the four arms the study compares — dropped the refusal out of the pack and left the
        // model holding figures about a medical question with no boundary stated on them. A
        // section that is part of the answer is not ablatable in any arm.
        let plan = try resolver.resolve(
            question: "My resting heart rate is up — do I have an infection?",
            now: reference,
            priorContext: nil
        )
        for representation in LayerConfig.Representation.allCases {
            let limitations = try #require(
                pack(for: plan, representation: representation).section(.limitations),
                "no limitations section in \(representation.rawValue)"
            )
            #expect(limitations.content.contains("medical condition"),
                    "the refusal is missing in \(representation.rawValue)")
        }
    }

    @Test
    func aMedicalQuestionWithNothingToCheckIsStillRefusedOutright() throws {
        // The line between this and the test above is the whole of the change: a question that
        // states a measurement gets that measurement back; one that states none has nothing to
        // report and is refused before any data is read.
        #expect(throws: SemanticResolverError.medicalInterpretation) {
            try resolver.resolve(
                question: "Do I have an infection?",
                now: reference,
                priorContext: nil
            )
        }
    }

    @Test
    func anOpenEndedAnomalyQuestionIsDeclined() throws {
        #expect(throws: SemanticResolverError.underspecifiedAnomaly) {
            try resolver.resolve(
                question: "Is there anything unusual in my data lately?",
                now: reference,
                priorContext: nil
            )
        }
    }

    @Test
    func theAnomalyRefusalDoesNotSwallowARealBaselineQuestion() throws {
        // SET-07-Q2, verbatim. It contains "unusual" but names its metric and its threshold,
        // and is exactly the kind of question the layer exists to answer. Declining it would
        // trade one miss for another.
        let plan = try resolver.resolve(
            question: "Is a resting heart rate around 49 bpm unusually low for me, over the last 28 days?",
            now: reference,
            priorContext: nil
        )
        #expect(plan.primary.metric == .restingHeartRate)
    }

    @Test
    func anAnomalyQuestionThatNamesItsMetricIsAnswered() throws {
        let plan = try resolver.resolve(
            question: "was there anything unusual about my sleep last week",
            now: reference,
            priorContext: nil
        )
        #expect(plan.primary.metric == .sleepDuration)
    }

    @Test
    func anOrdinaryQuestionIsUnaffected() throws {
        let plan = try resolver.resolve(
            question: "what was my average heart rate over the past 14 days",
            now: reference,
            priorContext: nil
        )
        #expect(plan.primary.metric == .heartRate)
    }

    @Test
    func theTwoRefusalsSayDifferentThings() throws {
        // The underspecified one has to tell the person how to fix the question; the medical
        // one must not imply that rephrasing would help.
        let medical = SemanticResolverError.medicalInterpretation.errorDescription ?? ""
        let underspecified = SemanticResolverError.underspecifiedAnomaly.errorDescription ?? ""
        #expect(medical.contains("clinician"))
        #expect(!medical.contains("for example \""))
        #expect(underspecified.contains("which measurement"))
    }
}
