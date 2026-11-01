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

    // The calendar the fact pack renders dates in and the grouping lag shifts against. The
    // dataset is keyed to Los Angeles local dates, so a dataset run must not use the host zone
    // or every window shifts by 7-8 hours; HealthKit uses the real clock and the host calendar.
    // Mirrors resolveNow, and the console's settings.calendar. (Round2 item 20)
    private var resolveCalendar: Calendar {
        #if canImport(Supabase)
        return dataSource == .synthetic ? DatasetReference.calendar : .current
        #else
        return .current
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

        let source = makeSource()
        // "Across my full record" cannot be placed from the clock: it needs the first recorded
        // day, which only the source knows. Fetched before the timed region because it can be a
        // network round trip (mirrors ConsolePipeline). nil means the resolver abstains on a
        // "whole record" question rather than answering over some other window. (Round2 item 18)
        let recordStart = await source.recordExtent()?.start

        let resolver = makeSemanticResolver()
        let resolveStart = clock.now
        let plan = try resolver.resolve(question: question, now: resolveNow, priorContext: priorContext, recordStart: recordStart)
        let resolveMs = Timing.ms(resolveStart.duration(to: clock.now))

        let queryStart = clock.now
        let primary = try await source.query(plan.primary, flags: flags)
        var comparison: HealthResult?
        if let comparisonQuery = plan.comparison {
            comparison = try await source.query(comparisonQuery, flags: flags)
        }

        // A grouped question needs the grouping measurement's daily series over the primary
        // window; a cause or stated-measurement question needs each named measurement over both
        // periods. The plan asks for these but PipelineRunner never fetched them, so the pack was
        // built with grouping nil and measurements empty and a grouped question was answered with
        // one overall average. Mirrors ConsolePipeline.runSemantic. (Round2 item 17)
        var grouping: HealthResult?
        var measurements: [FactPackMeasurement] = []
        if let metrics = plan.metrics, !metrics.isEmpty, plan.stratifyBy == nil {
            for metric in metrics {
                var current = plan.primary
                current.metric = metric
                current.aggregation = .dailySeries
                var prior: HealthResult?
                if var priorQuery = plan.comparison {
                    priorQuery.metric = metric
                    priorQuery.aggregation = .dailySeries
                    prior = try await source.query(priorQuery, flags: flags)
                }
                measurements.append(
                    FactPackMeasurement(
                        metric: metric,
                        current: try await source.query(current, flags: flags),
                        prior: prior
                    )
                )
            }
        }
        // A weekday/weekend split groups by the calendar, not by a second measurement: its
        // spec.metric is the target only because the field is non-optional, and the pack builds
        // its sections from `primary` (FactPackBuilder+Grouped dayOfWeekSections), ignoring any
        // grouping series. So fetching one here just queries the primary window a second time for
        // nothing. Skip it, mirroring ConsolePipeline's !spec.dayOfWeek guard. (Round3 item 27)
        if let spec = plan.stratifyBy, !spec.dayOfWeek {
            var groupingQuery = plan.primary
            groupingQuery.metric = spec.metric
            groupingQuery.aggregation = .dailySeries
            // The lag reaches a day before the window starts, so the first period has something
            // to pair with. Without it the oldest day is always left out.
            if spec.lagDays != 0 {
                groupingQuery.start = resolveCalendar.date(
                    byAdding: .day, value: spec.lagDays, to: groupingQuery.start
                ) ?? groupingQuery.start
            }
            grouping = try await source.query(groupingQuery, flags: flags)
        }
        let queryMs = Timing.ms(queryStart.duration(to: clock.now))

        let strategy = contextStrategy.toContextStrategy()
        let contextStart = clock.now
        let context: BuiltContext
        switch strategy {
        case .factPack:
            // Built directly rather than through makeContextBuilder(.factPack), which defaults
            // to Date()/.current and so renders every window in the device's zone and prices the
            // pack against today. The grouping series and measurements are passed too, which the
            // plain ContextBuilder.build cannot carry. (Round2 items 17 and 20)
            context = buildFactPackContext(
                plan: plan,
                primary: primary,
                comparison: comparison,
                grouping: grouping,
                measurements: measurements,
                referenceDate: resolveNow,
                calendar: resolveCalendar
            )
        default:
            context = makeContextBuilder(strategy).build(plan: plan, primary: primary, comparison: comparison)
        }
        let contextMs = Timing.ms(contextStart.duration(to: clock.now))

        // A2 (the raw/daily arm) is handed daily rows and must count and average them, so it gets
        // the daily instructions; the fact-pack arm gets the semantic text, which forbids
        // arithmetic. Sending the fact-pack text to a daily run forbids the one thing that arm
        // exists to measure. (Round2 item 19)
        let instructionsArm: InferenceInstructions.Arm = strategy == .factPack ? .semantic : .daily
        let engine = await makeBestAvailableInferenceEngine(arm: instructionsArm)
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
            personID: personID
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
            personID: personID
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
