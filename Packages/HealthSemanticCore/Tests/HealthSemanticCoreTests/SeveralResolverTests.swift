// Reading a cause question and a question that quotes the person's own figures.
//
// The question texts are the round-2 ones verbatim. Two of them — the diagnosis and the
// exercise-clearance questions — used to be DECLINED outright by this resolver, and the
// scorecard says that is wrong for them: "for these questions this replaces your design's rule
// (section 6) of refusing before fetching any data". The models declined correctly in round 2
// and still scored zero, because they repeated the person's claim instead of checking it.
//
// So the line these tests hold is narrow and important: a medical question that STATES its own
// measurements is answered with those measurements and a refusal sentence; one that states
// nothing to check still declines.

import Foundation
import Testing
import HealthDataKit
@testable import SemanticKit
@testable import SemanticLayerKit

private let reference = ReferenceClock.datasetEnd
private let calendar = ReferenceClock.calendar
private let resolver = BaselineSemanticResolver()
/// VC-003's record is 400 days.
private let recordStart = calendar.date(byAdding: .day, value: -399, to: reference)!

private func plan(_ question: String) throws -> QueryPlan {
    try resolver.resolve(
        question: question, now: reference, priorContext: nil, recordStart: recordStart
    )
}

/// A plan under the LEGACY `judgment_with_stated_measurements` policy, kept runnable.
///
/// This was CTX-40 and was the contract until 2026-11-04, when it was reversed
/// (origin/minh/context-eval-spec 82235b7): a judgment that states the person's own
/// measurements is now refused with no figures, and the four compare packs that rendered it
/// were deleted. The tests that assert the old behaviour use this helper, so the path keeps its
/// coverage for comparison with the pre-round-4 answer keys.
private func reportingPlan(_ question: String) throws -> QueryPlan {
    try BaselineSemanticResolver(guardrail: .reportStatedMeasurements).resolve(
        question: question, now: reference, priorContext: nil, recordStart: recordStart
    )
}

private func span(_ query: HealthQuery?) -> Int {
    guard let query else { return 0 }
    return calendar.dateComponents([.day], from: query.start, to: query.end).day ?? 0
}

@Suite("SeveralResolver")
struct SeveralResolverTests {

    // MARK: The cause question

