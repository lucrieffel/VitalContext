// The real on-device engine. Gated on canImport(FoundationModels) so the package still
// builds and `swift test` still passes on a Mac without the framework, and @available so it
// is only instantiated on OS versions that ship the model. The EchoEngine remains the
// Simulator/CI fallback. (brief phase 4 / brief 2.1)
#if canImport(FoundationModels)
import Foundation
import FoundationModels
import HealthDataKit

// Guided-generation type: the structured answer is produced by the schema, never parsed
// from prose. Automatic scoring depends on this. (brief section 6)
@available(iOS 26, macOS 26, *)
@Generable
struct GeneratedHealthAnswer {
    @Guide(description: "A one or two sentence plain-language answer that uses only the provided numbers.")
    let prose: String

    @Guide(description: "The single most relevant numeric value from the context; omit if the question has no numeric answer.")
    let value: Double?

    @Guide(description: "The unit for value, copied verbatim from the context, for example count/min.")
    let unit: String?

    @Guide(description: "One of: increased, decreased, unchanged, notApplicable.")
    let direction: String

    @Guide(description: "True only if the context states the data was missing or insufficient to answer.")
    let insufficientData: Bool
}

@available(iOS 26, macOS 26, *)
public final class FoundationModelsEngine: InferenceEngine {
    public let modelIdentifier: String
    private let model: SystemLanguageModel

    public init() {
        self.model = SystemLanguageModel.default
        self.modelIdentifier = "apple-system-lm+\(InferenceInstructions.version)"
    }

    // Loads model resources ahead of the first real request to cut its latency.
    public func prewarm() {
        let session = LanguageModelSession(model: model) { InferenceInstructions.text }
        session.prewarm()
    }

    public func availability() async -> ModelAvailabilityState {
        switch model.availability {
        case .available:
            return .available
        case .unavailable(.deviceNotEligible):
            return .unavailable(reason: .deviceNotEligible)
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable(reason: .appleIntelligenceOff)
        case .unavailable(.modelNotReady):
            return .unavailable(reason: .modelNotReady)
        case .unavailable:
            return .unavailable(reason: .modelNotReady)
        }
    }

    public func answer(question: String, context: String, estimatedTokens: Int) async -> InferenceOutput {
        // Each question gets a fresh session so runs never contaminate each other.
        let session = LanguageModelSession(model: model) { InferenceInstructions.text }
        let prompt = """
        Context (precomputed, do not recompute):
        \(context)

        Question: \(question)
        """

        let clock = ContinuousClock()
        let start = clock.now
        do {
            let response = try await session.respond(to: prompt, generating: GeneratedHealthAnswer.self)
            let latency = start.duration(to: clock.now)
            let generated = response.content
            let structured = StructuredAnswer(
                value: generated.value,
                unit: generated.unit,
                direction: Self.direction(from: generated.direction),
                insufficientData: generated.insufficientData
            )
            return InferenceOutput(
                prose: generated.prose,
                structured: structured,
                estimatedPromptTokens: estimatedTokens,
                latency: latency,
                refused: false,
                errorType: nil
            )
        } catch let error as LanguageModelSession.GenerationError {
            return Self.output(for: error, estimatedTokens: estimatedTokens, latency: start.duration(to: clock.now))
        } catch {
            return InferenceOutput(
                prose: "",
                structured: Self.emptyStructured,
                estimatedPromptTokens: estimatedTokens,
                latency: start.duration(to: clock.now),
                refused: false,
                errorType: .generationFailed
            )
        }
    }

