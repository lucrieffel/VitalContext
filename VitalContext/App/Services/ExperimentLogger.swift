// Upserts a run to Supabase, or queues it in the outbox when that fails. Logging is fire and
// forget: a failed insert never surfaces as an error or breaks the answer. (brief section 5)
#if canImport(HealthDataKit)
import Foundation
import HealthDataKit

@MainActor
final class ExperimentLogger {
    private static let table = "query_runs"

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private let outbox: Outbox
    private let upserter: RowUpserter?

    init(outbox: Outbox, upserter: RowUpserter?) {
        self.outbox = outbox
        self.upserter = upserter
    }

    func log(_ record: QueryRunRecord) async {
        // HealthKit runs are redacted to experiment variables only; real user data never leaves
        // the device. The synthetic (dataset) source is public, so it logs in full.
        let safe = record.dataSource == DataSourceOption.healthKit.rawValue
            ? record.redactedForHealthKit()
            : record
        guard let data = try? Self.encoder.encode(safe.truncatingContext()) else { return }
        if let upserter {
            do {
                try await upserter.upsert(table: Self.table, id: record.id, json: data)
            } catch {
                await outbox.enqueue(table: Self.table, id: record.id, json: data)
            }
        } else {
            await outbox.enqueue(table: Self.table, id: record.id, json: data)
        }
    }

    // A pipeline failure still produces a logged, non-crashing row. (brief section 7)
    func logFailure(question: String, error: Error, sessionID: UUID? = nil, turnIndex: Int? = nil, personID: String? = nil) async {
        let record = QueryRunRecord.failure(
            question: question,
            userID: AppEnvironment.shared.authViewModel.session?.userID ?? "unknown",
            sessionID: sessionID,
            turnIndex: turnIndex,
            normalization: UserData.shared.normalization,
            dataSource: UserData.shared.dataSource.rawValue,
            condition: UserData.shared.condition.rawValue,
            contextStrategy: UserData.shared.contextStrategy.toContextStrategy().rawValue,
            shared: UserData.shared.shareWithTeam,
            personID: personID,
            error: error
        )
        await log(record)
    }

    func pendingCount() async -> Int {
        await outbox.count
    }

    // Flushes queued rows; called on next launch and from manual sync. (brief section 10)
    func flushOutbox() async {
        guard let upserter else { return }
        for entry in await outbox.pending() {
            do {
                try await upserter.upsert(table: entry.table, id: entry.id, json: entry.json)
                await outbox.remove(id: entry.id)
            } catch {
                // Leave it queued and try again on the next flush.
            }
        }
    }
}
#endif
