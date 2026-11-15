// PLACEHOLDER BASELINE
// Owner: synthetic-data / evaluation teammate.
// This deterministic stand-in lets teammates without an iPhone build and test the whole
// pipeline on a plain Mac. Known gaps to be filled by the owner: multi-writer conflict
// artifacts, realistic circadian and weekly patterns, sleep-stage category samples, and
// injected coverage gaps modeling real device non-wear. Swap via makeSyntheticSource(...).

import Foundation
import HealthDataKit

public struct SyntheticSource: HealthDataSource {
    public let kind: HealthDataSourceKind = .synthetic
    public let seed: UInt64
    private let calendar: Calendar

    public init(seed: UInt64 = 42) {
        self.seed = seed
        // A FIXED calendar, so bucket boundaries and therefore values are identical on every
        // machine independent of the host time zone — and the project's fixed zone rather than
        // UTC, so they are identical to the windows asked of them.
        //
        // This was UTC, which met the first requirement and broke the second. Every window is
        // resolved in America/Los_Angeles, so `alignedStart` floored an LA start-of-day to the
        // UTC day before it and a 182-day window came back with **183** buckets: a partial
        // seven-hour bucket at each end, the last of them carrying the value of a day OUTSIDE
        // the window. A plain steps question on `--source generator` rendered "across 163 of 183
        // days" for a window 182 days long, and every coverage percentage and daily-row count on
        // this source was off by one the same way. (tracker item 28)
        //
        // The values themselves do not move. `dayNumber` is `bucketStart.timeIntervalSince1970 /
        // 86_400`, an absolute index, and Los Angeles is always behind UTC — so LA midnight on a
        // date and UTC midnight on that same date fall in the same UTC day and give the same
        // index. What changes is that the out-of-window bucket is gone and the denominators are
        // the windows' own. The item feared "every figure the generator has ever produced moves
        // with it"; that was wrong, and the tests below say so.
        self.calendar = ReferenceClock.calendar
    }

    public func availability(for metric: HealthMetric) async -> MetricAvailability {
        .available
    }

    public func query(_ query: HealthQuery, flags: NormalizationFlags) async throws -> HealthResult {
        let interval = query.interval
        let boundaries = bucketBoundaries(start: interval.start, end: interval.end, granularity: query.granularity)

        var buckets: [MetricBucket] = []
        var missingDates: [Date] = []
        var sourceSet: Set<String> = []

        for (bucketStart, bucketEnd) in boundaries {
            let dayNumber = Int(bucketStart.timeIntervalSince1970 / 86_400)
            var rng = SplitMix64(seed: bucketSeed(metric: query.metric, dayNumber: dayNumber))

            // A deterministic ~1-in-9 non-wear day, so Coverage is exercised without any
            // reliance on wall-clock randomness.
            let isMissing = dayNumber % 9 == 0
            let sources = sourceNames(for: query.metric, policy: query.sourcePolicy)
            sources.forEach { sourceSet.insert($0) }

            if isMissing {
                missingDates.append(bucketStart)
                buckets.append(MetricBucket(start: bucketStart, end: bucketEnd, value: nil, sampleCount: 0, sourceNames: []))
            } else {
                let value = sampleValue(for: query.metric, rng: &rng)
                let sampleCount = query.metric.kind == .cumulative ? Int(6 + rng.nextUnitDouble() * 40) : Int(1 + rng.nextUnitDouble() * 12)
                buckets.append(MetricBucket(start: bucketStart, end: bucketEnd, value: value, sampleCount: sampleCount, sourceNames: sources))
            }
        }

        let summary = summarize(buckets: buckets, aggregation: query.aggregation, metric: query.metric)
        let observed = buckets.filter { $0.value != nil }.count
        let coverage = Coverage(expectedBuckets: buckets.count, observedBuckets: observed, missingDates: missingDates)

        let raw = HealthResult(
            metric: query.metric,
            unit: query.metric.canonicalUnit,
            interval: interval,
            summary: summary,
            buckets: buckets,
            coverage: coverage,
            sourceNames: sourceSet.sorted(),
            appliedNormalizationRules: []
        )
        return Normalization.apply(to: raw, flags: flags, aggregation: query.aggregation)
    }

