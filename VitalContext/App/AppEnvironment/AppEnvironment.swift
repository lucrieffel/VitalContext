import Foundation
import Combine
#if canImport(HealthDataKit)
import HealthDataKit
#endif
#if canImport(Supabase)
import Supabase
#endif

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
    #if canImport(Supabase)
    // The authenticated Supabase client, reused for dataset reads. nil when unconfigured.
    let datasetClient: SupabaseClient?
    #endif

    private init() {
        let selection = AuthServiceFactory.make()
        authViewModel = AuthViewModel(service: selection.service, configurationMessage: selection.configurationMessage)
        #if canImport(HealthDataKit)
        experimentLogger = ExperimentLogger(outbox: outbox, upserter: selection.rowUpserter)
        experimentStore = selection.experimentStore
        #endif
        #if canImport(Supabase)
        datasetClient = selection.datasetClient
        #endif
    }

    #if canImport(HealthDataKit)
    // Builds the dataset-backed source for the given person, or nil if Supabase is unconfigured
    // (the caller then falls back to the placeholder synthetic source).
    func makeDatasetSource(personID: String) -> (any HealthDataSource)? {
        #if canImport(Supabase)
        guard let datasetClient else { return nil }
        return SupabaseDatasetSource(client: datasetClient, personID: personID)
        #else
        return nil
        #endif
    }

    // The reference instant a run's relative windows resolve against. HealthKit always uses the
    // wall clock (returns nil, so the runner falls back to Date()); the synthetic source either
    // uses the wall clock or anchors on the dataset's most recent local_date per the Setup mode.
    func resolveReferenceDate(dataSource: DataSourceOption, mode: ReferenceDateMode, personID: String) async -> Date? {
        guard dataSource == .synthetic else { return nil }
        switch mode {
        case .currentDate:
            return Date()
        case .syntheticDatasetLatest:
            #if canImport(Supabase)
            return await datasetLatestDate(personID: personID) ?? DatasetReference.today
            #else
            return Date()
            #endif
        }
    }

    #if canImport(Supabase)
    // The most recent local_date in the dataset for this person, as a noon-LA instant. nil if the
    // client is unconfigured or the query fails, so the caller falls back to DatasetReference.today.
    private func datasetLatestDate(personID: String) async -> Date? {
        guard let datasetClient else { return nil }
        struct LatestDateRow: Decodable {
            let localDate: String
            enum CodingKeys: String, CodingKey { case localDate = "local_date" }
        }
        do {
            let rows: [LatestDateRow] = try await datasetClient
                .from("dataset_metric_day")
                .select("local_date")
                .eq("person_id", value: personID)
                .order("local_date", ascending: false)
                .limit(1)
                .execute()
                .value
            guard let latest = rows.first?.localDate else { return nil }
            return DatasetReference.date(fromLocalDate: latest)
        } catch {
            return nil
        }
    }
    #endif
    #endif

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
