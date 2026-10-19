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

    // Appended for the same reason. These three are in the dataset and were being asked
    // about by the benchmark with no case to resolve to, so every question naming one was
    // skipped rather than answered. (scorecard: "missing metrics")
    case sleepEfficiency
    case respiratoryRate
    case sleepOnsetTime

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
        // A ratio, a rate and a clock time. Each is one reading per night and a total of
        // them means nothing, so they aggregate like the other discrete metrics.
        case .sleepEfficiency, .respiratoryRate, .sleepOnsetTime:
            return .discrete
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
        case .sleepEfficiency:
            return "%"
        // Breaths per minute. The dataset stores it in the same unit as heart rate.
        case .respiratoryRate:
            return "count/min"
        // SIGNED minutes from midnight, so an 11:12 p.m. bedtime is -48 and 1:12 a.m. is
        // +72. That is what makes a mean bedtime an ordinary arithmetic mean instead of a
        // circular one, and it is how the dataset stores it (DATA_DICTIONARY: -600 to 900).
        case .sleepOnsetTime:
            return "min from midnight"
        }
    }
}
