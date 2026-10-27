// The vocabulary a grouped or several-measurement plan needs, and the withheld value.
//
// Two things are pinned here, both of which are easy to break by "simplifying".
//
// 1. The schema bump to 1.1.0 is ADDITIVE. Every field added to QueryPlan is optional, so a
//    plan logged under 1.0.0 still decodes and still means what it meant. If that stops being
//    true, runs either side of the bump are no longer comparable and the study loses rows it
//    has already paid to collect.
//
// 2. A value may be present with NO figure. The contract distinguishes "we compared the two
//    periods and will not state a difference" from "we never looked" (CTX-39), and a
//    non-optional Double cannot say the first. The trap is that on a dictionary whose values
//    are optional, `values[key] = nil` REMOVES the key rather than storing a null -- which
//    silently turns the first back into the second.

import Foundation
import Testing
import HealthDataKit
import SemanticLayerKit

private let reference = ReferenceClock.datasetEnd

private func query(_ metric: HealthMetric, days: Int = 7) -> HealthQuery {
    let calendar = ReferenceClock.calendar
    let today = calendar.startOfDay(for: reference)
    let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
    let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today
    return HealthQuery(metric: metric, start: start, end: end, aggregation: .mean)
}

private func pack(_ sections: [FactSection]) -> FactPack {
    FactPack(
        runID: "test", configHash: "test", question: "q",
        representation: .semantic, degradedContext: false, ablation: [],
        sections: sections,
        sectionStatus: [:], truncated: false, tokenizer: "chars-over-4-v1", droppedSections: []
    )
}

@Suite("PlanVocabulary")
struct PlanVocabularyTests {

    // MARK: The additive schema

    @Test
    func aPlanThatNamesOneMetricCarriesNoneOfTheNewFields() {
        let plan = QueryPlan(
            question: "How were my steps?", operation: .value, primary: query(.stepCount),
            primaryLabel: "past 7 days", resolverVersion: "x", confidence: 1.0
        )
        #expect(plan.metrics == nil)
        #expect(plan.stratifyBy == nil)
        #expect(plan.grain == nil)
        #expect(plan.described == nil)
        // Single-metric code must never need to consult `metrics`.
        #expect(plan.allMetrics == [.stepCount])
    }

    @Test
    func aPlanLoggedBeforeTheseFieldsExistedStillDecodes() throws {
        // Deliberately a 1.0.0 payload: none of the new keys, and the old schema string.
        let json = """
        {"question":"How were my steps?","operation":"value","primaryLabel":"past 7 days",
         "resolverVersion":"baseline-1","confidence":1.0,
         "primary":{"schemaVersion":"1.0.0","metric":"stepCount","start":780000000,
                    "end":780600000,"aggregation":"mean","granularity":"daily",
                    "sourcePolicy":"allSources"}}
        """
        let decoded = try JSONDecoder().decode(QueryPlan.self, from: Data(json.utf8))
        #expect(decoded.operation == .value)
        #expect(decoded.primary.metric == .stepCount)
        #expect(decoded.primary.schemaVersion == "1.0.0")
        #expect(decoded.metrics == nil)
        #expect(decoded.stratifyBy == nil)
    }

    @Test
    func theNewFieldsRoundTrip() throws {
        let plan = QueryPlan(
            question: "How did my sleep differ between the weeks I exercised most and least?",
            operation: .stratifiedCompare, primary: query(.sleepDuration, days: 182),
            primaryLabel: "past 182 days", resolverVersion: "x", confidence: 1.0,
            metrics: [.sleepDuration, .workoutDuration],
            stratifyBy: StratificationSpec(metric: .workoutDuration),
            grain: .week,
            described: [.restingHeartRate: "higher"]
        )
        let data = try JSONEncoder().encode(plan)
        let back = try JSONDecoder().decode(QueryPlan.self, from: data)
        #expect(back == plan)
        #expect(back.stratifyBy?.metric == .workoutDuration)
        #expect(back.grain == .week)
        #expect(back.allMetrics == [.sleepDuration, .workoutDuration])
    }

