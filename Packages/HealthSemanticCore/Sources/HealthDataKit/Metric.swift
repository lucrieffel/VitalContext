import Foundation

public enum MetricKind: String, Codable, Sendable, Equatable {
    case discrete
    case cumulative
    case interval
}

public enum HealthMetric: String, Codable, Sendable, CaseIterable {
    case restingHeartRate
    case heartRate
    case stepCount
    case activeEnergy
    case exerciseTime
    case sleepDuration
    // Appended (not inserted) so existing allCases indices are preserved: SyntheticSource
    // salts its PRNG with the case index, so reordering would silently change every other
    // metric's synthetic values. (see SyntheticSource.bucketSeed)
    case heartRateVariabilitySDNN

    // Discrete metrics use discreteAverage/min/max; a sum of them is meaningless and
    // returns nil. Cumulative metrics use cumulativeSum. Sleep is an interval that must
    // be assembled from category samples, never read as a single value. (brief section 8)
    public var kind: MetricKind {
        switch self {
        case .restingHeartRate, .heartRate, .heartRateVariabilitySDNN:
            return .discrete
        case .stepCount, .activeEnergy, .exerciseTime:
            return .cumulative
        case .sleepDuration:
            return .interval
        }
    }

    public var canonicalUnit: String {
        switch self {
        case .restingHeartRate, .heartRate:
            return "count/min"
        // HRV SDNN is the standard deviation of inter-beat (RR) intervals, measured in
        // milliseconds. (HKQuantityTypeIdentifier.heartRateVariabilitySDNN)
        case .heartRateVariabilitySDNN:
            return "ms"
        case .stepCount:
            return "count"
        case .activeEnergy:
            return "kcal"
        case .exerciseTime:
            return "min"
        case .sleepDuration:
            return "hr"
        }
    }
}
