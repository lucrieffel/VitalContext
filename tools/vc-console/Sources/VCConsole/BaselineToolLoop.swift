// The baseline arm: the model drives the health tool itself.
//
// On device this is Foundation Models' native tool calling — the model emits a @Generable
// Arguments{metric, days, aggregation}, the framework invokes HealthQueryTool, and the result
// is fed back automatically (see InferenceKit/BaselineInference.swift).
//
// The `claude` CLI has no equivalent hook for our tool, so the loop is run manually here: the
// model is asked to reply with EITHER a tool call or a final answer, we execute the call
// against whichever HealthDataSource is live, append the result, and re-prompt. That
// reproduces the arm's defining property — the model chooses the metric, window and
// aggregation, and does its own arithmetic over raw daily values — which is the whole reason
// the arm exists as the study's control.
//
// What differs from device, and matters when reading results: the on-device loop is one
// session with accumulated state, this is N independent CLI invocations with the transcript
// replayed each time. Latency and token counts are therefore not comparable to device runs;
// the plan and the arithmetic are.

import Foundation
import HealthDataKit
import InferenceKit
import SemanticLayerKit   // ReferenceClock: the fixed day-boundary calendar

extension VCConsole {
    /// How many tool calls the model may make before we stop and ask it to answer. The device
    /// arm is bounded by the context window; this is bounded explicitly.
    /// Data requests the baseline arm may make before the last call forces an answer.
    ///
    /// Was 4 — three requests and a forced answer — which is fewer than the cause question
    /// needs. "What caused the changes in my sleep, resting heart rate, HRV and respiratory
    /// rate" asks about four measurements and the instructions ask for the others too; Opus
    /// looked up sleep, resting heart rate and HRV, ran out, and answered without breathing rate
    /// or anything else. Two of C2's round-3 misses were that cap, not the model.
    ///
    /// 13 is one request per measurement — each one covers both periods — plus the forced final
    /// call, which is the "about 12" the round-3 scorecard asks for. It raises what C2 spends,
    /// which is the point: C2 is the frontier baseline and should get what a frontier model
    /// normally has. Its reported tokens and time move accordingly.
    /// The default, which `Settings.maxToolCalls` carries and `--max-tool-calls` overrides.
    static let defaultMaxToolCalls = 13

    static func askBaseline(_ question: String, settings: Settings, chat: inout Chat) async {
        guard !settings.useEcho else {
            print("\n\u{001B}[1;32mvitalcontext>\u{001B}[0m ECHO (no inference). Question: \(question)")
            print(dim("  (baseline needs a model; :engine claude to run the tool loop)"))
            return
        }

        let clock = ContinuousClock()
        let start = clock.now
        let source = settings.makeSource()
        let flags = settings.flags
        let now = settings.resolveNow

        var transcript: [String] = []
        var toolLog: [String] = []
        var answer: [String: Any]?

        print(dim("\n  … thinking (baseline: model drives the tool)"))

        for round in 1...settings.maxToolCalls {
            let reply = await settings.bridge.post("/baseline", body: [
                "model": settings.model,
                "provider": settings.provider.rawValue,
                "question": question,
                "instructions": InferenceInstructions.baselineText,
                "tool_spec": Self.toolSpec,
                "transcript": transcript,
                "force_answer": round == settings.maxToolCalls
            ])

            guard let reply else {
                print("\n\u{001B}[1;31merror>\u{001B}[0m bridge unreachable")
                return
            }
            if let error = reply["error"] as? String {
                print("\n\u{001B}[1;31merror>\u{001B}[0m \(error)")
                return
            }
            if let stale = settings.provider.staleBridgeMessage(reply) {
                print("\n\u{001B}[1;31merror>\u{001B}[0m \(stale)")
                return
            }
            if let warning = reply["warning"] as? String {
                print(dim("  ⚠ \(warning)"))
            }

            if let call = reply["tool"] as? [String: Any] {
                let rendering = await runTool(call, source: source, flags: flags, now: now)
                print(dim("  ↳ tool: \(Self.describe(call))"))
                toolLog.append(rendering)
                transcript.append("Tool call: \(Self.describe(call))")
                transcript.append("Tool result:\n\(rendering)")
                continue
            }

            answer = reply["answer"] as? [String: Any]
            break
        }

        let latency = ms(start.duration(to: clock.now))

        guard let answer else {
            print("\n\u{001B}[1;31merror>\u{001B}[0m the model never produced an answer after \(settings.maxToolCalls) tool calls")
            return
        }

        let prose = answer["prose"] as? String ?? ""
        print("\n\u{001B}[1;32mvitalcontext>\u{001B}[0m \(prose)")
        print(dim("  [baseline · \(toolLog.count) tool call\(toolLog.count == 1 ? "" : "s")]"))

        if settings.inspect {
            let rule = String(repeating: "─", count: 64)
            print("\n" + dim(rule))
            print(dim("INSPECTOR  (baseline — no plan, no fact pack)"))
            print(dim("\n  tool calls"))
            if toolLog.isEmpty {
                print("      \u{001B}[2m│\u{001B}[0m (the model made no tool calls)")
            }
            for entry in toolLog {
                for line in entry.split(separator: "\n", omittingEmptySubsequences: false) {
                    print("      \u{001B}[2m│\u{001B}[0m \(line)")
                }
            }
            print(dim("\n  output"))
            field("model", "\(settings.provider.identifierPrefix)/\(settings.model)+tool")
            field("value", (answer["value"] as? Double).map { String(format: "%.2f", $0) } ?? "nil")
            field("unit", answer["unit"] as? String ?? "nil")
            field("direction", answer["direction"] as? String ?? "notApplicable")
            field("insufficientData", "\(answer["insufficientData"] as? Bool ?? false)")
            print(dim("\n  timings (ms)"))
            field("inference", String(format: "%.1f", latency))
            print(dim("  resolve/query/context are 0 by construction in this arm"))
            print(dim(rule))
        } else {
            print(dim(String(format: "  %.0f ms · %d tool calls", latency, toolLog.count)))
        }

        // The baseline arm records no resolved metric, so it contributes no conversation
        // anchor — matching the app, where only a resolved plan sets one.
        chat.turns.append(Turn(question: question, metric: nil, windowLabel: nil))
    }

