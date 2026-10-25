// One conversation turn: the user's question (trailing bubble) and the model's answer
// (leading bubble) with a compact metric row and an Inspector button. Renders identically
// for live and historical turns because it is driven by a QueryRunRecord.
#if canImport(HealthDataKit)
import SwiftUI
import HealthDataKit

struct ChatTurnView: View {
    let record: QueryRunRecord
    let onInspect: () -> Void

    // An error turn is defined by a recorded errorType, not by empty text: failures now carry a
    // friendly explanation in answerText, which should still render in the error style.
    private var isError: Bool { record.errorType != nil && !record.refused }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            questionBubble
            answerBubble
        }
    }

    private var questionBubble: some View { QuestionBubble(text: record.question) }

    private var answerBubble: some View {
        HStack {
            VStack(alignment: .leading, spacing: 10) {
                Text(answerText)
                    .font(Theme.body)
                    .foregroundStyle(isError ? Theme.Palette.negative : Theme.Palette.primaryText)

                metricRow

                Button(action: onInspect) {
                    Label("Inspector", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderless)
                .font(Theme.monoCaption)
                .tint(Theme.Palette.accent)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 40)
        }
    }

    private var answerText: String {
        // A refusal now carries an authored explanation in answerText (why it can't answer and
        // that a clinician can help); show it rather than a bare "declined" line. Older logged
        // rows with no prose fall back to the same message.
        if record.refused {
            return record.answerText.isEmpty
                ? "I can't answer this — it's asking for a medical judgment that I can't make from health data. If you're concerned, a clinician can help interpret these numbers."
                : record.answerText
        }
        // Prefer the model's explanation (now populated on failures); fall back to the raw type.
        if !record.answerText.isEmpty { return record.answerText }
        if isError { return "Couldn't answer: \(record.errorType ?? "error")." }
        return "No answer produced."
    }

    private var metricRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                MetricChip(systemImage: "number", text: "~\(record.estimatedTokens) tok")
                MetricChip(systemImage: "clock", text: "\(Int(record.totalMs)) ms")
                MetricChip(systemImage: "square.stack.3d.up", text: record.contextStrategy)
                if record.refused {
                    MetricChip(systemImage: "hand.raised", text: "refused", tint: Theme.Palette.warning)
                }
                if let error = record.errorType, isError {
                    MetricChip(systemImage: "exclamationmark.triangle", text: error, tint: Theme.Palette.negative)
                }
            }
        }
    }
}

// The user's question bubble, shared by a completed turn and the optimistic pending bubble
// shown while the model is still responding.
struct QuestionBubble: View {
    let text: String

    var body: some View {
        HStack {
            Spacer(minLength: 40)
            Text(text)
                .font(Theme.body)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}
#endif
