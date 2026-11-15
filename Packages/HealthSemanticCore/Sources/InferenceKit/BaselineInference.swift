// The "no semantic layer" baseline. Instead of resolving the question into a plan,
// precomputing statistics, and handing the model a finished number, the model itself drives a
// tool that reads health data directly, decides the metric/window/aggregation, and does its
// own reasoning over the raw values. The same QueryRunRecord fields are still produced (tokens,
// timing, the tool-call log as the context string, structured output) so a baseline run is
// directly comparable to a semantic-layer run.
//
// The tool operates on the abstract HealthDataSource, so no HealthKit type crosses this
// boundary and the baseline works identically against the synthetic source in tests and CI.

import Foundation
import HealthDataKit

// What the baseline path produces. Mirrors the pieces a context builder + engine would have
// produced in the semantic path, so PipelineRunner can log an identical row.
public struct BaselineInferenceResult: Sendable {
    public let output: InferenceOutput
    // The record of what the model actually fetched via the tool, used as the context string.
    public let contextRendering: String
    public let estimatedTokens: Int
    public let modelIdentifier: String

    public init(output: InferenceOutput, contextRendering: String, estimatedTokens: Int, modelIdentifier: String) {
        self.output = output
        self.contextRendering = contextRendering
        self.estimatedTokens = estimatedTokens
        self.modelIdentifier = modelIdentifier
    }
}

// Runs the baseline on the best available engine, falling back to a no-op on Simulator/CI
// where Foundation Models is unavailable.
public func runBaselineInference(
    question: String,
    source: any HealthDataSource,
    flags: NormalizationFlags,
    now: Date,
    priorContext: ConversationAnchor? = nil
) async -> BaselineInferenceResult {
    #if canImport(FoundationModels)
    if #available(iOS 26, macOS 26, *) {
        // NAMED, not defaulted. `FoundationModelsEngine()` defaults to `.semantic` so existing
        // callers were unaffected when A2 gained its own instructions — which meant every
        // baseline run on the phone was stamped `apple-system-lm+narrator-factpack-17` while the
        // session was opened with `baselineText`. The text was right and only the label was
        // wrong, which is the worse way round: nothing in the output showed it, and
        // `model_identifier` is the only thing in a stored row that names the instructions, so a
        // C1 row and an A3 row were indistinguishable from the data alone for rounds 1 to 4.
        // (round-3 row 80, tracker item 42)
        let engine = FoundationModelsEngine(arm: .baselineTool)
        if await engine.availability() == .available {
            return await engine.answerWithHealthTool(question: question, source: source, flags: flags, now: now, priorContext: priorContext)
        }
    }
    #endif
    // No on-device model: no tool calls can be made. Logged with the Echo identifier so these
    // rows are trivially excludable, exactly like the semantic fallback.
    let tokens = TokenEstimator.estimate(question)
    let echo = await EchoEngine().answer(question: question, context: "", estimatedTokens: tokens)
    return BaselineInferenceResult(
        output: echo,
        contextRendering: "(baseline: on-device model unavailable; no health tool calls were made)",
        estimatedTokens: tokens,
        modelIdentifier: EchoEngine().modelIdentifier
    )
}

#if canImport(FoundationModels)
import FoundationModels

// Thread-safe accumulator for tool calls; call(arguments:) may be invoked concurrently.
@available(iOS 26, macOS 26, *)
actor ToolCallRecorder {
    private var entries: [String] = []

    func record(_ entry: String) {
        entries.append(entry)
    }

    func rendered() -> String {
        entries.isEmpty ? "(the model made no tool calls)" : entries.joined(separator: "\n\n")
    }
}

// The tool the model calls to read health data directly. It builds a HealthQuery and runs it
// against whichever HealthDataSource is live (HealthKit or synthetic), then returns a compact,
// model-readable rendering of the result.
@available(iOS 26, macOS 26, *)
final class HealthQueryTool: Tool {
    let name = "queryHealthData"
    let description = "Fetch the person's own health data for one metric over a recent window. Returns daily values and a summary."

    @Generable
    struct Arguments {
        @Guide(description: "One of: stepCount, heartRate, restingHeartRate, heartRateVariabilitySDNN, activeEnergy, exerciseTime, workoutDuration, sleepDuration, respiratoryRate, sleepOnsetTime, sleepEfficiency. Use workoutDuration for workout time and exerciseTime for Apple exercise minutes — they are different measures. sleepDuration comes back in MINUTES, so 359.9 is five hours fifty-nine minutes and is under six hours. sleepOnsetTime is SIGNED minutes from midnight, so -48 means 11:12 p.m. and +72 means 1:12 a.m.")
        let metric: String
        @Guide(description: "How many days to include, counting back from today and including today. The record covers a little over a year, so a question about the full record or a span of several months can ask for the whole window.", .range(1...400))
        let days: Int
        @Guide(description: "One of: sum, mean, min, max, latest, dailySeries. Every aggregation returns the per-day values as well as the summary, but only dailySeries returns all of them: the others return the most recent 60 and say how many earlier days they left out. Use dailySeries when you need every day, for example to group days yourself.")
        let aggregation: String
        // Optional, so every call written against the three arguments above behaves exactly as
        // it did. A period that ends before today could not be asked for at all, and the only
        // compliant route was to fetch the whole record and slice it — which is what put this
        // arm over the 8,192-token limit on three questions. (tracker items 40 and 49)
        @Guide(description: "Optional. First day of the period as yyyy-mm-dd, for a period that does not end today. With end, an exact span. Omit both for the last `days` days ending today.")
        let start: String?
        @Guide(description: "Optional. Last day of the period as yyyy-mm-dd, included. Give it with start for an exact span, or with days for a length ending on that day. Omit both for the last `days` days ending today.")
        let end: String?
    }