    // MARK: - The tool

    /// Mirrors HealthQueryTool's @Generable Arguments, as text the CLI can follow.
    static let toolSpec = """
    queryHealthData(metric, days, aggregation)
      metric:      one of stepCount, heartRate, restingHeartRate, heartRateVariabilitySDNN, \
    activeEnergy, exerciseTime, workoutDuration, sleepDuration, sleepEfficiency, \
    respiratoryRate, sleepOnsetTime
                   workoutDuration is time spent in recorded workouts; exerciseTime is \
    Apple exercise minutes. They are different measures, so use the one the question asks about.
                   sleepEfficiency is a percentage; respiratoryRate is breaths per minute; \
    sleepOnsetTime is SIGNED minutes from midnight, so -48 means 11:12 p.m. and +72 means 1:12 a.m.
                   sleepDuration comes back in MINUTES, so 359.9 is five hours fifty-nine \
    minutes and is under six hours.
      days:        how many days to include, counting back from today and INCLUDING today, \
    1-400. The record covers a little over a year, so a question about the full record or a \
    span of several months can ask for the whole window.
      start, end:  OPTIONAL, yyyy-mm-dd. A period that does not end today: give both for an \
    exact span ("start": "2026-07-16", "end": "2026-08-14"), or `end` with `days` for a length \
    ending on a day. Omit both for the last `days` days ending today. Every result states the \
    window it covered, so a period can be checked before it is used.
      aggregation: one of sum, mean, min, max, latest, dailySeries. Every aggregation returns \
    the per-day values as well as the summary, but only dailySeries returns ALL of them: the \
    others return the most recent 60 and say how many earlier days they left out. Use \
    dailySeries when you need every day, for example to group days yourself.
    """

    static func describe(_ call: [String: Any]) -> String {
        let metric = call["metric"] as? String ?? "?"
        let days = (call["days"] as? Int) ?? Int(call["days"] as? Double ?? 0)
        let aggregation = call["aggregation"] as? String ?? "?"
        // The dates only when the model sent them, so an ordinary call logs as it always did.
        let dates = [("start", call["start"] as? String), ("end", call["end"] as? String)]
            .compactMap { name, value in value.map { date in ", \(name): \(date)" } }
            .joined()
        return "queryHealthData(metric: \(metric), days: \(days)\(dates), "
            + "aggregation: \(aggregation))"
    }

    /// Executes one model-requested query against the live source and renders it the way
    /// HealthQueryTool.render does, so the tool log reads the same as a device run.
    static func runTool(
        _ call: [String: Any],
        source: any HealthDataSource,
        flags: NormalizationFlags,
        now: Date
    ) async -> String {
        guard let name = call["metric"] as? String, let metric = HealthMetric(rawValue: name) else {
            let valid = HealthMetric.allCases.map(\.rawValue).joined(separator: ", ")
            return "Unknown metric \"\(call["metric"] as? String ?? "")\". Valid metrics: \(valid)."
        }

        // Fall back to the metric's natural aggregation if the model names an unknown one.
        let aggregation = Aggregation(rawValue: call["aggregation"] as? String ?? "")
            ?? (metric.kind == .cumulative ? .sum : .mean)
        let requested = (call["days"] as? Int) ?? Int(call["days"] as? Double ?? 7)

        // The window, including one that ends before today. `start` and `end` are optional and
        // absent means exactly what `days` alone used to mean, so a call written against the
        // old argument list behaves identically. The arithmetic, the 400-day ceiling and the
        // inclusive reference day all live in ToolWindowResolver, which the app's tool calls
        // too — it is in HealthDataKit precisely so the behaviour both arms see is the same
        // code and is covered by tests on Linux, where the app's tool cannot be compiled.
        let calendar = ReferenceClock.calendar
        let window: ToolWindow
        do {
            window = try ToolWindowResolver.resolve(
                days: requested,
                start: call["start"] as? String,
                end: call["end"] as? String,
                now: now,
                calendar: calendar
            )
        } catch let failure as ToolWindowResolver.Failure {
            // Returned to the model rather than thrown, so it can correct the call instead of
            // losing the turn.
            return "queryHealthData: \(failure.description)"
        } catch {
            return "queryHealthData: \(error.localizedDescription)"
        }
        let days = window.days
        let query = HealthQuery(
            metric: metric, start: window.start, end: window.end, aggregation: aggregation
        )

        do {
            let result = try await source.query(query, flags: flags)
            return render(
                metric: metric, days: days, aggregation: aggregation,
                result: result, window: window
            )
        } catch {
            return "queryHealthData failed: \(error.localizedDescription)"
        }
    }

