// One reference counter for every count in a pack, named in the pack itself.
//
// The repo's TokenEstimator (chars ÷ 4) is reused verbatim rather than replaced, so v2 token
// numbers stay directly comparable with the v1 numbers already recorded in query_runs. The
// repo's design doc DECISION 4 wants a measured tokenCount(for:) against the on-device model
// instead — that is a device-only API, so it belongs behind this protocol, not in place of it.

import Foundation
import HealthDataKit

public protocol TokenCounting: Sendable {
    /// Recorded in FactPack.tokenizer. Analyses must not mix counts from different names.
    var name: String { get }
    func count(_ text: String) -> Int
}

/// The device-less default: characters over four, identical to HealthDataKit.TokenEstimator.
public struct HeuristicTokenCounter: TokenCounting {
    public let name = "chars-over-4-v1"

    public init() {}

    public func count(_ text: String) -> Int {
        TokenEstimator.estimate(text)
    }
}
