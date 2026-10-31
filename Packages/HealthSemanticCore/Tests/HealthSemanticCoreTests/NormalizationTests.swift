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

    // The round-3 scorecard's two misgrouped nights, asserted at the boundary that lost them.
    //
    // Sleep is CARRIED in hours and REPORTED in minutes, so rounding to two decimals of the
    // carried unit quantised it to 36-second steps. VC-003's 29 July (359.9 minutes) was stored
    // as 6.00 hours and so was refused by "less than 6 hours"; VC-005's 31 August (419.7 minutes)
    // became 7.00 hours and was wrongly admitted to "at least 7 hours". Both are a minute wide,
    // which is why the test states them in minutes and converts: 0.01 of an hour cannot see them.
    @Test
    func aNightIsNotRoundedAcrossItsOwnCutOff() {
        let nights = [359.9, 419.7]
        let input = result(metric: .sleepDuration, buckets: nights.enumerated().map {
            bucket($0.offset, $0.element / 60)
        })
        let on = Normalization.apply(
            to: input, flags: NormalizationFlags(unitCanonicalization: true), aggregation: .mean
        )

        // Back in the contract's unit, each night must still be the minute it was recorded at,
        // and on the correct side of the cut-off the question named.
        let minutes = on.buckets.map { ($0.value ?? 0) * HealthMetric.sleepDuration.canonicalScale }
        #expect(abs(minutes[0] - 359.9) < 0.001)
        #expect(minutes[0] < 360, "29 July belongs in 'less than 6 hours'")
        #expect(abs(minutes[1] - 419.7) < 0.001)
        #expect(minutes[1] < 420, "31 August does not belong in 'at least 7 hours'")
    }

    // Float noise is still dropped: the rule's actual purpose survives the change above.
    @Test
    func floatNoiseIsStillRoundedAway() {
        let input = result(metric: .sleepDuration, buckets: [bucket(0, 7.000000000000001)])
        let on = Normalization.apply(
            to: input, flags: NormalizationFlags(unitCanonicalization: true), aggregation: .mean
        )
        #expect(on.buckets[0].value == 7)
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
