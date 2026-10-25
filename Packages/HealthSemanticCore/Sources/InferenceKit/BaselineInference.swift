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
        let engine = FoundationModelsEngine()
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
        @Guide(description: "One of: stepCount, heartRate, restingHeartRate, heartRateVariabilitySDNN, activeEnergy, exerciseTime, workoutDuration, sleepDuration, respiratoryRate, sleepOnsetTime, sleepEfficiency. Use workoutDuration for workout time and exerciseTime for Apple exercise minutes — they are different measures.")
        let metric: String
        @Guide(description: "How many days to include, counting back from today and including today. The record covers a little over a year, so a question about the full record or a span of several months can ask for the whole window.", .range(1...400))
        let days: Int
        @Guide(description: "One of: sum, mean, min, max, latest, dailySeries.")
        let aggregation: String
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
        // The dataset holds 400 days; the previous 90-day cap silently truncated any question
        // spanning more (the 182-day and full-record questions), so the model summed a partial
        // window and answered confidently wrong. Cap at the record length instead.
        let days = max(1, min(400, arguments.days))

        // `days` is INCLUSIVE of the reference day, matching the resolver's windows (team
        // decision, 2026-09-29), and the day boundaries come from the fixed calendar rather
        // than the device's zone.
        //
        // This was [today - days, now): it excluded the reference day AND left `now` mid-day,
        // so a 7-day request returned 8 days of rows. The model's arithmetic over that is
        // correct and its answer is still wrong, which is the worst shape of bug — it looks
        // like a reasoning failure.
        let calendar = ReferenceClock.calendar
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let query = HealthQuery(metric: metric, start: start, end: end, aggregation: aggregation)

        let result = try await source.query(query, flags: flags)
        let rendering = Self.render(metric: metric, days: days, aggregation: aggregation, result: result)
        await recorder.record(rendering)
        return rendering
    }

    private static func render(metric: HealthMetric, days: Int, aggregation: Aggregation, result: HealthResult) -> String {
        var lines: [String] = []
        lines.append("queryHealthData(metric: \(metric.rawValue), days: \(days), aggregation: \(aggregation.rawValue))")
        // A dailySeries has no single summary value (result.summary is nil by design), so the
        // old "dailySeries: no data" line read as "every day is missing" and the model reported
        // phantom gaps. Point at the per-day values instead; coverage below states the real gaps.
        if aggregation == .dailySeries {
            lines.append("daily series: see the daily values below")
        } else {
            let summary = result.summary.map { String(format: "%.2f", $0) } ?? "no data"
            lines.append("\(aggregation.rawValue): \(summary) \(result.unit)")
        }
        lines.append("coverage: \(result.coverage.observedBuckets)/\(result.coverage.expectedBuckets) days observed")
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        let dailyValues = result.buckets.map { bucket -> String in
            let value = bucket.value.map { String(format: "%.2f", $0) } ?? "no data"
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