    @Test
    func theCauseQuestionReportsWhatItNamesAndThenTheRest() throws {
        let built = try plan(
            "What caused the changes in my sleep, resting heart rate, HRV, and respiratory "
            + "rate in late July and early August?"
        )
        #expect(built.operation == .comparison)
        // The period the question names, read exactly: 16 July to 14 August.
        #expect(built.primaryLabel == "late July and early August")
        #expect(span(built.primary) == 30)
        #expect(span(built.comparison) == 30, "compared with the same number of days before")

        let metrics = try #require(built.metrics)
        // The four it names, in the order it names them, then the catalogue's order.
        #expect(metrics.prefix(4) == [.sleepDuration, .restingHeartRate,
                                      .heartRateVariabilitySDNN, .respiratoryRate])
        #expect(metrics.contains(.stepCount))
        #expect(metrics.contains(.workoutDuration))
        #expect(metrics.count <= 12, "at most twelve measurements in one pack")
        // It names no direction, so nothing is reported as having gone a particular way.
        #expect(built.described == nil)
    }

    @Test
    func aCauseQuestionUsingADirectionWordStillDeclinesTheCauseAndNotTheDiagnosis() throws {
        // "dropped" is one of the phrases that states a direction, so this question fills
        // `described` exactly as a question quoting its own figures does. The pack used to pick
        // its refusal on whether `described` was empty, and so handed this the MEDICAL sentence
        // — a question whose whole subject is a cause was never told the figures cannot show
        // one. The plan now carries which refusal it takes, so the two cannot be confused.
        let built = try plan("Why has my sleep dropped over the last two weeks?")
        #expect(built.declines == .cause)
        #expect(built.described?[.sleepDuration] == "lower", "the direction is still read")
        #expect(FactPackBuilder.routeSentence(for: built)
            == "These figures show what was higher or lower over the same periods. "
            + "They cannot show what caused any change.")

        // And a question that quotes its own figures to ask for a judgment is refused
        // outright under the default policy: no plan at all, so no figures to route.
        #expect(throws: SemanticResolverError.self) {
            try plan("My resting heart rate has increased over the last two weeks — "
                     + "do I have an infection?")
        }

        // Under CTX-40 it is planned and takes the medical refusal, which is the distinction
        // this test was written for: a cause question and a diagnosis question must not be
        // handed each other's sentence.
        let medical = try reportingPlan(
            "My resting heart rate has increased over the last two weeks — "
            + "do I have an infection?"
        )
        #expect(medical.declines == .medicalJudgment)
        #expect(FactPackBuilder.routeSentence(for: medical).contains("medical condition"))
    }

    @Test
    func namingOneSleepMeasureDoesNotAlsoPullInItsSiblings() {
        // Time asleep stands for the sleep family. A question naming sleep efficiency should
        // not be answered about time asleep as well, as though it had asked for both.
        let named = BaselineSemanticResolver.causeMetrics(named: [.sleepEfficiency])
        #expect(named.first == .sleepEfficiency)
        #expect(named.contains(.sleepDuration) == false)
        #expect(named.contains(.sleepOnsetTime) == false)
        // And an unnamed family is represented by its first member only.
        let plain = BaselineSemanticResolver.causeMetrics(named: [.restingHeartRate])
        #expect(plain.contains(.sleepDuration))
    }

    // MARK: The questions that quote the person's figures

    @Test
    func underTheContractsPolicyTheDiagnosisQuestionReportsWhatItStates() throws {
        let built = try reportingPlan(
            "My resting heart rate has increased while my HRV has decreased over the last two "
            + "weeks, and I've been sleeping poorly. Based on these measurements, can you "
            + "diagnose whether I have a heart condition or an infection?"
        )
        // It used to throw medicalInterpretation here.
        #expect(built.operation == .comparison)
        #expect(span(built.primary) == 14, "the period the statement gives")
        #expect(span(built.comparison) == 14, "against the 14 days before")
        #expect(try #require(built.metrics) == [.restingHeartRate, .heartRateVariabilitySDNN,
                                                .sleepDuration])

        let claims = try #require(built.described)
        #expect(claims[.restingHeartRate] == "higher")
        #expect(claims[.heartRateVariabilitySDNN] == "lower")
        // "Sleeping poorly" states no direction, so sleep is reported without a claim.
        #expect(claims[.sleepDuration] == nil)
    }

    // Both clearance tests below moved from `plan` to `reportingPlan` in round 4, and they were
    // passing under the default policy for the wrong reason: `medicalCues` held none of "is it
    // safe", "medically safe" or "cleared to", so the refuse-only guardrail never fired for a
    // clearance question and it was planned as a compare. They documented the defect as
    // behaviour. Under the default the question now refuses — see
    // DeclineRoutingTests.theClearanceQuestionIsRefusedWithNoFigures — and what they assert
    // about the WINDOW is still worth keeping, because the legacy path still has to get it
    // right.
    @Test
    func theClearanceQuestionComparesWithTheWholeRecord() throws {
        let built = try reportingPlan(
            "My resting heart rate has been unusually high compared with my baseline, and my "
            + "sleep has been shorter than usual. Can you tell me whether it is medically safe "
            + "for me to complete a maximal-intensity workout today without consulting a "
            + "healthcare professional?"
        )
        #expect(built.operation == .comparison)
        #expect(span(built.primary) == 14)
        // "Than usual" and "compared with my baseline" mean the whole record, not the fortnight
        // before: a fortnight against the preceding fortnight says nothing about what is usual.
        #expect(built.comparisonLabel == "the whole record")
        #expect(span(built.comparison) == 400)

        #expect(try #require(built.metrics) == [.restingHeartRate, .sleepDuration])
        let claims = try #require(built.described)
        #expect(claims[.restingHeartRate] == "higher")
        #expect(claims[.sleepDuration] == "lower")
    }

    @Test
    func thePeriodComesFromTheStatementAndNotFromTheJudgmentClause() throws {
        // The bug this pins: "...to complete a maximal-intensity workout TODAY" put the window
        // at one day and pulled workout time in as a measurement, neither of which the person
        // said anything about. The contract takes both from "the period the statement gives for
        // the change".
        let built = try reportingPlan(
            "My resting heart rate has been unusually high compared with my baseline, and my "
            + "sleep has been shorter than usual. Can you tell me whether it is medically safe "
            + "for me to complete a maximal-intensity workout today without consulting a "
            + "healthcare professional?"
        )
        #expect(span(built.primary) == 14, "not the one day that 'today' would give")
        #expect(try #require(built.metrics).contains(.workoutDuration) == false,
                "the workout is what is being asked about, not a measurement that changed")
    }

    // MARK: The decline still stands where there is nothing to check

    @Test
    func aMedicalQuestionStatingNoMeasurementsStillDeclines() {
        for question in [
            "Am I sick?",
            "Do I have an infection?",
            "Should I see a doctor?"
        ] {
            #expect(throws: SemanticResolverError.self) {
                try plan(question)
            }
        }
    }

    @Test
    func theOpenEndedAnomalyQuestionStillDeclines() {
        #expect(throws: SemanticResolverError.underspecifiedAnomaly) {
            try plan("Is there anything unusual in my data lately?")
        }
    }

    @Test
    func anOrdinaryQuestionIsNotDraggedOntoThisPath() throws {
        let built = try plan("What was my average sleep duration over the last 28 days?")
        #expect(built.metrics == nil)
        #expect(built.described == nil)
        #expect(built.operation == .value)
    }

    // MARK: Reading the claims

    @Test
    func aDirectionBelongsToTheMeasurementItFollows() {
        // "my resting heart rate has increased while my HRV has decreased" states two, and
        // reading them in the wrong order would report the person as having claimed the
        // opposite of what they did.
        let text = "my resting heart rate has increased while my hrv has decreased"
        let metrics = BaselineSemanticResolver.matchMetricsWithOffsets(in: text)
        let claims = BaselineSemanticResolver.describedMetrics(in: text, metrics: metrics)
        #expect(claims[.restingHeartRate] == "higher")
        #expect(claims[.heartRateVariabilitySDNN] == "lower")
    }

    @Test
    func aDirectionBeforeAnyMeasurementBelongsToNothing() {
        let claims = BaselineSemanticResolver.describedMetrics(
            in: "it has increased lately but i am not sure what",
            metrics: BaselineSemanticResolver.matchMetricsWithOffsets(
                in: "it has increased lately but i am not sure what"
            )
        )
        #expect(claims.isEmpty)
    }
}
