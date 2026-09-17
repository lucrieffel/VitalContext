import Foundation
import Testing
import HealthDataKit

private func day(_ offset: Int) -> Date {
    Date(timeIntervalSince1970: 1_700_000_000 + Double(offset) * 86_400)
}

private func result(
    metric: HealthMetric = .restingHeartRate,
    buckets: [MetricBucket]
) -> HealthResult {
    HealthResult(
        metric: metric,
        unit: metric.canonicalUnit,
        interval: DateInterval(start: buckets.first?.start ?? day(0), end: buckets.last?.end ?? day(1)),
        summary: nil,
        buckets: buckets,
        coverage: Coverage(expectedBuckets: buckets.count, observedBuckets: buckets.filter { $0.value != nil }.count, missingDates: []),
        sourceNames: [],
        appliedNormalizationRules: []
    )
}

private func bucket(_ offset: Int, _ value: Double?, sampleCount: Int = 1, sources: [String] = ["Watch"]) -> MetricBucket {
    MetricBucket(start: day(offset), end: day(offset + 1), value: value, sampleCount: sampleCount, sourceNames: sources)
}

// Each rule has a unit test proving that toggling it changes the output. (brief phase 7)
@Suite("Normalization")
struct NormalizationTests {
    @Test
    func unitCanonicalizationRoundsValues() {
        let input = result(buckets: [bucket(0, 61.239), bucket(1, 58.7777)])
        let off = Normalization.apply(to: input, flags: NormalizationFlags(unitCanonicalization: false), aggregation: .mean)
        let on = Normalization.apply(to: input, flags: NormalizationFlags(unitCanonicalization: true), aggregation: .mean)
        #expect(off.buckets[0].value == 61.239)
        #expect(on.buckets[0].value == 61.24)
        #expect(on.appliedNormalizationRules.contains("unitCanonicalization"))
    }

    @Test
    func sourceDeduplicationRemovesDuplicates() {
        let input = result(buckets: [bucket(0, 60, sources: ["Watch", "Watch", "iPhone"])])
        let off = Normalization.apply(to: input, flags: NormalizationFlags(sourceDeduplication: false), aggregation: .mean)
        let on = Normalization.apply(to: input, flags: NormalizationFlags(sourceDeduplication: true), aggregation: .mean)
        #expect(off.buckets[0].sourceNames.count == 3)
        #expect(on.buckets[0].sourceNames == ["Watch", "iPhone"])
        #expect(on.appliedNormalizationRules.contains("sourceDeduplication"))
    }

    @Test
    func outlierFlaggingDropsExtremeValues() {
        // Twenty tight days plus one far outlier, so the outlier is beyond 3σ even after it
        // inflates the mean and standard deviation itself.
        var buckets = (0..<20).map { bucket($0, 60) }
        buckets.append(bucket(20, 200))
        let input = result(buckets: buckets)
        let off = Normalization.apply(to: input, flags: NormalizationFlags(outlierFlagging: false), aggregation: .mean)
        let on = Normalization.apply(to: input, flags: NormalizationFlags(outlierFlagging: true), aggregation: .mean)
        #expect(off.buckets[20].value == 200)
        #expect(on.buckets[20].value == nil)
        #expect(on.appliedNormalizationRules.contains("outlierFlagging"))
    }

    @Test
    func gapDetectionTogglesMissingDates() {
        let input = result(buckets: [bucket(0, 60), bucket(1, nil), bucket(2, 62)])
        let off = Normalization.apply(to: input, flags: NormalizationFlags(gapDetection: false), aggregation: .mean)
        let on = Normalization.apply(to: input, flags: NormalizationFlags(gapDetection: true), aggregation: .mean)
        #expect(off.coverage.missingDates.isEmpty)
        #expect(on.coverage.missingDates.count == 1)
        #expect(on.appliedNormalizationRules.contains("gapDetection"))
    }

    @Test
    func dailyWeightedMeanDiffersFromSampleWeighted() {
        // Day 0: value 50 from 100 samples; Day 1: value 80 from 2 samples.
        // Sample-weighted ≈ 50.6; daily-weighted = 65.
        let input = result(buckets: [bucket(0, 50, sampleCount: 100), bucket(1, 80, sampleCount: 2)])
        let sampleWeighted = Normalization.apply(to: input, flags: NormalizationFlags(dailyWeightedMean: false), aggregation: .mean)
        let dailyWeighted = Normalization.apply(to: input, flags: NormalizationFlags(dailyWeightedMean: true), aggregation: .mean)
        #expect(dailyWeighted.summary == 65)
        #expect(sampleWeighted.summary != dailyWeighted.summary)
        #expect(dailyWeighted.appliedNormalizationRules.contains("dailyWeightedMean"))
    }
}
