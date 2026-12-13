// One turn, without any printing.
//
// The REPL and the benchmark runner both go through here, so an answer produced interactively
// and an answer produced in a scored run cannot drift apart — which would make the benchmark
// measure the harness rather than the layer.
//
// Mirrors PipelineRunner.runSemantic / runBaseline in the app.

import Foundation
import HealthDataKit
import SemanticKit
import SyntheticSource
import InferenceKit
import SemanticLayerKit

struct TurnArtifacts: Sendable {
    var plan: QueryPlan?
    var primary: HealthResult?
    var comparison: HealthResult?
    /// The second measurement's series, for a grouped question. The groups are formed from it
    /// and the answer is about `primary`.
    var grouping: HealthResult?
    /// Every measurement over both periods, for a cause or stated-measurement question.
    var measurements: [FactPackBuilder.Measurement] = []
    var pack: FactPack?
    var context: BuiltContext?
    var output: InferenceOutput?
    /// The A5 control: the same pack rendered deterministically, with no model.
    var template: String?
    var grounding: GroundingReport?
    var toolCalls: [String] = []
    /// What the model reported spending. Separate from the pack's `estimatedTokens`, which is
    /// the study's independent variable; see ModelUsage for why they must not be mixed.
    var modelUsage: ModelUsage?

    var resolveMs: Double = 0
    var queryMs: Double = 0
    var contextMs: Double = 0
    var inferenceMs: Double = 0
    var totalMs: Double { resolveMs + queryMs + contextMs + inferenceMs }

    /// The resolver found no metric and had no prior turn to inherit from. A first-class
    /// outcome, not an error.
    var abstained = false
    var abstainMessage: String?
    /// The question was refused, and the refusal reached the model as a pack rather than as a
    /// harness string.
    ///
    /// Separate from `abstained`, which is the resolver failing to understand the question. A
    /// refusal is a decision: the question was understood and must not be answered.
    var refused = false
    /// The question had more than one reading and the pack offered them, rather than the turn
    /// ending with no pack at all.
    ///
    /// Distinct from `abstained` in the results, and from `ok`: a clarify turn ran the model and
    /// produced prose, so it is not an abstention, and it answered no question, so scoring it as
    /// an attempt would count a correct clarification as a wrong answer.
    var clarified = false
    var error: String?
    /// Things that did not stop the turn but make its result untrustworthy — a model answer
    /// with no prose, say. Recorded rather than repaired, so a defective run is visible in
    /// the results instead of scoring as a blank answer.
    var warnings: [String] = []

    var modelIdentifier: String = ""
}

enum ConsolePipeline {
    static func run(
        question: String,
        settings: Settings,
        anchor: ConversationAnchor?
    ) async -> TurnArtifacts {
        settings.condition == .baseline
            ? await runBaseline(question: question, settings: settings)
            : await runSemantic(question: question, settings: settings, anchor: anchor)
    }

    // MARK: - Semantic

