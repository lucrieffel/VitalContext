import SwiftUI
#if canImport(HealthDataKit)
import HealthDataKit
#endif

// Previous chats: sessions fetched from Supabase as tappable cards. Manual sync lives in the
// toolbar so the list stays clean. Tap a session to open its read-only transcript.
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
        ScrollView {
            LazyVStack(spacing: Theme.Spacing.sm) {
                if viewModel.pendingOutboxCount > 0 { outboxBanner }

                if viewModel.sessions.isEmpty && !viewModel.isLoading {
                    emptyState
                } else {
                    ForEach(viewModel.sessions) { session in
                        NavigationLink {
                            ChatDetailView(session: session)
                        } label: {
                            sessionRow(session)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding()
            .iPadReadableWidth()
            .frame(maxWidth: .infinity)
        }
        .background(Theme.Palette.background)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await viewModel.sync() }
                } label: {
                    if viewModel.isSyncing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .accessibilityLabel("Sync")
                .disabled(viewModel.isSyncing)
            }
        }
        .overlay {
            if viewModel.isLoading && viewModel.sessions.isEmpty {
                ProgressView().tint(Theme.Palette.accent)
            }
        }
        .refreshable { await viewModel.refresh() }
        .task { await viewModel.refresh() }
    }

    private var outboxBanner: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "tray.and.arrow.up")
                .foregroundStyle(Theme.Palette.accent)
            Text("\(viewModel.pendingOutboxCount) pending upload")
                .font(Theme.callout)
                .foregroundStyle(Theme.Palette.secondaryText)
            Spacer()
            Button("Sync now") { Task { await viewModel.sync() } }
                .font(Theme.callout)
                .foregroundStyle(Theme.Palette.accent)
                .disabled(viewModel.isSyncing)
        }
        .padding(Theme.Spacing.md)
        .background(Theme.Palette.accentSoft, in: RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "clock")
                .font(Theme.title)
                .foregroundStyle(Theme.Palette.secondaryText)
            Text("No previous chats yet")
                .font(Theme.headline)
                .foregroundStyle(Theme.Palette.primaryText)
            Text("Your conversations will appear here.")
                .font(Theme.callout)
                .foregroundStyle(Theme.Palette.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
    }

    private func sessionRow(_ session: ExperimentSessionRecord) -> some View {
        HStack(spacing: Theme.Spacing.md) {
            Avatar(text: session.title ?? "Chat")
            VStack(alignment: .leading, spacing: 4) {
                Text(session.title ?? "Untitled chat")
                    .font(Theme.bodyMedium)
                    .foregroundStyle(Theme.Palette.primaryText)
                    .lineLimit(1)
                HStack(spacing: Theme.Spacing.sm) {
                    Text("\(session.runCount) turns")
                    if let date = session.updatedAt ?? session.startedAt {
                        Text("·")
                        Text(date, format: .dateTime.month().day().hour().minute())
                    }
                    if session.shared {
                        Text("· shared").foregroundStyle(Theme.Palette.accent)
                    }
                }
                .font(Theme.caption)
                .foregroundStyle(Theme.Palette.secondaryText)
            }
            Spacer(minLength: Theme.Spacing.sm)
            Image(systemName: "chevron.right")
                .font(Theme.caption)
                .foregroundStyle(Theme.Palette.secondaryText)
        }
        .padding(Theme.Spacing.md)
        .cardSurface()
    }
    #endif
}
