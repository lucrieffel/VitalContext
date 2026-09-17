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

    let usingStubBackend: Bool
    let configurationMessage: String?

    private let authService: AuthService

    init(service: AuthService, configurationMessage: String?) {
        self.authService = service
        self.usingStubBackend = service.isStub
        self.configurationMessage = configurationMessage
    }

    func bootstrap() async {
        if let existing = await authService.currentSession() {
            session = existing
            UserData.shared.appState = .authorized
        } else {
            UserData.shared.appState = .unauthorized
        }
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
    }

    private func perform(_ action: @escaping () async throws -> AuthSession) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let session = try await action()
            self.session = session
            UserData.shared.appState = .authorized
        } catch let error as AuthError {
            errorMessage = error.errorDescription
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
