import Foundation

// The model's instructions, and which text produced a given run.
//
// These used to be two short strings written here — about 124 and 292 tokens — while the
// contract defines three documents of roughly 2,600 each in `spec/instructions/`, and NOTHING
// in the repo read them. So no configuration was running on the instructions the contract
// specifies, which is three scorecard rows (47, 50, 51 for the tool arm; 48 and 50 for the
// narrator) and an evaluation-validity problem rather than only a missed fix.
//
// The texts now come from `SpecInstructions`, generated from those files by
// `tools/generate-instructions.py`. See that script for why generated code rather than a
// bundled resource, and for why line endings matter.
//
// THE SIZE CHANGE IS NOT INCIDENTAL. The real instructions are roughly twenty times the
// strings they replace, so the on-device window left for a fact pack falls from about 3,646
// tokens to about 1,113. The contract's own largest pack ceiling is 650, so nothing overflows
// — but that figure is reported by the study, and `OnDeviceModel.reservedForInstructions`
// changed with it.
public enum InferenceInstructions {

    /// The semantic arms' instructions: A3, A4 in every rendering, the degraded arm and the
    /// ablations. (contract FP-08, `semantic` / `semantic_fields` / `semantic_json` — one file
    /// for all three, because the text holds no worked examples and only the context's format
    /// differs between them)
    public static let text = SpecInstructions.narratorFactPack

    /// A2's instructions, which are the only ones that let the model do arithmetic: it is
    /// given daily rows and has to count and average them itself. (contract FP-08, `daily`)
    ///
    /// Never reached before this: the repo had no daily instruction text at all, so A2 ran on
    /// the fact-pack instructions, which forbid the arithmetic A2 exists to require.
    public static let dailyText = SpecInstructions.narratorDaily

    /// The no-semantic-layer arms: the model drives `queryHealthData` itself, choosing the
    /// metric, window and aggregation, and reasons over the raw values. (C1 and C2)
    public static let baselineText = SpecInstructions.baselineTool

    /// The version recorded against a run, so a result can be traced to the text that produced
    /// it. The contract versions each arm separately, which is why there is no single one.
    public static let version = SpecInstructions.narratorFactPackVersion
    public static let dailyVersion = SpecInstructions.narratorDailyVersion
    public static let baselineVersion = SpecInstructions.baselineToolVersion

    public static let sha256 = SpecInstructions.narratorFactPackSHA256
    public static let dailySHA256 = SpecInstructions.narratorDailySHA256
    public static let baselineSHA256 = SpecInstructions.baselineToolSHA256

    /// Which arm an instruction text belongs to.
    public enum Arm: String, Sendable, CaseIterable {
        /// A3 and A4, every rendering.
        case semantic
        /// A2, the daily rows.
        case daily
        /// C1 and C2, the model driving the tool.
        case baselineTool
    }

    public static func text(for arm: Arm) -> String {
        switch arm {
        case .semantic: return text
        case .daily: return dailyText
        case .baselineTool: return baselineText
        }
    }

    public static func version(for arm: Arm) -> String {
        switch arm {
        case .semantic: return version
        case .daily: return dailyVersion
        case .baselineTool: return baselineVersion
        }
    }

    public static func sha256(for arm: Arm) -> String {
        switch arm {
        case .semantic: return sha256
        case .daily: return dailySHA256
        case .baselineTool: return baselineSHA256
        }
    }
}
