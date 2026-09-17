import Foundation

// The on-device system model's context window. Each question is answered in a fresh session,
// so context-window usage is measured per turn, not cumulatively across a chat. (Foundation
// Models supports up to 4,096 tokens; documented as an estimate since the framework exposes
// no token count.)
enum ModelLimits {
    static let contextWindowTokens = 4_096
}
