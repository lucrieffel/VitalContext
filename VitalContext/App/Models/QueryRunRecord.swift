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

    // The dataset person this run served, e.g. "VC-001". Nil for HealthKit runs. (inspector vars)
    var personID: String?

    // The instructions that produced this run, for exact reproduction: the sha256 of the
    // byte-exact instruction text and its version tag. The baseline arm records the
    // baseline_tool file; the semantic arm records InferenceInstructions.text. Optional so
    // failure/abstain and pre-migration rows still decode. (migration 0005 columns)
    var instructionsSha256: String?
    var instructionsVersion: String?

    // Per-stage token estimates. Foundation Models exposes no true count, so these are
    // TokenEstimator (chars÷4) values: the context/prompt in, the prose out, and their sum.
    // Optional so failure/abstain rows and pre-migration rows still decode. (inspector vars)
    var promptTokens: Int?
    var completionTokens: Int?
    var totalTokens: Int?

    // Plan scalars flattened out of query_plan so benchmark SQL can filter/group on them
    // directly. Nil in the baseline arm and on abstain/failure, which produce no plan.
    var operation: String?
    var metric: String?
    var aggregation: String?
    var confidence: Double?
    var primaryLabel: String?
    var primaryStart: Date?
    var primaryEnd: Date?
    var comparisonLabel: String?
    var comparisonStart: Date?
    var comparisonEnd: Date?

    // Primary result scalars flattened out of health_result.
    var resultSummary: Double?
    var resultUnit: String?
    var coverageObserved: Int?
    var coverageExpected: Int?
    var coverageMissing: Int?
    var sourceNames: [String]?
    var rulesFired: [String]?

    // Comparison result scalars flattened out of comparison_result.
    var comparisonSummary: Double?
    var comparisonCoverageObserved: Int?
    var comparisonCoverageExpected: Int?

    // Structured output scalars flattened out of structured_answer.
    var answerValue: Double?
    var answerDirection: String?

    // Fills the flat, queryable columns from the run's artifacts, so the semantic and baseline
    // paths populate identical fields and a nil plan or result simply leaves those columns null.
    // Call after the record is built (it reads contextRendering to recover the baseline metric).
    mutating func flatten(
        plan: QueryPlan?,
        primary: HealthResult?,
        comparison: HealthResult?,
        structured: StructuredAnswer,
        promptTokens: Int,
        completionTokens: Int
    ) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = promptTokens + completionTokens

        if let plan {
            operation = plan.operation.rawValue
            aggregation = plan.primary.aggregation.rawValue
            confidence = plan.confidence
            primaryLabel = plan.primaryLabel
            primaryStart = plan.primary.start
            primaryEnd = plan.primary.end
            comparisonLabel = plan.comparisonLabel
            comparisonStart = plan.comparison?.start
            comparisonEnd = plan.comparison?.end
        }
        // The baseline arm has no plan, but the tool-call log still identifies the metric, so
        // both arms remain comparable by metric. (conversational coreference)
        metric = plan?.primary.metric.rawValue ?? resolvedMetric?.rawValue

        if let primary {
            resultSummary = primary.summary
            resultUnit = primary.unit
            coverageObserved = primary.coverage.observedBuckets
            coverageExpected = primary.coverage.expectedBuckets
            coverageMissing = primary.coverage.missingDates.count
            sourceNames = primary.sourceNames
            rulesFired = primary.appliedNormalizationRules
        }
        if let comparison {
            comparisonSummary = comparison.summary
            comparisonCoverageObserved = comparison.coverage.observedBuckets
            comparisonCoverageExpected = comparison.coverage.expectedBuckets
        }

        answerValue = structured.value
        answerDirection = structured.direction.rawValue
    }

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
        personID: String?,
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
            shared: shared,
            personID: personID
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
        personID: String?,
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
            shared: shared,
            personID: personID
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

    // Real HealthKit runs must never ship the user's conversation or health values to Supabase.
    // This strips every PII-bearing field — the question/answer text, the rendered context, the
    // health artifacts, and the flattened result/source scalars — while keeping the experiment
    // variables, timings, coverage counts, and fired rules that the benchmark needs. Applied in
    // ExperimentLogger before any row whose data_source is HealthKit is written.
    func redactedForHealthKit() -> QueryRunRecord {
        var copy = self
        copy.question = "[redacted]"
        copy.answerText = ""
        copy.structuredAnswer = StructuredAnswer(
            value: nil,
            unit: nil,
            direction: .notApplicable,
            insufficientData: structuredAnswer.insufficientData
        )
        copy.queryPlan = nil
        copy.healthResult = nil
        copy.comparisonResult = nil
        copy.contextRendering = ""
        copy.resultSummary = nil
        copy.resultUnit = nil
        copy.sourceNames = nil
        copy.comparisonSummary = nil
        copy.answerValue = nil
        copy.answerDirection = nil
        return copy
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
        case personID = "person_id"
        case instructionsSha256 = "instructions_sha256"
        case instructionsVersion = "instructions_version"
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
        case operation
        case metric
        case aggregation
        case confidence
        case primaryLabel = "primary_label"
        case primaryStart = "primary_start"
        case primaryEnd = "primary_end"
        case comparisonLabel = "comparison_label"
        case comparisonStart = "comparison_start"
        case comparisonEnd = "comparison_end"
        case resultSummary = "result_summary"
        case resultUnit = "result_unit"
        case coverageObserved = "coverage_observed"
        case coverageExpected = "coverage_expected"
        case coverageMissing = "coverage_missing"
        case sourceNames = "source_names"
        case rulesFired = "rules_fired"
        case comparisonSummary = "comparison_summary"
        case comparisonCoverageObserved = "comparison_coverage_observed"
        case comparisonCoverageExpected = "comparison_coverage_expected"
        case answerValue = "answer_value"
        case answerDirection = "answer_direction"
    }
}
#endif
