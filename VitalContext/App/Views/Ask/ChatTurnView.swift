// One conversation turn: the user's question (trailing bubble) and the model's answer
// (leading card) with a subtle Details link into the Inspector. Renders identically for live
// and historical turns because it is driven by a QueryRunRecord.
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
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            questionBubble
            answerBubble
        }
    }

    private var questionBubble: some View { QuestionBubble(text: record.question) }

    private var answerBubble: some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text(answerText)
                    .font(Theme.body)
                    .foregroundStyle(isError ? Theme.Palette.negative : Theme.Palette.primaryText)

                statusPill

                HStack {
                    Spacer()
                    Button(action: onInspect) {
                        Label("Details", systemImage: "chevron.right.circle")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.plain)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.Palette.secondaryText)
                }
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            Spacer(minLength: 40)
        }
    }

    // Only surface a status when something notable happened; a clean answer stays uncluttered.
    @ViewBuilder
    private var statusPill: some View {
        if record.refused {
            MetricChip(systemImage: "hand.raised", text: "Can't answer this", tint: Theme.Palette.warning)
        } else if let error = record.errorType, isError {
            MetricChip(systemImage: "exclamationmark.triangle", text: error, tint: Theme.Palette.negative)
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
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
    }
}
#endif