    // The no-semantic-layer baseline. The model is given the queryHealthData tool and the raw
    // question, with no precomputed context: it chooses the metric/window/aggregation, calls
    // the tool (possibly more than once), and reasons over the returned values itself. The
    // tool-call log becomes the recorded context string. (baseline condition)
    func answerWithHealthTool(
        question: String,
        source: any HealthDataSource,
        flags: NormalizationFlags,
        now: Date,
        priorContext: ConversationAnchor? = nil
    ) async -> BaselineInferenceResult {
        let recorder = ToolCallRecorder()
        let tool = HealthQueryTool(source: source, flags: flags, now: now, recorder: recorder)
        let session = LanguageModelSession(model: model, tools: [tool]) { InferenceInstructions.baselineText }

        // A fresh session per turn keeps runs isolated, so the model has no memory of what was
        // just discussed. When the prior turn's topic is known, name it here so a follow-up that
        // omits the metric ("compare to last week") resolves to that same metric instead of a
        // guess. The model is told to use it only when the new question names no metric. (coreference)
        let prompt = Self.baselinePrompt(question: question, priorContext: priorContext)

        let clock = ContinuousClock()
        let start = clock.now
        do {
            let response = try await session.respond(to: prompt, generating: GeneratedHealthAnswer.self)
            let latency = start.duration(to: clock.now)
            let generated = response.content
            let structured = StructuredAnswer(
                value: generated.value,
                unit: generated.unit,
                direction: Self.direction(from: generated.direction),
                insufficientData: generated.insufficientData
            )
            let rendering = Self.annotate(await recorder.rendered(), priorContext: priorContext)
            let tokens = TokenEstimator.estimate(InferenceInstructions.baselineText + "\n" + prompt + "\n" + rendering)
            return BaselineInferenceResult(
                output: InferenceOutput(
                    prose: generated.prose,
                    structured: structured,
                    estimatedPromptTokens: tokens,
                    latency: latency,
                    refused: false,
                    errorType: nil
                ),
                contextRendering: rendering,
                estimatedTokens: tokens,
                modelIdentifier: "\(modelIdentifier)+tool"
            )
        } catch let error as LanguageModelSession.GenerationError {
            let rendering = await recorder.rendered()
            let output = Self.output(for: error, estimatedTokens: TokenEstimator.estimate(rendering), latency: start.duration(to: clock.now))
            return BaselineInferenceResult(output: output, contextRendering: rendering, estimatedTokens: TokenEstimator.estimate(rendering), modelIdentifier: "\(modelIdentifier)+tool")
        } catch {
            let rendering = await recorder.rendered()
            let output = InferenceOutput(
                prose: "",
                structured: Self.emptyStructured,
                estimatedPromptTokens: TokenEstimator.estimate(rendering),
                latency: start.duration(to: clock.now),
                refused: false,
                errorType: .generationFailed
            )
            return BaselineInferenceResult(output: output, contextRendering: rendering, estimatedTokens: TokenEstimator.estimate(rendering), modelIdentifier: "\(modelIdentifier)+tool")
        }
    }

    // The user prompt for the baseline path, optionally prefixed with the prior turn's topic so
    // the model can resolve a metric-less follow-up. With no prior context it is just the question.
    private static func baselinePrompt(question: String, priorContext: ConversationAnchor?) -> String {
        guard let anchor = priorContext else { return question }
        let window = anchor.windowLabel.map { " (previously over \($0))" } ?? ""
        return """
        Conversation context: the most recent question was about the metric \(anchor.metric.rawValue)\(window). \
        If the new question does not itself name a health metric, it refers to that same metric; otherwise ignore this note.

        New question: \(question)
        """
    }

    // Records, in the logged context string, that a prior-turn topic was supplied to this run —
    // so contextual and isolated runs stay separable in analysis. (coreference)
    private static func annotate(_ rendering: String, priorContext: ConversationAnchor?) -> String {
        guard let anchor = priorContext else { return rendering }
        return "(prior-turn context available: \(anchor.metric.rawValue))\n\n" + rendering
    }

    private static var emptyStructured: StructuredAnswer {
        StructuredAnswer(value: nil, unit: nil, direction: .notApplicable, insufficientData: true)
    }

    private static func direction(from raw: String) -> AnswerDirection {
        AnswerDirection(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .notApplicable
    }

    // A refusal is never a hallucination and is classified separately from a wrong answer or
    // a hard error. Context overflow is its own recorded error type. (brief section 8)
    private static func output(for error: LanguageModelSession.GenerationError, estimatedTokens: Int, latency: Duration) -> InferenceOutput {
        switch error {
        case .guardrailViolation, .refusal:
            return InferenceOutput(prose: "The model declined to answer this request.", structured: emptyStructured, estimatedPromptTokens: estimatedTokens, latency: latency, refused: true, errorType: nil)
        case .exceededContextWindowSize:
            return InferenceOutput(prose: "", structured: emptyStructured, estimatedPromptTokens: estimatedTokens, latency: latency, refused: false, errorType: .contextWindowExceeded)
        case .assetsUnavailable:
            return InferenceOutput(prose: "", structured: emptyStructured, estimatedPromptTokens: estimatedTokens, latency: latency, refused: false, errorType: .modelUnavailable)
        default:
            return InferenceOutput(prose: "", structured: emptyStructured, estimatedPromptTokens: estimatedTokens, latency: latency, refused: false, errorType: .generationFailed)
        }
    }
}

public func makeSystemInferenceEngine() -> InferenceEngine? {
    if #available(iOS 26, macOS 26, *) {
        return FoundationModelsEngine()
    }
    return nil
}

public func makeBestAvailableInferenceEngine() async -> InferenceEngine {
    if #available(iOS 26, macOS 26, *) {
        let engine = FoundationModelsEngine()
        if await engine.availability() == .available {
            return engine
        }
    }
    return EchoEngine()
}
#else
import HealthDataKit

public func makeSystemInferenceEngine() -> InferenceEngine? { nil }

public func makeBestAvailableInferenceEngine() async -> InferenceEngine { EchoEngine() }
#endif
