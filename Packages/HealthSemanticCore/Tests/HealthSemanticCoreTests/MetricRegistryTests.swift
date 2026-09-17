import Foundation
import Testing
import HealthDataKit
import SemanticKit
import SyntheticSource

@Suite("MetricRegistry")
struct MetricRegistryTests {

    @Test
    func everyHealthMetricHasExactlyOneDefinition() {
        // Totality: definition(for:) preconditions on a miss, so this both proves coverage and
        // exercises the lookup for every case.
        for metric in HealthMetric.allCases {
            let definition = MetricRegistry.definition(for: metric)
            #expect(definition.id == metric)
        }
        // No duplicate or stray entries.
        #expect(MetricRegistry.all.count == HealthMetric.allCases.count)
        #expect(Set(MetricRegistry.all.map(\.id)).count == MetricRegistry.all.count)
    }

    @Test
    func registryKindAndUnitMatchTheEnumDerivedProperties() {
        // The registry is the source of truth, but until the enum's derived props are removed
        // they must not drift from it. This catches a definition edited out of step.
        for metric in HealthMetric.allCases {
            let definition = MetricRegistry.definition(for: metric)
            #expect(definition.kind == metric.kind)
            #expect(definition.canonicalUnit == metric.canonicalUnit)
        }
    }

    @Test
    func inScopeIsExactlyTheFiveBenchmarkMetrics() {
        let expected: Set<HealthMetric> = [
            .restingHeartRate, .heartRateVariabilitySDNN, .sleepDuration, .stepCount, .exerciseTime
        ]
        #expect(Set(MetricRegistry.inScope.map(\.id)) == expected)
    }

    @Test
    func generableMetricStaysInSyncWithInScopeRegistry() {
        // DECISION 1 option C: the model-facing projection must equal the in-scope set, and its
        // raw values must round-trip through HealthMetric.
        #expect(Set(GenerableMetric.allCases.map(\.metric)) == Set(MetricRegistry.inScope.map(\.id)))
        for generable in GenerableMetric.allCases {
            #expect(GenerableMetric(generable.metric) == generable)
        }
        // A deferred metric has no projection; an in-scope one does.
        #expect(GenerableMetric(.heartRate) == nil)
        #expect(GenerableMetric(.activeEnergy) == nil)
        #expect(GenerableMetric(.heartRateVariabilitySDNN) != nil)
    }

    @Test
    func validStatisticsRespectAggregationStyle() {
        // A sum of a discrete metric is meaningless and must never be offered; a cumulative
        // metric must offer it. (design doc §4)
        for definition in MetricRegistry.all {
            switch definition.kind {
            case .discrete:
                #expect(!definition.validStatistics.contains(.sum))
            case .cumulative:
                #expect(definition.validStatistics.contains(.sum))
            case .interval:
                break
            }
        }
    }

    @Test
    func hrvDefinitionMatchesHealthKitSemantics() {
        let hrv = MetricRegistry.definition(for: .heartRateVariabilitySDNN)
        #expect(hrv.kind == .discrete)
        #expect(hrv.canonicalUnit == "ms")
        #expect(hrv.aggregationSemantics == .discreteAverage)
        #expect(hrv.sampleClass == .quantity)
        #expect(hrv.inScope)
    }

    @Test
    func syntheticHrvValuesFallWithinThePlausibleRange() async throws {
        // The new synthetic HRV path must produce values the registry would consider plausible.
        let hrv = MetricRegistry.definition(for: .heartRateVariabilitySDNN)
        let range = try #require(hrv.plausibleRange)
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let start = Calendar.current.date(byAdding: .day, value: -30, to: now) ?? now
        let query = HealthQuery(metric: .heartRateVariabilitySDNN, start: start, end: now, aggregation: .mean)
        let result = try await makeSyntheticSource(seed: 11).query(query, flags: .default)
        for value in result.buckets.compactMap(\.value) {
            #expect(range.contains(value))
        }
    }

    @Test
    func resolverRecognizesHeartRateVariability() throws {
        let resolver = BaselineSemanticResolver()
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        // The longer HRV phrase must beat the "heart rate" substring it contains.
        let hrvPlan = try resolver.resolve(question: "what was my heart rate variability last week", now: now)
        #expect(hrvPlan.primary.metric == .heartRateVariabilitySDNN)
        let abbrev = try resolver.resolve(question: "average hrv over the past 7 days", now: now)
        #expect(abbrev.primary.metric == .heartRateVariabilitySDNN)
        // Plain heart rate still resolves to heart rate, not HRV.
        let hrPlan = try resolver.resolve(question: "average heart rate last week", now: now)
        #expect(hrPlan.primary.metric == .heartRate)
    }
}
