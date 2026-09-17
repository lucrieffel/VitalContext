import Foundation
import Testing
import HealthDataKit
import SemanticKit
import SyntheticSource
import InferenceKit

@Suite("Contracts")
struct PipelineContractTests {
    @Test
    func metricKindsMatchBrief() {
        #expect(HealthMetric.restingHeartRate.kind == .discrete)
        #expect(HealthMetric.heartRate.kind == .discrete)
        #expect(HealthMetric.stepCount.kind == .cumulative)
        #expect(HealthMetric.activeEnergy.kind == .cumulative)
        #expect(HealthMetric.exerciseTime.kind == .cumulative)
        #expect(HealthMetric.sleepDuration.kind == .interval)
    }

    @Test
    func changingStrategyChangesRenderedContext() async throws {
        let resolver = makeSemanticResolver()
        let plan = try resolver.resolve(question: "resting heart rate last week", now: Date(timeIntervalSince1970: 1_780_000_000))
        let primary = try await makeSyntheticSource(seed: 11).query(plan.primary, flags: .default)

        let raw = makeContextBuilder(.raw).build(plan: plan, primary: primary, comparison: nil)
        let aggregated = makeContextBuilder(.aggregated).build(plan: plan, primary: primary, comparison: nil)

        #expect(raw.text != aggregated.text)
        #expect(raw.strategy == .raw)
        #expect(aggregated.strategy == .aggregated)
    }

    @Test
    func semanticContextContainsPrecomputedDifferenceAndDirection() async throws {
        let resolver = makeSemanticResolver()
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let plan = try resolver.resolve(question: "was my resting heart rate higher last week", now: now)

        var comparisonPlan = plan
        comparisonPlan.comparison = plan.primary
        comparisonPlan.comparisonLabel = "previous 7 days"

        let source = makeSyntheticSource(seed: 21)
        let primary = try await source.query(plan.primary, flags: .default)
        let comparison = try await source.query(plan.primary, flags: .default)

        let context = makeContextBuilder(.semantic).build(plan: comparisonPlan, primary: primary, comparison: comparison)

        #expect(context.text.contains("Difference:"))
        #expect(context.text.contains("Direction:"))
    }

    @Test
    func echoEngineIsAvailableAndIdentifiable() async {
        let engine = makeInferenceEngine()
        let availability = await engine.availability()
        #expect(availability == .available)
        #expect(engine.modelIdentifier == "echo-noop-v0")

        let output = await engine.answer(question: "q", context: "c", estimatedTokens: 3)
        #expect(output.structured.insufficientData == true)
        #expect(output.refused == false)
    }
}
