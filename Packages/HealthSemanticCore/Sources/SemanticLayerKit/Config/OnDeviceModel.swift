// The constraint the whole project exists to work within.
//
// Apple's on-device model has a 4,096-token window that must hold the instructions, the
// rendered context, the question, AND the generated answer. That is the binding constraint on
// every design decision in this layer, and it is why "just send more context" is not an
// available move.
//
// Mirrors ModelLimits.contextWindowTokens in the app target. Duplicated rather than imported
// because this package must not depend on the app.

import Foundation

public enum OnDeviceModel {
    /// Foundation Models' per-session window. The framework exposes no token count, so every
    /// number measured against this is an estimate and is labelled as one.
    public static let contextWindowTokens = 4_096

    /// The instruction text, measured with the same chars-over-4 heuristic.
    ///
    /// Was 120, which measured the short string the repo used to send. The contract's narrator
    /// instructions are about 2,742 tokens, so this rose twentyfold and the pack ceiling below
    /// fell from roughly 3,646 to 1,024. The contract's own largest pack ceiling is 650, so
    /// nothing overflows -- but this ceiling is a figure the study reports, and the on-device
    /// arms have far less headroom than they appear to.
    ///
    /// 2,653 at narrator-factpack-17, 2,774 at v18, 2,742 at v21.
    ///
    /// The trend this comment used to predict did NOT continue, and that is worth recording
    /// rather than quietly deleting. v18 moved the safety checks to the top of the document and
    /// added the ordering rule, costing 121 tokens, and the note here said "rising with every
    /// instruction revision is the shape of this number". Three revisions later it has fallen
    /// 32 tokens: v19 to v21 tightened wording as well as adding rules, so the pack ceiling
    /// went back UP from 992 to 1,024. One jump was not a trend, and the honest reading is that
    /// this number moves in both directions and has to be measured, not extrapolated.
    ///
    /// Measured against the NARRATOR text, which is the document the on-device arms send with a
    /// pack. `baseline-tool-13` is larger at about 2,774 tokens, but the arm that sends it sends
    /// no pack, so it never competes with this ceiling.
    ///
    /// Stated rather than computed because this module does not depend on InferenceKit.
    /// `theInstructionReserveMatchesTheRealText` fails if the two drift apart.
    public static let reservedForInstructions = 2_744
    /// A long natural-language question.
    public static let reservedForQuestion = 80
    /// Guided generation still spends the window on what it emits.
    public static let reservedForOutput = 250

    /// The most a fact pack could occupy and still leave room to answer. A ceiling, not a target.
    public static var maximumContextTokens: Int {
        contextWindowTokens - reservedForInstructions - reservedForQuestion - reservedForOutput
    }

    /// The default budget: matches `softTokenBudget` in the repo's RawContextBuilder, which is
    /// the team's existing considered answer to the same question. A semantic pack lands far
    /// below this (tens of tokens); the budget exists to bound the daily and raw
    /// representations, which are the ones that can overflow.
    public static let defaultContextBudget = 1_200

    /// Whether a pack of this size leaves room for the model to answer.
    public static func fits(_ tokens: Int) -> Bool {
        tokens <= maximumContextTokens
    }
}