    private func bucketSeed(metric: HealthMetric, dayNumber: Int) -> UInt64 {
        let metricSalt = UInt64(HealthMetric.allCases.firstIndex(of: metric) ?? 0) &* 0x100
        return seed ^ metricSalt ^ UInt64(bitPattern: Int64(dayNumber))
    }

    private func sampleValue(for metric: HealthMetric, rng: inout SplitMix64) -> Double {
        let r = rng.nextUnitDouble()
        let value: Double
        switch metric {
        case .restingHeartRate:
            value = 50 + r * 30
        case .heartRate:
            value = 60 + r * 45
        case .heartRateVariabilitySDNN:
            // Typical adult SDNN spans roughly 20-100 ms.
            value = 20 + r * 80
        case .stepCount:
            value = 3_000 + r * 12_000
        case .activeEnergy:
            value = 200 + r * 800
        case .exerciseTime:
            value = r * 90
        case .workoutDuration:
            // Workout minutes per day: many days have none, active days run to ~two hours.
            value = r < 0.4 ? 0 : r * 120
        case .sleepDuration:
            value = 5 + r * 4
        case .sleepEfficiency:
            // The dataset's efficiency ignores time to fall asleep, so it runs high:
            // 87-98% (DATA_DICTIONARY).
            value = 87 + r * 11
        case .respiratoryRate:
            value = 12 + r * 6
        case .sleepOnsetTime:
            // Signed minutes from midnight: roughly 10:30 p.m. to 1:30 a.m.
            value = -90 + r * 180
        case .walkingDistance:
            // Daily walking+running distance in metres: roughly 0 to 12 km.
            value = r * 12_000
        case .vo2Max:
            // Cardiorespiratory fitness in mL/(kg·min): a plausible adult 30 to 55.
            value = 30 + r * 25
        }
        // Two decimals of the CONTRACT's unit, as Normalization rounds: in the carried unit this
        // quantised generated sleep to 36-second steps, so no generated night could ever sit
        // between two minutes and a fixture could not reproduce the round-3 cut-off defect.
        let scale = metric.canonicalScale
        return ((value * scale * 100).rounded() / 100) / scale
    }

    private func sourceNames(for metric: HealthMetric, policy: SourcePolicy) -> [String] {
        switch policy {
        case .ownAppOnly:
            return ["VitalContext"]
        case .preferWatch:
            return ["Synthetic Watch"]
        case .allSources:
            switch metric {
            case .stepCount:
                return ["Synthetic iPhone", "Synthetic Watch"]
            default:
                return ["Synthetic Watch"]
            }
        }
    }

    private func summarize(buckets: [MetricBucket], aggregation: Aggregation, metric: HealthMetric) -> Double? {
        let values = buckets.compactMap { $0.value }
        guard !values.isEmpty else { return nil }
        switch aggregation {
        case .mean:
            return values.reduce(0, +) / Double(values.count)
        case .sum:
            // A sum of a discrete metric is meaningless. (brief section 8)
            return metric.kind == .discrete ? nil : values.reduce(0, +)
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

    private func bucketBoundaries(start: Date, end: Date, granularity: BucketGranularity) -> [(Date, Date)] {
        guard start < end else { return [] }
        if granularity == .none {
            return [(start, end)]
        }

        let component: Calendar.Component
        switch granularity {
        case .hourly: component = .hour
        case .weekly: component = .weekOfYear
        case .daily, .none: component = .day
        }

        var result: [(Date, Date)] = []
        var cursor = alignedStart(start, granularity: granularity)
        while cursor < end {
            guard let next = calendar.date(byAdding: component, value: 1, to: cursor) else { break }
            let bucketStart = max(cursor, start)
            let bucketEnd = min(next, end)
            if bucketStart < bucketEnd {
                result.append((bucketStart, bucketEnd))
            }
            cursor = next
        }
        return result
    }

    private func alignedStart(_ date: Date, granularity: BucketGranularity) -> Date {
        switch granularity {
        case .none:
            return date
        case .hourly:
            let comps = calendar.dateComponents([.year, .month, .day, .hour], from: date)
            return calendar.date(from: comps) ?? date
        case .daily:
            return calendar.startOfDay(for: date)
        case .weekly:
            return calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        }
    }
}

public func makeSyntheticSource(seed: UInt64 = 42) -> HealthDataSource {
    SyntheticSource(seed: seed)
}
