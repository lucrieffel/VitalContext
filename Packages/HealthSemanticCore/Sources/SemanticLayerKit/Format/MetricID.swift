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
        case .walkingDistance: return "walking_distance"
        case .vo2Max: return "vo2_max"
        }
    }

    /// What the model-facing prose calls a measurement. (display_conventions: measurement_labels)
    ///
    /// NOT the same as `MetricRegistry.definition(for:).displayName`, which is the app's UI
    /// name. The contract names five of the eleven differently, and the wording it specifies is
    /// what its worked examples and the benchmark answer keys use:
    ///
    ///     sleepDuration              "Sleep duration"                -> time asleep
    ///     exerciseTime               "Exercise time"                 -> exercise minutes
    ///     sleepOnsetTime             "Sleep onset time"              -> bedtime
    ///     heartRateVariabilitySDNN   "Heart rate variability (SDNN)" -> heart rate variability
    ///     respiratoryRate            "Respiratory rate"              -> breathing rate
    ///
    /// FLAG FOR THE TEAM: the other sections still build their prose from displayName, so an
    /// existing pack says "Sleep duration" where the contract says "time asleep". Only the
    /// grouped section uses this, because it is new and had the examples to match. Sweeping the
    /// rest changes the model-facing text of every question in A3 and A4, which is a deliberate
    /// decision rather than a tidy-up.
    public static func label(for metric: HealthMetric) -> String {
        switch metric {
        case .sleepDuration: return "time asleep"
        case .sleepOnsetTime: return "bedtime"
        case .restingHeartRate: return "resting heart rate"
        case .heartRate: return "heart rate"
        case .exerciseTime: return "exercise minutes"
        case .workoutDuration: return "workout time"
        case .activeEnergy: return "active energy"
        case .stepCount: return "steps"
        case .sleepEfficiency: return "sleep efficiency"
        case .heartRateVariabilitySDNN: return "heart rate variability"
        case .respiratoryRate: return "breathing rate"
        case .walkingDistance: return "walking distance"
        case .vo2Max: return "VO2 max"
        }
    }

    /// The label with its first letter capitalised, for the start of a sentence.
    public static func sentenceLabel(for metric: HealthMetric) -> String {
        let text = label(for: metric)
        return text.prefix(1).uppercased() + text.dropFirst()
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
        case .sleepDuration, .sleepEfficiency, .sleepOnsetTime:
            isSleep = true
        // Breathing rate counts in DAYS, not nights.
        //
        // This file used to count it in nights, on the reasoning that the watch records it
        // overnight and leaves it blank when no sleep was recorded, so "27 of 28 days" would
        // overstate the denominator. The contract decides otherwise and is explicit about the
        // boundary: `counts.nouns.sleep_metrics` is "the six sleep_* ids, deep_sleep_minutes
        // and rem_sleep_minutes", and respiratory_rate is not one of them. Its own reference
        // pack says "Breathing rate averaged 15.3 breaths/min across 2 of 7 days".
        case .respiratoryRate, .stepCount, .activeEnergy, .exerciseTime, .workoutDuration,
             .heartRate, .restingHeartRate, .heartRateVariabilitySDNN,
             .walkingDistance, .vo2Max:
            isSleep = false
        }
        if plural { return isSleep ? "nights" : "days" }
        return isSleep ? "night" : "day"
    }
}
