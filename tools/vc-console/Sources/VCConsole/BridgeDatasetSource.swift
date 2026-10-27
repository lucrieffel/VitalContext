// The console's route to the same Supabase dataset the app reads.
//
// SupabaseDatasetSource lives in the app target and depends on supabase-swift, which the
// package deliberately does not, so the console cannot import it. Instead the bridge on the
// Windows host performs the authenticated REST read and hands back raw rows; the mapping from
// rows to a HealthResult is mirrored here.
//
// That mapping is a DUPLICATE of DatasetResultBuilder in the app. It is kept deliberately
// line-for-line faithful — day grid, gap handling, sleep minute→hour conversion, cumulative
// sum vs discrete mean, the reduction table — because a console answer that differs from the
// app's answer for the same person and question would be worse than no console at all.
// If the app's builder changes, this must change with it.

import Foundation
import HealthDataKit
import SemanticLayerKit   // ReferenceClock: the fixed day-boundary calendar

struct DatasetDayRow: Equatable {
    let localDate: String
    let value: Double?
    let sampleCount: Int?
    let sourceNames: [String]?
}

enum BridgeDatasetError: LocalizedError {
    case unsupportedMetric(HealthMetric)
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedMetric(let metric):
            return "\(metric.rawValue) is not part of the dataset yet."
        case .unreachable(let detail):
            return "Dataset bridge unreachable: \(detail)"
        }
    }
}

struct BridgeDatasetSource: HealthDataSource {
    let kind: HealthDataSourceKind = .synthetic
    let client: BridgeClient
    let personID: String

    private var calendar: Calendar { ReferenceClock.calendar }

    /// The thirteen measures that map to a HealthMetric case (dataset_variable.swift_health_metric).
    /// The remaining dataset measures have no enum case yet.
    ///
    /// The same map as the app's SupabaseDatasetSource.variableID, which Luc keeps in step.
    /// Both switches are exhaustive on purpose: a metric added to the enum breaks this file
    /// until it is mapped, rather than silently reporting the measure as absent from the
    /// dataset. workoutDuration arrived that way and did exactly that.
    static func variableID(for metric: HealthMetric) -> String? {
        switch metric {
        case .stepCount: return "steps"
        case .activeEnergy: return "active_energy"
        case .exerciseTime: return "exercise_minutes"
        case .heartRate: return "heart_rate"
        case .restingHeartRate: return "resting_heart_rate"
        case .heartRateVariabilitySDNN: return "hrv_sdnn"
        case .sleepDuration: return "sleep_duration"
        case .sleepEfficiency: return "sleep_efficiency"
        case .respiratoryRate: return "respiratory_rate"
        case .sleepOnsetTime: return "sleep_onset_time"
        // Time in recorded workouts, NOT Apple exercise minutes (.exerciseTime -> the separate
        // exercise_minutes variable). The benchmark keys score "exercise" and "workout"
        // questions on this one. (scorecard round 2)
        case .workoutDuration: return "workout_duration"
        case .walkingDistance: return "walking_distance"
        case .vo2Max: return "vo2_max"
        }
    }

