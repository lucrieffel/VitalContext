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

    /// InferenceInstructions.text, measured with the same chars-over-4 heuristic.
    public static let reservedForInstructions = 120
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
