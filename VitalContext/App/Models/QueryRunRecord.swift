// The experiment record: every field needed to reproduce a run from its logged row alone.
// (brief section 3, rule 5 / section 10). Gated because it embeds HealthDataKit domain types
// (query plan and health result serialize as jsonb).
#if canImport(HealthDataKit)
import Foundation
import HealthDataKit

extension NormalizationConfig {
    // The five hygiene rules are always on; only the two experimental flags vary.
    func toFlags() -> NormalizationFlags {
        NormalizationFlags(
            unitCanonicalization: true,
            sourceDeduplication: true,
            sleepIntervalMerge: true,
            timeZoneAttribution: true,
            gapDetection: true,
            outlierFlagging: outlierFlagging,
            dailyWeightedMean: dailyWeightedMean
        )
    }
}

extension ContextStrategyOption {
    func toContextStrategy() -> ContextStrategy {
        switch self {
        case .raw: return .raw
        case .aggregated: return .aggregated
        case .semantic: return .semantic
        case .factPack: return .factPack
        }
    }
}

struct QueryRunRecord: Codable, Sendable, Identifiable {
    let id: UUID
    var userId: String
    var sessionId: UUID?
    var turnIndex: Int?
    var question: String
    var benchmarkId: UUID?

    // Reproducibility block.
    var dataSource: String
    var condition: String
    var contextStrategy: String
    var semanticLayerVersion: String
    var querySchemaVersion: String
    // Only the two experimental flags are logged; the hygiene rules are fixed and omitted.
    var normalizationFlags: NormalizationConfig
    var modelIdentifier: String

    // Artifacts. Optional so a failed run still logs a row with no plan or result.
    var queryPlan: QueryPlan?
    var healthResult: HealthResult?
    var comparisonResult: HealthResult?
    var contextRendering: String
    var estimatedTokens: Int

    // Output.
    var answerText: String
    var structuredAnswer: StructuredAnswer
    var insufficientData: Bool
    var refused: Bool
    var errorType: String?

    // Instrumentation.
    var resolveMs: Double
    var queryMs: Double
    var contextMs: Double
    var inferenceMs: Double
    var totalMs: Double
    var thermalState: String

    var shared: Bool

    // A logged, non-crashing row for a pipeline failure with no plan or result. (brief 7)
    static func failure(
        question: String,
        userID: String,
        sessionID: UUID?,
        turnIndex: Int?,
        normalization: NormalizationConfig,
        dataSource: String,
        condition: String,
        contextStrategy: String,
        shared: Bool,
        error: Error
    ) -> QueryRunRecord {
        let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        return QueryRunRecord(
            id: UUID(),
            userId: userID,
            sessionId: sessionID,
            turnIndex: turnIndex,
            question: question,
            benchmarkId: nil,
            dataSource: dataSource,
            condition: condition,
            contextStrategy: contextStrategy,
            semanticLayerVersion: "n/a",
            querySchemaVersion: QuerySchema.version,
            normalizationFlags: normalization,
            modelIdentifier: "n/a",
            queryPlan: nil,
            healthResult: nil,
            comparisonResult: nil,
            contextRendering: "",
            estimatedTokens: 0,
            answerText: "",
            structuredAnswer: StructuredAnswer(value: nil, unit: nil, direction: .notApplicable, insufficientData: true),
            insufficientData: true,
            refused: false,
            errorType: String(message.prefix(200)),
            resolveMs: 0,
            queryMs: 0,
            contextMs: 0,
            inferenceMs: 0,
            totalMs: 0,
            thermalState: ThermalState.current(),
            shared: shared
        )
    }

