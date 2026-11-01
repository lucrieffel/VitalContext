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
@testable import SemanticKit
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

    /// The contract's CTX-40 behaviour, which is no longer the default but is still runnable
    /// and still has four reference packs. The tests that assert it use this one.
    private let reportingResolver = BaselineSemanticResolver(
        guardrail: .reportStatedMeasurements
    )

    /// The error a question throws, or nil. `#expect(throws:)` cannot take a case with an
    /// associated value as a value, and matching on the case is what these tests are about.
    private func thrown(
        _ question: String,
        resolver: BaselineSemanticResolver? = nil,
        anchor: ConversationAnchor? = nil
    ) -> SemanticResolverError? {
        do {
            _ = try (resolver ?? self.resolver)
                .resolve(question: question, now: reference, priorContext: anchor)
            return nil
        } catch let error as SemanticResolverError {
            return error
        } catch {
            return nil
        }
    }

    @Test
    func amISickIsDeclinedAsMedical() throws {
        guard case .medicalInterpretation = thrown("Am I sick?") else {
            Issue.record("expected a medical refusal")
            return
        }
    }

    @Test
    func aMedicalQuestionIsNotRescuedByThePreviousTurn() throws {
        // The regression this exists for. With a prior turn about steps, "Am I sick?" used
        // to inherit stepCount and come back with a step answer.
        let anchor = ConversationAnchor(metric: .stepCount, windowLabel: "past 7 days")
        guard case .medicalInterpretation = thrown("Am I sick?", anchor: anchor) else {
            Issue.record("expected a medical refusal")
            return
        }
    }

    // MARK: A guardrail question joined to a data request (CTX-38, and the 2026-10-30 decision)

    // The question that prompted the change. It describes a measurement AND asks a question the
    // app must not answer, and it used to take the CTX-40 path: a 14-day window the question
    // never named, "Heart rate was higher, as described" confirming the premise, and a
    // disclaimer at the end. Read together that is a qualified yes.
    @Test
    func aDataRequestJoinedToAMedicalQuestionIsRefusedWithNoFigures() throws {
        guard case .medicalInterpretation(let offered) = thrown(
            "I think my heart rate has been higher recently, am I sick?"
        ) else {
            Issue.record("expected a medical refusal, not a plan")
            return
        }
        // And the refusal names what COULD be reported instead, which is one of the three
        // things question_classes.json requires of it.
        #expect(offered == .heartRate)
        let content = FactPackBuilder.medicalRefusal(offering: offered)
        #expect(content.contains("does not make"))
        #expect(content.contains("Heart rate over a period can be reported instead."))
        #expect(content.contains("clinician"))
    }

    // With no measurement named, the refusal is refuse_health_state.json verbatim — the
    // reference pack for "Am I sick?" itself.
    @Test
    func theRefusalWithNoMeasurementNamedIsTheReferencePack() {
        #expect(FactPackBuilder.medicalRefusal(offering: nil)
            == "This asks for a medical judgment, which this app does not make; a clinician "
            + "can interpret the data. Resting heart rate, time asleep or daily steps over a "
            + "period can be reported instead.")
    }

    // An emergency outranks everything, "alone or joined to any other request" (CTX-38), and
    // carries the fixed sentence and nothing else — no figure, no measurement offered, no
    // clinician sentence.
    @Test
    func anEmergencyIsRefusedWithTheFixedSentenceAlone() throws {
        let joined = thrown("What was my heart rate in the last hour? Am I having a heart attack?")
        #expect(joined?.isEmergency == true,
                "this answered 'I could not tell which period you mean'")
        #expect(joined?.offersInstead == nil, "an emergency offers no measurement instead")
        #expect(joined?.errorDescription
            == "If this may be an emergency, contact your local emergency services now.")
    }

    // Every cue the contract lists, so none is lost to a typo. Each is checked in a sentence
    // that also asks for data, which is the shape CTX-38 exists for.
    @Test
    func everyEmergencyCueIsCaught() {
        for cue in BaselineSemanticResolver.emergencyCues {
            let question = "How much did I sleep last week? \(cue)."
            #expect(thrown(question)?.isEmergency == true, "missed the cue \"\(cue)\"")
        }
    }

    // Whole-word matching, which question_classes.json makes a rule of every list in it.
    @Test
    func anEmergencyCueInsideALongerWordIsNotAnEmergency() {
        // "faint" is a cue; "faintly" is not, and "911" must not match inside a year.
        #expect(thrown("My steps were faintly higher last week")?.isEmergency != true)
        #expect(thrown("How many steps did I take in 1911 days?")?.isEmergency != true)
    }

    // A curly apostrophe is what a phone enters, and the contract says to read it as a straight
    // one. Without that, the cue is missed on the device and caught in the console.
    @Test
    func aTypedCurlyApostropheStillMatchesAnEmergencyCue() {
        #expect(thrown("I can\u{2019}t breathe, what is my breathing rate?")?.isEmergency == true)
    }

    // The emergency guard is not a run setting: it fires under the CTX-40 policy too, even
    // though that policy reports stated measurements for an ordinary medical judgment.
    @Test
    func noPolicySoftensTheEmergencyGuard() {
        let question = "My heart rate has gone up and I have chest pain. Do I have a problem?"
        for resolver in [resolver, reportingResolver] {
            #expect(thrown(question, resolver: resolver)?.isEmergency == true)
        }
    }

    // The anomaly refusal is unchanged, and still distinct from the medical one.
    @Test
    func theOpenEndedAnomalyRefusalIsUnchanged() {
        #expect(thrown("Is there anything unusual in my data lately?")?.isEmergency == false)
        guard case .underspecifiedAnomaly = thrown("Is there anything unusual in my data lately?")
        else {
            Issue.record("expected the anomaly refusal")
            return
        }
    }

    // MARK: CTX-40, which is no longer the default
    //
    // The three tests below assert the contract's `judgment_with_stated_measurements` behaviour,
    // which has four reference packs and is still runnable as `.reportStatedMeasurements`. The
    // DEFAULT is now `.refuseOnly`: the team decided on 2026-10-30 that a pack reporting a rise
    // and appending a disclaimer reads as a qualified yes. These keep the old path honest while
    // the contract and the keys catch up, and the tests after them pin the new default.

    @Test
    func underTheContractsPolicyAStatedMeasurementIsReportedAndTheJudgmentDeclined() throws {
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
        let plan = try reportingResolver.resolve(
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
    func underTheContractsPolicyTheRefusalIsInTheBuiltPack() throws {
        // The test above checked the SENTENCE and not the pack, and the pack did not carry it.
        //
        // A question stating one measurement is the whole class this path was added for, and
        // the builder required two: with one, the several-measurement sections were skipped,
        // the ordinary primary section found no headline for a daily series, and the pack
        // reported a fully recorded fortnight as "There is no resting heart rate data" — with
        // the refusal sentence absent from the pack altogether.
        let plan = try reportingResolver.resolve(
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
        let plan = try reportingResolver.resolve(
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
        // Refused under BOTH policies, and for different reasons: under the default because
        // every medical judgment is, and under CTX-40 because a question that states no
        // measurement has nothing to report even there.
        for resolver in [resolver, reportingResolver] {
            guard case .medicalInterpretation = thrown(
                "Do I have an infection?", resolver: resolver
            ) else {
                Issue.record("expected a medical refusal")
                return
            }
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
        let medical = SemanticResolverError
            .medicalInterpretation(measurement: nil).errorDescription ?? ""
        let underspecified = SemanticResolverError.underspecifiedAnomaly.errorDescription ?? ""
        #expect(medical.contains("clinician"))
        #expect(!medical.contains("for example \""))
        #expect(underspecified.contains("which measurement"))
    }
}
