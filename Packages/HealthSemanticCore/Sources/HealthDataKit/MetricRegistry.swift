import Foundation

// The metric ontology as data. Every `HealthMetric` case has exactly one `MetricDefinition`
// here (guaranteed by MetricRegistryTests). Five are in scope for the benchmark; the others
// (`heartRate`, `activeEnergy`, `sleepEfficiency`, `respiratoryRate`, `sleepOnsetTime`,
// `workoutDuration`, `walkingDistance`, `vo2Max`) are registered but marked out of scope so they
// can still be listed, resolved and queried without widening the generable set. The remaining
// deferred metrics named in the design doc (time in daylight, walking speed) have no
// `HealthMetric` case yet and are tracked in docs/SemanticLayerDesign.md §2.3 until promoted.
public enum MetricRegistry {
    /// Every registered metric, in a stable display order.
    public static let all: [MetricDefinition] = [
        restingHeartRate,
        heartRateVariabilitySDNN,
        sleepDuration,
        stepCount,
        exerciseTime,
        heartRate,
        activeEnergy,
        sleepEfficiency,
        respiratoryRate,
        sleepOnsetTime,
        workoutDuration,
        walkingDistance,
        vo2Max
    ]

    private static let byMetric: [HealthMetric: MetricDefinition] =
        Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// Total lookup. A missing definition is a programmer error the tests exist to prevent.
    public static func definition(for metric: HealthMetric) -> MetricDefinition {
        guard let definition = byMetric[metric] else {
            preconditionFailure("MetricRegistry has no definition for \(metric.rawValue). MetricRegistryTests should have caught this.")
        }
        return definition
    }

    /// The benchmark test set: the five metrics the app actually implements and evaluates.
    public static var inScope: [MetricDefinition] { all.filter(\.inScope) }

    // MARK: In-scope definitions (the five)

    static let restingHeartRate = MetricDefinition(
        id: .restingHeartRate,
        displayName: "Resting heart rate",
        aliases: ["resting heart rate", "resting hr", "resting pulse", "rhr"],
        hkTypeIdentifier: "HKQuantityTypeIdentifierRestingHeartRate",
        sampleClass: .quantity,
        kind: .discrete,
        canonicalUnit: "count/min",
        aggregationSemantics: .discreteAverage,
        validStatistics: [.mean, .min, .max, .latest, .dailySeries],
        plausibleRange: 30...120,
        expectedRange: 40...100,
        sensitivity: .sensitive,
        domain: .cardio,
        semanticDescription: "Resting heart rate in beats per minute; lower usually reflects better cardiovascular fitness.",
        inScope: true
    )

    static let heartRateVariabilitySDNN = MetricDefinition(
        id: .heartRateVariabilitySDNN,
        displayName: "Heart rate variability (SDNN)",
        aliases: ["heart rate variability sdnn", "heart rate variability", "hrv sdnn", "hrv"],
        hkTypeIdentifier: "HKQuantityTypeIdentifierHeartRateVariabilitySDNN",
        sampleClass: .quantity,
        kind: .discrete,
        canonicalUnit: "ms",
        aggregationSemantics: .discreteAverage,
        validStatistics: [.mean, .min, .max, .latest, .dailySeries],
        plausibleRange: 5...250,
        expectedRange: 20...120,
        sensitivity: .sensitive,
        domain: .cardio,
        semanticDescription: "Beat-to-beat variability (SDNN) in milliseconds; higher usually reflects better recovery and autonomic balance.",
        inScope: true
    )

    static let sleepDuration = MetricDefinition(
        id: .sleepDuration,
        displayName: "Sleep duration",
        aliases: ["sleep duration", "hours of sleep", "time asleep", "sleep", "slept", "asleep"],
        hkTypeIdentifier: "HKCategoryTypeIdentifierSleepAnalysis",
        sampleClass: .category,
        kind: .interval,
        canonicalUnit: "hr",
        aggregationSemantics: .durationInState,
        validStatistics: [.sum, .mean, .min, .max, .dailySeries],
        plausibleRange: 0...16,
        expectedRange: 4...10,
        sensitivity: .sensitive,
        domain: .sleep,
        // The value sums the asleep states only; inBed samples overlap them and must not be
        // added in. (HKCategoryValueSleepAnalysis, design doc §4)
        semanticDescription: "Total time asleep per night in hours, counting the asleep states only, not time in bed but awake.",
        inScope: true
    )

    static let stepCount = MetricDefinition(
        id: .stepCount,
        displayName: "Steps",
        aliases: ["step count", "steps", "step"],
        hkTypeIdentifier: "HKQuantityTypeIdentifierStepCount",
        sampleClass: .quantity,
        kind: .cumulative,
        canonicalUnit: "count",
        aggregationSemantics: .cumulativeSum,
        validStatistics: [.sum, .mean, .min, .max, .dailySeries],
        plausibleRange: 0...60_000,
        expectedRange: 0...30_000,
        sensitivity: .routine,
        domain: .activity,
        semanticDescription: "Steps walked, summed over the window; averaging means the mean of daily totals.",
        inScope: true
    )