    // A normal (non-error) turn that abstains and asks for clarification — e.g. when the
    // resolver can't identify a metric. Logged as an abstain row, not a failure.
    static func abstain(
        question: String,
        userID: String,
        sessionID: UUID?,
        turnIndex: Int?,
        normalization: NormalizationConfig,
        dataSource: String,
        condition: String,
        contextStrategy: String,
        shared: Bool,
        message: String
    ) -> QueryRunRecord {
        QueryRunRecord(
            id: UUID(),
            userId: userID,
            sessionId: sessionID,
            turnIndex: turnIndex,
            question: question,
            benchmarkId: nil,
            dataSource: dataSource,
            condition: condition,
            contextStrategy: contextStrategy,
            semanticLayerVersion: "n/a",
            querySchemaVersion: QuerySchema.version,
            normalizationFlags: normalization,
            modelIdentifier: "n/a",
            queryPlan: nil,
            healthResult: nil,
            comparisonResult: nil,
            contextRendering: "",
            estimatedTokens: 0,
            answerText: message,
            structuredAnswer: StructuredAnswer(value: nil, unit: nil, direction: .notApplicable, insufficientData: true),
            insufficientData: true,
            refused: false,
            errorType: nil,
            resolveMs: 0,
            queryMs: 0,
            contextMs: 0,
            inferenceMs: 0,
            totalMs: 0,
            thermalState: ThermalState.current(),
            shared: shared
        )
    }

    // The metric this turn ended up about, for anchoring the next turn's follow-up. The semantic
    // path records it on the plan; the baseline path only leaves it in the tool-call log, so it is
    // parsed back out from the last queryHealthData call. Nil for abstain/failure turns, which are
    // correctly skipped when walking back for the most recent topic. (conversational coreference)
    var resolvedMetric: HealthMetric? {
        if let metric = queryPlan?.primary.metric { return metric }
        return Self.lastToolMetric(in: contextRendering)
    }

    // The window label this turn used, best-effort, to make the anchor's hint more natural.
    var resolvedWindowLabel: String? {
        queryPlan?.primaryLabel
    }

    // The most recent `queryHealthData(metric: X, ...)` in a baseline tool-call log identifies the
    // metric the model actually chose. The last occurrence wins so a two-query comparison anchors
    // on its subject, not an earlier unrelated call.
    private static func lastToolMetric(in rendering: String) -> HealthMetric? {
        guard !rendering.isEmpty,
              let regex = try? Regex("metric:\\s*([A-Za-z]+)") else { return nil }
        var found: HealthMetric?
        for match in rendering.matches(of: regex) {
            guard match.output.count > 1, let range = match.output[1].range else { continue }
            if let metric = HealthMetric(rawValue: String(rendering[range])) {
                found = metric
            }
        }
        return found
    }

    // The context rendering is the only column that grows fast and the free tier gives
    // 500 MB, so it is truncated before insert. (brief section 10)
    func truncatingContext(maxChars: Int = 8_000) -> QueryRunRecord {
        guard contextRendering.count > maxChars else { return self }
        var copy = self
        copy.contextRendering = String(contextRendering.prefix(maxChars)) + "…[truncated]"
        return copy
    }

    // Spelled out explicitly since PostgREST silently rejects a mismatched key. (brief 4)
    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case sessionId = "session_id"
        case turnIndex = "turn_index"
        case question
        case benchmarkId = "benchmark_id"
        case dataSource = "data_source"
        case condition
        case contextStrategy = "context_strategy"
        case semanticLayerVersion = "semantic_layer_version"
        case querySchemaVersion = "query_schema_version"
        case normalizationFlags = "normalization_flags"
        case modelIdentifier = "model_identifier"
        case queryPlan = "query_plan"
        case healthResult = "health_result"
        case comparisonResult = "comparison_result"
        case contextRendering = "context_rendering"
        case estimatedTokens = "estimated_tokens"
        case answerText = "answer_text"
        case structuredAnswer = "structured_answer"
        case insufficientData = "insufficient_data"
        case refused
        case errorType = "error_type"
        case resolveMs = "resolve_ms"
        case queryMs = "query_ms"
        case contextMs = "context_ms"
        case inferenceMs = "inference_ms"
        case totalMs = "total_ms"
        case thermalState = "thermal_state"
        case shared
    }
}
#endif
