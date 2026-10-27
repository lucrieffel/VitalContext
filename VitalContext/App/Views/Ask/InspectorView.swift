// The inspector for a single run: query plan, resolved ranges, per-stage timings, coverage,
// sources, rules fired, the exact context string, context-window usage, and the structured
// output. Driven entirely by a QueryRunRecord, so it works identically for a just-produced
// turn and one fetched back from Supabase. Monospaced throughout. (brief phase 6)
#if canImport(HealthDataKit)
import SwiftUI
import HealthDataKit

struct InspectorView: View {
    let record: QueryRunRecord
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    runConfigSection
                    contextWindowSection
                    if let plan = record.queryPlan { planSection(plan) }
                    timingSection
                    if let primary = record.healthResult { resultSection("Primary result", primary) }
                    if let comparison = record.comparisonResult { resultSection("Comparison result", comparison) }
                    contextSection
                    outputSection
                }
                .padding()
                .iPadReadableWidth()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.Palette.background)
            .navigationTitle("Inspector")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var runConfigSection: some View {
        card("Run configuration") {
            row("person", record.personID ?? "—")
            row("condition", record.condition)
            row("data source", record.dataSource)
        }
    }

    private var contextWindowSection: some View {
        let used = record.estimatedTokens
        // The usable ceiling after instructions, question and output are reserved (~1,113), not
        // the raw 4,096 window: a pack inside the window can still not fit on device. (item 21)
        let limit = ModelLimits.maximumContextTokens
        let fraction = min(1, Double(used) / Double(limit))
        return card("Context window (\(record.contextStrategy))") {
            Text("~\(used) / \(limit) tokens (est.)")
                .font(Theme.mono)
                .foregroundStyle(Theme.Palette.primaryText)
            ProgressView(value: fraction)
                .tint(fraction > 0.9 ? Theme.Palette.negative : Theme.Palette.accent)
            // Per-stage token estimates (chars÷4; Foundation Models exposes no true count).
            row("prompt", "~\(record.promptTokens ?? used) tok")
            row("completion", "~\(record.completionTokens ?? 0) tok")
            row("total", "~\(record.totalTokens ?? used) tok")
        }
    }

    private func planSection(_ plan: QueryPlan) -> some View {
        card("Query plan") {
            row("operation", plan.operation.rawValue)
            row("metric", plan.primary.metric.rawValue)
            row("aggregation", plan.primary.aggregation.rawValue)
            row("resolver", plan.resolverVersion)
            row("schema", plan.primary.schemaVersion)
            row("confidence", String(format: "%.2f", plan.confidence))
            row("primary", "\(plan.primaryLabel): \(Self.range(plan.primary.start, plan.primary.end))")
            if let comparison = plan.comparison, let label = plan.comparisonLabel {
                row("comparison", "\(label): \(Self.range(comparison.start, comparison.end))")
            }
        }
    }

    private var timingSection: some View {
        card("Per-stage timing (ms)") {
            row("resolve", String(format: "%.1f", record.resolveMs))
            row("query", String(format: "%.1f", record.queryMs))
            row("context", String(format: "%.1f", record.contextMs))
            row("inference", String(format: "%.1f", record.inferenceMs))
            row("total", String(format: "%.1f", record.totalMs))
            row("thermal", record.thermalState)
        }
    }

    private func resultSection(_ title: String, _ result: HealthResult) -> some View {
        card(title) {
            row("summary", result.summary.map { String(format: "%.2f", $0) } ?? "no data")
            row("unit", result.unit)
            row("coverage", "\(result.coverage.observedBuckets)/\(result.coverage.expectedBuckets) days")
            row("missing", "\(result.coverage.missingDates.count) days")
            row("sources", result.sourceNames.isEmpty ? "—" : result.sourceNames.joined(separator: ", "))
            row("rules fired", result.appliedNormalizationRules.isEmpty ? "none" : result.appliedNormalizationRules.joined(separator: ", "))
        }
    }

    private var contextSection: some View {
        card("Context string") {
            Text(record.contextRendering.isEmpty ? "—" : record.contextRendering)
                .font(Theme.monoCaption)
                .foregroundStyle(Theme.Palette.primaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var outputSection: some View {
        card("Output") {
            row("model", record.modelIdentifier)
            row("refused", record.refused ? "yes" : "no")
            row("error", record.errorType ?? "none")
            row("value", record.structuredAnswer.value.map { String(format: "%.2f", $0) } ?? "—")
            row("direction", record.structuredAnswer.direction.rawValue)
            row("insufficient", record.insufficientData ? "yes" : "no")
        }
    }

    @ViewBuilder
    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Theme.headline)
                .foregroundStyle(Theme.Palette.primaryText)
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(key)
                .frame(width: 96, alignment: .leading)
                .foregroundStyle(Theme.Palette.secondaryText)
            Text(value)
                .foregroundStyle(Theme.Palette.primaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Theme.mono)
    }

    private static func range(_ start: Date, _ end: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return "\(formatter.string(from: start)) – \(formatter.string(from: end))"
    }
}
#endif
