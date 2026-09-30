import Foundation
import Combine
#if canImport(HealthDataKit)
import HealthDataKit
import InferenceKit
#endif
#if canImport(Supabase)
import Supabase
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

    // One selectable dataset person for the Setup picker.
    struct DatasetPersonDisplay: Identifiable, Equatable {
        let id: String            // person_id, e.g. "VC-001"
        let label: String         // short pattern name, e.g. "Stable active routine"
        var pickerTitle: String { "\(id) — \(label)" }
    }

    @Published var healthAuthEntries: [MetricAuthDisplay] = []
    @Published var healthAuthError: String?
    @Published var modelAvailability = "Unknown"
    @Published var sessionActive = false
    @Published var sessionLabel = ""
    @Published var datasetPersons: [DatasetPersonDisplay] = []

    // Benchmark run state, surfaced in the Setup "Benchmark" section.
    @Published var benchmarkRunning = false
    @Published var benchmarkStatus: String?

    // Loaded from Supabase so the picker is dynamic; falls back to VC-001…VC-008 in the view if
    // this stays empty (offline or unconfigured). Fetched once.
    func loadDatasetPersons() async {
        #if canImport(Supabase)
        guard datasetPersons.isEmpty, let client = AppEnvironment.shared.datasetClient else { return }
        struct PersonRow: Decodable { let person_id: String; let label: String }
        do {
            let rows: [PersonRow] = try await client
                .from("dataset_person")
                .select("person_id,label")
                .order("person_id", ascending: true)
                .execute()
                .value
            datasetPersons = rows.map { DatasetPersonDisplay(id: $0.person_id, label: $0.label) }
        } catch {
            // Leave empty; the view supplies a static fallback list.
        }
        #endif
    }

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
        datasetPersons = []
        benchmarkRunning = false
        benchmarkStatus = nil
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

    // Runs the feasible synthetic benchmark subset against the Supabase dataset, across both the
    // raw (C0) and factPack (C4) arms. Scored later, off-device, by score_runs.py.
    func runSyntheticBenchmark() async {
        await runBenchmark(
            items: BenchmarkCatalog.syntheticInScope,
            dataSource: .synthetic,
            runTitle: "Benchmark v1.1 · synthetic · C0/C4")
    }

    // Runs a generic "me"-worded set against real HealthKit for systems/behavioral metrics only
    // (latency, tokens, coverage, abstain behavior). No ground truth, never scored for correctness.
    func runHealthKitBenchmark() async {
        await runBenchmark(
            items: BenchmarkCatalog.healthKitGeneric,
            dataSource: .healthKit,
            runTitle: "Benchmark v1.1 · HealthKit systems · C0/C4")
    }

    private func runBenchmark(items: [BenchmarkItem], dataSource: DataSourceOption, runTitle: String) async {
        guard !benchmarkRunning else { return }
        benchmarkRunning = true
        benchmarkStatus = "Running \(items.count) questions × 2 arms…"
        let summary = await HeadlessRunner(items: items, dataSource: dataSource, runTitle: runTitle).run()
        benchmarkRunning = false
        benchmarkStatus = "Done: \(summary.logged) logged, \(summary.failed) failed"
            + (summary.skipped > 0 ? ", \(summary.skipped) skipped" : "")
    }
    #endif
}
