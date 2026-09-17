import Foundation

enum AppStateEnum: String, Codable, Sendable {
    case loading
    case unauthorized
    case authorized
}
