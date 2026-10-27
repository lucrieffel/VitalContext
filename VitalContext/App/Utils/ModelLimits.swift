import Foundation

// The on-device system model's context window and how much of it is already spoken for. Each
// question is answered in a fresh session, so context-window usage is measured per turn, not
// cumulatively across a chat. (Foundation Models supports up to 4,096 tokens; documented as an
// estimate since the framework exposes no token count.)
//
// Mirrors OnDeviceModel in the SemanticLayerKit package, which is the authority; duplicated
// because the package must not depend on the app and the app does not link SemanticLayerKit.
// Keep the two in step — the package's `theInstructionReserveMatchesTheRealText` pins its copy.
enum ModelLimits {
    static let contextWindowTokens = 4_096

    // The window must also hold the instructions, the question, and the generated answer. The
    // contract's narrator instructions measure ~2,653 tokens (not the ~124 the short string they
    // replaced did), a long question ~80, and guided generation still spends ~250 on its output.
    // (Round2 items 12 and 21)
    static let reservedForInstructions = 2_653
    static let reservedForQuestion = 80
    static let reservedForOutput = 250

    // The most a context could occupy and still leave room to answer — a ceiling, not a target.
    // A pack that sits comfortably inside the 4,096 window can still not fit on device, so the
    // Inspector measures against this (~1,113), not the raw window.
    static var maximumContextTokens: Int {
        contextWindowTokens - reservedForInstructions - reservedForQuestion - reservedForOutput
    }
}
