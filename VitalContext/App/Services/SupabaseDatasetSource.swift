// Serves the fixed synthetic dataset from Supabase, scoped to one selected person. Like
// HealthKitService, it lives in the app target (not the HealthDataKit package) so no Supabase
// type ever crosses the HealthDataSource boundary — everything it returns is a domain type.
//
// The dataset is stored as daily figures already shaped like the semantic layer: one
// dataset_metric_day row per person, measure and day, with value NULL on days nothing was
// recorded. This source reads those rows for the requested metric and window; the pure
// DatasetResultBuilder turns them into the same MetricBucket / Coverage result the other two
// sources produce, so it can be unit-tested without a network client.
#if canImport(HealthDataKit) && canImport(Supabase)
import Foundation
import HealthDataKit
import Supabase

// The dataset's world is fixed in the past: 400 days ending 2026-09-20 (a Sunday) in
// America/Los_Angeles. The resolver builds windows relative to "now", so dataset runs must use
// this reference date instead of the wall clock, or every relative window falls past the data.
enum DatasetReference {
    static let timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current

    // Weeks start Monday (data dictionary), which only matters for weekly-granularity buckets.
    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        cal.firstWeekday = 2
        return cal
    }

    // Noon on 2026-09-20 in Los Angeles: midday keeps startOfDay on 2026-09-20 across any
    // plausible host time zone, so the resolver's day math lands on the intended calendar day.
    static let today: Date = {
        var components = DateComponents()
        components.year = 2026
        components.month = 9
        components.day = 20
        components.hour = 12
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 1_790_000_000)
    }()

    // Noon-LA instant for a "YYYY-MM-DD" local_date string. Noon keeps startOfDay on that day
    // across any plausible host time zone, matching the .today convention. nil on a malformed
    // string so the caller can fall back to .today.
    static func date(fromLocalDate localDate: String) -> Date? {
        let parts = localDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        components.hour = 12
        return calendar.date(from: components)
    }
}

enum DatasetSourceError: LocalizedError {
    case unsupportedMetric(HealthMetric)

    var errorDescription: String? {
        switch self {
        case .unsupportedMetric(let metric):
            return "\(metric.rawValue) is not part of the dataset yet."
        }
    }
}

// One dataset_metric_day row. value/sample_count/source_names are NULL on days with no
// recording, so all three are optional.
struct DatasetDayRow: Decodable, Equatable {
    let localDate: String
    let value: Double?
    let sampleCount: Int?
    let sourceNames: [String]?

    enum CodingKeys: String, CodingKey {
        case localDate = "local_date"
        case value
        case sampleCount = "sample_count"
        case sourceNames = "source_names"
    }

    init(localDate: String, value: Double?, sampleCount: Int? = nil, sourceNames: [String]? = nil) {
        self.localDate = localDate
        self.value = value
        self.sampleCount = sampleCount
        self.sourceNames = sourceNames
    }
}

struct SupabaseDatasetSource: HealthDataSource {
    let kind: HealthDataSourceKind = .synthetic

    private let client: SupabaseClient
    private let personID: String
    private let calendar = DatasetReference.calendar

    init(client: SupabaseClient, personID: String) {
        self.client = client
        self.personID = personID
    }

    // The measures that map to a HealthMetric case (variable.swift_health_metric). The remaining
    // dataset measures have no enum case yet and are not served this pass.
    static func variableID(for metric: HealthMetric) -> String? {
        switch metric {
        case .stepCount: return "steps"
        case .activeEnergy: return "active_energy"
        case .exerciseTime: return "exercise_minutes"
        case .heartRate: return "heart_rate"
        case .restingHeartRate: return "resting_heart_rate"
        case .heartRateVariabilitySDNN: return "hrv_sdnn"
        case .sleepDuration: return "sleep_duration"
        case .respiratoryRate: return "respiratory_rate"
        case .sleepOnsetTime: return "sleep_onset_time"
        case .sleepEfficiency: return "sleep_efficiency"
        case .workoutDuration: return "workout_duration"
        case .walkingDistance: return "walking_distance"
        case .vo2Max: return "vo2_max"
        }
    }

    func availability(for metric: HealthMetric) async -> MetricAvailability {
        Self.variableID(for: metric) == nil
            ? .unavailable(reason: "\(metric.rawValue) is not in the dataset.")
            : .available
    }

