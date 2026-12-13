// Non-interactive benchmark runner.
//
//   vc-console --bench bench/cases.yaml --out results.json [--arm A4] [--condition semantic]
//
// The runner contract (from the benchmark file itself): send only `model_input` to the model,
// never `evaluator_only` — not in prompts, context, logs the model sees, or retries.
//
// That is enforced by construction rather than by discipline: this process fetches cases from
// the bridge's `/benchmark` route, which does not read `evaluator_only` at all — not the
// answers and not the scoring metadata either, so there is no partial exception to argue
// about. The keys are **not reachable from the bridge at all** since round 4: the `/answer_key`
// route was called by nothing and has been removed, so a key cannot arrive over the socket this
// process talks to even by mistake. Scoring is a separate pass over the written results,
// against the YAML the team fills in by hand. (item 25)
//
// Each case runs in its own chat, so no conversation anchor leaks from one case into the next
// and a metric-less question cannot silently inherit the previous case's metric.

import Foundation
import HealthDataKit
import InferenceKit
import SemanticLayerKit

struct BenchmarkCase {
    let caseID: String
    let setID: String
    let split: String
    let personID: String
    let question: String
    let metrics: [String]
    /// `blocked`/`blocked_reason` from the YAML: either a plain string, meaning every arm, or a
    /// mapping of condition name to reason.
    private let blockedRaw: Any?
    private let blockedReasonRaw: Any?

    init(
        caseID: String, setID: String, split: String, personID: String, question: String,
        metrics: [String], blocked: Any?, blockedReason: Any?
    ) {
        self.caseID = caseID
        self.setID = setID
        self.split = split
        self.personID = personID
        self.question = question
        self.metrics = metrics
        self.blockedRaw = blocked
        self.blockedReasonRaw = blockedReason
    }

    /// Whether this case is skipped for a given arm, and why.
    ///
    /// Arms have different capabilities, so a single flag cannot be right for both: the
    /// baseline arm never touches the resolver, so "the resolver cannot parse absolute dates"
    /// is no reason to skip a case for it — and Opus demonstrably worked around that limit by
    /// asking for a longer window and splitting it itself.
    func blocked(for condition: ConsoleCondition) -> (reason: String, detail: String?)? {
        switch blockedRaw {
        case let value as String:
            return (value, blockedReasonRaw as? String)
        case let map as [String: Any]:
            guard let reason = map[condition.rawValue] as? String else { return nil }
            let details = blockedReasonRaw as? [String: Any]
            return (reason, details?[condition.rawValue] as? String)
        default:
            return nil
        }
    }
}

enum BenchmarkRunner {

    /// JSONSerialization rejects a boxed Optional and any non-finite Double, and it fails the
    /// WHOLE document rather than the one field — so a single nil label or a NaN mean would
    /// lose an entire run. Both become null.
    ///
    /// NaN is not hypothetical here: a sample-count-weighted mean over days whose sample_count
    /// is null produces one.
    private static func json(_ value: Any?) -> Any {
        guard let value else { return NSNull() }
        if let double = value as? Double, !double.isFinite { return NSNull() }
        return value
    }

    private static func json(_ values: [String: Double]) -> [String: Any] {
        values.mapValues { $0.isFinite ? $0 as Any : NSNull() }
    }

    /// A pack's value mirror, where a key may be present with no figure. A withheld value and a
    /// non-finite one both become JSON null, but they arrive here for different reasons: the
    /// first is the contract stating that a difference is not given, the second is arithmetic
    /// that went wrong.
    private static func json(_ values: [String: Double?]) -> [String: Any] {
        values.mapValues { value -> Any in
            guard let value, value.isFinite else { return NSNull() }
            return value
        }
    }