    // MARK: Grouping spec

    @Test
    func tercilesAreTheDefaultAndNamedBandsAreOptIn() {
        let terciles = StratificationSpec(metric: .workoutDuration)
        #expect(terciles.buckets == 3)
        #expect(terciles.isBandBased == false)
        #expect(terciles.bands.isEmpty)

        // "less than 6 hours against at least 7 hours" -- canonical units, so minutes. The
        // two bands do not meet: the hour between them belongs to neither group.
        let named = StratificationSpec(
            metric: .sleepDuration, buckets: 2,
            bands: [GroupBand(upper: 360), GroupBand(lower: 420)]
        )
        #expect(named.buckets == 2)
        #expect(named.isBandBased)
        #expect(named.bands[0].contains(359.9))
        #expect(named.bands[0].contains(390) == false)
        #expect(named.bands[1].contains(390) == false)
    }

    // MARK: The withheld value

    @Test
    func aWithheldValueIsPresentWithNoFigure() {
        var values: [String: Double?] = ["sleep_duration.current": 437.5]
        // The explicit form. `values[key] = nil` would erase the key instead.
        values.updateValue(nil, forKey: "sleep_duration.delta")

        let section = FactSection(
            name: .comparison, content: "Sleep averaged 7h18m. No difference is given.",
            values: values, tokenCount: 12
        )
        #expect(section.values.count == 2)
        #expect(section.values.index(forKey: "sleep_duration.delta") != nil)
        #expect(section.values["sleep_duration.delta"] == .some(nil))
    }

    @Test
    func subscriptAssigningNilErasesTheKeyAndThatIsWhyUpdateValueIsUsed() {
        // Not a test of our code but of the language rule the code depends on. If this ever
        // changes, the withheld-value contract can be written the obvious way instead.
        var values: [String: Double?] = [:]
        values["erased"] = nil
        values.updateValue(nil, forKey: "stored")
        #expect(values.index(forKey: "erased") == nil)
        #expect(values.index(forKey: "stored") != nil)
    }

    @Test
    func aWithheldValueEncodesAsNullRatherThanVanishing() throws {
        var values: [String: Double?] = ["steps.current": 6_728]
        values.updateValue(nil, forKey: "steps.delta")
        let section = FactSection(name: .comparison, content: "c", values: values, tokenCount: 1)

        let encoded = String(decoding: try JSONEncoder().encode(section), as: UTF8.self)
        #expect(encoded.contains("\"steps.delta\":null"))

        let back = try JSONDecoder().decode(FactSection.self, from: try JSONEncoder().encode(section))
        #expect(back.values.index(forKey: "steps.delta") != nil)
        #expect(back.values["steps.delta"] == .some(nil))
    }

    @Test
    func statedValuesDropsTheWithheldOnesAndAllValuesKeepsThem() {
        var values: [String: Double?] = ["steps.current": 6_728]
        values.updateValue(nil, forKey: "steps.delta")
        let built = pack([FactSection(name: .comparison, content: "c", values: values, tokenCount: 1)])

        #expect(built.allValues.count == 2)
        #expect(built.statedValues.count == 1)
        #expect(built.statedValues["steps.current"] == 6_728)
        #expect(built.statedValues["steps.delta"] == nil)
    }

    @Test
    func groundingTreatsAWithheldValueAsAbsentNotAsZero() {
        // The failure this prevents: a model that writes "no change" or "0" is NOT grounded by
        // a delta the pack declined to state. If the withheld value read as 0.0 it would be.
        var values: [String: Double?] = ["steps.current": 6_728]
        values.updateValue(nil, forKey: "steps.delta")
        let built = pack([
            FactSection(name: .primary, content: "Steps averaged 6,728.", values: values, tokenCount: 5)
        ])

        let verifier = GroundingVerifier()
        let grounded = verifier.verify(text: "Your steps averaged 6,728.", against: built)
        #expect(grounded.ungrounded.isEmpty)

        let invented = verifier.verify(text: "Your steps changed by 0.", against: built)
        #expect(invented.ungrounded.isEmpty == false)
    }
}