    private let source: any HealthDataSource
    private let flags: NormalizationFlags
    private let now: Date
    let recorder: ToolCallRecorder

    init(source: any HealthDataSource, flags: NormalizationFlags, now: Date, recorder: ToolCallRecorder) {
        self.source = source
        self.flags = flags
        self.now = now
        self.recorder = recorder
    }

    func call(arguments: Arguments) async throws -> String {
        guard let metric = HealthMetric(rawValue: arguments.metric) else {
            let valid = HealthMetric.allCases.map(\.rawValue).joined(separator: ", ")
            let message = "Unknown metric \"\(arguments.metric)\". Valid metrics: \(valid)."
            await recorder.record(message)
            return message
        }
        // Fall back to the metric's natural aggregation if the model names an unknown one.
        let aggregation = Aggregation(rawValue: arguments.aggregation)
            ?? (metric.kind == .cumulative ? .sum : .mean)
        // The window, the 400-day ceiling and the inclusive reference day all come from
        // ToolWindowResolver, which the console's tool loop calls too. It is in HealthDataKit
        // rather than here because this file is inside `#if canImport(FoundationModels)` and
        // cannot be compiled on Linux, where the tests run — so the arithmetic that decides
        // what the model is shown is the same code in both arms AND is tested, and only the
        // argument plumbing differs. (ToolWindowTests)
        let calendar = ReferenceClock.calendar
        let window: ToolWindow
        do {
            window = try ToolWindowResolver.resolve(
                days: arguments.days,
                start: arguments.start,
                end: arguments.end,
                now: now,
                calendar: calendar
            )
        } catch let failure as ToolWindowResolver.Failure {
            // Handed back to the model rather than thrown, so it can correct the call instead
            // of losing the turn.
            let message = "queryHealthData: \(failure.description)"
            await recorder.record(message)
            return message
        }
        let query = HealthQuery(
            metric: metric, start: window.start, end: window.end, aggregation: aggregation
        )

        let result = try await source.query(query, flags: flags)
        let rendering = Self.render(
            metric: metric, days: window.days, aggregation: aggregation,
            result: result, window: window
        )
        await recorder.record(rendering)
        return rendering
    }

    private static func render(
        metric: HealthMetric,
        days: Int,
        aggregation: Aggregation,
        result: HealthResult,
        window: ToolWindow? = nil
    ) -> String {
        var lines: [String] = []
        lines.append("queryHealthData(metric: \(metric.rawValue), days: \(days), aggregation: \(aggregation.rawValue))")
        // Which days it actually got, so a period can be checked rather than inferred from the
        // rows. Mirrors BaselineToolLoop.render, so a device log and a console log read alike.
        if let window {
            lines.append("window: \(window.label(calendar: ReferenceClock.calendar))")
        }
        // A dailySeries has no single summary value (result.summary is nil by design), so the
        // old "dailySeries: no data" line read as "every day is missing" and the model reported
        // phantom gaps. Point at the per-day values instead; coverage below states the real gaps.
        if aggregation == .dailySeries {
            lines.append("daily series: see the daily values below")
        } else {
            // In the unit the CONTRACT reports, not the one the pipeline carries. This printed
            // two decimals of hours for sleep, so a 359.9-minute night reached the on-device
            // model as "6.00 hr" and was not counted as under six hours — the console's round-3
            // defect, in the arm that never got the fix. (ModelFacingValue, item 34, row 73)
            let summary = result.summary
                .map { ModelFacingValue.text($0, metric: metric) } ?? "no data"
            lines.append("\(aggregation.rawValue): \(summary) \(ModelFacingValue.unit(metric))")
        }
        lines.append("coverage: \(result.coverage.observedBuckets)/\(result.coverage.expectedBuckets) days observed")
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        // Truncated for every aggregation but dailySeries, and the omission is stated. A
        // 400-day mean call used to return 400 dated rows the model had not asked for, which is
        // most of an 8,192-token window before it writes a word — and is what put this arm over
        // that window on three round-3 questions. Mirrors BaselineToolLoop.render, so a device
        // log and a console log read alike. (ToolRowBudget, item 40)
        let budget = ToolRowBudget.plan(
            rows: result.buckets.count, fullSeries: aggregation == .dailySeries
        )
        if budget.omitted > 0 {
            let dropped = result.buckets.prefix(budget.omitted)
            lines.append(ToolRowBudget.omissionNote(
                omitted: budget.omitted,
                from: formatter.string(from: dropped.first?.start ?? result.interval.start),
                to: formatter.string(from: dropped.last?.start ?? result.interval.start)
            ))
        }
        let dailyValues = result.buckets.suffix(budget.kept).map { bucket -> String in
            let value = bucket.value
                .map { ModelFacingValue.text($0, metric: metric) } ?? "no data"
            return "  \(formatter.string(from: bucket.start)): \(value)"
        }
        if !dailyValues.isEmpty {
            lines.append("daily values:")
            lines.append(contentsOf: dailyValues)
        }
        return lines.joined(separator: "\n")
    }
}
#endif
