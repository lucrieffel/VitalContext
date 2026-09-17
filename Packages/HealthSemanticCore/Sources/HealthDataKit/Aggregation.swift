import Foundation

public enum Aggregation: String, Codable, Sendable, Equatable {
    case mean
    case sum
    case min
    case max
    case latest
    case dailySeries
}

public enum BucketGranularity: String, Codable, Sendable, Equatable {
    case none
    case hourly
    case daily
    case weekly
}

public enum SourcePolicy: String, Codable, Sendable, Equatable {
    case allSources
    case preferWatch
    case ownAppOnly
}
