import Foundation

public enum ContextStrategy: String, Codable, Sendable, CaseIterable, Equatable {
    case raw
    case aggregated
    case semantic
}

public struct BuiltContext: Sendable, Equatable {
    public var text: String
    // Foundation Models exposes no token count, so this is characters over four and is
    // labeled an estimate everywhere it surfaces. (brief section 8)
    public var estimatedTokens: Int
    public var strategy: ContextStrategy

    public init(text: String, estimatedTokens: Int, strategy: ContextStrategy) {
        self.text = text
        self.estimatedTokens = estimatedTokens
        self.strategy = strategy
    }
}

public enum TokenEstimator {
    public static func estimate(_ text: String) -> Int {
        Int((Double(text.count) / 4.0).rounded(.up))
    }
}
