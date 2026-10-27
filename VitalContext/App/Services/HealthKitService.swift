// Activates once HealthSemanticCore is linked to the app target. It imports HealthKit, so
// per brief 2.2 it stays in App/Services and never leaks an HK type across the
// HealthDataSource boundary: everything returned is a HealthDataKit domain type.
#if canImport(HealthDataKit)
import Foundation
import HealthKit
import HealthDataKit

enum HealthKitError: LocalizedError {
    case dataUnavailable
    case unsupportedMetric(HealthMetric)
    case missingType(HealthMetric)

    var errorDescription: String? {
        switch self {
        case .dataUnavailable:
            return "HealthKit is not available on this device."
        case .unsupportedMetric(let metric):
            return "\(metric.rawValue) is not supported from HealthKit yet."
        case .missingType(let metric):
            return "No HealthKit type is mapped for \(metric.rawValue)."
        }
    }
}

// Per-metric authorization, for display in Setup. HealthKit deliberately does not disclose
// read authorization, so this reflects share/write permission for types the app requests to
// write, and .readOnly for types the app only reads. (brief section 8, grounding fact 5)
enum HealthAuthState: Sendable, Equatable {
    case authorized
    case denied
    case notRequested
    case readOnly
    case unavailable

    var label: String {
        switch self {
        case .authorized: return "Authorized"
        case .denied: return "Denied"
        case .notRequested: return "Not requested"
        case .readOnly: return "Read-only"
        case .unavailable: return "Unavailable"
        }
    }
}

final class HealthKitService: HealthDataSource {
    let kind: HealthDataSourceKind = .healthKit

    private let healthStore = HKHealthStore()
    private let calendar: Calendar

    init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    // MARK: Authorization

