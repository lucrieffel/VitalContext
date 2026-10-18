// Non-interactive benchmark runner.
//
//   vc-console --bench bench/cases.yaml --out results.json [--arm A4] [--condition semantic]
//
// The runner contract (from the benchmark file itself): send only `model_input` to the model,
// never `evaluator_only` — not in prompts, context, logs the model sees, or retries.
//
// That is enforced by construction rather than by discipline: this process fetches cases from
// the bridge's `/benchmark` route, which strips the answer keys before they cross the wire.
// The keys are only reachable through `/answer_key`, which nothing here calls. Scoring is a
// separate pass over the written results.
//
// Each case runs in its own chat, so no conversation anchor leaks from one case into the next
// and a metric-less question cannot silently inherit the previous case's metric.

import Foundation
import HealthDataKit
import SemanticLayerKit

struct BenchmarkCase {
    let caseID: String
    let setID: String
    let split: String
    let personID: String
    let question: String
    let metrics: [String]
    let maxScore: Int
    let critical: Bool
    let blocked: String?
    let blockedReason: String?
    // Which conditions the block applies to, e.g. ["semantic"]. nil means it blocks every
    // condition. A limit of one path is not a limit of the other: the resolver cannot read a
    // fixed date range, but the baseline's raw tool can fetch the days and let the model slice
    // them — so that case is blocked for `semantic` only and must still run for `baseline`.
    let blockedConditions: [String]?
}

enum BenchmarkRunner {

    static func run(casesPath: String, outputPath: String, settings: Settings) async -> Int32 {
        print("vc-console benchmark")
        print("  cases    \(casesPath)")
        print("  out      \(outputPath)")

        guard let reply = await settings.bridge.post("/benchmark", body: ["path": casesPath], timeout: 60) else {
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
                maxScore: row["max_score"] as? Int ?? 2,
                critical: row["critical"] as? Bool ?? false,
                blocked: row["blocked"] as? String,
                blockedReason: row["blocked_reason"] as? String,
                blockedConditions: row["blocked_conditions"] as? [String]
            )
        }

        guard !cases.isEmpty else {
            print("error: no cases found")
            return 1
        }

        print("  benchmark \(meta["id"] as? String ?? "?") v\(meta["benchmark_version"] as? String ?? "?")")
        print("  cases    \(cases.count)")
        print("  arm      \(settings.condition.rawValue) / \(settings.strategy.rawValue) / \(settings.representation.rawValue)")
        print("  engine   \(settings.useEcho ? "echo" : settings.model)")
        print("  config   \(settings.layerConfig.hash)\n")

        var records: [[String: Any]] = []
        var ran = 0
        var skipped = 0

        for (index, benchmarkCase) in cases.enumerated() {
            let position = "[\(index + 1)/\(cases.count)] \(benchmarkCase.caseID)"

            // Skip only when the block applies to the condition being run. A case blocked for
            // `semantic` (e.g. a fixed date range the resolver cannot parse) must still run under
            // `baseline`, where the model drives the raw tool and can express it. nil conditions
            // means the block is universal (the default, so existing cases behave as before).
            let blockApplies = benchmarkCase.blockedConditions
                .map { $0.contains(settings.condition.rawValue) } ?? true
            if let blocked = benchmarkCase.blocked, blockApplies {
                // Skipped, not scored zero. A case the pipeline cannot express is a coverage
                // gap in the implementation, not a wrong answer from the model, and scoring it
                // zero would hide that distinction in the totals.
                print("\(position)  SKIPPED — \(blocked): \(benchmarkCase.blockedReason ?? "")")
                records.append(skippedRecord(benchmarkCase, meta: meta, settings: settings))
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
            } else {
                let grounded = artifacts.grounding.map { " · \($0.groundedCount)/\($0.statedCount) grounded" } ?? ""
                summary = "\(artifacts.pack?.totalTokens ?? artifacts.context?.estimatedTokens ?? 0) tok\(grounded)"
            }
            print("\(position)  \(benchmarkCase.personID)  \(summary)")

            records.append(record(benchmarkCase, artifacts: artifacts, meta: meta, settings: caseSettings))
            ran += 1
        }