    /// The person's first and last recorded day, from dataset_person.
    ///
    /// Asked once per question rather than cached, because a run can switch person between
    /// questions and a stale extent would place a "full record" window over the wrong span.
    func recordExtent() async -> DateInterval? {
        // The route answers under "persons", not "rows". Read the wrong key and this returns
        // nil silently, so every "full record" question throws recordExtentUnknown and the
        // period looks unsupported rather than unplumbed. Found by running the bridge.
        guard let reply = await client.post("/persons", body: [:]),
              let rows = reply["persons"] as? [[String: Any]] else { return nil }
        guard let row = rows.first(where: { $0["person_id"] as? String == personID }),
              let startText = row["record_start"] as? String,
              let start = Self.date(fromLocalDate: startText, calendar: calendar)
        else { return nil }

        // The extent ends on the reference day: the dataset's last day is the clock's, and a
        // record_days count that disagreed would move the window off real data.
        let end = calendar.startOfDay(for: ReferenceClock.datasetEnd)
        guard start <= end else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// A YYYY-MM-DD day in the reference calendar.
    static func date(fromLocalDate text: String, calendar: Calendar) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    func availability(for metric: HealthMetric) async -> MetricAvailability {
        Self.variableID(for: metric) == nil
            ? .unavailable(reason: "\(metric.rawValue) is not in the dataset.")
            : .available
    }

    func query(_ query: HealthQuery, flags: NormalizationFlags) async throws -> HealthResult {
        guard let variableID = Self.variableID(for: query.metric) else {
            throw BridgeDatasetError.unsupportedMetric(query.metric)
        }
        guard let bounds = Self.dateBounds(for: query.interval, calendar: calendar) else {
            return Normalization.apply(
                to: Self.emptyResult(metric: query.metric, interval: query.interval),
                flags: flags,
                aggregation: query.aggregation
            )
        }

        let reply = await client.post("/dataset", body: [
            "person_id": personID,
            "variable_id": variableID,
            "from": bounds.from,
            "to": bounds.to
        ], timeout: 60)

        guard let reply else { throw BridgeDatasetError.unreachable("no response") }
        if let error = reply["error"] as? String { throw BridgeDatasetError.unreachable(error) }

        let raw = reply["rows"] as? [[String: Any]] ?? []
        let rows = raw.map { row in
            DatasetDayRow(
                localDate: row["local_date"] as? String ?? "",
                value: row["value"] as? Double,
                sampleCount: row["sample_count"] as? Int,
                sourceNames: row["source_names"] as? [String]
            )
        }

        return Self.build(rows: rows, query: query, flags: flags, calendar: calendar)
    }

    // MARK: - Mirror of DatasetResultBuilder

    static func build(rows: [DatasetDayRow], query: HealthQuery, flags: NormalizationFlags, calendar: Calendar) -> HealthResult {
        let interval = query.interval
        let dayStarts = dayGrid(from: interval.start, to: interval.end, calendar: calendar)
        guard !dayStarts.isEmpty else {
            return Normalization.apply(
                to: emptyResult(metric: query.metric, interval: interval),
                flags: flags,
                aggregation: query.aggregation
            )
        }

        // A day with no row at all (before record_start) and a day whose value is NULL are both
        // coverage gaps — never zero.
        var rowsByDate: [String: DatasetDayRow] = [:]
        for row in rows { rowsByDate[row.localDate] = row }

        let isCumulative = query.metric.kind == .cumulative
        // sleep_duration is stored in minutes; HealthMetric.sleepDuration.canonicalUnit is hours.
        let toHours = query.metric == .sleepDuration

        var buckets: [MetricBucket] = []
        var missingDates: [Date] = []
        var sourceSet: Set<String> = []

        for (bucketStart, bucketEnd) in bucketBoundaries(dayStarts: dayStarts, granularity: query.granularity, intervalEnd: interval.end, calendar: calendar) {
            var values: [Double] = []
            var sampleTotal = 0
            var bucketSources: Set<String> = []

            var cursor = bucketStart
            while cursor < bucketEnd {
                if let row = rowsByDate[dateString(cursor, calendar: calendar)], let value = row.value {
                    values.append(toHours ? value / 60.0 : value)
                    sampleTotal += row.sampleCount ?? 1
                    (row.sourceNames ?? []).forEach { bucketSources.insert($0); sourceSet.insert($0) }
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }

            if values.isEmpty {
                missingDates.append(bucketStart)
                buckets.append(MetricBucket(start: bucketStart, end: bucketEnd, value: nil, sampleCount: 0, sourceNames: []))
            } else {
                // Cumulative metrics add across the days in a bucket, discrete metrics average.
                // At daily granularity each bucket holds one day, so both reduce to that value.
                let combined = isCumulative
                    ? values.reduce(0, +)
                    : values.reduce(0, +) / Double(values.count)
                buckets.append(MetricBucket(
                    start: bucketStart,
                    end: bucketEnd,
                    value: combined,
                    sampleCount: sampleTotal,
                    sourceNames: bucketSources.sorted()
                ))
            }
        }

        let observed = buckets.filter { $0.value != nil }.count
        let raw = HealthResult(
            metric: query.metric,
            unit: query.metric.canonicalUnit,
            interval: interval,
            summary: summarize(buckets: buckets, aggregation: query.aggregation, isCumulative: isCumulative),
            buckets: buckets,
            coverage: Coverage(expectedBuckets: buckets.count, observedBuckets: observed, missingDates: missingDates),
            sourceNames: sourceSet.sorted(),
            appliedNormalizationRules: []
        )
        return Normalization.apply(to: raw, flags: flags, aggregation: query.aggregation)
    }

    static func dateBounds(for interval: DateInterval, calendar: Calendar) -> (from: String, to: String)? {
        let days = dayGrid(from: interval.start, to: interval.end, calendar: calendar)
        guard let first = days.first, let last = days.last else { return nil }
        return (dateString(first, calendar: calendar), dateString(last, calendar: calendar))
    }

    static func dayGrid(from start: Date, to end: Date, calendar: Calendar) -> [Date] {
        guard start < end else { return [] }
        var days: [Date] = []
        var cursor = calendar.startOfDay(for: start)
        while cursor < end {
            days.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return days
    }

    static func bucketBoundaries(dayStarts: [Date], granularity: BucketGranularity, intervalEnd: Date, calendar: Calendar) -> [(Date, Date)] {
        guard !dayStarts.isEmpty else { return [] }
        guard granularity == .weekly else {
            return dayStarts.map { day in
                let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
                return (day, min(next, intervalEnd))
            }
        }

        var result: [(Date, Date)] = []
        var cursor = calendar.dateInterval(of: .weekOfYear, for: dayStarts[0])?.start ?? dayStarts[0]
        let lastDay = dayStarts[dayStarts.count - 1]
        while cursor <= lastDay {
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: cursor) else { break }
            result.append((max(cursor, dayStarts[0]), min(next, intervalEnd)))
            cursor = next
        }
        return result
    }

    static func dateString(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func summarize(buckets: [MetricBucket], aggregation: Aggregation, isCumulative: Bool) -> Double? {
        let values = buckets.compactMap { $0.value }
        guard !values.isEmpty else { return nil }
        switch aggregation {
        case .mean:
            return values.reduce(0, +) / Double(values.count)
        case .sum:
            // Summing a discrete metric is meaningless.
            return isCumulative ? values.reduce(0, +) : nil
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

    static func emptyResult(metric: HealthMetric, interval: DateInterval) -> HealthResult {
        HealthResult(
            metric: metric,
            unit: metric.canonicalUnit,
            interval: interval,
            summary: nil,
            buckets: [],
            coverage: Coverage(expectedBuckets: 0, observedBuckets: 0, missingDates: []),
            sourceNames: [],
            appliedNormalizationRules: []
        )
    }
}
