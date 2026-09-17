import Foundation
import Combine
#if canImport(HealthDataKit)
import HealthDataKit
#endif

// Chat history: previous sessions fetched from Supabase, plus the local outbox status and
// manual sync.
@MainActor
final class HistoryViewModel: ObservableObject {
    @Published var isLoading = false
    @Published var isSyncing = false
    @Published var pendingOutboxCount = 0
    @Published var errorMessage: String?

    #if canImport(HealthDataKit)
    @Published private(set) var sessions: [ExperimentSessionRecord] = []

    func refresh() async {
        pendingOutboxCount = await AppEnvironment.shared.experimentLogger.pendingCount()
        guard let store = AppEnvironment.shared.experimentStore else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            sessions = try await store.fetchSessions(userID: userID, limit: 100)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func sync() async {
        isSyncing = true
        await AppEnvironment.shared.experimentLogger.flushOutbox()
        await refresh()
        isSyncing = false
    }

    func loadTurns(for sessionID: UUID) async -> [QueryRunRecord] {
        guard let store = AppEnvironment.shared.experimentStore else { return [] }
        do {
            return try await store.fetchRuns(inSession: sessionID)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    private var userID: String {
        AppEnvironment.shared.authViewModel.session?.userID ?? "unknown"
    }
    #endif

    func reset() {
        isLoading = false
        isSyncing = false
        pendingOutboxCount = 0
        errorMessage = nil
        #if canImport(HealthDataKit)
        sessions = []
        #endif
    }
}
