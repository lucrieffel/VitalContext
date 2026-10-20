import Foundation

// Named, individually toggleable normalization rules applied to a HealthResult. Each rule
// has a string name and a boolean flag, and appliedNormalizationRules records the ones that
// actually changed the output. The bucket-level rules live here so any HealthDataSource can
// apply them identically. Sleep-interval merge and time-zone attribution operate on raw
// samples, not daily buckets, so they live in the device sleep path (HealthKitService) and
// are named in NormalizationFlags for completeness. (brief section 3 rule 6 / section 7)
public enum Normalization {
    public static func apply(to result: HealthResult, flags: NormalizationFlags, aggregation: Aggregation) -> HealthResult {
        var buckets = result.buckets
        var fired: [String] = []

        // Round to canonical two-decimal precision.
        if flags.unitCanonicalization {
            var changed = false
            buckets = buckets.map { bucket in
                guard let value = bucket.value else { return bucket }
                let rounded = (value * 100).rounded() / 100
                if rounded != value { changed = true }
                var updated = bucket
                updated.value = rounded
                return updated
            }
            if changed { fired.append("unitCanonicalization") }
        }

        // Collapse duplicate source names so a phone and watch writing the same sample are
        // not double counted in the source list.
        if flags.sourceDeduplication {
            var changed = false
            buckets = buckets.map { bucket in
                var seen = Set<String>()
                var deduped: [String] = []
                for name in bucket.sourceNames where seen.insert(name).inserted {
                    deduped.append(name)
                }
                if deduped.count != bucket.sourceNames.count { changed = true }
                var updated = bucket
                updated.sourceNames = deduped
                return updated
            }
            if changed { fired.append("sourceDeduplication") }
        }

        // Drop values more than three standard deviations from the mean.
        if flags.outlierFlagging {
            let values = buckets.compactMap { $0.value }
            if values.count >= 3 {
                let mean = values.reduce(0, +) / Double(values.count)
                let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)
                let sd = variance.squareRoot()
                if sd > 0 {
                    var changed = false
                    buckets = buckets.map { bucket in
                        guard let value = bucket.value, abs(value - mean) > 3 * sd else { return bucket }
                        changed = true
                        var updated = bucket
                        updated.value = nil
                        updated.sampleCount = 0
                        return updated
                    }
                    if changed { fired.append("outlierFlagging") }
                }
            }
        }

        // Recompute coverage after any value changes.
        let observed = buckets.filter { $0.value != nil }.count
        var missingDates = buckets.filter { $0.value == nil }.map { $0.start }

        // When gap detection is off, the result does not surface missing dates.
        if flags.gapDetection {
            if !missingDates.isEmpty { fired.append("gapDetection") }
        } else {
            missingDates = []
        }

        let coverage = Coverage(expectedBuckets: buckets.count, observedBuckets: observed, missingDates: missingDates)

        // Two defensible means. Daily-weighted gives every day equal weight (the default, since
        // "average daily X" means the mean of the daily values); sample-weighted means over the
        // whole interval, weighting each day by its sample count. They differ when sampling
        // density varies by day. (brief section 8)
        let summary = recomputedSummary(buckets: buckets, aggregation: aggregation, metricKind: result.metric.kind, dailyWeighted: flags.dailyWeightedMean, fired: &fired)

        let allSources = Set(buckets.flatMap { $0.sourceNames }).sorted()

        return HealthResult(
            metric: result.metric,
            unit: result.unit,
            interval: result.interval,
            summary: summary,
            buckets: buckets,
            coverage: coverage,
            sourceNames: allSources.isEmpty ? result.sourceNames : allSources,
            appliedNormalizationRules: fired
        )
    }

    private static func recomputedSummary(buckets: [MetricBucket], aggregation: Aggregation, metricKind: MetricKind, dailyWeighted: Bool, fired: inout [String]) -> Double? {
        let values = buckets.compactMap { $0.value }
        guard !values.isEmpty else { return nil }
        switch aggregation {
        case .mean:
            let equalWeight = values.reduce(0, +) / Double(values.count)
            let weightedPairs = buckets.compactMap { bucket in bucket.value.map { ($0, max(bucket.sampleCount, 1)) } }
            let totalWeight = weightedPairs.map { $0.1 }.reduce(0, +)
            let sampleWeighted = totalWeight > 0
                ? weightedPairs.map { $0.0 * Double($0.1) }.reduce(0, +) / Double(totalWeight)
                : equalWeight
            if dailyWeighted, equalWeight != sampleWeighted { fired.append("dailyWeightedMean") }
            return dailyWeighted ? equalWeight : sampleWeighted
        case .sum:
            return metricKind == .discrete ? nil : values.reduce(0, +)
        case .min:
            return values.min()
        case .max:
            return values.max()
        case .latest:
            return buckets.last(where: { $0.value != nil })?.value
        case .dailySeries:
            return nil
        }
    }
}
