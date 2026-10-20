import Foundation
import Combine

// Owns every appStateEnum transition and, on sign out, calls reset() on every other
// ViewModel. Health data and experiment rows leaking across accounts is worse here than in
// a normal app. (brief section 3, rule 7)
@MainActor
final class AuthViewModel: ObservableObject {
    @Published var email = ""
    @Published var password = ""
    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published private(set) var session: AuthSession?
    // Set true after a first successful manual sign-in when biometrics are available but not yet
    // enabled, so RootView can offer one-time enrollment. (Face ID login)
    @Published var biometricEnrollmentOffer = false

    let usingStubBackend: Bool
    let configurationMessage: String?

    private let authService: AuthService
    private let biometricService: BiometricService

    init(service: AuthService, configurationMessage: String?, biometric: BiometricService = SystemBiometricService()) {
        self.authService = service
        self.usingStubBackend = service.isStub
        self.configurationMessage = configurationMessage
        self.biometricService = biometric
    }

    // Label for the available biometry ("Face ID" / "Touch ID"), used in unlock UI.
    var biometryLabel: String { biometricService.biometryType.label }
    // Whether biometric enrollment can be offered on this device.
    var biometricAvailable: Bool { biometricService.isAvailable }

    func bootstrap() async {
        if let existing = await authService.currentSession() {
            session = existing
            if UserData.shared.biometricEnabled && biometricService.isAvailable {
                // A session persists but is locked until the user passes Face ID. Attempt it right away.
                UserData.shared.appState = .locked
                await unlock()
            } else {
                UserData.shared.appState = .authorized
            }
        } else {
            UserData.shared.appState = .unauthorized
        }
    }

    // Prompts for Face ID to unlock the persisted session. Called on launch and from the lock
    // screen's retry button. Leaves the app locked on failure so nothing is revealed.
    func unlock() async {
        guard session != nil else {
            UserData.shared.appState = .unauthorized
            return
        }
        let unlocked = await biometricService.authenticate(reason: "Unlock VitalContext")
        UserData.shared.appState = unlocked ? .authorized : .locked
    }

    // Enrollment offer responses from the RootView alert. (Face ID login)
    func enableBiometrics() {
        UserData.shared.biometricEnabled = true
        biometricEnrollmentOffer = false
    }

    func declineBiometrics() {
        biometricEnrollmentOffer = false
    }

    func signIn() async {
        await perform { try await self.authService.signIn(email: self.email, password: self.password) }
    }

    func register() async {
        await perform { try await self.authService.register(email: self.email, password: self.password) }
    }

    func signOut() async {
        do {
            try await authService.signOut()
        } catch {
            // Sign out must always land the user on Login, even if the network call fails.
        }
        // Explicit sign out clears the session, so a biometric lock over it no longer applies.
        UserData.shared.biometricEnabled = false
        AppEnvironment.shared.resetAllViewModels()
        reset()
        UserData.shared.appState = .unauthorized
    }

    func reset() {
        email = ""
        password = ""
        isBusy = false
        errorMessage = nil
        session = nil
        biometricEnrollmentOffer = false
    }

    private func perform(_ action: @escaping () async throws -> AuthSession) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let session = try await action()
            self.session = session
            // After a first successful manual login, offer to remember this with Face ID so the
            // user does not have to sign in again next launch. (Face ID login)
            if biometricService.isAvailable && !UserData.shared.biometricEnabled {
                biometricEnrollmentOffer = true
            }
            UserData.shared.appState = .authorized
        } catch let error as AuthError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
