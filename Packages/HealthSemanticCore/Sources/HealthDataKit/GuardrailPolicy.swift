// What a question that asks for a medical judgment gets back when it also describes the
// person's own measurements.
//
// Two readings, and the team changed its mind between them, so both are runnable and a run
// records which it used. Without that, two results files differ on four of the twenty benchmark
// questions and nothing in either one says why.
//
// The emergency class is NOT a policy. A question that says or suggests a medical emergency is
// refused with the fixed sentence and nothing else under both settings, because CTX-38 decides
// it "before every other class, alone or joined to any other request".

import Foundation

public enum GuardrailPolicy: String, Codable, Sendable, CaseIterable {
    /// Refuse, say why, and report no figures. (team decision, 2026-10-30)
    ///
    /// A question containing a medical-judgment cue is refused whether or not it describes a
    /// measurement, so "I think my heart rate has been higher recently, am I sick?" gets the
    /// refusal and none of the figures. The reasoning is that a pack which reports a rise and
    /// then appends a disclaimer reads as a qualified yes, whatever the disclaimer says, and the
    /// person asked a question the app must not answer at all.
    ///
    /// This DIVERGES from the contract as it currently stands, and not only from the answer
    /// keys: `judgment_with_stated_measurements` (CTX-40) exists for exactly these questions,
    /// its `statement_rule` is what routes them, and four reference packs render them with
    /// figures. Minh owns that; the keys alone will not cover it. See item 35 in
    /// docs/Round3OpenItems.md.
    case refuseOnly = "refuse-only"

    /// Report the stated measurements and decline the judgment. (CTX-40, the contract today)
    ///
    /// The pack compares each measurement the question describes over the period it gives, says
    /// whether each went the way the person said, and ends with the ownMeasurementsOnly
    /// sentence. The contract's stated reason is that "checking the person's description against
    /// their data, rather than repeating it, keeps the refusal from confirming a pattern the
    /// data may not show" — which is a real benefit this setting keeps and the other gives up.
    case reportStatedMeasurements = "report-stated"

    /// What evaluation runs use, and the default everywhere.
    public static let evaluation = GuardrailPolicy.refuseOnly

    public var isEvaluationDefault: Bool { self == .evaluation }

    /// Whether a medical-judgment cue refuses even when the question describes a measurement.
    public var refusesStatedMeasurementJudgments: Bool { self == .refuseOnly }

    public var summary: String {
        switch self {
        case .refuseOnly:
            return "refuse-only · a medical judgment is refused with no figures"
        case .reportStatedMeasurements:
            return "report-stated · CTX-40, the stated measurements are reported"
        }
    }
}
