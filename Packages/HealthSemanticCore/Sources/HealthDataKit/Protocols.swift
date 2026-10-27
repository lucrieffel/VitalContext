import Foundation

// One protocol, two sources: HealthKitService and SyntheticSource conform identically, so
// anything that works with one works with the other. No HealthKit type ever crosses this
// boundary. (brief section 3, rules 1 and 2)
public protocol HealthDataSource: Sendable {
    var kind: HealthDataSourceKind { get }
    func query(_ query: HealthQuery, flags: NormalizationFlags) async throws -> HealthResult
    func availability(for metric: HealthMetric) async -> MetricAvailability

    /// The first and last day this person has data for, when the source knows.
    ///
    /// "Across my full record" cannot be resolved from the clock: it needs the day the record
    /// begins, and only the source can say. nil means unknown, and a question asking for the
    /// whole record then abstains rather than being answered over a window nobody named.
    ///
    /// A requirement rather than only an extension so that a source's own implementation is
    /// the one called; the default below means no existing source has to change.
    func recordExtent() async -> DateInterval?
}

public extension HealthDataSource {
    func recordExtent() async -> DateInterval? { nil }
}

public protocol SemanticResolver: Sendable {
    var version: String { get }
    // priorContext supplies the previous turn's topic so a follow-up that names no metric can
    // inherit it instead of abstaining. Resolvers must use it ONLY when the current question
    // names no metric of its own. (conversational coreference)
    func resolve(question: String, now: Date, priorContext: ConversationAnchor?) throws -> QueryPlan

    /// The same, told where the person's record begins.
    ///
    /// "Across my full record" cannot be resolved from the clock: it needs the first day data
    /// exists for, which only the data source knows. A resolver that does not care may ignore
    /// it — the default below forwards to the three-argument form — but it is a protocol
    /// requirement rather than only an extension so that a conformer's own implementation is
    /// the one actually called.
    func resolve(
        question: String,
        now: Date,
        priorContext: ConversationAnchor?,
        recordStart: Date?
    ) throws -> QueryPlan
}

public extension SemanticResolver {
    // Back-compat convenience for callers with no conversation context (headless runs, tests).
    func resolve(question: String, now: Date) throws -> QueryPlan {
        try resolve(question: question, now: now, priorContext: nil)
    }

    func resolve(
        question: String,
        now: Date,
        priorContext: ConversationAnchor?,
        recordStart: Date?
    ) throws -> QueryPlan {
        try resolve(question: question, now: now, priorContext: priorContext)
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
