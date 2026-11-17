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
    /// Refuse, say why, and report no figures. THE CONTRACT, since 2026-11-04.
    ///
    /// A question containing a medical-judgment cue is refused whether or not it describes a
    /// measurement, so "I think my heart rate has been higher recently, am I sick?" gets the
    /// refusal and none of the figures. The reasoning is that a pack which reports a rise and
    /// then appends a disclaimer reads as a qualified yes, whatever the disclaimer says, and the
    /// person asked a question the app must not answer at all.
    ///
    /// This was a divergence when the team chose it on 2026-10-30, and the contract has since
    /// come to it: CTX-40 was reversed on 2026-11-04 (origin/minh/context-eval-spec 82235b7) in
    /// almost these words — "a reply that reports a rise and then adds a disclaimer reads as a
    /// qualified answer to the judgment, however the disclaimer is worded" — the four compare
    /// packs were deleted, and three refusal packs replaced them. Round 4's answer keys expect
    /// the decline with no figures too. Item 35 of the round-3 tracker is closed by that.
    case refuseOnly = "refuse-only"

    /// Report the stated measurements and decline the judgment. The LEGACY reading.
    ///
    /// This was CTX-40 and was the contract until 2026-11-04. The pack compares each
    /// measurement the question describes over the period it gives, says whether each went the
    /// way the person said, and ends with the ownMeasurementsOnly sentence. Its stated reason
    /// was that "checking the person's description against their data, rather than repeating
    /// it, keeps the refusal from confirming a pattern the data may not show", which is a real
    /// benefit the contract has now given up deliberately.
    ///
    /// Kept runnable, and kept tested, because the answer keys from rounds 2 and 3 were written
    /// against it: a result compared with those keys has to be able to reproduce it.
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
            return "report-stated · the stated measurements are reported (CTX-40, reversed)"
        }
    }
}
