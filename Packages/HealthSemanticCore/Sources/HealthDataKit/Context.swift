import Foundation

public enum ContextStrategy: String, Codable, Sendable, CaseIterable, Equatable {
    case raw
    case aggregated
    case semantic
    // Appended, and the three above are unchanged, so every run already logged under them
    // stays reproducible and directly comparable. Rows from this arm log
    // context_strategy = "factPack" and are cleanly separable in the results.
    // Built by SemanticLayerKit's FactPackBuilder: sectioned, individually priced, ablatable.
    case factPack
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
