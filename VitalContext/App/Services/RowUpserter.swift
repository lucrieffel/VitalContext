import Foundation

// The minimal upsert surface the ExperimentLogger and Outbox depend on, so neither imports
// Supabase directly. The single Supabase client conforms to it. Inserts are keyed on a
// client-generated UUID so a retry cannot duplicate a row. (brief section 10)
protocol RowUpserter: Sendable {
    func upsert(table: String, id: UUID, json: Data) async throws
}