        let document: [String: Any] = [
            "benchmark": meta,
            "run": [
                "started_at": ISO8601DateFormatter().string(from: Date()),
                "condition": settings.condition.rawValue,
                "context_strategy": settings.strategy.rawValue,
                "representation": settings.representation.rawValue,
                "degraded": settings.layerConfig.degradedContext,
                "ablation": settings.layerConfig.ablation.map(\.rawValue),
                "rendering": settings.layerConfig.rendering.rawValue,
                "config_hash": settings.layerConfig.hash,
                "model_identifier": settings.useEcho ? "echo-noop-v0" : "claude-cli-bridge/\(settings.model)",
                "data_source": settings.source.rawValue,
                "reference_date": meta["reference_date"] as? String ?? "",
                "cases_run": ran,
                "cases_skipped": skipped
            ],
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
        return 0
    }

    // MARK: - Records

    /// Keys mirror the 0005 migration's `query_runs` columns, so loading a result file into
    /// Supabase is a direct field mapping rather than a translation.
    private static func record(
        _ benchmarkCase: BenchmarkCase,
        artifacts: TurnArtifacts,
        meta: [String: Any],
        settings: Settings
    ) -> [String: Any] {
        var row: [String: Any] = [
            "case_id": benchmarkCase.caseID,
            "set_id": benchmarkCase.setID,
            "split": benchmarkCase.split,
            "critical": benchmarkCase.critical,
            "max_score": benchmarkCase.maxScore,
            "person_id": benchmarkCase.personID,
            "question": benchmarkCase.question,
            "condition": settings.condition.rawValue,
            "context_strategy": settings.strategy.rawValue,
            "representation": settings.representation.rawValue,
            "degraded": settings.layerConfig.degradedContext,
            "ablation": settings.layerConfig.ablation.map(\.rawValue),
            "rendering": settings.layerConfig.rendering.rawValue,
            "config_hash": settings.layerConfig.hash,
            "model_identifier": artifacts.modelIdentifier,
            "data_source": settings.source.rawValue,
            "resolve_ms": artifacts.resolveMs,
            "query_ms": artifacts.queryMs,
            "context_ms": artifacts.contextMs,
            "inference_ms": artifacts.inferenceMs,
            "total_ms": artifacts.totalMs,
            "status": artifacts.error != nil ? "error" : (artifacts.abstained ? "abstained" : "ok")
        ]

        if let error = artifacts.error { row["error_type"] = error }
        if artifacts.abstained { row["answer_text"] = artifacts.abstainMessage ?? "" }

        if let plan = artifacts.plan {
            row["query_plan"] = [
                "operation": plan.operation.rawValue,
                "metric": MetricID.id(for: plan.primary.metric),
                "aggregation": plan.primary.aggregation.rawValue,
                "period_label": plan.primaryLabel,
                "period_from": isoDate(plan.primary.start, settings: settings),
                "period_to": isoDate(plan.primary.end.addingTimeInterval(-1), settings: settings),
                "comparison_label": plan.comparisonLabel as Any,
                "resolver_version": plan.resolverVersion,
                "confidence": plan.confidence,
                "inherited_metric": plan.inheritedMetricFromContext as Any
            ]
        }
        if let result = artifacts.primary {
            row["health_result"] = [
                "summary": result.summary as Any,
                "unit": result.unit,
                "observed_days": result.coverage.observedBuckets,
                "expected_days": result.coverage.expectedBuckets,
                "sources": result.sourceNames,
                "rules_applied": result.appliedNormalizationRules
            ]
        }
        if let output = artifacts.output {
            row["answer_text"] = output.prose
            row["structured_answer"] = [
                "value": output.structured.value as Any,
                "unit": output.structured.unit as Any,
                "direction": output.structured.direction.rawValue,
                "insufficient_data": output.structured.insufficientData
            ]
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

    private static func skippedRecord(_ benchmarkCase: BenchmarkCase, meta: [String: Any], settings: Settings) -> [String: Any] {
        [
            "case_id": benchmarkCase.caseID,
            "set_id": benchmarkCase.setID,
            "split": benchmarkCase.split,
            "critical": benchmarkCase.critical,
            "max_score": benchmarkCase.maxScore,
            "person_id": benchmarkCase.personID,
            "question": benchmarkCase.question,
            "status": "skipped",
            "blocked": benchmarkCase.blocked as Any,
            "blocked_reason": benchmarkCase.blockedReason as Any,
            "config_hash": settings.layerConfig.hash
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
            "values": pack.allValues,
            "dates": pack.allDates,
            "sections": pack.sections.map { section in
                [
                    "name": section.name.rawValue,
                    "content": section.content,
                    "values": section.values,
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
