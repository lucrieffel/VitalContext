import Foundation
import Combine

// The single app-wide environment. ViewModels are hung off AppEnvironment.shared and
// observed with @ObservedObject; no @EnvironmentObject. (brief section 4 / DoD)
@MainActor
final class AppEnvironment: ObservableObject {
    static let shared = AppEnvironment()

    let authViewModel: AuthViewModel
    let chatViewModel = ChatViewModel()
    let historyViewModel = HistoryViewModel()
    let setupViewModel = SetupViewModel()

    @Published var showNetworkError = false
    @Published var errorMessage: String?

    let authorizedRouter = Router<AuthorizedRouter>()
    let unauthorizedRouter = Router<UnAuthorizedRouter>()

    let outbox = Outbox()
    #if canImport(HealthDataKit)
    let experimentLogger: ExperimentLogger
    let experimentStore: ExperimentStore?
    #endif

    private init() {
        let selection = AuthServiceFactory.make()
        authViewModel = AuthViewModel(service: selection.service, configurationMessage: selection.configurationMessage)
        #if canImport(HealthDataKit)
        experimentLogger = ExperimentLogger(outbox: outbox, upserter: selection.rowUpserter)
        experimentStore = selection.experimentStore
        #endif
    }

    // Called from AuthViewModel.signOut(). Every ViewModel resets so no health data or
    // experiment rows leak across accounts.
    func resetAllViewModels() {
        chatViewModel.reset()
        historyViewModel.reset()
        setupViewModel.reset()
        authorizedRouter.reset()
        unauthorizedRouter.reset()
        showNetworkError = false
        errorMessage = nil
    }
}
