// A console stand-in for VitalContext's Chat tab.
//
// It reproduces PipelineRunner.runSemantic() and the parts of ChatViewModel that shape a
// conversation — turn accumulation, the conversation anchor for metric-less follow-ups, and
// the abstain path when the resolver can't identify a metric — using the repo's REAL
// resolver, synthetic source, and context builders. Nothing in the repo is modified.
//
// Configuration mirrors the app's Setup tab: condition (baseline / semantic), context
// strategy (raw / factPack), and the dataset person. Two stages necessarily differ:
//   - data source: the Supabase dataset via the bridge, or the in-package generator as an
//                  offline fallback. HealthKit needs a device.
//   - inference:   EchoEngine, or a model reached through the bridge: the `claude` CLI, or
//                  the OpenAI or Anthropic API with the user's own key (Foundation Models is
//                  on-device only)

import Foundation
import HealthDataKit
import SemanticKit
import SyntheticSource
import InferenceKit
import SemanticLayerKit

@main
struct VCConsole {
    static func main() async {
        var settings = Settings()
        if let raw = ProcessInfo.processInfo.environment["VC_BRIDGE_URL"],
           let url = URL(string: raw) {
            settings.bridgeURL = url
        }
        if let model = ProcessInfo.processInfo.environment["VC_MODEL"], !model.isEmpty {
            settings.model = model
            settings.modelIsExplicit = true
        }
        // The engine and the data source, so that a first run needs no REPL commands and no
        // bridge: VC_ENGINE=echo VC_SOURCE=generator answers from the in-package generator.
        if let engine = ProcessInfo.processInfo.environment["VC_ENGINE"], !engine.isEmpty,
           !settings.select(engine: engine) {
            print("error: VC_ENGINE \(engine) is not one of: \(Settings.engineNames.joined(separator: ", "))")
            exit(2)
        }
        if let raw = ProcessInfo.processInfo.environment["VC_SOURCE"], !raw.isEmpty {
            guard let source = ConsoleSource(rawValue: raw) else {
                let names = ConsoleSource.allCases.map(\.rawValue).joined(separator: ", ")
                print("error: VC_SOURCE \(raw) is not one of: \(names)")
                exit(2)
            }
            settings.source = source
        }

        // Non-interactive benchmark mode. Everything below this is the REPL.
        let arguments = CommandLine.arguments
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        if let casesPath = value("--bench") {
            // A flag whose value does not parse FAILS. It used to be dropped, leaving the
            // default in place and labelling the run with it: `--condition Baseline` (the
            // capital is what bench.ps1 passes if it does not lower-case it) ran the semantic
            // arm and wrote "semantic" in every row, so the control arm's rows were not
            // identifiable as anything but a second helping of the treatment.
            func parsed<T: RawRepresentable>(_ flag: String, _ options: [T]) -> T?
            where T.RawValue == String {
                guard let raw = value(flag) else { return nil }
                guard let match = options.first(where: { $0.rawValue == raw }) else {
                    let names = options.map(\.rawValue).joined(separator: ", ")
                    print("error: \(flag) \(raw) is not one of: \(names)")
                    exit(2)
                }
                return match
            }

            if let arm = value("--arm") {
                guard let config = LayerConfig.arm(arm, referenceDate: settings.resolveNow) else {
                    print("error: --arm \(arm) is not one of: A2, A3, A4, DEGRADED")
                    exit(2)
                }
                // EVERY field the arm defines, not the four that happened to be here. The two
                // that were missing are the two that make DEGRADED an arm at all, so
                // `--arm DEGRADED` ran as A4 and said so in its config_hash — two cells of the
                // ablation matrix were the same cell.
                settings.strategy = .factPack
                settings.representation = config.representation
                settings.includeBaselines = config.includeBaselines
                settings.includeProvenance = config.includeProvenance
                settings.includeCoverage = config.includeCoverage
                settings.includeComparison = config.includeComparison
                settings.includeLimitations = config.includeLimitations
                settings.coverageGating = config.coverageGating
                settings.degradedContext = config.degradedContext
                settings.trendFloorOverride = config.trendFloorOverride
            }
            if let condition = parsed("--condition", ConsoleCondition.allCases) {
                settings.condition = condition
            }
            if let strategy = parsed("--strategy", ConsoleStrategy.allCases) {
                settings.strategy = strategy
            }
            if let source = parsed("--source", ConsoleSource.allCases) {
                settings.source = source
            }
            // Each unit is set on its own, so a run can take calendar months with rolling weeks
            // if someone means to. Absent means the evaluation default.
            // How many data requests the baseline arm gets. A budget is as much a property of
            // the arm as the model is, so a run that changes it must say so rather than leave
            // the difference in the binary.
            if let raw = value("--max-tool-calls") {
                guard let budget = Int(raw), budget >= 2, budget <= 40 else {
                    print("error: --max-tool-calls \(raw) is not a whole number from 2 to 40")
                    exit(2)
                }
                settings.maxToolCalls = budget
            }
            if let policy = parsed("--guardrail", GuardrailPolicy.allCases) {
                settings.guardrail = policy
            }
            if let week = parsed("--week-basis", PeriodBasis.Week.allCases) {
                settings.periodBasis.week = week
            }
            if let month = parsed("--month-basis", PeriodBasis.Month.allCases) {
                settings.periodBasis.month = month
            }
            if let year = parsed("--year-basis", PeriodBasis.Year.allCases) {
                settings.periodBasis.year = year
            }
            // --model before --engine, so the engine sees a named model and leaves it alone.
            if let model = value("--model"), !model.isEmpty {
                settings.model = model
                settings.modelIsExplicit = true
            }
            if let engine = value("--engine"), !settings.select(engine: engine) {
                print("error: --engine \(engine) is not one of: \(Settings.engineNames.joined(separator: ", "))")
                exit(2)
            }
            // Refused here rather than on every case: a scored run with no model would write
            // one error row per question and look like a run.
            if !settings.useEcho && settings.model.isEmpty {
                print("error: --engine \(settings.provider.engineName) has no default model; name one with --model")
                exit(2)
            }

            let output = value("--out") ?? "results.json"
            let code = await BenchmarkRunner.run(
                casesPath: casesPath,
                outputPath: output,
                settings: settings,
                push: arguments.contains("--push")
            )
            exit(code)
        }

        var chat = Chat()

        printBanner(settings)

        while true {
            print("\n\u{001B}[1;36myou>\u{001B}[0m ", terminator: "")
            guard let line = readLine() else { break }
            // A piped stdin can carry a BOM or zero-width junk, which would otherwise end up
            // inside the question text and the rendered context.
            let input = line
                .replacingOccurrences(of: "\u{FEFF}", with: "")
                .replacingOccurrences(of: "\u{200B}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if input.isEmpty { continue }

            if input.hasPrefix(":") {
                if await handleCommand(input, settings: &settings, chat: &chat) { break }
                continue
            }

            await ask(input, settings: settings, chat: &chat)
        }

        print("\nbye.")
    }

    // MARK: - One turn, mirroring PipelineRunner.runSemantic + ChatViewModel.send

    static func ask(_ question: String, settings: Settings, chat: inout Chat) async {
        if settings.condition == .baseline {
            await askBaseline(question, settings: settings, chat: &chat)
            return
        }
        if !settings.useEcho { print(dim("\n  … thinking (\(settings.provider.label))")) }

        // The REPL and the benchmark runner share one pipeline, so an answer given here and an
        // answer given in a scored run cannot drift apart.
        let artifacts = await ConsolePipeline.run(question: question, settings: settings, anchor: chat.anchor)

        if artifacts.abstained {
            print("\n\u{001B}[1;33mvitalcontext>\u{001B}[0m \(artifacts.abstainMessage ?? "Couldn't identify a metric.")")
            print(dim("  (abstain — resolver found no metric and there was no prior turn to inherit from)"))
            chat.turns.append(Turn(question: question, metric: nil, windowLabel: nil))
            return
        }
        if let error = artifacts.error {
            print("\n\u{001B}[1;31merror>\u{001B}[0m \(error)")
            return
        }
        // A refusal, like a clarify, ran the model on a pack and has no plan or figures.
        if artifacts.refused {
            print("\n\u{001B}[1;33mvitalcontext>\u{001B}[0m "
                + "\(artifacts.output?.prose ?? artifacts.pack?.rendered ?? "")")
            print(dim("  (refused — the question asks for something the app does not answer; "
                + "no data was fetched)"))
            if let pack = artifacts.pack {
                print(dim("  \(pack.totalTokens) tok · \(pack.configHash)"))
                if settings.inspect { print(dim("  context> ") + pack.rendered) }
            }
            chat.turns.append(Turn(question: question, metric: nil, windowLabel: nil))
            return
        }
        // A clarify turn ran the model on a pack but has no plan, no window and no figures, so
        // it cannot go through the presentation below — the guard that follows would return
        // silently and the question would produce NOTHING, which is how this first showed up.
        if artifacts.clarified {
            print("\n\u{001B}[1;33mvitalcontext>\u{001B}[0m "
                + "\(artifacts.output?.prose ?? artifacts.pack?.rendered ?? "")")
            print(dim("  (clarify — the question has more than one reading and the pack offers "
                + "them; no figures were fetched)"))
            if let pack = artifacts.pack {
                print(dim("  \(pack.totalTokens) tok · \(pack.configHash)"))
                // The whole pack is one sentence, so the inspector shows it inline rather than
                // reproducing the section table for a pack with one section.
                if settings.inspect {
                    print(dim("  context> ") + pack.rendered)
                }
            }
            // Nothing to carry forward: a clarify turn resolved no metric, so a following
            // "and my steps?" must not inherit one from it.
            chat.turns.append(Turn(question: question, metric: nil, windowLabel: nil))
            return
        }
        guard let plan = artifacts.plan, let primary = artifacts.primary,
              let context = artifacts.context, let output = artifacts.output else { return }
        let comparison = artifacts.comparison
        let pack = artifacts.pack
        let (resolveMs, queryMs, contextMs, inferenceMs) =
            (artifacts.resolveMs, artifacts.queryMs, artifacts.contextMs, artifacts.inferenceMs)

        // ---- present -------------------------------------------------------------
        print("\n\u{001B}[1;32mvitalcontext>\u{001B}[0m \(output.prose)")

        let chips = [
            plan.primary.metric.rawValue,
            plan.primaryLabel,
            plan.operation.rawValue,
            plan.primary.aggregation.rawValue
        ].joined(separator: " · ")
        print(dim("  [\(chips)]"))
        if plan.inheritedMetricFromContext == true {
            print(dim("  ↳ metric inherited from the previous turn (coreference)"))
        }

        // The A5 control and the grounding check exist only for the fact-pack arm.
        if pack != nil, let template = artifacts.template {
            print("\n\u{001B}[1;35mtemplate>\u{001B}[0m \(template)")
            print(dim("  (A5 control — deterministic, no model)"))
        }
        if let report = artifacts.grounding {
            var verdict = report.passed
                ? "\u{001B}[32m\(report.groundedCount)/\(report.statedCount) grounded\u{001B}[0m"
                : "\u{001B}[31m\(report.groundedCount)/\(report.statedCount) grounded — invented \(report.ungrounded.map { String(format: "%g", $0) }.joined(separator: ", "))\u{001B}[0m"
            if !report.ungroundedDates.isEmpty {
                verdict += "\u{001B}[31m · unmatched dates \(report.ungroundedDates.joined(separator: ", "))\u{001B}[0m"
            }
            print(dim("  grounding: ") + verdict)
        }

        if settings.inspect {
            printInspector(
                plan: plan, primary: primary, comparison: comparison, context: context,
                pack: pack, output: output, modelIdentifier: artifacts.modelIdentifier, settings: settings,
                resolveMs: resolveMs, queryMs: queryMs, contextMs: contextMs, inferenceMs: inferenceMs
            )
        } else {
            let total = resolveMs + queryMs + contextMs + inferenceMs
            print(dim(String(format: "  %.0f ms · ~%d tokens · %@",
                             total, context.estimatedTokens, artifacts.modelIdentifier)))
        }

        chat.turns.append(Turn(
            question: question,
            metric: plan.primary.metric,
            windowLabel: plan.primaryLabel
        ))
    }

    // MARK: - The Inspector sheet, as text

    static func printInspector(
        plan: QueryPlan, primary: HealthResult, comparison: HealthResult?,
        context: BuiltContext, pack: FactPack?, output: InferenceOutput, modelIdentifier: String,
        settings: Settings,
        resolveMs: Double, queryMs: Double, contextMs: Double, inferenceMs: Double
    ) {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withFullDate]
        let rule = String(repeating: "─", count: 64)

        print("\n" + dim(rule))
        print(dim("INSPECTOR"))

        print(dim("\n  plan"))
        field("operation", plan.operation.rawValue)
        field("metric", "\(plan.primary.metric.rawValue) (\(primary.unit), \(plan.primary.metric.kind.rawValue))")
        field("aggregation", plan.primary.aggregation.rawValue)
        field("resolver", plan.resolverVersion)
        field("confidence", String(format: "%.2f", plan.confidence))
        field("primary window", "\(plan.primaryLabel)  \(fmt.string(from: plan.primary.start)) → \(fmt.string(from: plan.primary.end))")
        if let comparisonQuery = plan.comparison, let label = plan.comparisonLabel {
            field("comparison", "\(label)  \(fmt.string(from: comparisonQuery.start)) → \(fmt.string(from: comparisonQuery.end))")
        }

        print(dim("\n  data (synthetic, seed \(settings.seed))"))
        field("summary", primary.summary.map { String(format: "%.2f %@", $0, primary.unit) } ?? "no data")
        if let comparison {
            field("comparison summary", comparison.summary.map { String(format: "%.2f %@", $0, primary.unit) } ?? "no data")
        }
        field("coverage", "\(primary.coverage.observedBuckets)/\(primary.coverage.expectedBuckets) days observed")
        field("sources", primary.sourceNames.joined(separator: ", "))
        field("rules fired", primary.appliedNormalizationRules.isEmpty
              ? "none" : primary.appliedNormalizationRules.joined(separator: ", "))

        if let pack {
            print(dim("\n  fact pack (\(settings.representation.rawValue), config \(pack.configHash))"))
            for section in pack.sections {
                let flag = section.ablatable ? "ablatable" : "protected"
                let name = section.name.rawValue.padding(toLength: 14, withPad: " ", startingAt: 0)
                print("      \(name)\u{001B}[2m\(String(format: "%5d", section.tokenCount)) tok  [\(flag)]\u{001B}[0m")
            }
            let budgetGauge = bar(pack.totalTokens, limit: settings.tokenBudget)
            print("      \u{001B}[2m" + String(repeating: "─", count: 40) + "\u{001B}[0m")
            print("      \(("total").padding(toLength: 14, withPad: " ", startingAt: 0))\(String(format: "%5d", pack.totalTokens)) / \(settings.tokenBudget)  \(budgetGauge)")
            // The budget is a policy; the 4,096-token window is physics. A pack can sit
            // inside the first and still not fit the second.
            let headroom = OnDeviceModel.maximumContextTokens
            let windowNote = pack.fitsOnDeviceWindow
                ? dim("fits (\(headroom) usable of \(OnDeviceModel.contextWindowTokens))")
                : "\u{001B}[31mOVERFLOWS the on-device window (\(headroom) usable)\u{001B}[0m"
            field("on-device", windowNote)
            if !pack.droppedSections.isEmpty {
                field("dropped", pack.droppedSections.map(\.rawValue).joined(separator: " → "))
            }
            field("tokenizer", pack.tokenizer)
            print(dim("\n  rendered"))
            for line in pack.rendered.split(separator: "\n", omittingEmptySubsequences: false) {
                print("      \u{001B}[2m│\u{001B}[0m \(line)")
            }
        } else {
            print(dim("\n  context (\(context.strategy.rawValue))"))
            let gauge = bar(context.estimatedTokens, limit: 4096)
            field("est. tokens", "\(context.estimatedTokens) / 4096  \(gauge)")
            for line in context.text.split(separator: "\n", omittingEmptySubsequences: false) {
                print("      \u{001B}[2m│\u{001B}[0m \(line)")
            }
        }

        print(dim("\n  output"))
        field("model", modelIdentifier)
        field("value", output.structured.value.map { String(format: "%.2f", $0) } ?? "nil")
        field("unit", output.structured.unit ?? "nil")
        field("direction", output.structured.direction.rawValue)
        field("insufficientData", "\(output.structured.insufficientData)")
        field("refused", "\(output.refused)")

        print(dim("\n  timings (ms)"))
        field("resolve", String(format: "%.1f", resolveMs))
        field("query", String(format: "%.1f", queryMs))
        field("context", String(format: "%.1f", contextMs))
        field("inference", String(format: "%.1f", inferenceMs))
        field("total", String(format: "%.1f", resolveMs + queryMs + contextMs + inferenceMs))
        print(dim(rule))
    }

    // MARK: - Commands

    /// Returns true when the REPL should exit.
    static func handleCommand(_ input: String, settings: inout Settings, chat: inout Chat) async -> Bool {
        let parts = input.dropFirst().split(separator: " ", maxSplits: 1).map(String.init)
        let command = parts.first?.lowercased() ?? ""
        let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""

        switch command {
        case "q", "quit", "exit":
            return true

        case "help", "?":
            printHelp()

        case "new":
            chat = Chat()
            print(dim("  new chat — conversation anchor cleared"))

        case "strategy":
            guard let strategy = ConsoleStrategy(rawValue: argument) else {
                print(dim("  usage: :strategy raw|factPack   (the app's two arms)"))
                break
            }
            settings.strategy = strategy
            print(dim("  context strategy → \(strategy.rawValue)"))

        case "condition":
            guard let condition = ConsoleCondition(rawValue: argument) else {
                print(dim("  usage: :condition baseline|semantic"))
                break
            }
            settings.condition = condition
            print(dim("  condition → \(condition.rawValue)"))
            if condition == .baseline {
                print(dim("  (the model drives the health tool itself; resolve/context are skipped)"))
            }

        case "source":
            guard let source = ConsoleSource(rawValue: argument) else {
                print(dim("  usage: :source dataset|generator"))
                break
            }
            settings.source = source
            print(dim("  data source → \(source.rawValue)"))
            if source == .dataset && settings.clock == .now {
                print("  \u{001B}[33m⚠ the clock is on real time; the dataset ends \(ReferenceClock.label(.datasetEnd)),")
                print("    so relative windows will land past the data and come back empty.\u{001B}[0m")
                print(dim("    :clock dataset to pin it to the dataset's last day"))
            }

        case "clock":
            let mode: ReferenceClock.Mode?
            switch argument.lowercased() {
            case "dataset", "datasetend": mode = .datasetEnd
            case "now", "real", "realtime": mode = .now
            default: mode = nil
            }
            guard let mode else {
                print(dim("  usage: :clock dataset|now"))
                print(dim("    dataset — treat the dataset's last day (\(ReferenceClock.label(.datasetEnd))) as today"))
                print(dim("    now     — the real wall clock"))
                break
            }
            settings.clock = mode
            print(dim("  clock → \(mode.label), resolving as of \(ReferenceClock.label(mode)) (PST)"))
            if mode == .now && settings.source == .dataset {
                print("  \u{001B}[33m⚠ the dataset ends \(ReferenceClock.label(.datasetEnd)); expect empty windows.\u{001B}[0m")
            }

        case "guardrail":
            guard let policy = GuardrailPolicy(rawValue: argument.lowercased()) else {
                print(dim("  usage: :guardrail refuse-only|report-stated"))
                print(dim("    refuse-only   \u{2014} a medical judgment is refused with no "
                    + "figures (the default, and what evaluation uses)"))
                print(dim("    report-stated \u{2014} the legacy reading: the measurements the "
                    + "question describes are reported and the judgment declined"))
                break
            }
            settings.guardrail = policy
            print(dim("  guardrail \u{2192} \(policy.summary)"))
            if !policy.isEvaluationDefault {
                print("  \u{001B}[33m\u{26a0} NOT the evaluation default; four benchmark "
                    + "questions answer differently.\u{001B}[0m")
            }
            print(dim("    an emergency is refused under either setting (CTX-38)"))

        case "tool-calls", "max-tool-calls":
            guard let budget = Int(argument), budget >= 2, budget <= 40 else {
                print(dim("  usage: :tool-calls <2-40>"))
                print(dim("    how many data requests the baseline arm may make before its "
                    + "last call forces an answer"))
                print(dim("    \(VCConsole.defaultMaxToolCalls) by default: one per measurement, "
                    + "which is what the cause question needs"))
                break
            }
            settings.maxToolCalls = budget
            print(dim("  baseline tool calls → \(budget)"))
            if budget != VCConsole.defaultMaxToolCalls {
                print("  \u{001B}[33m⚠ not the default \(VCConsole.defaultMaxToolCalls); "
                    + "the baseline arm's figures are not comparable with a default run.\u{001B}[0m")
            }

        case "weeks", "week-basis":
            guard let value = PeriodBasis.Week(rawValue: argument.lowercased()) else {
                print(dim("  usage: :weeks calendar-mon|calendar-sun|rolling-7"))
                print(dim("    calendar-mon — Monday to Sunday (the default, and what evaluation uses)"))
                print(dim("    calendar-sun — Sunday to Saturday"))
                print(dim("    rolling-7    — the 7 days ending today; not a calendar week"))
                break
            }
            settings.periodBasis.week = value
            printBasis(settings.periodBasis)

        case "months", "month-basis":
            guard let value = PeriodBasis.Month(rawValue: argument.lowercased()) else {
                print(dim("  usage: :months calendar|rolling-4-weeks|rolling-30"))
                print(dim("    calendar        — the 1st to the last day (the default)"))
                print(dim("    rolling-4-weeks — the 28 days ending today"))
                print(dim("    rolling-30      — the 30 days ending today"))
                break
            }
            settings.periodBasis.month = value
            printBasis(settings.periodBasis)

        case "years", "year-basis":
            guard let value = PeriodBasis.Year(rawValue: argument.lowercased()) else {
                print(dim("  usage: :years calendar|rolling-52-weeks|rolling-365"))
                print(dim("    calendar         — 1 January to 31 December (the default)"))
                print(dim("    rolling-52-weeks — the 364 days ending today"))
                print(dim("    rolling-365      — the 365 days ending today"))
                break
            }
            settings.periodBasis.year = value
            printBasis(settings.periodBasis)

        case "person":
            guard !argument.isEmpty else {
                print(dim("  usage: :person VC-001    (:persons to list)"))
                break
            }
            settings.personID = argument.uppercased()
            settings.source = .dataset
            print(dim("  person → \(settings.personID)"))

        case "persons":
            let reply = await settings.bridge.post("/persons", body: [:], timeout: 30)
            if let error = reply?["error"] as? String {
                print(dim("  \(error)"))
            } else if let rows = reply?["persons"] as? [[String: Any]], !rows.isEmpty {
                for row in rows {
                    let id = row["person_id"] as? String ?? "?"
                    let label = row["label"] as? String ?? ""
                    let marker = id == settings.personID ? "→" : " "
                    print(dim("  \(marker) \(id)  \(label)"))
                }
            } else {
                print(dim("  no persons returned (is the bridge running with Supabase configured?)"))
            }

        case "engine":
            guard settings.select(engine: argument) else {
                print(dim("  usage: :engine \(Settings.engineNames.joined(separator: "|"))"))
                break
            }
            if settings.useEcho {
                print(dim("  engine → EchoEngine (no inference, repo's CI fallback)"))
            } else if settings.model.isEmpty {
                print(dim("  engine → \(settings.provider.label), which has no default model; set one with :model <id>"))
            } else {
                print(dim("  engine → \(settings.provider.label) via the bridge (\(settings.model))"))
            }

        case "model":
            guard !argument.isEmpty else { print(dim("  usage: :model <model-id>")); break }
            settings.model = argument
            settings.modelIsExplicit = true
            settings.useEcho = false
            print(dim("  model → \(argument)"))

        case "seed":
            guard let seed = UInt64(argument) else { print(dim("  usage: :seed <number>")); break }
            settings.seed = seed
            print(dim("  synthetic seed → \(seed) (values are deterministic per seed)"))

        case "arm":
            guard let config = LayerConfig.arm(argument) else {
                print(dim("  usage: :arm A2|A3|A4   (daily / semantic / full)"))
                break
            }
            settings.strategy = .factPack
            settings.representation = config.representation
            settings.includeBaselines = config.includeBaselines
            settings.includeProvenance = config.includeProvenance
            print(dim("  arm → \(argument.uppercased()) (\(config.representation.rawValue)), config \(settings.layerConfig.hash)"))

        case "section":
            let parts = argument.split(separator: " ").map(String.init)
            guard parts.count == 2, let on = ["on": true, "off": false][parts[1].lowercased()] else {
                print(dim("  usage: :section baseline|provenance|coverage|comparison|limitations on|off"))
                break
            }
            switch parts[0].lowercased() {
            case "baseline":    settings.includeBaselines = on
            case "provenance":  settings.includeProvenance = on
            case "coverage":    settings.includeCoverage = on
            case "comparison":  settings.includeComparison = on
            case "limitations": settings.includeLimitations = on
            default:
                print(dim("  unknown section. primary is never ablatable."))
                return false
            }
            print(dim("  \(parts[0].lowercased()) → \(on ? "on" : "off"), config \(settings.layerConfig.hash)"))

        case "gating":
            settings.coverageGating.toggle()
            print(dim("  coverageGating → \(settings.coverageGating)"))
            if !settings.coverageGating {
                print(dim("  ⚠ missing days now count as zero — this is the naive failure, on purpose"))
            }

        case "budget":
            guard let budget = Int(argument), budget > 0 else {
                print(dim("  usage: :budget <tokens>"))
                break
            }
            settings.tokenBudget = budget
            print(dim("  token budget → \(budget)"))

        case "inspect":
            settings.inspect.toggle()
            print(dim("  inspector → \(settings.inspect ? "on" : "off")"))

        case "outlier":
            settings.outlierFlagging.toggle()
            print(dim("  outlierFlagging → \(settings.outlierFlagging)"))

        case "weighted":
            settings.dailyWeightedMean.toggle()
            print(dim("  dailyWeightedMean → \(settings.dailyWeightedMean)"))

        case "turns":
            if chat.turns.isEmpty {
                print(dim("  no turns yet"))
            } else {
                for (index, turn) in chat.turns.enumerated() {
                    let metric = turn.metric?.rawValue ?? "(abstained)"
                    print(dim("  \(index). \(metric) — \(turn.question)"))
                }
                print(dim("  anchor: \(chat.anchor?.metric.rawValue ?? "none")"))
            }

        case "settings":
            printBanner(settings)

        default:
            print(dim("  unknown command. :help for the list"))
        }
        return false
    }

    // MARK: - Chrome

    static func printBanner(_ settings: Settings) {
        print("""

        \u{001B}[1mVitalContext — console\u{001B}[0m  \(dim("(stand-in for the iPhone Chat tab)"))
          data source  \(settings.source == .dataset
                            ? "Supabase dataset · person \(settings.personID)"
                            : "in-package generator, seed \(settings.seed)")
          clock        \(settings.clock.label) · resolves as of \(ReferenceClock.label(settings.clock)) \(dim("(PST)"))
          periods      \(settings.periodBasis.summary)\(settings.periodBasis.isEvaluationDefault
                            ? dim("  ·  the evaluation default")
                            : "  \u{001B}[33m·  NOT the evaluation default\u{001B}[0m")
          guardrail    \(settings.guardrail.summary)\(settings.guardrail.isEvaluationDefault
                            ? dim("  ·  the evaluation default")
                            : "  \u{001B}[33m·  NOT the evaluation default\u{001B}[0m")
          condition    \(settings.condition.rawValue)\(settings.condition == .baseline
                            ? dim("  ·  up to \(settings.maxToolCalls) data requests")
                            : "")
          strategy     \(settings.strategy.rawValue)\(settings.strategy == .factPack
                            ? dim("  ·  \(settings.representation.rawValue), budget \(settings.tokenBudget), config \(settings.layerConfig.hash)")
                            : "")
          engine       \(settings.engineLabel)
          normalization  outlierFlagging=\(settings.outlierFlagging) dailyWeightedMean=\(settings.dailyWeightedMean)
          inspector    \(settings.inspect ? "on" : "off")

        \(dim("Ask a health question, or :help for commands."))
        """)
    }

    static func printHelp() {
        print("""

        \(dim("  :condition baseline|semantic        model-drives-tool vs the layer (app parity)"))
        \(dim("  :strategy raw|factPack              the app's two context arms"))
        \(dim("  :source dataset|generator           Supabase dataset vs in-package generator"))
        \(dim("  :clock dataset|now                  treat the dataset's last day as today, or use the real clock"))
        \(dim("  :weeks calendar-mon|calendar-sun|rolling-7            what \"last week\" means"))
        \(dim("  :months calendar|rolling-4-weeks|rolling-30           what \"last month\" means"))
        \(dim("  :years calendar|rolling-52-weeks|rolling-365          what \"last year\" means"))
        \(dim("  :tool-calls <2-40>                  data requests the baseline arm may make"))
        \(dim("  :guardrail refuse-only|report-stated  refuse a medical judgment, or report what it states"))
        \(dim("  :person VC-001                      which dataset person to serve"))
        \(dim("  :persons                            list the dataset people"))
        \(dim("  :arm A2|A3|A4                       daily / semantic / full representation"))
        \(dim("  :section <name> on|off              ablate one fact-pack section"))
        \(dim("  :gating                             toggle coverage gating (off = naive failure)"))
        \(dim("  :budget <tokens>                    set the fact-pack token budget"))
        \(dim("  :engine echo|claude|openai|anthropic  who answers: no model, the claude CLI, or your own API key"))
        \(dim("  :model <id>                         pick the model"))
        \(dim("  :seed <n>                           reseed the synthetic data"))
        \(dim("  :outlier / :weighted                toggle outlierFlagging / dailyWeightedMean"))
        \(dim("  :inspect                            toggle the inspector"))
        \(dim("  :new                                new chat (clears the anchor)"))
        \(dim("  :turns                              list this chat's turns"))
        \(dim("  :settings                           show current configuration"))
        \(dim("  :q                                  quit"))

        \(dim("  try:  how many steps did I take this week?"))
        \(dim("        what was my average resting heart rate last month?"))
        \(dim("        what about last week?             <- a follow-up keeps the measurement"))
        \(dim("        am I sick?                        <- declined before any model is called"))
        """)
    }

    /// What a basis change prints, including the warning when it leaves the default.
    ///
    /// A run on a non-default basis is not comparable with the answer keys or with anyone
    /// else's run, and that is worth saying at the moment it stops being comparable rather
    /// than only in the results file.
    static func printBasis(_ basis: PeriodBasis) {
        print(dim("  periods → \(basis.summary)"))
        if !basis.isEvaluationDefault {
            print("  \u{001B}[33m⚠ not the evaluation default; these windows are not comparable")
            print("    with the answer keys or with a default run.\u{001B}[0m")
            print(dim("    :weeks calendar-mon · :months calendar · :years calendar to go back"))
        }
    }

    static func field(_ label: String, _ value: String) {
        let padded = label.padding(toLength: max(18, label.count), withPad: " ", startingAt: 0)
        print("      \u{001B}[2m\(padded)\u{001B}[0m \(value)")
    }

    static func bar(_ value: Int, limit: Int) -> String {
        let width = 20
        let filled = min(width, Int((Double(value) / Double(limit)) * Double(width)))
        return "[" + String(repeating: "█", count: filled)
             + String(repeating: "·", count: width - filled) + "]"
    }

    static func dim(_ text: String) -> String { "\u{001B}[2m\(text)\u{001B}[0m" }


    static func ms(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1000 + Double(attoseconds) / 1_000_000_000_000_000
    }
}

// MARK: - State

// Mirrors the app's ContextStrategyOption. `aggregated` and `semantic` were dropped there as
// redundant middle rungs; the package still defines them, so old rows stay reproducible.
enum ConsoleStrategy: String, CaseIterable {
    case raw
    case factPack
}

// Mirrors the app's RunCondition.
enum ConsoleCondition: String, CaseIterable {
    case baseline   // the model drives the health tool itself
    case semantic   // the layer resolves and precomputes; the model narrates
}

// The app offers HealthKit or the Supabase dataset. HealthKit needs a device, so the console
// offers the dataset or the in-package generator as an offline fallback.
enum ConsoleSource: String, CaseIterable {
    case dataset     // Supabase, via the bridge — what the app calls "Synthetic (Supabase)"
    case generator   // the deterministic in-package SyntheticSource
}

struct Settings {
    var condition: ConsoleCondition = .semantic
    var strategy: ConsoleStrategy = .factPack
    var source: ConsoleSource = .dataset
    var personID = "VC-001"
    /// Defaults to the dataset's last day, because the default source is the dataset and the
    /// real clock against fixed data returns nothing at all.
    var clock: ReferenceClock.Mode = .datasetEnd
    var seed: UInt64 = 42
    var useEcho = false
    var inspect = true
    var outlierFlagging = false
    /// ON in the console, unlike the package default.
    ///
    /// "Average daily steps" means each recorded day's total added up and divided by the
    /// number of those days. Sample weighting instead counts a fully worn day more than a
    /// partly worn one, which is not what the question asks and not what the benchmark keys
    /// hold: VC-005's 28-day steps are 5,746 sample-weighted against 5,245 equal-weight.
    ///
    /// The fact pack computes its own headline mean and so is already correct either way,
    /// but the BASELINE arm has no pack — it renders `result.summary` straight into the tool
    /// output the model reasons over. Without this the model is handed the wrong mean and
    /// its arithmetic is then faithful to it. The package default is now `true` as well, so
    /// this no longer changes behaviour; it stays explicit so the console's arm cannot be
    /// moved by a change to NormalizationFlags, and so `:weighted` has something to toggle.
    var dailyWeightedMean = true
    var model = BridgeProvider.claudeCLI.defaultModel
    /// Which engine sits behind the bridge when `useEcho` is false.
    var provider: BridgeProvider = .claudeCLI
    /// True once a model has been named by flag, command or environment, so that choosing an
    /// engine afterwards does not replace it with that engine's default.
    var modelIsExplicit = false
    var bridgeURL = URL(string: "http://host.docker.internal:8765")!

