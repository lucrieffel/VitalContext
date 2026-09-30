// Headless benchmark mode: iterate a set of benchmark questions across the two context arms
// under evaluation — raw (C0) and factPack (C4) — with no UI interaction, logging one query_runs
// row per (question × arm). All rows share one experiment_sessions row and each carries its
// benchmark_id, so an off-device evaluator can join to expected answers. The benchmark content
// itself is owned by the evaluator; this is only the mechanism. (brief section 7 / section 9)
#if canImport(HealthDataKit)
import Foundation
import HealthDataKit
import SemanticKit
#if canImport(UIKit)
import UIKit
#endif

@MainActor
struct HeadlessRunner {
    var items: [BenchmarkItem]
    var dataSource: DataSourceOption
    // The two arms that are the core thesis: naive raw daily context vs the full semantic fact
    // pack. Both run through the semantic pipeline; only the context builder differs.
    var strategies: [ContextStrategyOption] = [.raw, .factPack]
    var runTitle: String

    struct Summary: Sendable {
        var logged = 0
        var failed = 0
        var skipped = 0
        var sessionID: UUID?
    }

    func run() async -> Summary {
        var summary = Summary()
        let userID = AppEnvironment.shared.authViewModel.session?.userID ?? "unknown"
        let normalization = UserData.shared.normalization
        let shared = UserData.shared.shareWithTeam

        // One experiment_sessions row groups the whole benchmark run.
        let sessionID = UUID()
        summary.sessionID = sessionID
        let startedAt = Date()
        await upsertRunSession(id: sessionID, userID: userID, startedAt: startedAt,
                               normalization: normalization, shared: shared, runCount: 0, ended: false)

        var turnIndex = 0
        for item in items {
            guard item.inScope else { summary.skipped += 1; continue }

            // The synthetic (Supabase) source is per-person and needs the authenticated client;
            // HealthKit is built by the provider inside the runner (no person).
            let datasetSource: (any HealthDataSource)? = {
                guard dataSource == .synthetic, let personID = item.personID else { return nil }
                return AppEnvironment.shared.makeDatasetSource(personID: personID)
            }()

            for strategy in strategies {
                let runner = PipelineRunner(
                    dataSource: dataSource,
                    contextStrategy: strategy,
                    condition: .semantic,
                    normalization: normalization,
                    shared: shared,
                    userID: userID,
                    sessionID: sessionID,
                    turnIndex: turnIndex,
                    benchmarkID: item.id,
                    datasetSource: datasetSource
                )

                let record: QueryRunRecord
                do {
                    record = try await runner.run(question: item.questionText).record
                    summary.logged += 1
                } catch let resolverError as SemanticResolverError {
                    // The resolver couldn't identify a metric: a legitimate abstain outcome, logged
                    // as an abstain row (not a technical failure) so the evaluator can score it.
                    var abstain = QueryRunRecord.abstain(
                        question: item.questionText, userID: userID, sessionID: sessionID,
                        turnIndex: turnIndex, normalization: normalization,
                        dataSource: dataSource.rawValue, condition: RunCondition.semantic.rawValue,
                        contextStrategy: strategy.toContextStrategy().rawValue, shared: shared,
                        message: resolverError.errorDescription ?? "No health metric identified.")
                    abstain.benchmarkId = item.id
                    record = abstain
                    summary.logged += 1
                } catch {
                    var failure = QueryRunRecord.failure(
                        question: item.questionText, userID: userID, sessionID: sessionID,
                        turnIndex: turnIndex, normalization: normalization,
                        dataSource: dataSource.rawValue, condition: RunCondition.semantic.rawValue,
                        contextStrategy: strategy.toContextStrategy().rawValue, shared: shared,
                        error: error)
                    failure.benchmarkId = item.id
                    record = failure
                    summary.failed += 1
                }
                await AppEnvironment.shared.experimentLogger.log(record)
                turnIndex += 1
            }
        }

        await upsertRunSession(id: sessionID, userID: userID, startedAt: startedAt,
                               normalization: normalization, shared: shared, runCount: turnIndex, ended: true)
        return summary
    }

    // Fire-and-forget session row so the run is grouped in History and the scorer can filter by it.
    private func upsertRunSession(id: UUID, userID: String, startedAt: Date,
                                  normalization: NormalizationConfig, shared: Bool,
                                  runCount: Int, ended: Bool) async {
        guard let store = AppEnvironment.shared.experimentStore else { return }
        let record = ExperimentSessionRecord(
            id: id,
            userId: userID,
            title: runTitle,
            dataSource: dataSource.rawValue,
            condition: RunCondition.semantic.rawValue,
            semanticLayerVersion: nil,
            querySchemaVersion: QuerySchema.version,
            normalizationFlags: normalization,
            modelAvailability: nil,
            appBuild: Self.appBuild,
            osVersion: Self.osVersion,
            deviceModel: Self.deviceModel,
            notes: "benchmark run (arms: raw C0, factPack C4)",
            runCount: runCount,
            shared: shared,
            startedAt: startedAt,
            endedAt: ended ? Date() : nil,
            updatedAt: Date()
        )
        try? await store.upsertSession(record)
    }

    private static var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }
    private static var osVersion: String {
        #if canImport(UIKit)
        return UIDevice.current.systemVersion
        #else
        return ProcessInfo.processInfo.operatingSystemVersionString
        #endif
    }
    private static var deviceModel: String {
        #if canImport(UIKit)
        return UIDevice.current.model
        #else
        return "unknown"
        #endif
    }
}
#endif
