// Stands in for FoundationModelsEngine, which cannot run off an Apple device.
//
// It conforms to the repo's own InferenceEngine protocol and is fed the repo's own
// InferenceInstructions.text, so the contract is identical to the real engine. The difference
// is where the tokens are generated: this posts to a bridge on the Windows host that shells
// out to the `claude` CLI (subscription auth), instead of Apple's on-device model.
//
// Rows produced this way are NOT valid experiment data. The model identifier says so.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HealthDataKit
import InferenceKit

struct ClaudeBridgeEngine: InferenceEngine {
    let endpoint: URL
    let modelName: String
    /// Which instruction text this run is given. A2 reads daily rows and has its own
    /// instructions, which are the only ones that let the model do arithmetic; sending it the
    /// fact-pack text would forbid the very thing A2 exists to require.
    var arm: InferenceInstructions.Arm = .semantic
    /// The protocol's `answer` returns an InferenceOutput, which carries no usage field, so the
    /// model's own token accounting comes back through here when a caller wants it.
    var usageSink: UsageBox? = nil
    /// The bridge's own report that a run was defective, by the same route and for the same
    /// reason: InferenceOutput has nowhere to put it.
    var warningSink: WarningBox? = nil

    private var client: BridgeClient { BridgeClient(endpoint: endpoint) }

    // Deliberately distinctive, exactly like EchoEngine's "echo-noop-v0", so a row produced
    // here could never be mistaken for an on-device Foundation Models row.
    ///
    /// The instruction version is part of it, so a row can be traced to the text that produced
    /// it. Device rows have carried this since the beginning; console rows carried nothing.
    var modelIdentifier: String {
        "claude-cli-bridge/\(modelName)+\(InferenceInstructions.version(for: arm))"
    }

    func availability() async -> ModelAvailabilityState {
        await client.post("/health", body: ["ping": "1"]) == nil
            ? .unavailable(reason: .modelNotReady)
            : .available
    }

    func answer(question: String, context: String, estimatedTokens: Int) async -> InferenceOutput {
        let clock = ContinuousClock()
        let start = clock.now

        // The app's real instruction text, verbatim from the package, plus a JSON envelope
        // standing in for Foundation Models' guided generation (@Generable).
        let payload: [String: String] = [
            "instructions": InferenceInstructions.text(for: arm),
            "question": question,
            "context": context,
            "model": modelName
        ]

        guard let reply = await client.post("/answer", body: payload) else {
            return InferenceOutput(
                prose: "Bridge unreachable. Is vc_bridge.py running on the Windows host?",
                structured: StructuredAnswer(value: nil, unit: nil, direction: .notApplicable, insufficientData: true),
                estimatedPromptTokens: estimatedTokens,
                latency: start.duration(to: clock.now),
                refused: false,
                errorType: .modelUnavailable
            )
        }

        let latency = start.duration(to: clock.now)
        usageSink?.set(ModelUsage.from(reply["usage"] as? [String: Any]))
        warningSink?.add(reply["warning"] as? String)

        if let error = reply["error"] as? String {
            return InferenceOutput(
                prose: "Bridge error: \(error)",
                structured: StructuredAnswer(value: nil, unit: nil, direction: .notApplicable, insufficientData: true),
                estimatedPromptTokens: estimatedTokens,
                latency: latency,
                refused: false,
                errorType: .generationFailed
            )
        }

        let prose = reply["prose"] as? String ?? ""
        let direction = AnswerDirection(rawValue: reply["direction"] as? String ?? "") ?? .notApplicable
        let structured = StructuredAnswer(
            value: reply["value"] as? Double,
            unit: reply["unit"] as? String,
            direction: direction,
            insufficientData: reply["insufficientData"] as? Bool ?? false
        )

        return InferenceOutput(
            prose: prose,
            structured: structured,
            estimatedPromptTokens: estimatedTokens,
            latency: latency,
            refused: reply["refused"] as? Bool ?? false,
            errorType: nil
        )
    }

}
