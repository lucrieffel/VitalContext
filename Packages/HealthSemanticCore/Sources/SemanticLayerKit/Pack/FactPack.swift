// The model-facing payload, assembled from sections that each carry their own token cost.
//
// A FactPack is the same information as priced, individually removable sections, so the
// question "which components justify their token cost?" falls out of the structure.
//
// Each section carries three mirrors of its content:
//   content — rendered, model-facing, every number already formatted
//   values  — canonical-unit numbers, keyed `<metric_id>.<qualifier>`
//   dates   — every calendar date the content states, as YYYY-MM-DD
// Grounding compares numbers to numbers and dates to dates, and never parses prose.

import Foundation
import HealthDataKit

/// Closed set, in **render order**. The model sees sections in the order they are added, and
/// every arm must present them identically or the order becomes a hidden difference.
public enum SectionName: String, Codable, Sendable, CaseIterable {
    case primary
    case comparison
    case stratification
    case coverage
    case baseline
    case provenance
    case limitations
}

/// Why a section is or is not in the pack. `configOff` appears only for a deliberate ablation.
public enum SectionStatus: String, Codable, Sendable {
    case included
    case notApplicable   // the operation has no use for it
    case notTriggered    // applicable, but nothing to say
    case configOff       // switched off by an ablation
    case dropped         // cut to fit the budget
}

public struct FactSection: Codable, Sendable, Equatable {
    public let name: SectionName
    /// Rendered, model-facing. Numbers here are already formatted.
    public let content: String
    /// Canonical-unit mirror of every number stated in `content`, keyed `<metric_id>.<qualifier>`.
    ///
    /// A value is `nil` when the pack names the figure and deliberately WITHHOLDS it — a
    /// difference between two periods that are both below their coverage minimum, say. The
    /// contract requires that to be an explicit null rather than an absent key, because
    /// "we compared and will not state a difference" is not the same as "we never looked"
    /// (CTX-39; live in spec/examples/compare_cause_one_measurement.json as
    /// `"sleep_duration.delta": null`).
    ///
    /// Build a withheld entry with `updateValue(nil, forKey:)`. On a dictionary whose values
    /// are themselves optional, `values[key] = nil` REMOVES the key instead of storing a null,
    /// which is exactly the distinction this type exists to keep.
    public let values: [String: Double?]
    /// Every calendar date stated in `content`, as YYYY-MM-DD, so a date never reads as a number.
    public let dates: [String: String]
    public let tokenCount: Int
    /// `primary` is never ablatable; a section required by the operation is protected too.
    public let ablatable: Bool

    public init(
        name: SectionName,
        content: String,
        values: [String: Double?],
        dates: [String: String] = [:],
        tokenCount: Int,
        ablatable: Bool? = nil
    ) {
        self.name = name
        self.content = content
        self.values = values
        self.dates = dates
        self.tokenCount = tokenCount
        self.ablatable = ablatable ?? (name != .primary)
    }
}

public struct FactPack: Codable, Sendable, Equatable {
    public let runID: String
    public let configHash: String
    public let question: String
    public let representation: LayerConfig.Representation
    public let degradedContext: Bool
    /// Sections switched off for a single-section ablation. Never stated in the model-facing text.
    public let ablation: [SectionName]
    public let sections: [FactSection]
    public let sectionStatus: [String: SectionStatus]
    public let totalTokens: Int
    public let truncated: Bool
    /// Which counter produced every `tokenCount`. Counts from different tokenizers must never
    /// be mixed in one analysis, so the pack states its own provenance.
    public let tokenizer: String
    public let droppedSections: [SectionName]

    public init(
        runID: String,
        configHash: String,
        question: String,
        representation: LayerConfig.Representation,
        degradedContext: Bool,
        ablation: [SectionName],
        sections: [FactSection],
        sectionStatus: [String: SectionStatus],
        truncated: Bool,
        tokenizer: String,
        droppedSections: [SectionName]
    ) {
        self.runID = runID
        self.configHash = configHash
        self.question = question
        self.representation = representation
        self.degradedContext = degradedContext
        self.ablation = ablation
        self.sections = sections
        self.sectionStatus = sectionStatus
        self.totalTokens = sections.reduce(0) { $0 + $1.tokenCount }
        self.truncated = truncated
        self.tokenizer = tokenizer
        self.droppedSections = droppedSections
    }

    /// The text the model actually receives, in render order.
    public var rendered: String {
        sections.map(\.content).joined(separator: "\n")
    }

    /// Every value the pack carries, withheld ones included. Keys are the value names
    /// themselves — **no section prefix**: names are already unique across a pack, and a
    /// prefix breaks lookup by name.
    public var allValues: [String: Double?] {
        sections.reduce(into: [:]) { result, section in
            result.merge(section.values) { first, _ in first }
        }
    }

    /// The values the pack actually states a number for.
    ///
    /// This is what grounding and the template control read: a withheld figure is not a number
    /// the model may repeat, so it must not count as grounded, and it must not be rendered as
    /// though it were zero.
    public var statedValues: [String: Double] {
        allValues.compactMapValues { $0 }
    }

    /// Every date the pack stated, matched as dates rather than numbers.
    public var allDates: [String: String] {
        sections.reduce(into: [:]) { result, section in
            result.merge(section.dates) { first, _ in first }
        }
    }

    /// Whether this pack leaves the on-device model room to answer. A pack can be inside its
    /// configured budget and still not fit the real window, so both are reported.
    public var fitsOnDeviceWindow: Bool {
        OnDeviceModel.fits(totalTokens)
    }

    public func section(_ name: SectionName) -> FactSection? {
        sections.first { $0.name == name }
    }
}
