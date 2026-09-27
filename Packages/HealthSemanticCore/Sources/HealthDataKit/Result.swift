import Foundation

public enum HealthDataSourceKind: String, Codable, Sendable, Equatable {
    case healthKit
    // The synthetic source. In the app this is the fixed dataset served from Supabase; the
    // deterministic in-package generator is only an offline/test fallback under the same kind.
    case synthetic
}

public struct MetricBucket: Codable, Sendable, Equatable {
    public var start: Date
    public var end: Date
    // Absent data is a value, not an error: a nil value means the bucket produced no
    // samples, distinct from a value of zero. (brief section 3, rule 3)
    public var value: Double?
    public var sampleCount: Int
    public var sourceNames: [String]

    public init(start: Date, end: Date, value: Double?, sampleCount: Int, sourceNames: [String]) {
        self.start = start
        self.end = end
        self.value = value
        self.sampleCount = sampleCount
        self.sourceNames = sourceNames
    }
}

public struct Coverage: Codable, Sendable, Equatable {
    public var expectedBuckets: Int
    public var observedBuckets: Int
    public var missingDates: [Date]

    public init(expectedBuckets: Int, observedBuckets: Int, missingDates: [Date]) {
        self.expectedBuckets = expectedBuckets
        self.observedBuckets = observedBuckets
        self.missingDates = missingDates
    }

    public var isComplete: Bool {
        expectedBuckets > 0 && observedBuckets >= expectedBuckets
    }
}

public struct HealthResult: Codable, Sendable, Equatable {
    public var metric: HealthMetric
    public var unit: String
    public var interval: DateInterval
    // Precomputed in Swift and handed to the model as a finished number; the model never
    // does arithmetic. (brief section 3, rule 4)
    public var summary: Double?
    public var buckets: [MetricBucket]
    public var coverage: Coverage
    public var sourceNames: [String]
    public var appliedNormalizationRules: [String]

    public init(
        metric: HealthMetric,
        unit: String,
        interval: DateInterval,
        summary: Double?,
        buckets: [MetricBucket],
        coverage: Coverage,
        sourceNames: [String],
        appliedNormalizationRules: [String]
    ) {
        self.metric = metric
        self.unit = unit
        self.interval = interval
        self.summary = summary
        self.buckets = buckets
        self.coverage = coverage
        self.sourceNames = sourceNames
        self.appliedNormalizationRules = appliedNormalizationRules
    }
}

// An empty result and a denied read are indistinguishable in HealthKit, so availability is
// reported explicitly rather than inferred from absence of data. (brief section 8)
public enum MetricAvailability: Sendable, Equatable {
    case available
    case unavailable(reason: String)
    case unknown
}
