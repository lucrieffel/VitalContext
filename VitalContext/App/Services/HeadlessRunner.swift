// Headless run mode: iterate a set of benchmark questions across every context strategy
// with no UI interaction, logging a row for each. Benchmark content itself is owned by the
// evaluation teammate; this is only the mechanism. (brief section 7 / section 9)
#if canImport(HealthDataKit)
import Foundation
import HealthDataKit

@MainActor
struct HeadlessRunner {
    var questions: [String]
    var strategies: [ContextStrategyOption] = ContextStrategyOption.allCases

    struct Summary: Sendable {
        var logged = 0
        var failed = 0
    }

    func run() async -> Summary {
        var summary = Summary()
        let userID = AppEnvironment.shared.authViewModel.session?.userID ?? "unknown"
        let personID = UserData.shared.dataSource == .synthetic ? UserData.shared.personID : nil
        let datasetSource = UserData.shared.dataSource == .synthetic
            ? AppEnvironment.shared.makeDatasetSource(personID: UserData.shared.personID)
            : nil
        let referenceDate = await AppEnvironment.shared.resolveReferenceDate(
            dataSource: UserData.shared.dataSource,
            mode: UserData.shared.referenceDateMode,
            personID: UserData.shared.personID
        )

        for question in questions {
            for strategy in strategies {
                let runner = PipelineRunner(
                    dataSource: UserData.shared.dataSource,
                    contextStrategy: strategy,
                    condition: UserData.shared.condition,
                    normalization: UserData.shared.normalization,
                    shared: UserData.shared.shareWithTeam,
                    userID: userID,
                    sessionID: nil,
                    personID: personID,
                    datasetSource: datasetSource,
                    referenceDate: referenceDate
                )
                do {
                    let artifacts = try await runner.run(question: question)
                    await AppEnvironment.shared.experimentLogger.log(artifacts.record)
                    summary.logged += 1
                } catch {
                    await AppEnvironment.shared.experimentLogger.logFailure(question: question, error: error, personID: personID)
                    summary.failed += 1
                }
            }
        }
        return summary
    }
}
#endif