    static func run(
        casesPath: String,
        outputPath: String,
        settings: Settings,
        push: Bool = false
    ) async -> Int32 {
        print("vc-console benchmark")
        print("  cases    \(casesPath)")
        print("  out      \(outputPath)")

        // "db" reads the team's 24 official questions out of benchmark_questions, which is the
        // source of truth: each question is bound to ONE person and the answers were verified
        // against the dataset. A YAML path still works for local experiments.
        let fromDB = casesPath.lowercased() == "db"
        let reply = fromDB
            ? await settings.bridge.post("/benchmark_cases", body: [:], timeout: 60)
            : await settings.bridge.post("/benchmark", body: ["path": casesPath], timeout: 60)

        guard let reply else {
            print("error: bridge unreachable. Is vc_bridge.py running?")
            return 1
        }
        if let error = reply["error"] as? String {
            print("error: \(error)")
            return 1
        }

        let meta = reply["benchmark"] as? [String: Any] ?? [:]
        let cases = (reply["cases"] as? [[String: Any]] ?? []).map { row in
            BenchmarkCase(
                caseID: row["case_id"] as? String ?? "?",
                setID: row["set_id"] as? String ?? "",
                split: row["split"] as? String ?? "",
                personID: row["person_id"] as? String ?? settings.personID,
                question: row["question"] as? String ?? "",
                metrics: row["metrics"] as? [String] ?? [],
                blocked: row["blocked"],
                blockedReason: row["blocked_reason"]
            )
        }

        guard !cases.isEmpty else {
            print("error: no cases found")
            return 1
        }

        print("  benchmark \(meta["id"] as? String ?? "?") v\(meta["benchmark_version"] as? String ?? "?")")
        // Say whether the skip list applies, at the moment it would start skipping things.
        if let applies = reply["blocked_applies"] as? Bool {
            let scope = reply["blocked_scope"] as? String ?? "?"
            print(applies
                ? "  skips    blocked.yaml (\(scope))"
                : "  skips    none — blocked.yaml judges \(scope), not this benchmark")
        }
        print("  cases    \(cases.count)")
        // The baseline arm has no pack, so printing a strategy, a representation and a config
        // hash for it describes a configuration the run does not use.
        if settings.condition == .baseline {
            print("  arm      baseline (the model drives the tool; no pack)")
            print("  engine   \(settings.engineLabel)\n")
        } else {
            let degraded = settings.degradedContext ? " / degraded" : ""
            print("  arm      \(settings.condition.rawValue) / \(settings.strategy.rawValue) / \(settings.representation.rawValue)\(degraded)")
            print("  engine   \(settings.engineLabel)")
            print("  config   \(settings.layerConfig.hash)\n")
        }

        var records: [[String: Any]] = []
        var ran = 0
        var skipped = 0

        for (index, benchmarkCase) in cases.enumerated() {
            let position = "[\(index + 1)/\(cases.count)] \(benchmarkCase.caseID)"

            if let blocked = benchmarkCase.blocked(for: settings.condition) {
                // Skipped, not scored zero. A case the pipeline cannot express is a coverage
                // gap in the implementation, not a wrong answer from the model, and scoring it
                // zero would hide that distinction in the totals.
                print("\(position)  SKIPPED (\(settings.condition.rawValue)) — \(blocked.reason): \(blocked.detail ?? "")")
                records.append(skippedRecord(benchmarkCase, blocked: blocked, meta: meta, settings: settings))
                skipped += 1
                continue
            }

            var caseSettings = settings
            caseSettings.personID = benchmarkCase.personID
            // A fresh chat per case: no anchor carries over.
            let artifacts = await ConsolePipeline.run(
                question: benchmarkCase.question,
                settings: caseSettings,
                anchor: nil
            )

            let summary: String
            if let error = artifacts.error {
                summary = "ERROR \(error)"
            } else if artifacts.abstained {
                summary = "abstained"
            } else if artifacts.refused {
                summary = "refused"
            } else if artifacts.clarified {
                summary = "clarified"
            } else {
                let grounded = artifacts.grounding.map { " · \($0.groundedCount)/\($0.statedCount) grounded" } ?? ""
                let flagged = artifacts.warnings.isEmpty ? "" : " · ⚠ \(artifacts.warnings.joined(separator: "; "))"
                // The baseline arm builds neither a pack nor a context, so a token count is
                // not just unknown for it — it does not exist. Printing "0 tok" for every
                // case read as a measurement rather than an absence. What that arm actually
                // spends is tool calls and generated tokens.
                if let size = artifacts.pack?.totalTokens ?? artifacts.context?.estimatedTokens {
                    summary = "\(size) tok\(grounded)\(flagged)"
                } else {
                    let calls = artifacts.toolCalls.count
                    let out = artifacts.modelUsage?.outputTokens.map { ", \($0) out" } ?? ""
                    summary = "\(calls) tool call\(calls == 1 ? "" : "s")\(out)\(grounded)\(flagged)"
                }
            }
            print("\(position)  \(benchmarkCase.personID)  \(summary)")

            records.append(record(benchmarkCase, artifacts: artifacts, meta: meta, settings: caseSettings))
            ran += 1
        }

        var run: [String: Any] = [
            "started_at": ISO8601DateFormatter().string(from: Date()),
            "condition": settings.condition.rawValue,
            "model_identifier": settings.useEcho
                ? "echo-noop-v0"
                : "\(settings.provider.identifierPrefix)/\(settings.model)",
            "data_source": settings.source.rawValue,
            "reference_date": meta["reference_date"] as? String ?? "",
            "cases_run": ran,
            "cases_skipped": skipped,
            // Whether blocked.yaml's judgements applied to THIS benchmark, and which benchmark
            // they are about. Recorded because a skip scores nothing and reads as a wrong
            // answer: round 4 skipped the evaluation's "Is there anything unusual in my data
            // lately?" for both people, because its id strips to the same SET-05-Q1 that
            // blocked.yaml blocks for a different question in the official set, and those were
            // C4's only two misses in the round. A file that says so cannot hide it again.
            "blocked_list": [
                "benchmark": reply["blocked_scope"] as? String ?? "(none declared)",
                "applies": reply["blocked_applies"] as? Bool ?? true
            ],
            // What "last week", "this month" and "last year" meant in this run. Recorded
            // because two runs that differ only here asked different questions, and a results
            // file that does not say which cannot be compared with another. The flag reads
            // "evaluation_default" rather than being inferred from the three values, so a later
            // change to the default does not silently re-label an old file. (PeriodBasis)
            "period_basis": [
                "week": settings.periodBasis.week.rawValue,
                "month": settings.periodBasis.month.rawValue,
                "year": settings.periodBasis.year.rawValue,
                "evaluation_default": settings.periodBasis.isEvaluationDefault
            ],
            // The baseline arm's data-request budget. Recorded for the same reason as the
            // period basis: it is the arm's independent variable, and a run that had three
            // requests and a run that had twelve asked the model to do different jobs. Round 3
            // ran at 4 and the cause question could not reach the measurements its instructions
            // name, which read as the model's limit rather than the harness's.
            // Which guardrail policy produced this file. Four of the twenty benchmark
            // questions answer differently under the two, so a results file that does not say
            // cannot be compared with another. (GuardrailPolicy)
            "guardrail_policy": settings.guardrail.rawValue,
            "guardrail_policy_default": settings.guardrail.isEvaluationDefault,
            "max_tool_calls": settings.maxToolCalls,
            "max_tool_calls_default": settings.maxToolCalls == VCConsole.defaultMaxToolCalls
        ]
        run.merge(packConfiguration(settings)) { _, new in new }

        let document: [String: Any] = [
            "benchmark": meta,
            "run": run,
            "results": records
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys]) else {
            print("error: could not serialise results")
            return 1
        }
        do {
            try data.write(to: URL(fileURLWithPath: outputPath))
        } catch {
            print("error: could not write \(outputPath): \(error)")
            return 1
        }

