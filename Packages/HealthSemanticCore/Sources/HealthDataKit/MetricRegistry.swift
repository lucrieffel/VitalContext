import Foundation

// The metric ontology as data. Every `HealthMetric` case has exactly one `MetricDefinition`
// here (guaranteed by MetricRegistryTests). Five are in scope for the benchmark; the two
// remaining enum cases (`heartRate`, `activeEnergy`) are registered but marked out of scope so
// they can still be listed and queried without polluting the benchmark set. The other deferred
// metrics named in the design doc (respiratory rate, time in daylight, walking speed) have no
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
        activeEnergy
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
}
