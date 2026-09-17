import Foundation

// A JSON file in Application Support that queues rows when the network fails and flushes on
// next launch or manual sync. Keyed on the client UUID so re-enqueuing is idempotent.
// (brief section 4 / section 10)
struct OutboxEntry: Codable, Sendable, Identifiable {
    let id: UUID
    let table: String
    let json: Data
    let createdAt: Date
}

actor Outbox {
    private let fileURL: URL
    private var entries: [OutboxEntry]

    init(filename: String = "experiment-outbox.json") {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        self.fileURL = base.appendingPathComponent(filename)
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([OutboxEntry].self, from: data) {
            self.entries = decoded
        } else {
            self.entries = []
        }
    }

    var count: Int { entries.count }

    func pending() -> [OutboxEntry] { entries }

    func enqueue(table: String, id: UUID, json: Data, now: Date = Date()) {
        entries.removeAll { $0.id == id }
        entries.append(OutboxEntry(id: id, table: table, json: json, createdAt: now))
        persist()
    }

    func remove(id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
