import SwiftUI
#if canImport(HealthDataKit)
import HealthDataKit
#endif

// Previous chats: sessions fetched from Supabase, plus outbox status and manual sync. Tap a
// session to open its read-only transcript.
struct HistoryView: View {
    #if canImport(HealthDataKit)
    @ObservedObject private var viewModel = AppEnvironment.shared.historyViewModel
    #endif

    var body: some View {
        #if canImport(HealthDataKit)
        content
        #else
        PhasePlaceholder(title: "History", systemImage: "clock", detail: "Link HealthSemanticCore to enable history.")
        #endif
    }

    #if canImport(HealthDataKit)
    private var content: some View {
        List {
            Section {
                HStack {
                    Label("\(viewModel.pendingOutboxCount) pending upload", systemImage: "tray.and.arrow.up")
                        .font(Theme.callout)
                        .foregroundStyle(Theme.Palette.secondaryText)
                    Spacer()
                    Button {
                        Task { await viewModel.sync() }
                    } label: {
                        if viewModel.isSyncing { ProgressView() } else { Text("Sync") }
                    }
                    .font(Theme.callout)
                    .disabled(viewModel.isSyncing)
                }
            }

            if viewModel.sessions.isEmpty && !viewModel.isLoading {
                Section {
                    Text("No previous chats yet.")
                        .font(Theme.callout)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
            }

            Section("Previous chats") {
                ForEach(viewModel.sessions) { session in
                    NavigationLink {
                        ChatDetailView(session: session)
                    } label: {
                        sessionRow(session)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.Palette.background)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if viewModel.isLoading && viewModel.sessions.isEmpty {
                ProgressView().tint(Theme.Palette.accent)
            }
        }
        .refreshable { await viewModel.refresh() }
        .task { await viewModel.refresh() }
    }

    private func sessionRow(_ session: ExperimentSessionRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.title ?? "Untitled chat")
                .font(Theme.body)
                .foregroundStyle(Theme.Palette.primaryText)
                .lineLimit(1)
            HStack(spacing: 12) {
                Text("\(session.runCount) turns")
                if let date = session.updatedAt ?? session.startedAt {
                    Text(date, format: .dateTime.month().day().hour().minute())
                }
                if session.shared { Text("shared").foregroundStyle(Theme.Palette.accent) }
            }
            .font(Theme.monoCaption)
            .foregroundStyle(Theme.Palette.secondaryText)
        }
    }
    #endif
}
