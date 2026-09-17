import Foundation

// Chooses the auth backend at launch:
//   - supabase-swift present + Secrets configured  -> real SupabaseService
//   - supabase-swift present + Secrets missing      -> clear "not configured" message on use
//   - supabase-swift absent                         -> offline StubAuthService (shell only)
enum AuthServiceFactory {
    struct Selection {
        let service: AuthService
        let rowUpserter: RowUpserter?
        #if canImport(HealthDataKit)
        let experimentStore: ExperimentStore?
        #endif
        let configurationMessage: String?
    }

    static func make() -> Selection {
        #if canImport(Supabase)
        switch SupabaseConfig.load() {
        case .success(let config):
            let service = SupabaseService(config: config)
            #if canImport(HealthDataKit)
            return Selection(service: service, rowUpserter: service, experimentStore: service, configurationMessage: nil)
            #else
            return Selection(service: service, rowUpserter: service, configurationMessage: nil)
            #endif
        case .failure(let error):
            let message = error.errorDescription ?? "Supabase is not configured."
            #if canImport(HealthDataKit)
            return Selection(service: UnconfiguredAuthService(message: message), rowUpserter: nil, experimentStore: nil, configurationMessage: message)
            #else
            return Selection(service: UnconfiguredAuthService(message: message), rowUpserter: nil, configurationMessage: message)
            #endif
        }
        #else
        let message = "Running without Supabase. Add supabase-swift to the app target to enable real accounts."
        #if canImport(HealthDataKit)
        return Selection(service: StubAuthService(), rowUpserter: nil, experimentStore: nil, configurationMessage: message)
        #else
        return Selection(service: StubAuthService(), rowUpserter: nil, configurationMessage: message)
        #endif
        #endif
    }
}

// Used only when supabase-swift is present but credentials are missing: every call fails
// with the same clear message rather than crashing.
actor UnconfiguredAuthService: AuthService {
    nonisolated var isStub: Bool { true }
    private let message: String

    init(message: String) {
        self.message = message
    }

    func currentSession() async -> AuthSession? { nil }

    func signIn(email: String, password: String) async throws -> AuthSession {
        throw AuthError.notConfigured(message)
    }

    func register(email: String, password: String) async throws -> AuthSession {
        throw AuthError.notConfigured(message)
    }

    func signOut() async throws {}
}