    static let engineNames = ["echo"] + BridgeProvider.allCases.map(\.engineName)

    /// Applies an engine name. False when it is not one of `engineNames`, with nothing changed.
    mutating func select(engine name: String) -> Bool {
        if name == "echo" {
            useEcho = true
            return true
        }
        guard let match = BridgeProvider.allCases.first(where: { $0.engineName == name }) else {
            return false
        }
        useEcho = false
        provider = match
        if !modelIsExplicit { model = match.defaultModel }
        return true
    }

    /// How the banner and a run's header name the engine.
    var engineLabel: String {
        useEcho ? "echo" : "\(provider.label) · \(model.isEmpty ? "no model set" : model)"
    }

    // v2 / LayerConfig
    var representation: LayerConfig.Representation = .full

    /// Which of the contract's three instruction texts this run is given.
    ///
    /// A2 reads daily rows and has its own instructions - the only ones that let the model do
    /// arithmetic - and the no-layer arms drive the tool, so each reads a different document.
    /// Derived rather than configured, so a run cannot be given the wrong one by accident.
    var instructionsArm: InferenceInstructions.Arm {
        if condition == .baseline { return .baselineTool }
        return representation == .daily ? .daily : .semantic
    }
    var includeBaselines = true
    var includeProvenance = true
    var includeCoverage = true
    var includeComparison = true
    var includeLimitations = true
    var coverageGating = true
    /// The two fields that DEFINE the degraded arm, and the reason `--arm DEGRADED` used to run
    /// as A4: Settings had neither, so the arm's config was copied field by field into settings
    /// that could not hold it, and the run wrote `degraded: false` under A4's config_hash.
    var degradedContext = false
    var trendFloorOverride: Int?
    var tokenBudget = OnDeviceModel.defaultContextBudget