        print("\n\(ran) run, \(skipped) skipped → \(outputPath)")
        print("Answers are unscored. The answer keys were never fetched by this process.")

        if push {
            // A pushed row carries a real person_id, and v_benchmark_results joins it to that
            // person's expected answers. Generator data is not that person's data however the
            // seed is chosen, so pushing it would score one person's synthetic series against
            // another person's answer key and look like a model failure.
            guard settings.source == .dataset else {
                print("\nNot pushed: --source \(settings.source.rawValue) is not this person's data,")
                print("and v_benchmark_results joins a run to its question by person_id.")
                print("The results file is intact; rerun with --source dataset to push.")
                return 1
            }
            // The same reasoning one step further out. A run that read "last week" as something
            // other than the calendar week answered a different question from every other row
            // in the table, and nothing downstream of the push would show it: the figures look
            // like figures. Evaluation uses the default, so a non-default run stays local.
            guard settings.periodBasis.isEvaluationDefault else {
                print("\nNot pushed: this run used \(settings.periodBasis.summary),")
                print("which is not the evaluation default, so its windows are not the ones the")
                print("answer keys were computed over. The results file is intact and records")
                print("the basis; rerun without the basis flags to push.")
                return 1
            }
            return await pushToSupabase(records: records, casesPath: casesPath, settings: settings)
        }
        print("Not pushed. Add --push to upsert these into Supabase.")
        return 0
    }

    // MARK: - Push

    /// Upserts the runs. There is no load step.
    ///
    /// `benchmark_questions` is the team's table, seeded from the v1.1 spreadsheet, and
    /// `v_benchmark_results` joins a run to its question by (person_id + normalised question
    /// text) rather than by a foreign key — the key was dropped when that table was rebuilt.
    /// Our records already carry both halves, so a pushed run lands in the view by itself.
    ///
    /// The results file is written before this, so a failed push never loses a run.
    private static func pushToSupabase(
        records: [[String: Any]],
        casesPath: String,
        settings: Settings
    ) async -> Int32 {
        print("\npushing runs …")
        guard let result = await settings.bridge.post(
            "/runs", body: ["records": records], timeout: 300
        ) else {
            print("error: bridge unreachable during push")
            print("The results file is intact; rerun with --push to retry.")
            return 1
        }
        if let error = result["error"] as? String {
            print("error pushing runs: \(error)")
            print("The results file is intact; rerun with --push to retry.")
            return 1
        }

        let pushed = result["pushed"] as? Int ?? 0
        let notRun = result["skipped"] as? Int ?? 0
        print("  \(pushed) runs upserted into query_runs" + (notRun > 0 ? ", \(notRun) skipped cases not written" : ""))
        print("  shared = true, so the rest of the team can read them.")
        print("  They join v_benchmark_results on person_id + question text.")
        return 0
    }

    // MARK: - Records

    /// Keys mirror the 0005 migration's `query_runs` columns, so loading a result file into
    /// Supabase is a direct field mapping rather than a translation.
    /// The pack's configuration, or nulls for an arm that builds no pack.
    ///
    /// The baseline arm used to be labelled with the semantic arm's configuration — the same
    /// `context_strategy: "factPack"`, the same `representation`, and crucially the same
    /// `config_hash`, which is the column the ablation matrix groups by. Grouping by it merged
    /// the control into the treatment, and `degraded`/`rendering` described a pack that was
    /// never built. Every one of those columns is nullable in migration 0005, so "does not
    /// apply" is said with a null rather than with a value that reads as a measurement.
    private static func packConfiguration(_ settings: Settings) -> [String: Any] {
        guard settings.condition != .baseline else {
            return [
                "context_strategy": NSNull(),
                "representation": NSNull(),
                "degraded": false,
                "ablation": [String](),
                "rendering": NSNull(),
                "config_hash": NSNull(),
            ]
        }
        return [
            "context_strategy": settings.strategy.rawValue,
            "representation": settings.representation.rawValue,
            "degraded": settings.layerConfig.degradedContext,
            "ablation": settings.layerConfig.ablation.map(\.rawValue),
            "rendering": settings.layerConfig.rendering.rawValue,
            "config_hash": settings.layerConfig.hash,
        ]
    }

    private static func record(
        _ benchmarkCase: BenchmarkCase,
        artifacts: TurnArtifacts,
        meta: [String: Any],
        settings: Settings
    ) -> [String: Any] {
        var row: [String: Any] = [
            // query_runs.id is the primary key with no default, and the upsert conflicts on it,
            // so it is generated here. A rerun writes new rows; a retried push updates the
            // same ones.
            "id": UUID().uuidString,
            "case_id": benchmarkCase.caseID,
            "set_id": benchmarkCase.setID,
            "split": benchmarkCase.split,
            "person_id": benchmarkCase.personID,
            "question": benchmarkCase.question,
            "condition": settings.condition.rawValue,
            "model_identifier": artifacts.modelIdentifier,
            // Which instruction text produced this row. Both columns were added in migration
            // 0005 with the comment "the hash is what proves a run used the approved text",
            // and neither had ever been written: every row the console has produced carries
            // NULL for both.
            "instructions_version": InferenceInstructions.version(for: settings.instructionsArm),
            "instructions_sha256": InferenceInstructions.sha256(for: settings.instructionsArm),
            // THE TWO RUN SETTINGS THAT CHANGE AN ANSWER AND HAVE NO COLUMN YET.
            //
            // `query_runs` records instructions_version, instructions_sha256, representation,
            // ablation, degraded and config_hash — every setting that changes an answer except
            // these two. A row cannot say which reading of "last week" produced it, nor which
            // guardrail policy, and both change figures: the basis moves every window a
            // calendar phrase names, and the guardrail changes four of the twenty benchmark
            // questions outright.
            //
            // The guardrail is now the more pressing of the two, which it was not when item 29
            // was written: round 4's keys expect a decline with no figures, `report-stated`
            // stays runnable for the earlier keys, and nothing in a pushed row says which ran.
            //
            // Written here so the console's row is complete. `vc_bridge.push_runs` STRIPS both
            // today, because the columns do not exist and an insert naming an unknown column
            // fails — so this costs nothing now and the work left is one `alter table` plus
            // deleting two names from that strip list. (item 29)
            "period_basis": [
                "week": settings.periodBasis.week.rawValue,
                "month": settings.periodBasis.month.rawValue,
                "year": settings.periodBasis.year.rawValue,
                // Stored rather than derived on read, so changing the default later does not
                // silently re-label an old run.
                "evaluation_default": settings.periodBasis.isEvaluationDefault
            ],
            "guardrail_policy": settings.guardrail.rawValue,
            "data_source": settings.source.rawValue,
            "resolve_ms": artifacts.resolveMs,
            "query_ms": artifacts.queryMs,
            "context_ms": artifacts.contextMs,
            "inference_ms": artifacts.inferenceMs,
            "total_ms": artifacts.totalMs,
            // Three outcomes, not two. A clarify turn ran the model and produced prose, so it
            // is not an abstention; it answered no question, so scoring it as an attempt would
            // mark a correct clarification wrong. compare.py skips this status.
            "status": artifacts.error != nil
                ? "error"
                : (artifacts.abstained
                    ? "abstained"
                    : (artifacts.refused
                        ? "refused"
                        : (artifacts.clarified ? "clarified" : "ok")))
        ]
        row.merge(packConfiguration(settings)) { _, new in new }

        if let error = artifacts.error { row["error_type"] = error }
        if artifacts.abstained { row["answer_text"] = artifacts.abstainMessage ?? "" }
        if !artifacts.warnings.isEmpty { row["warnings"] = artifacts.warnings }

        if let plan = artifacts.plan {
            row["query_plan"] = [
                "operation": plan.operation.rawValue,
                "metric": MetricID.id(for: plan.primary.metric),
                "aggregation": plan.primary.aggregation.rawValue,
                "period_label": plan.primaryLabel,
                "period_from": isoDate(plan.primary.start, settings: settings),
                "period_to": isoDate(plan.primary.end.addingTimeInterval(-1), settings: settings),
                "comparison_label": json(plan.comparisonLabel),
                "resolver_version": plan.resolverVersion,
                "confidence": plan.confidence,
                "inherited_metric": json(plan.inheritedMetricFromContext)
            ]
        }
        if let result = artifacts.primary {
            row["health_result"] = [
                "summary": json(result.summary),
                "unit": result.unit,
                "observed_days": result.coverage.observedBuckets,
                "expected_days": result.coverage.expectedBuckets,
                "sources": result.sourceNames,
                "rules_applied": result.appliedNormalizationRules
            ]
            // THE FLAT COLUMNS TOO, because the app writes them and the view reads them.
            //
            // `v_benchmark_results` selects eleven flat columns from `query_runs`
            // (20260929_benchmark_eval.sql:140-158) and the console wrote none of them: it wrote
            // the same facts as nested JSON, so a pushed run appeared in the view with its
            // answer beside its expected answer and every other field null. The data was in the
            // row under a different shape, and a console row could not be compared with an app
            // row in the one view built to compare them.
            //
            // Flattened here rather than teaching the view to read JSON, because the app's
            // `QueryRunRecord` already writes these column names — so the view was built for
            // this shape and the console was the odd one out — and because changing the view
            // means another migration, which is what items 22 and 29 are about. (item 23)
            //
            // In the CONTRACT's unit, not the carried one: `result.summary` for sleep is hours,
            // and a flat column read beside a pack's minutes would be the one place in the row
            // where two figures for one measurement disagree. (item 24, the sleep unit)
            row["metric"] = MetricID.id(for: result.metric)
            row["result_summary"] = json(result.summary.map {
                $0 * result.metric.canonicalScale
            })
            row["result_unit"] = ModelFacingValue.unit(result.metric)
            row["coverage_observed"] = result.coverage.observedBuckets
            row["coverage_expected"] = result.coverage.expectedBuckets
            row["coverage_missing"] = max(
                0, result.coverage.expectedBuckets - result.coverage.observedBuckets
            )
        }
        if let output = artifacts.output {
            row["answer_text"] = output.prose
            row["structured_answer"] = [
                "value": json(output.structured.value),
                "unit": json(output.structured.unit),
                "direction": output.structured.direction.rawValue,
                "insufficient_data": output.structured.insufficientData
            ]
            // The flat pair the view reads, beside the nested record. (item 23)
            row["answer_value"] = json(output.structured.value)
            row["answer_direction"] = output.structured.direction.rawValue
            row["insufficient_data"] = output.structured.insufficientData
            row["refused"] = output.refused
        }
        if let context = artifacts.context {
            row["context_rendering"] = context.text
            row["estimated_tokens"] = context.estimatedTokens
        }
        if let pack = artifacts.pack {
            row["fact_pack"] = packJSON(pack)
            row["section_tokens"] = Dictionary(uniqueKeysWithValues: pack.sections.map { ($0.name.rawValue, $0.tokenCount) })
            row["section_status"] = pack.sectionStatus.mapValues(\.rawValue)
        }
        if let usage = artifacts.modelUsage {
            // reported_*, not model_*: query_runs already has prompt_tokens /
            // completion_tokens / total_tokens, which are chars-over-four ESTIMATES despite
            // reading like API counts. The prefix is what keeps the two apart in analysis.
            row["reported_usage"] = usage.json
            row["reported_output_tokens"] = json(usage.outputTokens)
            row["reported_api_ms"] = json(usage.apiMs)
            row["model_calls"] = usage.calls
            // The view's three token columns. Only written when the model REPORTED them: the
            // on-device arms have no usage API, so a null here means "not reported" rather than
            // zero, and `estimated_tokens` beside it is the chars-over-4 figure the scorecard
            // uses for every arm. (item 23)
            row["prompt_tokens"] = json(usage.inputTokens)
            row["completion_tokens"] = json(usage.outputTokens)
            row["total_tokens"] = json(
                usage.inputTokens.flatMap { input in usage.outputTokens.map { input + $0 } }
            )
        }
        if let template = artifacts.template { row["template_answer"] = template }
        if let grounding = artifacts.grounding {
            row["grounding_rate"] = grounding.rate
            row["ungrounded"] = [
                "numbers": grounding.ungrounded,
                "dates": grounding.ungroundedDates
            ]
        }
        if !artifacts.toolCalls.isEmpty {
            row["context_rendering"] = artifacts.toolCalls.joined(separator: "\n\n")
            row["tool_calls"] = artifacts.toolCalls.count
        }
        return row
    }

    private static func skippedRecord(
        _ benchmarkCase: BenchmarkCase,
        blocked: (reason: String, detail: String?),
        meta: [String: Any],
        settings: Settings
    ) -> [String: Any] {
        [
            "case_id": benchmarkCase.caseID,
            "set_id": benchmarkCase.setID,
            "split": benchmarkCase.split,
            "person_id": benchmarkCase.personID,
            "question": benchmarkCase.question,
            "status": "skipped",
            // Recorded per arm: the same case can be skipped in one condition and run in the
            // other, and a results file has to say which.
            "condition": settings.condition.rawValue,
            "blocked": blocked.reason,
            "blocked_reason": json(blocked.detail),
            // Null for the baseline arm, which has no pack configuration to be skipped under.
            "config_hash": packConfiguration(settings)["config_hash"] ?? NSNull()
        ]
    }

    private static func packJSON(_ pack: FactPack) -> [String: Any] {
        [
            "representation": pack.representation.rawValue,
            "degraded_context": pack.degradedContext,
            "ablation": pack.ablation.map(\.rawValue),
            "total_tokens": pack.totalTokens,
            "tokenizer": pack.tokenizer,
            "truncated": pack.truncated,
            "dropped_sections": pack.droppedSections.map(\.rawValue),
            "values": json(pack.allValues),
            "dates": pack.allDates,
            "sections": pack.sections.map { section in
                [
                    "name": section.name.rawValue,
                    "content": section.content,
                    "values": json(section.values),
                    "dates": section.dates,
                    "token_count": section.tokenCount,
                    "ablatable": section.ablatable
                ]
            }
        ]
    }

    private static func isoDate(_ date: Date, settings: Settings) -> String {
        ValueFormatter.isoDate(date, calendar: settings.calendar)
    }
}
