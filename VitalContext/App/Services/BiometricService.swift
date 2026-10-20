import Foundation
import LocalAuthentication

// The kind of biometry the device offers, used only to label buttons and prompts.
enum BiometryKind: Sendable {
    case faceID
    case touchID
    case none

    var label: String {
        switch self {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .none: return "Biometrics"
        }
    }
}

// Thin wrapper over LocalAuthentication so AuthViewModel stays testable. A fresh LAContext is
// created per call because a context caches its evaluation and should not be reused across
// separate authentications.
protocol BiometricService: Sendable {
    // Biometrics are enrolled and usable on this device (Face ID / Touch ID set up).
    var isAvailable: Bool { get }
    // The enrolled biometry kind, or .none when unavailable.
    var biometryType: BiometryKind { get }
    // Prompts the user; returns true only on a successful match. Passcode fallback is allowed so a
    // failed scan cannot permanently lock the user out of their persisted session.
    func authenticate(reason: String) async -> Bool
}

struct SystemBiometricService: BiometricService {
    var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    var biometryType: BiometryKind {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return .none
        }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        default: return .none
        }
    }

    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        do {
            // .deviceOwnerAuthentication allows the device passcode as a fallback if biometrics fail.
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
