import Foundation

// Bumping this string invalidates comparability of runs logged under the old schema, so it
// is frozen at the end of phase 1 and changed only deliberately. (brief section 6)
public enum QuerySchema {
    public static let version = "1.0.0"
}

public struct HealthQuery: Codable, Sendable, Equatable {
    public var schemaVersion: String
    public var metric: HealthMetric
    public var start: Date
    public var end: Date
    public var aggregation: Aggregation
    public var granularity: BucketGranularity
    public var sourcePolicy: SourcePolicy

    public init(
        schemaVersion: String = QuerySchema.version,
        metric: HealthMetric,
        start: Date,
        end: Date,
        aggregation: Aggregation,
        granularity: BucketGranularity = .daily,
        sourcePolicy: SourcePolicy = .allSources
    ) {
        self.schemaVersion = schemaVersion
        self.metric = metric
        self.start = start
        self.end = end
        self.aggregation = aggregation
        self.granularity = granularity
        self.sourcePolicy = sourcePolicy
    }

    public var interval: DateInterval {
        DateInterval(start: min(start, end), end: max(start, end))
    }
}

public enum PlanOperation: String, Codable, Sendable, Equatable {
    case value
    case comparison
    case trend
    case extremum
    case series
}

// The comparison query is first class so "was X higher last week than the week before" is a
// single object, not two queries the caller must remember to correlate. (brief section 6)
public struct QueryPlan: Codable, Sendable, Equatable {
    public var question: String
    public var operation: PlanOperation
    public var primary: HealthQuery
    public var comparison: HealthQuery?
    public var primaryLabel: String
    public var comparisonLabel: String?
    public var resolverVersion: String
    public var confidence: Double
    // True when the metric was inherited from the prior turn because the question named none.
    // Optional so rows logged before conversational context existed still decode. (coreference)
    public var inheritedMetricFromContext: Bool?

    public init(
        question: String,
        operation: PlanOperation,
        primary: HealthQuery,
        comparison: HealthQuery? = nil,
        primaryLabel: String,
        comparisonLabel: String? = nil,
        resolverVersion: String,
        confidence: Double,
        inheritedMetricFromContext: Bool? = nil
    ) {
        self.question = question
        self.operation = operation
        self.primary = primary
        self.comparison = comparison
        self.primaryLabel = primaryLabel
        self.comparisonLabel = comparisonLabel
        self.resolverVersion = resolverVersion
        self.confidence = confidence
        self.inheritedMetricFromContext = inheritedMetricFromContext
    }
}
