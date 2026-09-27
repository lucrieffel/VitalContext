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
            return AuthSession(userID: session.user.id.uuidString, email: session.user.email ?? "")
        } catch {
            return nil
        }
    }

    func signIn(email: String, password: String) async throws -> AuthSession {
        do {
            let session = try await client.auth.signIn(email: email, password: password)
            return AuthSession(userID: session.user.id.uuidString, email: session.user.email ?? email)
        } catch {
            throw Self.mapped(error)
        }
    }

    func register(email: String, password: String) async throws -> AuthSession {
        do {
            let response = try await client.auth.signUp(email: email, password: password)
            // With email confirmation enabled, signUp returns a user but no session
            guard response.session != nil else {
                throw AuthError.emailConfirmationRequired
            }
            return AuthSession(userID: response.user.id.uuidString, email: response.user.email ?? email)
        } catch let error as AuthError {
            throw error
        } catch {
            throw Self.mapped(error)
        }
    }

    func signOut() async throws {
        try await client.auth.signOut()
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
