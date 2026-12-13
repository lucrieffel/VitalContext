// Stands in for FoundationModelsEngine, which cannot run off an Apple device.
//
// It conforms to the repo's own InferenceEngine protocol and is fed the repo's own
// InferenceInstructions.text, so the contract is identical to the real engine. The difference
// is where the tokens are generated: this posts to a bridge on the host that shells out to the
// `claude` CLI (subscription auth), or, when asked, calls the OpenAI or Anthropic API with the
// user's own key, instead of Apple's on-device model.
//
// Rows produced this way are NOT valid experiment data. The model identifier says so.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import HealthDataKit
import InferenceKit

/// Who generates the tokens behind the bridge.
///
/// The CLI is the default and the only engine the team's evaluation used. The two API engines
/// let someone use the layer with their own OpenAI or Anthropic account. The bridge calls them
/// only when a request names them, and reads the key from its own environment: no key passes
/// through the console.
enum BridgeProvider: String, CaseIterable, Sendable {
    case claudeCLI = "claude-cli"
    case openai
    case anthropic

    /// What `--engine`, `:engine` and VC_ENGINE call it.
    var engineName: String { self == .claudeCLI ? "claude" : rawValue }

    /// The start of `model_identifier`, so a row says which route produced it. The CLI's is
    /// what it has always been, so earlier rows and new ones still group together.
    var identifierPrefix: String {
        switch self {
        case .claudeCLI: return "claude-cli-bridge"
        case .openai: return "openai-api-bridge"
        case .anthropic: return "anthropic-api-bridge"
        }
    }

    var label: String {
        switch self {
        case .claudeCLI: return "claude CLI"
        case .openai: return "OpenAI API"
        case .anthropic: return "Anthropic API"
        }
    }

    /// The model used when none is named. OpenAI has none on purpose: an id guessed here
    /// would be wrong for some accounts today and for all of them eventually.
    var defaultModel: String {
        switch self {
        case .claudeCLI: return "claude-haiku-4-5-20251001"
        case .openai: return ""
        case .anthropic: return "claude-opus-5-5"
        }
    }

    /// Non-nil when an API engine was asked for and the reply does not say it served the turn.
    ///
    /// A bridge older than the API engines ignores the field and answers with the CLI. The row
    /// would then name one model and carry another's words, so the reply has to say who spoke.
    func staleBridgeMessage(_ reply: [String: Any]) -> String? {
        guard self != .claudeCLI, reply["provider"] as? String != rawValue else { return nil }
        return "this bridge predates the \(engineName) engine and did not use it; "
             + "restart vc_bridge.py from this checkout"
    }
}

struct ClaudeBridgeEngine: InferenceEngine {
    let endpoint: URL
    let modelName: String
    var provider: BridgeProvider = .claudeCLI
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
        "\(provider.identifierPrefix)/\(modelName)+\(InferenceInstructions.version(for: arm))"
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
            "model": modelName,
            "provider": provider.rawValue
        ]

        guard let reply = await client.post("/answer", body: payload) else {
            return InferenceOutput(
                prose: "Bridge unreachable. Is vc_bridge.py running on this machine, outside the container?",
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

        if let stale = provider.staleBridgeMessage(reply) {
            return InferenceOutput(
                prose: "Bridge error: \(stale)",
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
