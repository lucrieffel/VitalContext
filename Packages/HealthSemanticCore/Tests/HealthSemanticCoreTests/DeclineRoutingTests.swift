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
