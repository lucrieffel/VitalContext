// A read-only transcript of a past chat: fetches its runs from Supabase and shows the same
// turn view (with per-turn inspector) used in the live chat, plus a session metrics header.
#if canImport(HealthDataKit)
import SwiftUI
import HealthDataKit

struct ChatDetailView: View {
    let session: ExperimentSessionRecord

    @State private var turns: [QueryRunRecord] = []
    @State private var isLoading = true
    @State private var inspecting: QueryRunRecord?

    private var totalTokens: Int { turns.reduce(0) { $0 + $1.estimatedTokens } }
    private var avgLatency: Double { turns.isEmpty ? 0 : turns.reduce(0) { $0 + $1.totalMs } / Double(turns.count) }

    var body: some View {
        ScrollView {
            if !turns.isEmpty {
                HStack(spacing: 8) {
                    MetricChip(systemImage: "bubble.left.and.bubble.right", text: "\(turns.count)")
                    MetricChip(systemImage: "number", text: "~\(totalTokens) tok")
                    MetricChip(systemImage: "clock", text: "avg \(Int(avgLatency)) ms")
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }

            LazyVStack(spacing: 16) {
                ForEach(turns) { record in
                    ChatTurnView(record: record) { inspecting = record }
                        .id(record.id)
                }
            }
            .padding()
            .iPadReadableWidth()
            .frame(maxWidth: .infinity)
        }
        .background(Theme.Palette.background)
        .navigationTitle(session.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isLoading { ProgressView().tint(Theme.Palette.accent) }
        }
        .sheet(item: $inspecting) { record in
            InspectorView(record: record)
        }
        .task {
            turns = await AppEnvironment.shared.historyViewModel.loadTurns(for: session.id)
            isLoading = false
        }
    }
}
#endif
