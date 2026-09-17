// Read/write surface for chat sessions and their runs, so ViewModels depend on a protocol
// rather than Supabase directly. The single Supabase client conforms to it.
#if canImport(HealthDataKit)
import Foundation

protocol ExperimentStore: Sendable {
    func upsertSession(_ session: ExperimentSessionRecord) async throws
    func fetchSessions(userID: String, limit: Int) async throws -> [ExperimentSessionRecord]
    func fetchRuns(inSession id: UUID) async throws -> [QueryRunRecord]
}
#endif