    static let exerciseTime = MetricDefinition(
        id: .exerciseTime,
        displayName: "Exercise time",
        aliases: ["exercise time", "exercise minutes", "workout time", "exercise", "workout"],
        hkTypeIdentifier: "HKQuantityTypeIdentifierAppleExerciseTime",
        sampleClass: .quantity,
        kind: .cumulative,
        canonicalUnit: "min",
        aggregationSemantics: .cumulativeSum,
        validStatistics: [.sum, .mean, .min, .max, .dailySeries],
        plausibleRange: 0...600,
        expectedRange: 0...180,
        sensitivity: .routine,
        domain: .activity,
        semanticDescription: "Minutes of Apple exercise credit, summed over the window.",
        inScope: true
    )

    // MARK: Registered but deferred (out of the benchmark set)

    static let heartRate = MetricDefinition(
        id: .heartRate,
        displayName: "Heart rate",
        aliases: ["heart rate", "pulse", "bpm", "hr"],
        hkTypeIdentifier: "HKQuantityTypeIdentifierHeartRate",
        sampleClass: .quantity,
        kind: .discrete,
        canonicalUnit: "count/min",
        aggregationSemantics: .discreteAverage,
        validStatistics: [.mean, .min, .max, .latest, .dailySeries],
        plausibleRange: 30...220,
        expectedRange: 40...180,
        sensitivity: .sensitive,
        domain: .cardio,
        semanticDescription: "Instantaneous heart rate in beats per minute.",
        inScope: false
    )

    static let activeEnergy = MetricDefinition(
        id: .activeEnergy,
        displayName: "Active energy",
        aliases: ["active energy", "active calories", "calories burned", "energy burned", "active kilocalories", "calories"],
        hkTypeIdentifier: "HKQuantityTypeIdentifierActiveEnergyBurned",
        sampleClass: .quantity,
        kind: .cumulative,
        canonicalUnit: "kcal",
        aggregationSemantics: .cumulativeSum,
        validStatistics: [.sum, .mean, .min, .max, .dailySeries],
        plausibleRange: 0...8_000,
        expectedRange: 0...4_000,
        sensitivity: .routine,
        domain: .activity,
        semanticDescription: "Active calories burned, summed over the window.",
        inScope: false
    )

    // MARK: Promoted from the dataset (registered, deferred from the generable set)
    //
    // The benchmark asks about all three, and before this they had no HealthMetric case, so
    // every question naming one was skipped in all four configurations rather than answered.
    // (scorecard: "missing metrics")
    //
    // `inScope` stays FALSE deliberately. It is the predicate behind GenerableMetric, the
    // closed enum that physically constrains on-device guided decoding, and widening that set
    // changes what the on-device arms can emit. Promoting them is an app-side decision, not a
    // consequence of the dataset having the column. Nothing else depends on inScope: the
    // resolver, the data sources and the fact pack all key on HealthMetric, which is why
    // heartRate has been queryable while deferred all along.
    //
    // Ranges come from the dataset's own validator (VitalContext_ Dataset/validate_dataset.py)
    // so a synthetic value and a dataset value are judged by the same bounds.

    static let sleepEfficiency = MetricDefinition(
        id: .sleepEfficiency,
        displayName: "Sleep efficiency",
        aliases: ["sleep efficiency", "sleep quality", "efficiency of my sleep"],
        // Derived, not a HealthKit type: Apple exposes the sleep stages, and efficiency is
        // computed from them. The marker keeps the field honest rather than naming a type
        // that does not exist.
        hkTypeIdentifier: "Derived:SleepEfficiency",
        sampleClass: .category,
        kind: .discrete,
        canonicalUnit: "%",
        aggregationSemantics: .discreteAverage,
        validStatistics: [.mean, .min, .max, .latest, .dailySeries],
        plausibleRange: 50...100,
        // Runs high because the dataset's definition ignores time taken to fall asleep;
        // whether the app divides by that span or by time in bed is open decision J06.
        expectedRange: 87...98,
        sensitivity: .sensitive,
        domain: .sleep,
        semanticDescription: "Percentage of the sleep window actually spent asleep; higher is better.",
        inScope: false
    )

