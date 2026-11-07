// A read-only transcript of a past chat: fetches its runs from Supabase and shows the same
// turn view (with per-turn inspector) used in the live chat.
#if canImport(HealthDataKit)
import SwiftUI
import HealthDataKit

struct ChatDetailView: View {
    let session: ExperimentSessionRecord

    @State private var turns: [QueryRunRecord] = []
    @State private var isLoading = true
    @State private var inspecting: QueryRunRecord?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Theme.Spacing.md) {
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