    // The five hygiene rules are always on, exactly as NormalizationConfig.toFlags() hardcodes.
    var flags: NormalizationFlags {
        NormalizationFlags(outlierFlagging: outlierFlagging, dailyWeightedMean: dailyWeightedMean)
    }

    var bridge: BridgeClient { BridgeClient(endpoint: bridgeURL) }

    /// Which day counts as today. Independent of the data source, so a dataset run can be
    /// pointed at the real clock (and come back empty, informatively) and a generator run can
    /// be pinned to the dataset's last day for a like-for-like comparison.
    var resolveNow: Date { ReferenceClock.now(clock) }

    /// Always the fixed zone. Day boundaries used to come from Calendar.current — UTC in the
    /// container — which shifted every window against a dataset keyed to Los Angeles dates.
    var calendar: Calendar { ReferenceClock.calendar }

    /// What "last week", "this month" and "last year" are measured against.
    ///
    /// The default is the calendar — Monday-first weeks, calendar months, calendar years — and
    /// every evaluation run uses the default. The other options exist so a run can be compared
    /// against a different reading deliberately, and the run records which it used, because
    /// "last week" under two settings is two different questions. (PeriodBasis)
    var periodBasis = PeriodBasis.evaluation

    /// What a medical-judgment question that describes its own measurements gets back.
    ///
    /// Defaults to refusing with no figures, which is what evaluation uses and, since CTX-40 was
    /// reversed on 2026-11-04, what the contract says. The other option is the reading CTX-40
    /// used to hold, kept runnable because rounds 2 and 3 were scored against it.
    /// (GuardrailPolicy)
    var guardrail = GuardrailPolicy.evaluation

