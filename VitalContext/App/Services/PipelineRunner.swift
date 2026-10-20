// One shared implementation of the question -> plan -> query -> context -> inference ->
// record pipeline (brief section 5), used by both the Ask screen and the headless harness.
// Each stage is timed separately with ContinuousClock.
#if canImport(HealthDataKit)
import Foundation
import HealthDataKit
import SemanticKit
import SyntheticSource
import InferenceKit

struct PipelineArtifacts: Sendable {
    // The semantic-layer stages are absent in the baseline condition, where the model drives a
    // tool directly, so everything but the record is optional.
    let plan: QueryPlan?
    let primary: HealthResult?
    let comparison: HealthResult?
    let context: BuiltContext?
    let output: InferenceOutput?
    let record: QueryRunRecord
}

// Not main-actor isolated, so the resolve/query/context/inference work runs off the main
// thread and never freezes the UI. Inputs are captured up front by the caller.
struct PipelineRunner: Sendable {
    var dataSource: DataSourceOption
    var contextStrategy: ContextStrategyOption
    var condition: RunCondition
    var normalization: NormalizationConfig
    var shared: Bool
    var userID: String
    var sessionID: UUID?
    var turnIndex: Int?
    // The dataset person the synthetic source serves, e.g. "VC-001". Logged on every row so
    // benchmark rows are attributable to a person. Nil for HealthKit runs. (inspector vars)
    var personID: String? = nil
    // The prior turn's topic, so a metric-less follow-up resolves to it. Defaults to nil, which
    // is the correct value for the first turn and for headless benchmark runs (single questions).
    var priorContext: ConversationAnchor? = nil
    // The Supabase dataset source, supplied by the caller for the synthetic option (it needs
    // the app's authenticated client). nil otherwise; the provider then supplies the offline
    // fallback for that option.
    var datasetSource: (any HealthDataSource)? = nil
    // The reference instant for relative windows, computed by the caller from the Setup mode
    // (wall clock, or the dataset's most recent local_date). nil falls back to the behavior
    // below, keeping headless runs and tests correct without threading the mode through.
    var referenceDate: Date? = nil

    // The synthetic dataset lives in a fixed past window ending 2026-09-20, so relative windows
    // must resolve against that date, not the wall clock. HealthKit uses the real clock.
    private var resolveNow: Date {
        if let referenceDate { return referenceDate }
        #if canImport(Supabase)
        return dataSource == .synthetic ? DatasetReference.today : Date()
        #else
        return Date()
        #endif
    }

    // The Supabase dataset source when supplied, otherwise the provider's choice for the option
    // (HealthKit, or the deterministic synthetic fallback when no client is available).
    private func makeSource() -> any HealthDataSource {
        if dataSource == .synthetic, let datasetSource { return datasetSource }
        return HealthDataSourceProvider.make(for: dataSource)
    }

    func run(question: String) async throws -> PipelineArtifacts {
        switch condition {
        case .baseline:
            // No semantic layer: the model calls the health tool directly. (baseline condition)
            return await runBaseline(question: question)
        case .semantic:
            return try await runSemantic(question: question)
        }
    }

