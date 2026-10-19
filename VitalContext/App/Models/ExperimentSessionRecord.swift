// A chat session is an experiment_sessions row that groups query_runs by session_id. This
// Codable mirror is what the app upserts and fetches for chat history. Snake_case keys match
// PostgREST. (brief section 10)
#if canImport(HealthDataKit)
import Foundation

struct ExperimentSessionRecord: Codable, Sendable, Identifiable {
    let id: UUID
    var userId: String
    var title: String?
    var dataSource: String?
    // The dataset person this session's runs served, e.g. "VC-001". Mirrors data_source/condition
    // living on both the session and its runs. Nil for HealthKit sessions. (inspector vars)
    var personID: String?
    var condition: String?
    var semanticLayerVersion: String?
    var querySchemaVersion: String?
    var normalizationFlags: NormalizationConfig?
    var modelAvailability: String?
    var appBuild: String?
    var osVersion: String?
    var deviceModel: String?
    var notes: String?
    var runCount: Int
    var shared: Bool
    var startedAt: Date?
    var endedAt: Date?
    var updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case title
        case dataSource = "data_source"
        case personID = "person_id"
        case condition
        case semanticLayerVersion = "semantic_layer_version"
        case querySchemaVersion = "query_schema_version"
        case normalizationFlags = "normalization_flags"
        case modelAvailability = "model_availability"
        case appBuild = "app_build"
        case osVersion = "os_version"
        case deviceModel = "device_model"
        case notes
        case runCount = "run_count"
        case shared
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case updatedAt = "updated_at"
    }
}
#endif
