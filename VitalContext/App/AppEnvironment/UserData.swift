import Foundation
import Combine

// Local run-configuration mirrors. Once HealthSemanticCore is linked into the app target
// (Phase 3), ContextStrategyOption bridges to ContextStrategy and NormalizationConfig
// bridges to NormalizationFlags. Kept app-local now so the shell builds with no package
// linkage.
enum DataSourceOption: String, CaseIterable, Codable, Sendable {
    case healthKit
    // The synthetic dataset served from Supabase, scoped to one selected person. (A
    // deterministic in-package generator is used only as an offline/test fallback.)
    case synthetic

    // Human-readable label for the Setup picker.
    var displayName: String {
        switch self {
        case .healthKit: return "HealthKit"
        case .synthetic: return "Synthetic (Supabase)"
        }
    }
}

enum RunCondition: String, CaseIterable, Codable, Sendable {
    case baseline
    case semantic
}

// Two arms only: raw (naive daily observations, the control) and factPack (the sectioned,
// ablatable semantic layer under evaluation). The aggregated and hand-written semantic
// builders were dropped as redundant middle rungs; the package still defines them, so rows
// logged under those strategies stay reproducible.
enum ContextStrategyOption: String, CaseIterable, Codable, Sendable {
    case raw
    case factPack
}

// The reference instant relative windows ("last 7 days") resolve against for the synthetic
// source. The dataset ends ~2026-09-20, so resolving against the wall clock pushes every window
// past the data. syntheticDatasetLatest anchors on the dataset's most recent local_date (the
// default, so the app stays functional); currentDate uses the wall clock. Ignored for HealthKit,
// which always uses the wall clock.
enum ReferenceDateMode: String, CaseIterable, Codable, Sendable {
    case syntheticDatasetLatest
    case currentDate

    // Human-readable label for the Setup picker.
    var displayName: String {
        switch self {
        case .syntheticDatasetLatest: return "Synthetic dataset latest"
        case .currentDate: return "Current date (default)"
        }
    }
}

// Only the two rules that change the computed number are experimental knobs. The five
// data-hygiene rules (unit canonicalization, source dedup, sleep interval merge, time-zone
// attribution, gap detection) are always on, not shown, and not logged — they are fixed
// plumbing, not variables.
struct NormalizationConfig: Codable, Sendable, Equatable {
    var outlierFlagging = false
    // On by default: "average daily X" is the mean of the daily values, not a sample-weighted
    // mean that lets fully-worn days outvote partly-worn ones. (matches NormalizationFlags)
    var dailyWeightedMean = true
}

// Persisted so a sweep survives a relaunch. (brief section 4)
@MainActor
final class UserData: ObservableObject {
    static let shared = UserData()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let appState = "appState"
        static let dataSource = "runConfig.dataSource"
        static let personID = "runConfig.personID"
        static let condition = "runConfig.condition"
        static let contextStrategy = "runConfig.contextStrategy"
        static let referenceDateMode = "runConfig.referenceDateMode"
        static let normalization = "runConfig.normalization"
        static let shareWithTeam = "runConfig.shareWithTeam"
        static let biometricEnabled = "auth.biometricEnabled"
    }

    @Published var appState: AppStateEnum {
        didSet { defaults.set(appState.rawValue, forKey: Keys.appState) }
    }

    @Published var dataSource: DataSourceOption {
        didSet { defaults.set(dataSource.rawValue, forKey: Keys.dataSource) }
    }

    // The dataset person whose data the synthetic (Supabase) source serves, e.g. "VC-001".
    // Only meaningful when dataSource == .synthetic. Persisted so a sweep survives a relaunch.
    @Published var personID: String {
        didSet { defaults.set(personID, forKey: Keys.personID) }
    }

    @Published var condition: RunCondition {
        didSet { defaults.set(condition.rawValue, forKey: Keys.condition) }
    }

    @Published var contextStrategy: ContextStrategyOption {
        didSet { defaults.set(contextStrategy.rawValue, forKey: Keys.contextStrategy) }
    }

    // Only meaningful when dataSource == .synthetic. Persisted so a sweep survives a relaunch.
    @Published var referenceDateMode: ReferenceDateMode {
        didSet { defaults.set(referenceDateMode.rawValue, forKey: Keys.referenceDateMode) }
    }

    @Published var normalization: NormalizationConfig {
        didSet {
            if let data = try? JSONEncoder().encode(normalization) {
                defaults.set(data, forKey: Keys.normalization)
            }
        }
    }

    @Published var shareWithTeam: Bool {
        didSet { defaults.set(shareWithTeam, forKey: Keys.shareWithTeam) }
    }

    // Whether the user opted into unlocking a persisted session with Face ID / Touch ID. Cleared
    // on explicit sign out so the next account starts fresh. (Face ID login)
    @Published var biometricEnabled: Bool {
        didSet { defaults.set(biometricEnabled, forKey: Keys.biometricEnabled) }
    }

    private init() {
        appState = AppStateEnum(rawValue: defaults.string(forKey: Keys.appState) ?? "") ?? .loading
        dataSource = DataSourceOption(rawValue: defaults.string(forKey: Keys.dataSource) ?? "") ?? .synthetic
        personID = defaults.string(forKey: Keys.personID) ?? "VC-001"
        condition = RunCondition(rawValue: defaults.string(forKey: Keys.condition) ?? "") ?? .baseline
        contextStrategy = ContextStrategyOption(rawValue: defaults.string(forKey: Keys.contextStrategy) ?? "") ?? .factPack
        referenceDateMode = ReferenceDateMode(rawValue: defaults.string(forKey: Keys.referenceDateMode) ?? "") ?? .syntheticDatasetLatest
        if let data = defaults.data(forKey: Keys.normalization),
           let decoded = try? JSONDecoder().decode(NormalizationConfig.self, from: data) {
            normalization = decoded
        } else {
            normalization = NormalizationConfig()
        }
        shareWithTeam = defaults.object(forKey: Keys.shareWithTeam) as? Bool ?? false
        biometricEnabled = defaults.object(forKey: Keys.biometricEnabled) as? Bool ?? false
    }
}