    // The full pipeline: resolve -> query -> build context -> infer, each stage timed.
    private func runSemantic(question: String) async throws -> PipelineArtifacts {
        let clock = ContinuousClock()
        let flags = normalization.toFlags()

        let resolver = makeSemanticResolver()
        let resolveStart = clock.now
        let plan = try resolver.resolve(question: question, now: resolveNow, priorContext: priorContext)
        let resolveMs = Timing.ms(resolveStart.duration(to: clock.now))

        let source = makeSource()
        let queryStart = clock.now
        let primary = try await source.query(plan.primary, flags: flags)
        var comparison: HealthResult?
        if let comparisonQuery = plan.comparison {
            comparison = try await source.query(comparisonQuery, flags: flags)
        }
        let queryMs = Timing.ms(queryStart.duration(to: clock.now))

        let strategy = contextStrategy.toContextStrategy()
        let contextStart = clock.now
        let context = makeContextBuilder(strategy).build(plan: plan, primary: primary, comparison: comparison)
        let contextMs = Timing.ms(contextStart.duration(to: clock.now))

        let engine = await makeBestAvailableInferenceEngine()
        let inferenceStart = clock.now
        let output = await engine.answer(question: question, context: context.text, estimatedTokens: context.estimatedTokens)
        let inferenceMs = Timing.ms(inferenceStart.duration(to: clock.now))

        var record = QueryRunRecord(
            id: UUID(),
            userId: userID,
            sessionId: sessionID,
            turnIndex: turnIndex,
            question: question,
            benchmarkId: nil,
            dataSource: dataSource.rawValue,
            condition: condition.rawValue,
            contextStrategy: strategy.rawValue,
            semanticLayerVersion: plan.resolverVersion,
            querySchemaVersion: plan.primary.schemaVersion,
            normalizationFlags: normalization,
            modelIdentifier: engine.modelIdentifier,
            queryPlan: plan,
            healthResult: primary,
            comparisonResult: comparison,
            contextRendering: context.text,
            estimatedTokens: context.estimatedTokens,
            answerText: output.prose,
            structuredAnswer: output.structured,
            insufficientData: output.structured.insufficientData,
            refused: output.refused,
            errorType: output.errorType?.rawValue,
            resolveMs: resolveMs,
            queryMs: queryMs,
            contextMs: contextMs,
            inferenceMs: inferenceMs,
            totalMs: resolveMs + queryMs + contextMs + inferenceMs,
            thermalState: ThermalState.current(),
            shared: shared,
            personID: personID,
            instructionsSha256: InferenceInstructions.textSHA256,
            instructionsVersion: InferenceInstructions.version
        )
        record.flatten(
            plan: plan,
            primary: primary,
            comparison: comparison,
            structured: output.structured,
            promptTokens: context.estimatedTokens,
            completionTokens: TokenEstimator.estimate(output.prose)
        )

        return PipelineArtifacts(plan: plan, primary: primary, comparison: comparison, context: context, output: output, record: record)
    }

    // The baseline: skip resolve/query/context entirely and let the model call the health tool
    // itself. Only inference time is meaningful, so the other stage timings are zero. The
    // record carries no plan or precomputed result — the tool-call log is the context string.
    private func runBaseline(question: String) async -> PipelineArtifacts {
        let clock = ContinuousClock()
        let flags = normalization.toFlags()
        let source = makeSource()

        let inferenceStart = clock.now
        let result = await runBaselineInference(question: question, source: source, flags: flags, now: resolveNow, priorContext: priorContext)
        let inferenceMs = Timing.ms(inferenceStart.duration(to: clock.now))

        var record = QueryRunRecord(
            id: UUID(),
            userId: userID,
            sessionId: sessionID,
            turnIndex: turnIndex,
            question: question,
            benchmarkId: nil,
            dataSource: dataSource.rawValue,
            condition: condition.rawValue,
            contextStrategy: "none",
            semanticLayerVersion: "none",
            querySchemaVersion: QuerySchema.version,
            normalizationFlags: normalization,
            modelIdentifier: result.modelIdentifier,
            queryPlan: nil,
            healthResult: nil,
            comparisonResult: nil,
            contextRendering: result.contextRendering,
            estimatedTokens: result.estimatedTokens,
            answerText: result.output.prose,
            structuredAnswer: result.output.structured,
            insufficientData: result.output.structured.insufficientData,
            refused: result.output.refused,
            errorType: result.output.errorType?.rawValue,
            resolveMs: 0,
            queryMs: 0,
            contextMs: 0,
            inferenceMs: inferenceMs,
            totalMs: inferenceMs,
            thermalState: ThermalState.current(),
            shared: shared,
            personID: personID,
            instructionsSha256: InferenceInstructions.baselineSHA256,
            instructionsVersion: InferenceInstructions.baselineVersion
        )
        // No plan or precomputed result in the baseline arm; flatten still records the token
        // split and recovers the metric from the tool-call log so both arms stay comparable.
        record.flatten(
            plan: nil,
            primary: nil,
            comparison: nil,
            structured: result.output.structured,
            promptTokens: result.estimatedTokens,
            completionTokens: TokenEstimator.estimate(result.output.prose)
        )

        return PipelineArtifacts(plan: nil, primary: nil, comparison: nil, context: nil, output: result.output, record: record)
    }
}
#endif
