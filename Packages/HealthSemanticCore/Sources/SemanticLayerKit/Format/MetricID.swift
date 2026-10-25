// The contract's metric ids and canonical units.
//
// spec/display_conventions.yaml keys every value as `<metric_id>.<qualifier>` using snake_case
// ids, while `HealthMetric` is camelCase. This is the single place the two vocabularies meet,
// so a rename shows up as one compile error rather than a dozen silent string mismatches.
//
// It also carries the unit reconciliation: the contract's canonical unit for sleep is MINUTES,
// but `HealthMetric.sleepDuration.canonicalUnit` is hours and the data sources produce hours.
// The values mirror must hold canonical units, so the conversion happens here, once.

import Foundation
import HealthDataKit

public enum MetricID {
    /// The contract's id for a metric, as used in value keys and `dataset_variable.variable_id`.
    public static func id(for metric: HealthMetric) -> String {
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
        case .workoutDuration: return "workout_duration"
        }
    }

    /// Converts a pipeline value into the contract's canonical unit.
    ///
    /// Only sleep differs: the pipeline carries hours, the contract carries minutes. Every
    /// value written to the mirror passes through here, so a mirror entry is always canonical.
    public static func canonical(_ value: Double, for metric: HealthMetric) -> Double {
        metric == .sleepDuration ? value * 60 : value
    }

    /// The noun a count takes for this metric: sleep is counted in nights, everything else in
    /// days (display_conventions §5, `counts.nouns`).
    ///
    /// Sleep efficiency, respiratory rate and sleep onset are all recorded once per night and
    /// are blank when no sleep was recorded (DATA_DICTIONARY), so they count in nights too.
    /// Saying "27 of 28 days" about a figure that only exists on nights slept would misstate
    /// the denominator.
    public static func countNoun(for metric: HealthMetric, plural: Bool = true) -> String {
        let isSleep: Bool
        switch metric {
        case .sleepDuration, .sleepEfficiency, .respiratoryRate, .sleepOnsetTime:
            isSleep = true
        case .stepCount, .activeEnergy, .exerciseTime, .workoutDuration, .heartRate,
             .restingHeartRate, .heartRateVariabilitySDNN:
            isSleep = false
        }
        if plural { return isSleep ? "nights" : "days" }
        return isSleep ? "night" : "day"
    }
}