    static let respiratoryRate = MetricDefinition(
        id: .respiratoryRate,
        displayName: "Respiratory rate",
        aliases: ["respiratory rate", "breathing rate", "breaths per minute", "respiration"],
        hkTypeIdentifier: "HKQuantityTypeIdentifierRespiratoryRate",
        sampleClass: .quantity,
        kind: .discrete,
        canonicalUnit: "count/min",
        aggregationSemantics: .discreteAverage,
        validStatistics: [.mean, .min, .max, .latest, .dailySeries],
        plausibleRange: 5...30,
        expectedRange: 12...20,
        sensitivity: .sensitive,
        domain: .respiratory,
        semanticDescription: "Breaths per minute measured during sleep.",
        inScope: false
    )

    static let sleepOnsetTime = MetricDefinition(
        id: .sleepOnsetTime,
        displayName: "Sleep onset time",
        aliases: ["sleep onset time", "sleep onset", "bedtime", "bed time", "time i fell asleep"],
        hkTypeIdentifier: "Derived:SleepOnsetTime",
        sampleClass: .category,
        kind: .discrete,
        canonicalUnit: "min from midnight",
        aggregationSemantics: .discreteAverage,
        validStatistics: [.mean, .min, .max, .latest, .dailySeries],
        // Signed: negative is before midnight. The dataset's validator allows -600 to 900,
        // i.e. 2 p.m. through 3 p.m. the following day.
        plausibleRange: -600...900,
        expectedRange: -180...180,
        sensitivity: .sensitive,
        domain: .sleep,
        semanticDescription: "Bedtime as signed minutes from midnight: -48 is 11:12 p.m., +72 is 1:12 a.m. Averaging is ordinary arithmetic because the value is already signed.",
        inScope: false
    )

    // Workout time, kept separate from Apple exercise minutes. The dataset stores both
    // (workout_duration vs exercise_minutes) and the benchmark answer keys score "exercise"
    // and "workout" questions on THIS one; collapsing the two made those questions wrong in
    // every configuration. (scorecard round 2: "used exercise time instead of workout time")
    // Served from the dataset's workout_duration variable, so there is no live HealthKit
    // quantity mapping (workouts are assembled from HKWorkout samples); inScope stays false
    // for the same guided-decoding reason as the other promoted metrics.
    static let workoutDuration = MetricDefinition(
        id: .workoutDuration,
        displayName: "Workout time",
        aliases: ["workout time", "workout duration", "workout minutes", "time working out", "time in workouts"],
        hkTypeIdentifier: "HKWorkoutTypeIdentifier",
        sampleClass: .workout,
        kind: .cumulative,
        canonicalUnit: "min",
        aggregationSemantics: .cumulativeSum,
        validStatistics: [.sum, .mean, .min, .max, .dailySeries],
        plausibleRange: 0...600,
        expectedRange: 0...180,
        sensitivity: .routine,
        domain: .activity,
        semanticDescription: "Minutes spent in recorded workouts, summed over the window; distinct from Apple exercise minutes.",
        inScope: false
    )

    // Walking distance and VO2 max. Both are in the contract's cause_list, and before this they
    // had no HealthMetric case, so a cause question carried nine of the eleven measurements and
    // said nothing about the two it could not. inScope stays FALSE for the same guided-decoding
    // reason as the metrics above. Ranges come from the dataset's own validator. (Round2 item 11b)

    static let walkingDistance = MetricDefinition(
        id: .walkingDistance,
        displayName: "Walking distance",
        aliases: ["walking distance", "distance walked", "walked distance", "walking"],
        hkTypeIdentifier: "HKQuantityTypeIdentifierDistanceWalkingRunning",
        sampleClass: .quantity,
        kind: .cumulative,
        canonicalUnit: "m",
        aggregationSemantics: .cumulativeSum,
        validStatistics: [.sum, .mean, .min, .max, .dailySeries],
        plausibleRange: 0...60_000,
        expectedRange: 0...30_000,
        sensitivity: .routine,
        domain: .activity,
        semanticDescription: "Distance walked and run per day in metres, summed over the window.",
        inScope: false
    )

    static let vo2Max = MetricDefinition(
        id: .vo2Max,
        displayName: "VO2 max",
        aliases: ["vo2 max", "vo2max", "vo2", "maximal oxygen uptake", "cardio fitness"],
        hkTypeIdentifier: "HKQuantityTypeIdentifierVO2Max",
        sampleClass: .quantity,
        kind: .discrete,
        canonicalUnit: "mL/(kg*min)",
        // The latest reading, not an average of readings; VO2 max moves slowly and the dataset
        // carries one figure per measured day.
        aggregationSemantics: .discreteMostRecent,
        validStatistics: [.mean, .min, .max, .latest, .dailySeries],
        plausibleRange: 15...70,
        expectedRange: 15...70,
        sensitivity: .routine,
        domain: .cardio,
        semanticDescription: "Cardiorespiratory fitness in millilitres of oxygen per kilogram of body mass per minute; higher is fitter.",
        inScope: false
    )
}
