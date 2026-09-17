// One protocol, two sources, chosen at runtime from the persisted run configuration. The
// rest of the app depends only on HealthDataSource, never on which concrete source is live.
#if canImport(HealthDataKit)
import Foundation
import HealthDataKit
import SyntheticSource

enum HealthDataSourceProvider {
    static func make(for option: DataSourceOption) -> any HealthDataSource {
        switch option {
        case .healthKit:
            return HealthKitService()
        case .synthetic:
            return makeSyntheticSource()
        }
    }
}
#endif