    /// A value as the model should see it: in the unit the CONTRACT reports in, not the one the
    /// pipeline carries.
    ///
    /// Sleep is carried in hours, and printing two decimals of an hour hands the model 36-second
    /// buckets. VC-003's 359.9-minute night arrived as "6.00" and the model, reading its own
    /// numbers correctly, did not count it as under six hours; VC-005's 419.7-minute night
    /// arrived as "7.00" and was counted as at least seven. Two of C2's round-3 misses were this
    /// rendering, with nothing wrong in the data or the model.
    ///
    /// One decimal of a minute is finer than any cut-off a question states.
    // Moved into HealthDataKit as ModelFacingValue, so the on-device tool renders a figure the
    // same way this one does. It did not: scorecard row 73 asked for minutes in BOTH tools, the
    // console got it in round 3 and the device did not, so the same night reached C2 as
    // "359.9 min" and C1 as "6.00 hr". These two names stay as thin forwards, because the call
    // sites read better with them and the tool log is compared against the device log by eye.
    static func modelFacing(_ value: Double, metric: HealthMetric) -> String {
        ModelFacingValue.text(value, metric: metric)
    }

    /// The unit label that goes with `modelFacing`.
    static func modelFacingUnit(_ metric: HealthMetric) -> String {
        ModelFacingValue.unit(metric)
    }

    static func render(
        metric: HealthMetric,
        days: Int,
        aggregation: Aggregation,
        result: HealthResult,
        window: ToolWindow? = nil
    ) -> String {
        var lines = ["queryHealthData(metric: \(metric.rawValue), days: \(days), aggregation: \(aggregation.rawValue))"]
        // Which days it actually got. The model used to infer the window from the rows, and
        // when it inferred wrongly — 28 July to 17 August where the key uses 16 July to 14
        // August — every figure after that was faithful to the wrong window and read as a
        // reasoning failure. (round-3 row 82, round-4 row 113)
        if let window {
            lines.append("window: \(window.label(calendar: ReferenceClock.calendar))")
        }
        // A dailySeries has no single summary value (result.summary is nil by design), so the
        // old line read "dailySeries: no data" and the model reported gaps that were not
        // there. Point at the per-day values instead; coverage below states the real gaps.
        if aggregation == .dailySeries {
            lines.append("daily series: see the daily values below")
        } else {
            let summary = result.summary.map { Self.modelFacing($0, metric: metric) } ?? "no data"
            lines.append("\(aggregation.rawValue): \(summary) \(Self.modelFacingUnit(metric))")
        }
        lines.append("coverage: \(result.coverage.observedBuckets)/\(result.coverage.expectedBuckets) days observed")
        // Truncated for every aggregation but dailySeries, and the omission is stated. A
        // 400-day mean call used to return 400 dated rows the model had not asked for, which is
        // most of an 8,192-token window before it writes a word. (ToolRowBudget, item 40)
        let calendarForDates = ReferenceClock.calendar
        let budget = ToolRowBudget.plan(
            rows: result.buckets.count, fullSeries: aggregation == .dailySeries
        )
        if budget.omitted > 0 {
            let dropped = result.buckets.prefix(budget.omitted)
            lines.append(ToolRowBudget.omissionNote(
                omitted: budget.omitted,
                from: BridgeDatasetSource.dateString(
                    dropped.first?.start ?? result.interval.start, calendar: calendarForDates
                ),
                to: BridgeDatasetSource.dateString(
                    dropped.last?.start ?? result.interval.start, calendar: calendarForDates
                )
            ))
        }
        let daily = result.buckets.suffix(budget.kept).map { bucket -> String in
            let value = bucket.value.map { Self.modelFacing($0, metric: metric) } ?? "no data"
            return "  \(BridgeDatasetSource.dateString(bucket.start, calendar: calendarForDates)): \(value)"
        }
        if !daily.isEmpty {
            lines.append("daily values:")
            lines.append(contentsOf: daily)
        }
        return lines.joined(separator: "\n")
    }
}
