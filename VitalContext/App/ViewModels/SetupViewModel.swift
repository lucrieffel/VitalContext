import Foundation
import Combine
#if canImport(HealthDataKit)
import HealthDataKit
import InferenceKit
#endif

// Run configuration lives in UserData; this owns Health authorization, model availability,
// and the session lifecycle. (brief section 4)
@MainActor
final class SetupViewModel: ObservableObject {
    // One row per metric the app requests, with its per-metric authorization state.
    struct MetricAuthDisplay: Identifiable, Equatable {
        let id: String
        let name: String
        let status: String
    }

    @Published var healthAuthEntries: [MetricAuthDisplay] = []
    @Published var healthAuthError: String?
    @Published var modelAvailability = "Unknown"
    @Published var sessionActive = false
    @Published var sessionLabel = ""

    func startSession() {
        sessionActive = true
    }

    func endSession() {
        sessionActive = false
    }

    func reset() {
        healthAuthEntries = []
        healthAuthError = nil
        modelAvailability = "Unknown"
        sessionActive = false
        sessionLabel = ""
    }

    #if canImport(HealthDataKit)
    private let healthService = HealthKitService()

    // The in-scope benchmark metrics and their current authorization state. Read grants are
    // not disclosable, so this shows share permission where requested and read-only otherwise.
    func refreshHealthAuthorization() {
        healthAuthEntries = MetricRegistry.inScope.map { definition in
            MetricAuthDisplay(
                id: definition.id.rawValue,
                name: definition.displayName,
                status: healthService.authorizationState(for: definition.id).label
            )
        }
    }

    // Presents the HealthKit permission sheet once per install so the HealthKit data source is
    // usable for real users. No-op after the first request; the reviewer's synthetic source is
    // unaffected either way. Users can still re-request from Setup at any time.
    func requestHealthAuthorizationIfNeeded() async {
        guard !UserData.shared.didRequestHealthAuthorization else {
            refreshHealthAuthorization()
            return
        }
        UserData.shared.didRequestHealthAuthorization = true
        await requestHealthAuthorization()
    }

    func requestHealthAuthorization() async {
        do {
            try await healthService.requestAuthorization()
            healthAuthError = nil
        } catch {
            healthAuthError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        refreshHealthAuthorization()
    }

    func refreshModelAvailability() async {
        guard let engine = makeSystemInferenceEngine() else {
            modelAvailability = "Foundation Models unavailable on this OS (using echo fallback)"
            return
        }
        switch await engine.availability() {
        case .available:
            modelAvailability = "Available (\(engine.modelIdentifier))"
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                modelAvailability = "Unavailable: device not eligible for Apple Intelligence"
            case .appleIntelligenceOff:
                modelAvailability = "Unavailable: turn on Apple Intelligence in Settings"
            case .modelNotReady:
                modelAvailability = "Unavailable: model downloading or not ready"
            case .notImplemented:
                modelAvailability = "Unavailable"
            }
        }
    }
    #endif
}
