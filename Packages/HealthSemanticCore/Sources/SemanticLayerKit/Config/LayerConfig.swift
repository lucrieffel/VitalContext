// The experimental unit. One ablation arm is one LayerConfig, so an arm is a configuration
// rather than a code fork.
//
// The critical rule (brief IV.3): when a switch is OFF, the fallback must reproduce the
// realistic naive failure, not an alternative correct path. An ablation that disables a
// component while preserving correct behavior measures nothing.

import Foundation
import HealthDataKit

public struct LayerConfig: Codable, Hashable, Sendable {
    /// How much of the layer's work reaches the model. Nested: daily ⊂ semantic ⊂ full.
    public enum Representation: String, Codable, Sendable, CaseIterable {
        case daily      // A2 — daily values, no derived statistics
        case semantic   // A3 — resolved facts, no provenance or baselines
        case full       // A4 — the whole pack
    }

    public var representation: Representation

    // Individual switches. These can only ever SUBTRACT from what `representation` allows,
    // so the arms stay nested and an arm is describable by one row.
    public var includeBaselines: Bool
    public var includeProvenance: Bool
    public var includeCoverage: Bool
    public var includeComparison: Bool
    public var includeLimitations: Bool

    /// Off means: report the raw aggregate with no missing-data accounting, i.e. treat absent
    /// days as if the window were complete. That is the naive failure I2 exists to prevent.
    public var coverageGating: Bool

    public var tokenBudget: Int
    public var referenceDate: Date

    public init(
        representation: Representation = .full,
        includeBaselines: Bool = true,
        includeProvenance: Bool = true,
        includeCoverage: Bool = true,
        includeComparison: Bool = true,
        includeLimitations: Bool = true,
        coverageGating: Bool = true,
        // Not the brief's 3000: that was written without the 4,096-token on-device window in
        // view, and would spend 73% of it before the question was added. See OnDeviceModel.
        tokenBudget: Int = OnDeviceModel.defaultContextBudget,
        referenceDate: Date = Date()
    ) {
        self.representation = representation
        self.includeBaselines = includeBaselines
        self.includeProvenance = includeProvenance
        self.includeCoverage = includeCoverage
        self.includeComparison = includeComparison
        self.includeLimitations = includeLimitations
        self.coverageGating = coverageGating
        self.tokenBudget = tokenBudget
        self.referenceDate = referenceDate
    }

    /// Whether a section may appear at all, combining the representation floor with the switch.
    public func allows(_ section: SectionName) -> Bool {
        switch section {
        case .primary:
            return true
        case .comparison:
            return representation != .daily && includeComparison
        case .baseline:
            return representation == .full && includeBaselines
        case .coverage:
            return representation != .daily && includeCoverage
        case .provenance:
            return representation == .full && includeProvenance
        case .limitations:
            return representation == .full && includeLimitations
        case .stratification:
            return representation != .daily
        }
    }

    // MARK: - Hash

    /// A stable identifier for this configuration, logged with every run (brief I6).
    ///
    /// Deliberately NOT Swift's `hashValue`: that is seeded per process, so it differs between
    /// runs of the same binary and would make configurations unjoinable across a sweep. This is
    /// FNV-1a over canonical JSON, which is stable across processes, platforms, and releases.
    public var hash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(self) else { return "unhashable" }

        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            value ^= UInt64(byte)
            value = value &* 0x0000_0100_0000_01B3
        }
        return String(format: "%016llx", value)
    }

    /// The named arms from the research design, for convenience in sweeps and the console.
    public static func arm(_ name: String, referenceDate: Date = Date()) -> LayerConfig? {
        switch name.uppercased() {
        case "A2":
            return LayerConfig(representation: .daily, referenceDate: referenceDate)
        case "A3":
            return LayerConfig(
                representation: .semantic,
                includeBaselines: false,
                includeProvenance: false,
                referenceDate: referenceDate
            )
        case "A4":
            return LayerConfig(representation: .full, referenceDate: referenceDate)
        default:
            return nil
        }
    }
}
