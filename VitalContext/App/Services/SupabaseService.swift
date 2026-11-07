import Foundation

#if canImport(Supabase)
import Supabase

// The single Supabase client for the whole app. (brief section 4 / ARCHITECTURE reference)
// Activates automatically once supabase-swift is added to the app target.
final class SupabaseService: AuthService {
    nonisolated var isStub: Bool { false }

    let client: SupabaseClient

    init(config: SupabaseConfig) {
        self.client = SupabaseClient(supabaseURL: config.url, supabaseKey: config.anonKey)
    }

    func currentSession() async -> AuthSession? {
        do {
            let session = try await client.auth.session
            return Self.session(from: session.user, fallbackEmail: "")
        } catch {
            return nil
        }
    }

    func signIn(email: String, password: String) async throws -> AuthSession {
        do {
            let session = try await client.auth.signIn(email: email, password: password)
            return Self.session(from: session.user, fallbackEmail: email)
        } catch {
            throw Self.mapped(error)
        }
    }

    func register(email: String, password: String) async throws -> AuthSession {
        do {
            let response = try await client.auth.signUp(email: email, password: password)
            return Self.session(from: response.user, fallbackEmail: email)
        } catch {
            throw Self.mapped(error)
        }
    }

    func signOut() async throws {
        try await client.auth.signOut()
    }

    // Maps a Supabase auth user into our AuthSession, pulling a display name out of the user's
    // metadata (Supabase stores profile fields like full_name there) when one is present.
    private static func session(from user: User, fallbackEmail: String) -> AuthSession {
        AuthSession(
            userID: user.id.uuidString,
            email: user.email ?? fallbackEmail,
            name: displayName(from: user.userMetadata)
        )
    }

    // The auth provider has no fixed name key, so check the conventional ones in order.
    private static func displayName(from metadata: [String: AnyJSON]) -> String? {
        for key in ["full_name", "name", "display_name"] {
            if case let .string(value)? = metadata[key] {
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func mapped(_ error: Error) -> AuthError {
        if error is URLError { return .network }
        return .unknown(error.localizedDescription)
    }
}

// The same single client is the experiment-row upserter, so there is one Supabase client
// for the whole app. Keyed on the client UUID so a retry cannot duplicate a row.
extension SupabaseService: RowUpserter {
    func upsert(table: String, id: UUID, json: Data) async throws {
        let value = try JSONDecoder().decode(AnyJSON.self, from: json)
        try await client.from(table).upsert(value, onConflict: "id").execute()
    }
}

#if canImport(HealthDataKit)
extension SupabaseService: ExperimentStore {
    private static let jsonEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    func upsertSession(_ session: ExperimentSessionRecord) async throws {
        let data = try Self.jsonEncoder.encode(session)
        let value = try JSONDecoder().decode(AnyJSON.self, from: data)
        try await client.from("experiment_sessions").upsert(value, onConflict: "id").execute()
    }

    func fetchSessions(userID: String, limit: Int) async throws -> [ExperimentSessionRecord] {
        try await client.from("experiment_sessions")
            .select()
            .eq("user_id", value: userID)
            .order("updated_at", ascending: false)
            .limit(limit)
            .execute()
            .value
    }

    func fetchRuns(inSession id: UUID) async throws -> [QueryRunRecord] {
        try await client.from("query_runs")
            .select()
            .eq("session_id", value: id.uuidString)
            .order("turn_index", ascending: true)
            .execute()
            .value
    }
}
#endif
#endif
