//
//  VitalContextTests.swift
//  VitalContextTests
//
//  Created by Luc Rieffel on 9/8/26.
//

import Testing
import Foundation
@testable import VitalContext

#if canImport(HealthDataKit)
import HealthDataKit
#endif

struct VitalContextTests {

    @Test func example() async throws {
        // Write your test here and use APIs like `#expect(...)` to check expected conditions.
        // Swift Testing Documentation
        // https://developer.apple.com/documentation/testing
    }

    #if canImport(HealthDataKit) && canImport(Supabase)
    // MARK: Synthetic (Supabase) dataset source

    // A day-start instant in the dataset's Los Angeles calendar.
    private func laDay(_ year: Int, _ month: Int, _ day: Int) -> Date {
        DatasetReference.calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    // A three-day window covering 2026-09-18, -19, -20.
    private func threeDayQuery(metric: HealthMetric, aggregation: Aggregation) -> HealthQuery {
        HealthQuery(
            metric: metric,
            start: laDay(2026, 9, 18),
            end: laDay(2026, 9, 21),
            aggregation: aggregation,
            granularity: .daily,
            sourcePolicy: .allSources
        )
    }

    @Test func datasetReferenceTodayIsSept20InLosAngeles() throws {
        let comps = DatasetReference.calendar.dateComponents([.year, .month, .day], from: DatasetReference.today)
        #expect(comps.year == 2026 && comps.month == 9 && comps.day == 20)
    }

    @Test func variableMappingCoversTheSevenScopedMetrics() {
        #expect(SupabaseDatasetSource.variableID(for: .stepCount) == "steps")
        #expect(SupabaseDatasetSource.variableID(for: .sleepDuration) == "sleep_duration")
        #expect(SupabaseDatasetSource.variableID(for: .heartRateVariabilitySDNN) == "hrv_sdnn")
        // Every HealthMetric maps this pass.
        for metric in HealthMetric.allCases {
            #expect(SupabaseDatasetSource.variableID(for: metric) != nil)
        }
    }

    @Test func dateBoundsSpanTheWholeWindow() throws {
        let query = threeDayQuery(metric: .stepCount, aggregation: .sum)
        let bounds = DatasetResultBuilder.dateBounds(for: query.interval, calendar: DatasetReference.calendar)
        #expect(bounds?.from == "2026-09-18")
        #expect(bounds?.to == "2026-09-20")
    }

    @Test func cumulativeSumWithAbsentAndNullDaysAsGaps() throws {
        // 09-18 has data, 09-19 is a NULL-value row, 09-20 has no row at all. Both middle and
        // last-but-present cases must count as coverage gaps, not zeros.
        let rows = [
            DatasetDayRow(localDate: "2026-09-18", value: 1000, sampleCount: 10, sourceNames: ["Apple Watch"]),
            DatasetDayRow(localDate: "2026-09-19", value: nil, sampleCount: nil, sourceNames: nil)
        ]
        let query = threeDayQuery(metric: .stepCount, aggregation: .sum)
        let result = DatasetResultBuilder.build(rows: rows, query: query, flags: NormalizationConfig().toFlags(), calendar: DatasetReference.calendar)

        #expect(result.buckets.count == 3)
        #expect(result.coverage.expectedBuckets == 3)
        #expect(result.coverage.observedBuckets == 1)
        #expect(result.coverage.missingDates.count == 2)
        #expect(result.summary == 1000)          // sum ignores the two gaps
        #expect(result.unit == "count")
        #expect(result.sourceNames == ["Apple Watch"])
    }

    @Test func sleepMinutesConvertToHoursAndAverage() throws {
        let rows = [
            DatasetDayRow(localDate: "2026-09-18", value: 480, sampleCount: nil, sourceNames: ["Apple Watch"]),
            DatasetDayRow(localDate: "2026-09-19", value: 420, sampleCount: nil, sourceNames: ["Apple Watch"]),
            DatasetDayRow(localDate: "2026-09-20", value: nil, sampleCount: nil, sourceNames: nil)
        ]
        let query = threeDayQuery(metric: .sleepDuration, aggregation: .mean)
        let result = DatasetResultBuilder.build(rows: rows, query: query, flags: NormalizationConfig().toFlags(), calendar: DatasetReference.calendar)

        // 480 min -> 8 h, 420 min -> 7 h, mean 7.5 h.
        #expect(result.unit == "hr")
        #expect(result.buckets.first?.value == 8.0)
        #expect(result.summary == 7.5)
        #expect(result.coverage.observedBuckets == 2)
    }

    @Test func emptyIntervalYieldsNoBuckets() throws {
        let instant = laDay(2026, 9, 18)
        let query = HealthQuery(metric: .stepCount, start: instant, end: instant, aggregation: .sum)
        let result = DatasetResultBuilder.build(rows: [], query: query, flags: NormalizationConfig().toFlags(), calendar: DatasetReference.calendar)
        #expect(result.buckets.isEmpty)
        #expect(result.summary == nil)
    }
    #endif

    #if canImport(HealthDataKit)
    // The factPack arm must reach FactPackContextBuilder through the real pipeline: the app's
    // ContextStrategyOption.factPack bridges to ContextStrategy.factPack, which makeContextBuilder
    // resolves to the fact-pack builder. Synthetic source + EchoEngine keep it deterministic and
    // offline — the fact pack is built regardless of model availability.
    @Test func factPackArmRoutesThroughPipeline() async throws {
        #expect(ContextStrategyOption.factPack.toContextStrategy() == .factPack)

        let runner = PipelineRunner(
            dataSource: .synthetic,
            contextStrategy: .factPack,
            condition: .semantic,
            normalization: NormalizationConfig(),
            shared: false,
            userID: "test-user",
            sessionID: nil,
            turnIndex: 0
        )

        let artifacts = try await runner.run(question: "How many steps did I take in the last 7 days?")

        // The built context came from the fact-pack arm, is non-empty, and is logged as factPack.
        #expect(artifacts.context?.strategy == .factPack)
        #expect(!(artifacts.context?.text.isEmpty ?? true))
        #expect(artifacts.record.contextStrategy == "factPack")
    }
    #endif

}
