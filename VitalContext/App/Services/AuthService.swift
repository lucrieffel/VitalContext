import Foundation

struct AuthSession: Sendable, Equatable {
    let userID: String
    let email: String
}

enum AuthError: LocalizedError, Equatable {
    case notConfigured(String)
    case invalidCredentials
    case network
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured(let message):
            return message
        case .invalidCredentials:
            return "Incorrect email or password."
        case .network:
            return "Network unavailable. Check your connection and try again."
        case .unknown(let message):
            return message
        }
    }
}

protocol AuthService: Sendable {
    var isStub: Bool { get }
    func currentSession() async -> AuthSession?
    func signIn(email: String, password: String) async throws -> AuthSession
    func register(email: String, password: String) async throws -> AuthSession
    func signOut() async throws
}
