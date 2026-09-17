import Foundation

// A declarative, data-driven description of the metric vocabulary. `MetricRegistry` is the
// single source of truth; `HealthMetric` is the closed-set projection the rest of the code
// keys on, and `GenerableMetric` is the smaller model-facing projection (the benchmark set).
// This is design-doc DECISION 1, option C: the registry carries the richness (aliases, ranges,
// sensitivity, aggregation semantics) that used to be hardcoded across the resolver, the
// context builders, and the data sources. See docs/SemanticLayerDesign.md §2.

/// How a metric's per-window value is formed from its raw samples. This is distinct from
/// `Aggregation` (what the caller asks to compute across the daily series): it fixes the
/// per-sample semantics so, for example, a discrete average is never summed across days and a
/// cumulative metric is never averaged when a total was asked for. (design doc §2.2, §4)
public enum AggregationSemantics: String, Codable, Sendable, Equatable, CaseIterable {
    case cumulativeSum        // steps, exercise minutes, energy: value = sum of samples
    case discreteAverage      // RHR, HRV, respiratory rate: value = mean of instantaneous samples
    case discreteMostRecent   // body mass, VO2 max: value = latest sample in window
    case durationInState      // sleep: value = total time spent in a state
}

/// The HealthKit sample class backing a metric.
public enum SampleClass: String, Codable, Sendable, Equatable {
    case quantity
    case category
    case workout
    case correlation
}

/// Privacy / sensitivity tier. Gates phrasing and caveats in a response, never access. (design doc §6)
public enum SensitivityClass: String, Codable, Sendable, Equatable {
    case routine
    case sensitive
    case clinical
}

/// Domain grouping, used for capability listing and umbrella ("how did I sleep") questions. (design doc §2.4)
public enum MetricDomain: String, Codable, Sendable, Equatable, CaseIterable {
    case activity
    case cardio
    case sleep
    case body
    case respiratory
    case mobility
    case nutrition
    case mindfulness
    case reproductive
}

/// One metric's full declarative definition.
public struct MetricDefinition: Sendable, Equatable, Identifiable {
    /// Canonical id. `HealthMetric` is the closed set, so it doubles as the registry key.
    public let id: HealthMetric
    public let displayName: String
    /// Natural-language synonyms, lowercased. The resolver applies its own longest-match
    /// precedence, so ordering here is not significant.
    public let aliases: [String]
    /// The `HKQuantityTypeIdentifier` / `HKCategoryTypeIdentifier` raw string. Stored as a
    /// string so `HealthDataKit` stays free of a HealthKit import. (ARCHITECTURE.md §1)
    public let hkTypeIdentifier: String
    public let sampleClass: SampleClass
    public let kind: MetricKind
    public let canonicalUnit: String
    public let aggregationSemantics: AggregationSemantics
    /// Which statistics are meaningful for this metric (e.g. sum is invalid for a discrete metric).
    public let validStatistics: Set<Aggregation>
    public let validGranularities: Set<BucketGranularity>
    /// Hard bounds; a value outside is implausible and should be flagged, not reported bare.
    public let plausibleRange: ClosedRange<Double>?
    /// Typical range; outside earns a caveat, not a drop.
    public let expectedRange: ClosedRange<Double>?
    public let sensitivity: SensitivityClass
    public let domain: MetricDomain
    /// One line, LLM-facing, kept short for the token budget. (design doc §5)
    public let semanticDescription: String
    /// True when the metric is part of the current benchmark test set. (design doc §2.3)
    public let inScope: Bool

    public init(
        id: HealthMetric,
        displayName: String,
        aliases: [String],
        hkTypeIdentifier: String,
        sampleClass: SampleClass,
        kind: MetricKind,
        canonicalUnit: String,
        aggregationSemantics: AggregationSemantics,
        validStatistics: Set<Aggregation>,
        validGranularities: Set<BucketGranularity> = [.daily, .weekly, .none],
        plausibleRange: ClosedRange<Double>?,
        expectedRange: ClosedRange<Double>? = nil,
        sensitivity: SensitivityClass,
        domain: MetricDomain,
        semanticDescription: String,
        inScope: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.aliases = aliases
        self.hkTypeIdentifier = hkTypeIdentifier
        self.sampleClass = sampleClass
        self.kind = kind
        self.canonicalUnit = canonicalUnit
        self.aggregationSemantics = aggregationSemantics
        self.validStatistics = validStatistics
        self.validGranularities = validGranularities
        self.plausibleRange = plausibleRange
        self.expectedRange = expectedRange
        self.sensitivity = sensitivity
        self.domain = domain
        self.semanticDescription = semanticDescription
        self.inScope = inScope
    }
}

/// The model-facing projection of the vocabulary: exactly the in-scope benchmark metrics. Its
/// raw values match `HealthMetric` so the mapping is a no-op, and `MetricRegistryTests` asserts
/// it stays in sync with `MetricRegistry.inScope`. The `@Generable` conformance that physically
/// constrains guided decoding to these cases is applied in InferenceKit, where FoundationModels
/// is available. (design doc DECISION 1 / DECISION 2)
public enum GenerableMetric: String, Codable, Sendable, CaseIterable, Equatable {
    case restingHeartRate
    case heartRateVariabilitySDNN
    case sleepDuration
    case stepCount
    case exerciseTime

    /// The full-vocabulary metric this projects to. Raw values are identical by construction.
    public var metric: HealthMetric {
        HealthMetric(rawValue: rawValue) ?? .restingHeartRate
    }

    /// Projects a full-vocabulary metric down, or nil if it is not in the benchmark set.
    public init?(_ metric: HealthMetric) {
        self.init(rawValue: metric.rawValue)
    }
}
