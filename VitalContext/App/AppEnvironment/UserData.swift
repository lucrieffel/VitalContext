import Foundation
import Combine

// Local run-configuration mirrors. Once HealthSemanticCore is linked into the app target
// (Phase 3), ContextStrategyOption bridges to ContextStrategy and NormalizationConfig
// bridges to NormalizationFlags. Kept app-local now so the shell builds with no package
// linkage.
enum DataSourceOption: String, CaseIterable, Codable, Sendable {
    case healthKit
    case synthetic
}

enum RunCondition: String, CaseIterable, Codable, Sendable {
    case baseline
    case semantic
}

enum ContextStrategyOption: String, CaseIterable, Codable, Sendable {
    case raw
    case aggregated
    case semantic
}

// Only the two rules that change the computed number are experimental knobs. The five
// data-hygiene rules (unit canonicalization, source dedup, sleep interval merge, time-zone
// attribution, gap detection) are always on, not shown, and not logged — they are fixed
// plumbing, not variables.
struct NormalizationConfig: Codable, Sendable, Equatable {
    var outlierFlagging = false
    var dailyWeightedMean = false
}

// Persisted so a sweep survives a relaunch. (brief section 4)
@MainActor
final class UserData: ObservableObject {
    static let shared = UserData()

    // Short-term App Review override: pin the data source to synthetic so reviewers always get
    // populated results, even on a device with no HealthKit history or Apple Intelligence.
    // Flip back to false once the app is approved. (Guideline 2.1(a) demonstration mode)
    static let forceSyntheticDataSource = true

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let appState = "appState"
        static let dataSource = "runConfig.dataSource"
        static let condition = "runConfig.condition"
        static let contextStrategy = "runConfig.contextStrategy"
        static let normalization = "runConfig.normalization"
        static let shareWithTeam = "runConfig.shareWithTeam"
        static let didRequestHealthAuth = "health.didRequestAuthorization"
    }

    @Published var appState: AppStateEnum {
        didSet { defaults.set(appState.rawValue, forKey: Keys.appState) }
    }

    @Published var dataSource: DataSourceOption {
        didSet { defaults.set(dataSource.rawValue, forKey: Keys.dataSource) }
    }

    @Published var condition: RunCondition {
        didSet { defaults.set(condition.rawValue, forKey: Keys.condition) }
    }

    @Published var contextStrategy: ContextStrategyOption {
        didSet { defaults.set(contextStrategy.rawValue, forKey: Keys.contextStrategy) }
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

    // Whether the app has already presented the HealthKit permission sheet once, so the initial
    // request fires a single time per install rather than on every launch.
    @Published var didRequestHealthAuthorization: Bool {
        didSet { defaults.set(didRequestHealthAuthorization, forKey: Keys.didRequestHealthAuth) }
    }

    private init() {
        appState = AppStateEnum(rawValue: defaults.string(forKey: Keys.appState) ?? "") ?? .loading
        // Ignore any persisted value while the override is on, so a prior .healthKit selection
        // can't leave a review device with empty results.
        dataSource = Self.forceSyntheticDataSource
            ? .synthetic
            : (DataSourceOption(rawValue: defaults.string(forKey: Keys.dataSource) ?? "") ?? .synthetic)
        condition = RunCondition(rawValue: defaults.string(forKey: Keys.condition) ?? "") ?? .baseline
        contextStrategy = ContextStrategyOption(rawValue: defaults.string(forKey: Keys.contextStrategy) ?? "") ?? .aggregated
        if let data = defaults.data(forKey: Keys.normalization),
           let decoded = try? JSONDecoder().decode(NormalizationConfig.self, from: data) {
            normalization = decoded
        } else {
            normalization = NormalizationConfig()
        }
        shareWithTeam = defaults.object(forKey: Keys.shareWithTeam) as? Bool ?? false
        didRequestHealthAuthorization = defaults.bool(forKey: Keys.didRequestHealthAuth)
    }
}
