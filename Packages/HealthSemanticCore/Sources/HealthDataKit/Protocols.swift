import Foundation

// One protocol, two sources: HealthKitService and SyntheticSource conform identically, so
// anything that works with one works with the other. No HealthKit type ever crosses this
// boundary. (brief section 3, rules 1 and 2)
public protocol HealthDataSource: Sendable {
    var kind: HealthDataSourceKind { get }
    func query(_ query: HealthQuery, flags: NormalizationFlags) async throws -> HealthResult
    func availability(for metric: HealthMetric) async -> MetricAvailability
}

public protocol SemanticResolver: Sendable {
    var version: String { get }
    // priorContext supplies the previous turn's topic so a follow-up that names no metric can
    // inherit it instead of abstaining. Resolvers must use it ONLY when the current question
    // names no metric of its own. (conversational coreference)
    func resolve(question: String, now: Date, priorContext: ConversationAnchor?) throws -> QueryPlan
}

public extension SemanticResolver {
    // Back-compat convenience for callers with no conversation context (headless runs, tests).
    func resolve(question: String, now: Date) throws -> QueryPlan {
        try resolve(question: question, now: now, priorContext: nil)
    }
}

public protocol ContextBuilder: Sendable {
    var strategy: ContextStrategy { get }
    func build(plan: QueryPlan, primary: HealthResult, comparison: HealthResult?) -> BuiltContext
}

public protocol InferenceEngine: Sendable {
    var modelIdentifier: String { get }
    func availability() async -> ModelAvailabilityState
    func answer(question: String, context: String, estimatedTokens: Int) async -> InferenceOutput
}
