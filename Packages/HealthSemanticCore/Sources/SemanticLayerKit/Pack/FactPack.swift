// The model-facing payload, assembled from sections that each carry their own token cost.
//
// This is the main upgrade over BuiltContext, which is one flat string with one token
// estimate. "Which components justify their token cost?" cannot be answered from a flat
// string; it falls straight out of a sectioned pack.

import Foundation
import HealthDataKit

/// Closed set. Adding a member is a scope change, not an implementation detail.
public enum SectionName: String, Codable, Sendable, CaseIterable {
    case primary
    case comparison
    case baseline
    case coverage
    case provenance
    case limitations
    case stratification
}

public struct FactSection: Codable, Sendable, Equatable {
    public let name: SectionName
    /// Rendered, model-facing. Numbers here are already formatted (I4).
    public let content: String
    /// Machine-readable mirror of every number stated in `content`, so grounding verification
    /// never parses prose. Both must be populated.
    public let values: [String: Double]
    public let tokenCount: Int
    /// `primary` is never ablatable; everything else is.
    public let ablatable: Bool

    public init(name: SectionName, content: String, values: [String: Double], tokenCount: Int) {
        self.name = name
        self.content = content
        self.values = values
        self.tokenCount = tokenCount
        self.ablatable = (name != .primary)
    }
}

public struct FactPack: Codable, Sendable, Equatable {
    public let runID: String
    public let configHash: String
    public let question: String
    public let sections: [FactSection]
    public let totalTokens: Int
    public let truncated: Bool
    /// Which counter produced every `tokenCount` here. Counts from different tokenizers must
    /// never be mixed in one analysis, so the pack states its own provenance.
    public let tokenizer: String
    /// Sections dropped to fit the budget, in the order they were dropped.
    public let droppedSections: [SectionName]

    public init(
        runID: String,
        configHash: String,
        question: String,
        sections: [FactSection],
        truncated: Bool,
        tokenizer: String,
        droppedSections: [SectionName]
    ) {
        self.runID = runID
        self.configHash = configHash
        self.question = question
        self.sections = sections
        self.totalTokens = sections.reduce(0) { $0 + $1.tokenCount }
        self.truncated = truncated
        self.tokenizer = tokenizer
        self.droppedSections = droppedSections
    }

    /// The text the model actually receives.
    public var rendered: String {
        sections.map(\.content).joined(separator: "\n")
    }

    /// Whether this pack leaves the on-device model room to answer. A pack can be inside its
    /// configured budget and still not fit the real window, so both are reported.
    public var fitsOnDeviceWindow: Bool {
        OnDeviceModel.fits(totalTokens)
    }

    /// Every number the pack stated, across all sections. The grounding verifier's universe.
    public var allValues: [String: Double] {
        sections.reduce(into: [:]) { result, section in
            for (key, value) in section.values {
                result["\(section.name.rawValue).\(key)"] = value
            }
        }
    }

    public func section(_ name: SectionName) -> FactSection? {
        sections.first { $0.name == name }
    }
}
