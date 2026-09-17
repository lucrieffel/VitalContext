import Foundation

// Offline stand-in so the shell runs before supabase-swift is added to the target. Accepts
// any well-formed email and a password of at least six characters. RootView shows a banner
// whenever this is the active service so it is never mistaken for the real backend.
actor StubAuthService: AuthService {
    nonisolated var isStub: Bool { true }

    private var session: AuthSession?

    func currentSession() async -> AuthSession? {
        session
    }

    func signIn(email: String, password: String) async throws -> AuthSession {
        try validate(email: email, password: password)
        let session = AuthSession(userID: "stub-\(email.lowercased())", email: email)
        self.session = session
        return session
    }

    func register(email: String, password: String) async throws -> AuthSession {
        try validate(email: email, password: password)
        let session = AuthSession(userID: "stub-\(email.lowercased())", email: email)
        self.session = session
        return session
    }

    func signOut() async throws {
        session = nil
    }

    private func validate(email: String, password: String) throws {
        let trimmed = email.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("@"), trimmed.contains("."), password.count >= 6 else {
            throw AuthError.invalidCredentials
        }
    }
}
