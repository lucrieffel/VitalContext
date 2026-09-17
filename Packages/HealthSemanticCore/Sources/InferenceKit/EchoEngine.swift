// EchoEngine performs no inference. It exists for Simulator and CI, where Foundation Models
// is unavailable. Its model identifier is deliberately distinctive so its rows are trivially
// excludable from experiment results. The real Foundation Models engine arrives in phase 4,
// gated behind canImport(FoundationModels) so this package keeps building on any Mac.

import Foundation
import HealthDataKit

public struct EchoEngine: InferenceEngine {
    public let modelIdentifier = "echo-noop-v0"

    public init() {}

    public func availability() async -> ModelAvailabilityState {
        .available
    }

    public func answer(question: String, context: String, estimatedTokens: Int) async -> InferenceOutput {
        let prose = "ECHO (no inference). Question: \(question)"
        let structured = StructuredAnswer(value: nil, unit: nil, direction: .notApplicable, insufficientData: true)
        return InferenceOutput(
            prose: prose,
            structured: structured,
            estimatedPromptTokens: estimatedTokens,
            latency: .zero,
            refused: false,
            errorType: nil
        )
    }
}

public func makeInferenceEngine() -> InferenceEngine {
    EchoEngine()
}