    func query(_ query: HealthQuery, flags: NormalizationFlags) async throws -> HealthResult {
        guard let variableID = Self.variableID(for: query.metric) else {
            throw DatasetSourceError.unsupportedMetric(query.metric)
        }

        // No whole days in range: nothing to fetch or serve.
        guard let (fromDate, toDate) = DatasetResultBuilder.dateBounds(for: query.interval, calendar: calendar) else {
            return Normalization.apply(
                to: DatasetResultBuilder.emptyResult(metric: query.metric, interval: query.interval),
                flags: flags,
                aggregation: query.aggregation
            )
        }

        let rows: [DatasetDayRow] = try await client
            .from("dataset_metric_day")
            .select("local_date,value,sample_count,source_names")
            .eq("person_id", value: personID)
            .eq("variable_id", value: variableID)
            .gte("local_date", value: fromDate)
            .lte("local_date", value: toDate)
            .order("local_date", ascending: true)
            .execute()
            .value

        return DatasetResultBuilder.build(rows: rows, query: query, flags: flags, calendar: calendar)
    }

    // The person's first recorded day, from dataset_person. "Across my full record" cannot be
    // placed from the clock — it needs the day data begins — and only the source knows it.
    // Without this the app's "whole record" questions throw recordExtentUnknown and abstain,
    // while the console answers them, which makes an app/console comparison unsound for those
    // cases. Mirrors BridgeDatasetSource.recordExtent. (Round2 item 18)
    //
    // nil on any failure, which is the safe outcome: the question abstains rather than being
    // answered over some other window.
    func recordExtent() async -> DateInterval? {
        let rows: [PersonExtentRow]
        do {
            rows = try await client
                .from("dataset_person")
                .select("record_start")
                .eq("person_id", value: personID)
                .limit(1)
                .execute()
                .value
        } catch {
            return nil
        }
        guard let startText = rows.first?.recordStart,
              let start = DatasetReference.date(fromLocalDate: startText) else { return nil }
        let startDay = calendar.startOfDay(for: start)
        // The extent ends on the dataset's last day (the reference instant): the record_days
        // count is not read, because a count that disagreed would move the window off real data.
        let end = calendar.startOfDay(for: DatasetReference.today)
        guard startDay <= end else { return nil }
        return DateInterval(start: startDay, end: end)
    }
}

// Just the field "across my full record" needs from dataset_person.
private struct PersonExtentRow: Decodable {
    let recordStart: String?

    enum CodingKeys: String, CodingKey {
        case recordStart = "record_start"
    }
}

// Pure mapping from fetched rows to a HealthResult. No Supabase or client dependency, so the
// day-grid, gap, unit-conversion and reduction rules are unit-testable in isolation.
enum DatasetResultBuilder {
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

        // Index rows by local date. A day with no row at all (before record_start) and a day
        // whose value is NULL are both coverage gaps.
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
                if let row = rowsByDate[dateString(cursor, calendar: calendar)], let raw = row.value {
                    values.append(toHours ? raw / 60.0 : raw)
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
                // Combine the days inside a bucket by the measure's nature: cumulative metrics
                // add, discrete metrics average. For daily granularity each bucket holds one day,
                // so both reduce to that day's value.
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

    // The first and last local_date the interval touches, as YYYY-MM-DD, for the SQL range
    // filter. nil when the interval covers no whole day.
    static func dateBounds(for interval: DateInterval, calendar: Calendar) -> (from: String, to: String)? {
        let days = dayGrid(from: interval.start, to: interval.end, calendar: calendar)
        guard let first = days.first, let last = days.last else { return nil }
        return (dateString(first, calendar: calendar), dateString(last, calendar: calendar))
    }

    // MARK: Time grid

    // The Los Angeles calendar days the interval [start, end) touches, as day-start instants.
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

    // Bucket boundaries over the day grid. Daily (and the resolver's other non-weekly grains)
    // yield one bucket per day; weekly groups days into calendar weeks.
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
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0)
    }

    // MARK: Reduction

    // Reduce the daily/weekly buckets to a single number in Swift; the model never does
    // arithmetic. Mirrors the reduction in the other two sources. (brief section 3, rule 4)
    static func summarize(buckets: [MetricBucket], aggregation: Aggregation, isCumulative: Bool) -> Double? {
        let values = buckets.compactMap { $0.value }
        guard !values.isEmpty else { return nil }
        switch aggregation {
        case .mean:
            return values.reduce(0, +) / Double(values.count)
        case .sum:
            // Summing a discrete metric is meaningless. (brief section 8)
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
#endif