    /// How many data requests the baseline arm may make before its last call forces an answer.
    ///
    /// On Settings rather than as a static, so a run states its own budget and two runs with
    /// different budgets are distinguishable in the results. The cap is the arm's independent
    /// variable as much as the model is: at 4 the cause question could not reach the
    /// measurements its instructions ask for, and the answer that came back looked like the
    /// model's limit rather than the harness's.
    var maxToolCalls = VCConsole.defaultMaxToolCalls

    func makeSource() -> any HealthDataSource {
        switch source {
        case .dataset:
            return BridgeDatasetSource(client: bridge, personID: personID)
        case .generator:
            // The generator knows nothing about persons — it takes a seed — so a benchmark run
            // over 24 questions bound to eight different people used to get ONE synthetic
            // series for all of them while each row recorded its real person_id. Folding the
            // person into the seed at least makes the series differ per person. It still is not
            // that person's data, which is why a generator run cannot be pushed.
            return makeSyntheticSource(seed: seed ^ Self.stableHash(personID))
        }
    }

    /// FNV-1a over the id, deliberately NOT Swift's `hashValue`: that is seeded per process, so
    /// the same person would get different synthetic data on every run of the same binary.
    static func stableHash(_ text: String) -> UInt64 {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x0000_0100_0000_01B3
        }
        return value
    }

    var layerConfig: LayerConfig {
        LayerConfig(
            representation: representation,
            includeBaselines: includeBaselines,
            includeProvenance: includeProvenance,
            includeCoverage: includeCoverage,
            includeComparison: includeComparison,
            includeLimitations: includeLimitations,
            coverageGating: coverageGating,
            degradedContext: degradedContext,
            trendFloorOverride: trendFloorOverride,
            // The contract sets the ceiling from the question's intent; the console keeps an
            // explicit override so `:budget` can still force section dropping for a demo.
            tokenBudgetOverride: tokenBudget,
            referenceDate: resolveNow
        )
    }
}

struct Turn {
    let question: String
    let metric: HealthMetric?
    let windowLabel: String?
}

struct Chat {
    var turns: [Turn] = []

    // ChatViewModel.conversationAnchor: walk backwards to the most recent turn that actually
    // resolved a metric, so abstained turns don't become the topic.
    var anchor: ConversationAnchor? {
        for turn in turns.reversed() {
            if let metric = turn.metric {
                return ConversationAnchor(metric: metric, windowLabel: turn.windowLabel)
            }
        }
        return nil
    }
}
