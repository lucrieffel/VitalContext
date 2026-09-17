// The in-memory chat: one conversation grouping an ordered list of turns. Each turn is a
// full QueryRunRecord (question + answer + every metric and artifact), so the transcript and
// the inspector both read from the same source of truth, and a turn can be shown identically
// whether it was just produced or fetched back from Supabase.
#if canImport(HealthDataKit)
import Foundation

struct ChatSession: Identifiable, Sendable {
    let id: UUID
    var title: String?
    let createdAt: Date
    var shared: Bool
    var turns: [QueryRunRecord]

    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        return turns.first.map { String($0.question.prefix(60)) } ?? "New chat"
    }

    var totalEstimatedTokens: Int {
        turns.reduce(0) { $0 + $1.estimatedTokens }
    }

    var totalLatencyMs: Double {
        turns.reduce(0) { $0 + $1.totalMs }
    }

    var averageLatencyMs: Double {
        turns.isEmpty ? 0 : totalLatencyMs / Double(turns.count)
    }
}
#endif