    // All six read types, and the write types needed for the Phase 7 seeding utility.
    // appleExerciseTime is a derived type an app cannot write, so it is read-only.
    static var readObjectTypes: Set<HKObjectType> {
        [
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.heartRate),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.stepCount),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.appleExerciseTime),
            HKCategoryType(.sleepAnalysis)
        ]
    }

    static var shareSampleTypes: Set<HKSampleType> {
        [
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.heartRate),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.stepCount),
            HKQuantityType(.activeEnergyBurned),
            HKCategoryType(.sleepAnalysis)
        ]
    }

    func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.dataUnavailable }
        try await healthStore.requestAuthorization(toShare: Self.shareSampleTypes, read: Self.readObjectTypes)
    }

    // HealthKit does not report read denials: an empty result and a denied permission are
    // indistinguishable, so presence is reported as unknown rather than claimed. (brief 8)
    func availability(for metric: HealthMetric) async -> MetricAvailability {
        guard HKHealthStore.isHealthDataAvailable() else {
            return .unavailable(reason: "HealthKit is not available on this device.")
        }
        if metric.kind == .interval {
            return .unavailable(reason: "Sleep duration is not available from HealthKit yet.")
        }
        return .unknown
    }

    // The sample type backing a metric, for authorization introspection.
    private func sampleType(for metric: HealthMetric) -> HKSampleType? {
        if metric == .sleepDuration { return HKCategoryType(.sleepAnalysis) }
        return Self.quantityMapping(for: metric)?.type
    }

    // Read grants are not disclosable, so a type the app only reads reports .readOnly; a type
    // the app also requests to share reports its share authorization. (brief section 8)
    func authorizationState(for metric: HealthMetric) -> HealthAuthState {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        guard let type = sampleType(for: metric) else { return .unavailable }
        guard Self.shareSampleTypes.contains(type) else { return .readOnly }
        switch healthStore.authorizationStatus(for: type) {
        case .sharingAuthorized: return .authorized
        case .sharingDenied: return .denied
        case .notDetermined: return .notRequested
        @unknown default: return .notRequested
        }
    }

    // MARK: Seeding (debug only)

    // Writes known app-attributed samples so a query can be validated against a value we
    // control. Multi-writer conflict artifacts cannot be staged in real HealthKit — those
    // run through SyntheticSource instead. (brief section 8)
    func seed(metric: HealthMetric, days: Int, value: Double) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.dataUnavailable }
        guard let mapping = Self.quantityMapping(for: metric) else { throw HealthKitError.missingType(metric) }

        let end = calendar.startOfDay(for: Date())
        var samples: [HKQuantitySample] = []
        for offset in 0..<max(days, 1) {
            guard let dayStart = calendar.date(byAdding: .day, value: -offset, to: end),
                  let sampleTime = calendar.date(byAdding: .hour, value: 9, to: dayStart) else { continue }
            let quantity = HKQuantity(unit: mapping.unit, doubleValue: value)
            samples.append(HKQuantitySample(type: mapping.type, quantity: quantity, start: sampleTime, end: sampleTime))
        }
        try await healthStore.save(samples)
    }

    // MARK: Query

    func query(_ query: HealthQuery, flags: NormalizationFlags) async throws -> HealthResult {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthKitError.dataUnavailable }
        guard query.metric.kind != .interval else { throw HealthKitError.unsupportedMetric(query.metric) }
        guard let mapping = Self.quantityMapping(for: query.metric) else {
            throw HealthKitError.missingType(query.metric)
        }

        let interval = query.interval
        // .separateBySource populates HKStatistics.sources without changing the combined
        // value. Discrete metrics average, cumulative metrics sum. (brief 8)
        var options: HKStatisticsOptions = mapping.isCumulative ? [.cumulativeSum] : [.discreteAverage]
        options.insert(.separateBySource)

        // Anchor on the user's calendar day, not a fixed 86,400s offset. (brief phase 3)
        let anchor = calendar.startOfDay(for: interval.start)
        let samplePredicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end, options: [.strictStartDate])
        let predicate = HKSamplePredicate.quantitySample(type: mapping.type, predicate: samplePredicate)

        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: predicate,
            options: options,
            anchorDate: anchor,
            intervalComponents: Self.dateComponents(for: query.granularity)
        )

        let collection = try await descriptor.result(for: healthStore)

        var buckets: [MetricBucket] = []
        var missingDates: [Date] = []
        var sourceSet: Set<String> = []

        collection.enumerateStatistics(from: interval.start, to: interval.end) { statistics, _ in
            let value = mapping.isCumulative
                ? statistics.sumQuantity()?.doubleValue(for: mapping.unit)
                : statistics.averageQuantity()?.doubleValue(for: mapping.unit)
            let names = statistics.sources?.map { $0.name } ?? []
            names.forEach { sourceSet.insert($0) }

            if let value {
                buckets.append(MetricBucket(
                    start: statistics.startDate,
                    end: statistics.endDate,
                    value: value,
                    // Source count proxy; a dedicated sample-count query lands in Phase 7.
                    sampleCount: max(names.count, 1),
                    sourceNames: names
                ))
            } else {
                // Absent data is a value, not an error. (brief 3, rule 3)
                missingDates.append(statistics.startDate)
                buckets.append(MetricBucket(
                    start: statistics.startDate,
                    end: statistics.endDate,
                    value: nil,
                    sampleCount: 0,
                    sourceNames: []
                ))
            }
        }

        let observed = buckets.filter { $0.value != nil }.count
        let raw = HealthResult(
            metric: query.metric,
            unit: query.metric.canonicalUnit,
            interval: interval,
            summary: Self.summarize(buckets: buckets, aggregation: query.aggregation, isCumulative: mapping.isCumulative),
            buckets: buckets,
            coverage: Coverage(expectedBuckets: buckets.count, observedBuckets: observed, missingDates: missingDates),
            sourceNames: sourceSet.sorted(),
            appliedNormalizationRules: []
        )
        return Normalization.apply(to: raw, flags: flags, aggregation: query.aggregation)
    }

    // MARK: Mapping and reduction

    private struct QuantityMapping {
        let type: HKQuantityType
        let unit: HKUnit
        let isCumulative: Bool
    }

    private static func quantityMapping(for metric: HealthMetric) -> QuantityMapping? {
        switch metric {
        case .restingHeartRate:
            return QuantityMapping(type: HKQuantityType(.restingHeartRate), unit: .count().unitDivided(by: .minute()), isCumulative: false)
        case .heartRate:
            return QuantityMapping(type: HKQuantityType(.heartRate), unit: .count().unitDivided(by: .minute()), isCumulative: false)
        case .stepCount:
            return QuantityMapping(type: HKQuantityType(.stepCount), unit: .count(), isCumulative: true)
        case .activeEnergy:
            return QuantityMapping(type: HKQuantityType(.activeEnergyBurned), unit: .kilocalorie(), isCumulative: true)
        case .exerciseTime:
            return QuantityMapping(type: HKQuantityType(.appleExerciseTime), unit: .minute(), isCumulative: true)
        case .heartRateVariabilitySDNN:
            // HRV SDNN is a discrete quantity measured in milliseconds. (HKQuantityTypeIdentifier.heartRateVariabilitySDNN)
            return QuantityMapping(type: HKQuantityType(.heartRateVariabilitySDNN), unit: .secondUnit(with: .milli), isCumulative: false)
        case .respiratoryRate:
            return QuantityMapping(type: HKQuantityType(.respiratoryRate), unit: .count().unitDivided(by: .minute()), isCumulative: false)
        case .walkingDistance:
            // Distance walked and run, a cumulative length. The dataset carries metres.
            return QuantityMapping(type: HKQuantityType(.distanceWalkingRunning), unit: .meter(), isCumulative: true)
        case .vo2Max:
            // mL of oxygen per kilogram of body mass per minute; a discrete reading, not summed.
            let mlPerKgMin = HKUnit.literUnit(with: .milli)
                .unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: .minute()))
            return QuantityMapping(type: HKQuantityType(.vo2Max), unit: mlPerKgMin, isCumulative: false)
        case .sleepDuration, .sleepOnsetTime, .sleepEfficiency:
            // Sleep-derived: assembled from category samples (or unavailable on device),
            // not read as a simple quantity. Served from the dataset, not live HealthKit.
            return nil
        case .workoutDuration:
            // Workout time is summed from HKWorkout samples, not a single quantity type, so
            // there is no statistics-query mapping. Served from the dataset's workout_duration.
            return nil
        }
    }

    // .none collapses to a single value via the summary; the bucket grain stays daily.
    private static func dateComponents(for granularity: BucketGranularity) -> DateComponents {
        switch granularity {
        case .hourly: return DateComponents(hour: 1)
        case .weekly: return DateComponents(weekOfYear: 1)
        case .daily, .none: return DateComponents(day: 1)
        }
    }

    // Statistics are reduced in Swift and handed to the model as finished numbers; the model
    // never does arithmetic. (brief 3, rule 4)
    private static func summarize(buckets: [MetricBucket], aggregation: Aggregation, isCumulative: Bool) -> Double? {
        let values = buckets.compactMap { $0.value }
        guard !values.isEmpty else { return nil }
        switch aggregation {
        case .mean:
            return values.reduce(0, +) / Double(values.count)
        case .sum:
            // Summing a discrete metric is meaningless. (brief 8)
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
}
#endif
