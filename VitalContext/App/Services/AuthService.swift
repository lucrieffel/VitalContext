import Foundation

struct AuthSession: Sendable, Equatable {
    let userID: String
    let email: String
}

enum AuthError: LocalizedError, Equatable {
    case notConfigured(String)
    case invalidCredentials
    case emailConfirmationRequired
    case network
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured(let message):
            return message
        case .invalidCredentials:
            return "Incorrect email or password."
        case .emailConfirmationRequired:
            // signUp with email confirmation on returns a user but no session
            return "Account created. Confirm your email, then sign in."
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