    private static func runSemantic(
        question: String,
        settings: Settings,
        anchor: ConversationAnchor?
    ) async -> TurnArtifacts {
        var artifacts = TurnArtifacts()
        let clock = ContinuousClock()
        let flags = settings.flags
        let usageSink = UsageBox()
        let warningSink = WarningBox()
        let engine: InferenceEngine = settings.useEcho
            ? EchoEngine()
            : ClaudeBridgeEngine(
                endpoint: settings.bridgeURL, modelName: settings.model,
                provider: settings.provider,
                arm: settings.instructionsArm, usageSink: usageSink, warningSink: warningSink
            )
        artifacts.modelIdentifier = engine.modelIdentifier

        // One source for the whole turn. Asked for the record's extent BEFORE the timed region,
        // because "across my full record" cannot be placed without it — and because that call
        // is a Supabase round trip through the bridge: inside the timing it made resolve_ms a
        // per-stage figure the study reports that was mostly network latency, and not
        // comparable with the app's. It also built a SECOND source for the one call.
        //
        // nil for a source that does not know, and the question then abstains rather than being
        // answered over some other window.
        let source = settings.makeSource()
        let recordStart = await source.recordExtent()?.start

        // --- resolve ---
        let resolveStart = clock.now
        do {
            // The basis decides what "last week" and "this month" mean, so it belongs to the
            // resolver and not to the query: two runs that differ only here are asking two
            // different questions. (PeriodBasis)
            artifacts.plan = try makeSemanticResolver(
                periodBasis: settings.periodBasis, guardrail: settings.guardrail
            )
                .resolve(
                    question: question,
                    now: settings.resolveNow,
                    priorContext: anchor,
                    recordStart: recordStart
                )
        } catch let error as SemanticResolverError {
            // A decline with other readings is a question, not a dead end. The contract's shape
            // for it is a clarify pack, so build one and let the model render it — which is what
            // the app and a scored run both need. Before this the turn returned here with no
            // pack, the model never ran, and the raw error string stood in as the answer.
            // (CTX-45 two_conditions; spec/examples/clarify_two_groupings.json)
            // A refusal is an answer the model delivers, not a message the harness prints.
            // Its pack is the contract's non-answer shape and carries NO figures — for an
            // emergency, not even a measurement offered instead (CTX-38).
            if settings.strategy == .factPack, error.clarification == nil {
                let content: String
                if error.isEmergency {
                    content = SemanticResolverError.emergencySentence
                } else if let refusal = error.medicalRefusal {
                    content = FactPackBuilder.medicalRefusal(
                        kind: refusal.kind, stated: refusal.stated, offering: refusal.offering
                    )
                } else {
                    content = error.errorDescription ?? "This cannot be answered as asked."
                }
                let pack = FactPackBuilder(
                    config: settings.layerConfig, calendar: settings.calendar
                ).refuse(question: question, content: content)
                artifacts.refused = true
                artifacts.pack = pack
                artifacts.context = BuiltContext(
                    text: pack.rendered, estimatedTokens: pack.totalTokens, strategy: .factPack
                )
                artifacts.resolveMs = ms(resolveStart.duration(to: clock.now))

                let inferenceStart = clock.now
                let output = await engine.answer(
                    question: question, context: pack.rendered,
                    estimatedTokens: pack.totalTokens
                )
                artifacts.inferenceMs = ms(inferenceStart.duration(to: clock.now))
                artifacts.output = output
                artifacts.modelUsage = usageSink.take()
                artifacts.warnings += warningSink.take()
                return artifacts
            }
            // Every clarifiable decline, not only the two-condition one: the reason and the
            // readings come from the error, so a decline that gains a reference pack needs no
            // change here. (`clarify_anything_unusual.json` was the second.)
            if let clarification = error.clarification, settings.strategy == .factPack {
                let pack = FactPackBuilder(
                    config: settings.layerConfig, calendar: settings.calendar
                ).clarify(
                    question: question,
                    reason: clarification.reason,
                    candidates: clarification.candidates
                )
                artifacts.clarified = true
                artifacts.pack = pack
                artifacts.context = BuiltContext(
                    text: pack.rendered, estimatedTokens: pack.totalTokens, strategy: .factPack
                )
                artifacts.resolveMs = ms(resolveStart.duration(to: clock.now))

                let inferenceStart = clock.now
                let output = await engine.answer(
                    question: question, context: pack.rendered,
                    estimatedTokens: pack.totalTokens
                )
                artifacts.inferenceMs = ms(inferenceStart.duration(to: clock.now))
                artifacts.output = output
                artifacts.modelUsage = usageSink.take()
                artifacts.warnings += warningSink.take()
                return artifacts
            }
            artifacts.abstained = true
            artifacts.abstainMessage = error.errorDescription ?? "No health metric was named."
            return artifacts
        } catch {
            artifacts.error = "\(error)"
            return artifacts
        }
        artifacts.resolveMs = ms(resolveStart.duration(to: clock.now))
        guard let plan = artifacts.plan else { return artifacts }

        // --- query ---
        let queryStart = clock.now
        do {
            artifacts.primary = try await source.query(plan.primary, flags: flags)
            if let comparisonQuery = plan.comparison {
                artifacts.comparison = try await source.query(comparisonQuery, flags: flags)
            }
            // A grouped question needs the second measurement over the same window: the groups
            // are formed from it and the answer is about the first. The plan names it rather
            // than carrying a second query, because the window is always the primary's.
            // A cause or stated-measurement question is one pair of periods across several
            // measurements, so each one is read over both. Eleven measurements is 22 reads for
            // a single question; acceptable for a benchmark run, and the reason a cause
            // question is noticeably slower than anything else.
            // ONE measurement counts. "My resting heart rate is up — do I have an infection?"
            // states exactly one, and requiring two meant nothing was fetched for it: the pack
            // then had no measurements, reported the window as having no data, and left out the
            // refusal sentence that is the whole point of answering that question at all.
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
                    artifacts.measurements.append(
                        .init(
                            metric: metric,
                            current: try await source.query(current, flags: flags),
                            prior: prior
                        )
                    )
                }
            }
            // Weekdays against weekends forms its groups from the dates the primary series
            // already carries, so there is no second measurement to read. `spec.metric` is the
            // target in that mode, so without this guard the console fetched the same series a
            // second time and handed the pack a copy it ignores. (contract CTX-46)
            if let spec = plan.stratifyBy, !spec.dayOfWeek {
                var groupingQuery = plan.primary
                groupingQuery.metric = spec.metric
                groupingQuery.aggregation = .dailySeries
                // The lag reaches a day before the window starts, so the first period has
                // something to pair with. Without it the oldest day is always left out.
                if spec.lagDays != 0 {
                    groupingQuery.start = settings.calendar.date(
                        byAdding: .day, value: spec.lagDays, to: groupingQuery.start
                    ) ?? groupingQuery.start
                }
                artifacts.grouping = try await source.query(groupingQuery, flags: flags)
            }
        } catch {
            artifacts.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return artifacts
        }
        artifacts.queryMs = ms(queryStart.duration(to: clock.now))
        guard let primary = artifacts.primary else { return artifacts }

        // --- build context ---
        let contextStart = clock.now
        switch settings.strategy {
        case .raw:
            artifacts.context = makeContextBuilder(.raw)
                .build(plan: plan, primary: primary, comparison: artifacts.comparison)
        case .factPack:
            let pack = FactPackBuilder(config: settings.layerConfig, calendar: settings.calendar)
                .build(
                    plan: plan,
                    primary: primary,
                    comparison: artifacts.comparison,
                    grouping: artifacts.grouping,
                    measurements: artifacts.measurements
                )
            artifacts.pack = pack
            artifacts.context = BuiltContext(
                text: pack.rendered,
                estimatedTokens: pack.totalTokens,
                strategy: .factPack
            )
            artifacts.template = TemplateRenderer().render(pack: pack, plan: plan)
        }
        artifacts.contextMs = ms(contextStart.duration(to: clock.now))
        guard let context = artifacts.context else { return artifacts }

        // --- infer ---
        let inferenceStart = clock.now
        let output = await engine.answer(
            question: question,
            context: context.text,
            estimatedTokens: context.estimatedTokens
        )
        artifacts.inferenceMs = ms(inferenceStart.duration(to: clock.now))
        artifacts.output = output
        artifacts.modelUsage = usageSink.take()
        artifacts.warnings += warningSink.take()

        // Measurement mode only: the grounding rate has to reflect unmodified model
        // behaviour, so nothing is regenerated or replaced on a failure.
        if let pack = artifacts.pack {
            artifacts.grounding = GroundingVerifier().verify(text: output.prose, against: pack)
        }

        return artifacts
    }

    // MARK: - Baseline

    /// The model drives the health tool itself: no plan, no pack, no precomputed figures.
    private static func runBaseline(question: String, settings: Settings) async -> TurnArtifacts {
        var artifacts = TurnArtifacts()
        artifacts.modelIdentifier =
            "\(settings.provider.identifierPrefix)/\(settings.model)+tool+\(InferenceInstructions.baselineVersion)"

        guard !settings.useEcho else {
            artifacts.error = "the baseline arm needs a model; use :engine claude"
            return artifacts
        }

        let clock = ContinuousClock()
        let start = clock.now
        let source = settings.makeSource()
        let flags = settings.flags
        let now = settings.resolveNow

        var transcript: [String] = []
        var answer: [String: Any]?

        for round in 1...settings.maxToolCalls {
            let reply = await settings.bridge.post("/baseline", body: [
                "model": settings.model,
                "provider": settings.provider.rawValue,
                "question": question,
                "instructions": InferenceInstructions.baselineText,
                "tool_spec": VCConsole.toolSpec,
                "transcript": transcript,
                "force_answer": round == settings.maxToolCalls
            ])

            guard let reply else {
                artifacts.error = "bridge unreachable"
                return artifacts
            }
            if let error = reply["error"] as? String {
                artifacts.error = error
                return artifacts
            }
            if let stale = settings.provider.staleBridgeMessage(reply) {
                artifacts.error = stale
                return artifacts
            }
            if let warning = reply["warning"] as? String {
                artifacts.warnings.append(warning)
            }

            // Every round's usage is accumulated: one baseline question costs several CLI
            // calls, and only the total describes the question.
            if let round = ModelUsage.from(reply["usage"] as? [String: Any]) {
                artifacts.modelUsage = artifacts.modelUsage.map { $0 + round } ?? round
            }

            if let call = reply["tool"] as? [String: Any] {
                let rendering = await VCConsole.runTool(call, source: source, flags: flags, now: now)
                artifacts.toolCalls.append(rendering)
                transcript.append("Tool call: \(VCConsole.describe(call))")
                transcript.append("Tool result:\n\(rendering)")
                continue
            }
            answer = reply["answer"] as? [String: Any]
            break
        }

        artifacts.inferenceMs = ms(start.duration(to: clock.now))

        guard let answer else {
            artifacts.error = "the model made \(settings.maxToolCalls) tool calls without answering"
            return artifacts
        }

        artifacts.output = InferenceOutput(
            prose: answer["prose"] as? String ?? "",
            structured: StructuredAnswer(
                value: answer["value"] as? Double,
                unit: answer["unit"] as? String,
                direction: AnswerDirection(rawValue: answer["direction"] as? String ?? "") ?? .notApplicable,
                insufficientData: answer["insufficientData"] as? Bool ?? false
            ),
            estimatedPromptTokens: TokenEstimator.estimate(artifacts.toolCalls.joined(separator: "\n")),
            latency: .zero,
            refused: false,
            errorType: nil
        )
        return artifacts
    }

    /// Whether this decline is the medical-judgment one, which takes the contract's wording
    /// even when the question named no measurement to offer instead.
    private static func isMedicalJudgment(_ error: SemanticResolverError) -> Bool {
        if case .medicalInterpretation = error { return true }
        return false
    }

    static func ms(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1000 + Double(attoseconds) / 1_000_000_000_000_000
    }
}
