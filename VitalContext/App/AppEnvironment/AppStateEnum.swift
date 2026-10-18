import Foundation

enum AppStateEnum: String, Codable, Sendable {
    case loading
    case unauthorized
    // A persisted session exists but is gated behind a biometric unlock. (Face ID login)
    case locked
    case authorized
}
