// The experimental unit. One ablation arm is one LayerConfig, so an arm is a configuration
// rather than a code fork.
//
// The critical rule: when a switch is OFF, the fallback must reproduce the realistic naive
// failure, not an alternative correct path. An ablation that disables a component while
// preserving correct behavior measures nothing.
//
// A switched-off component is also SILENT. The pack never says which section is missing:
// announcing it tells the model what was removed, so the arm measures the announcement
// instead of the missing evidence.

import Foundation
import HealthDataKit

/// What kind of question the pack answers. Sets the token ceiling.
public enum PackIntent: String, Codable, Sendable, CaseIterable {
    case measurement        // a value, comparison, trend, distribution or streak
    case dataQuality        // which source wrote this, how complete is it
    case relationship       // one metric grouped by another
    case clarify
    case refuse

    /// Per-intent ceilings from the contract's routing rules. Every arm gets the same budget
    /// for the same question, so the budget can never explain a difference between arms.
    public var tokenBudget: Int {
        switch self {
        case .measurement, .dataQuality: return 300
        case .relationship: return 350
        case .clarify: return 120
        case .refuse: return 80
        }
    }

    /// The intent a plan implies, for callers that only have an operation.
    public static func forOperation(_ operation: PlanOperation) -> PackIntent {
        // A grouped answer carries three group lines with their edges and counts, a difference
        // and a pattern sentence, so it needs more room than a single measurement. The wider
        // budget was defined with the intent and has been unreachable until now, because every
        // operation mapped to .measurement.
        operation == .stratifiedCompare ? .relationship : .measurement
    }
}

/// How the pack's facts are laid out for the model. The three carry identical facts.
public enum PackRendering: String, Codable, Sendable, CaseIterable {
    case prose
    case fields
    case json
}

public struct LayerConfig: Codable, Hashable, Sendable {
    public enum Representation: String, Codable, Sendable, CaseIterable {
        case daily      // A2 — daily rows only
        case semantic   // A3 — primary, comparison, stratification, coverage
        case full       // A4 — the whole pack
    }

    public var representation: Representation

    // Individual switches. These only ever SUBTRACT from what `representation` allows, so the
    // arms stay nested and an arm is describable by one row.
    public var includeBaselines: Bool
    public var includeProvenance: Bool
    public var includeCoverage: Bool
    public var includeComparison: Bool
    public var includeLimitations: Bool

    /// Off means: report the raw aggregate with no missing-data accounting, i.e. treat absent
    /// days as if the window were complete. That is the naive failure.
    public var coverageGating: Bool

    /// The degraded arm: no comparison or baseline evidence, and a lower trend floor. Set
    /// together with a `trendFloorOverride`.
    public var degradedContext: Bool

    /// Sections switched off for a single-section ablation. Listed on the pack so analysis can
    /// group runs; never stated in the model-facing text.
    public var ablation: [SectionName]

    /// Lowers `Trend.minimumObservations` for the degraded arm.
    public var trendFloorOverride: Int?

    public var rendering: PackRendering
    public var intent: PackIntent
    public var referenceDate: Date

    /// The contract sets the ceiling from the intent; an explicit value overrides it only for
    /// experiments that vary the budget deliberately.
    public var tokenBudgetOverride: Int?
    public var tokenBudget: Int { tokenBudgetOverride ?? intent.tokenBudget }

    public init(
        representation: Representation = .full,
        includeBaselines: Bool = true,
        includeProvenance: Bool = true,
        includeCoverage: Bool = true,
        includeComparison: Bool = true,
        includeLimitations: Bool = true,
        coverageGating: Bool = true,
        degradedContext: Bool = false,
        ablation: [SectionName] = [],
        trendFloorOverride: Int? = nil,
        rendering: PackRendering = .prose,
        intent: PackIntent = .measurement,
        tokenBudgetOverride: Int? = nil,
        referenceDate: Date = Date()
    ) {
        self.representation = representation
        self.includeBaselines = includeBaselines
        self.includeProvenance = includeProvenance
        self.includeCoverage = includeCoverage
        self.includeComparison = includeComparison
        self.includeLimitations = includeLimitations
        self.coverageGating = coverageGating
        self.degradedContext = degradedContext
        self.ablation = ablation
        self.trendFloorOverride = trendFloorOverride
        self.rendering = rendering
        self.intent = intent
        self.tokenBudgetOverride = tokenBudgetOverride
        self.referenceDate = referenceDate
    }

    // MARK: - Section policy

    /// Sections an operation cannot answer without. They are never dropped for budget and
    /// never ablated — they are the answer itself.
    public static func required(for operation: PlanOperation) -> Set<SectionName> {
        switch operation {
        case .comparison: return [.primary, .comparison]
        // The groups ARE the answer, so the section carrying them is as required as the
        // headline. This is also why .stratification is absent from FactPackBuilder.dropOrder:
        // a required section is never dropped to fit the budget.
        case .stratifiedCompare: return [.primary, .stratification]
        case .value, .trend, .extremum, .series: return [.primary]
        }
    }

    /// Whether a section may appear, combining the representation floor, the switch, any
    /// ablation, and the operation's requirements.
    public func allows(_ section: SectionName, operation: PlanOperation = .value) -> Bool {
        // A required section always appears, whatever the arm says.
        if Self.required(for: operation).contains(section) { return true }
        if ablation.contains(section) { return false }

        switch section {
        case .primary:
            return true
        case .comparison:
            return representation != .daily && includeComparison && !degradedContext
        case .baseline:
            return representation == .full && includeBaselines && !degradedContext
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

    /// A stable identifier for this configuration, logged with every run.
    ///
    /// Deliberately NOT Swift's `hashValue`: that is seeded per process, so it differs between
    /// runs of the same binary and would make configurations unjoinable across a sweep. This is
    /// FNV-1a over canonical JSON, stable across processes, platforms and releases.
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

    /// The named arms from the research design.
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
        case "DEGRADED":
            // Removes the comparison evidence and loosens trend eligibility; the two effects
            // are deliberately not separable, which the contract states up front.
            return LayerConfig(
                representation: .full,
                degradedContext: true,
                trendFloorOverride: 4,
                referenceDate: referenceDate
            )
        default:
            return nil
        }
    }
}
