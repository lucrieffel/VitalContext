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
    // Sleep-derived measures served from the Supabase dataset's precomputed daily values (the
    // dataset stores each directly). Appended for the same index-stability reason. Respiratory
    // rate and sleep efficiency are plain daily figures; sleep onset is signed minutes from
    // midnight. All three are registered out of scope (MetricRegistry) — queryable by the
    // baseline tool and the dataset source, not yet part of the benchmark's in-scope set.
    case respiratoryRate
    case sleepOnsetTime
    case sleepEfficiency
    // Workout time: minutes spent in recorded workouts, summed per day. Distinct from
    // exerciseTime (Apple exercise minutes): the benchmark answer keys score "exercise" and
    // "workout" questions on this measure, not on exercise minutes. Appended, not inserted,
    // for the same index-stability reason as above.
    case workoutDuration
    // Promoted from the dataset so a cause question carries all eleven of the contract's
    // cause_list rather than nine. walking_distance is a daily distance in metres;
    // vo2_max is a cardiorespiratory-fitness reading in mL/(kg·min). Both are in the dataset
    // and queryable by the baseline tool; like the others above they stay out of the generable
    // set (MetricRegistry.inScope = false). Appended, not inserted, for index stability.
    // (Round2 item 11b)
    case walkingDistance
    case vo2Max

    // Discrete metrics use discreteAverage/min/max; a sum of them is meaningless and
    // returns nil. Cumulative metrics use cumulativeSum. Sleep is an interval that must
    // be assembled from category samples, never read as a single value. (brief section 8)
    public var kind: MetricKind {
        switch self {
        case .restingHeartRate, .heartRate, .heartRateVariabilitySDNN,
             .respiratoryRate, .sleepOnsetTime, .sleepEfficiency:
            return .discrete
        case .stepCount, .activeEnergy, .exerciseTime, .workoutDuration, .walkingDistance:
            return .cumulative
        case .vo2Max:
            return .discrete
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
        case .exerciseTime, .workoutDuration:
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
        // Daily walking+running distance in metres; VO2 max in millilitres of oxygen per
        // kilogram of body mass per minute. (display_conventions canonical_units)
        case .walkingDistance:
            return "m"
        case .vo2Max:
            return "mL/(kg*min)"
        }
    }

    /// What a value carried in `canonicalUnit` is multiplied by to reach the unit the CONTRACT
    /// reports in.
    ///
    /// Only sleep differs: the pipeline carries hours while the contract carries minutes, so 60.
    /// Stated once here because two places need it for different reasons and they must not drift:
    /// `MetricID.canonical` converts a value before it is grouped or mirrored, and
    /// `Normalization` rounds at a precision measured in the contract's unit rather than the
    /// carried one. Rounding in the carried unit quantised sleep to 36-second steps, which is
    /// coarser than the minute the contract works in, and a night of 359.9 minutes became 6.00
    /// hours and fell out of the "less than 6 hours" group the question asked for.
    public var canonicalScale: Double {
        self == .sleepDuration ? 60 : 1
    }
}
