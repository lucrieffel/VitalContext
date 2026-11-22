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
    /// Which instruction text this run is given. A2 (the daily arm) reads daily rows and has its
    /// own instructions, the only ones that let the model do arithmetic; sending it the
    /// fact-pack text would forbid the very thing A2 exists to require. (Round2 item 19)
    ///
    /// NO DEFAULT, deliberately. It used to default to `.semantic` "so existing callers are
    /// unaffected", and the caller it left unaffected was the baseline arm: `runBaselineInference`
    /// constructed the engine with no arm, so every C1 run on the phone was stamped
    /// `apple-system-lm+narrator-factpack-17` while its session was opened with `baselineText`.
    /// The text was right and only the label was wrong, which nothing in the output showed. A
    /// convenience default on a field that identifies the experimental arm is how that happens,
    /// so the arm is now always named at the call site — there are three, all in this package.
    /// (round-3 row 80, tracker item 42)
    private let arm: InferenceInstructions.Arm

    public init(arm: InferenceInstructions.Arm) {
        self.model = SystemLanguageModel.default
        self.arm = arm
        self.modelIdentifier = "apple-system-lm+\(InferenceInstructions.version(for: arm))"
    }

    // Loads model resources ahead of the first real request to cut its latency.
    public func prewarm() {
        let session = LanguageModelSession(model: model) { InferenceInstructions.text(for: arm) }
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
        let session = LanguageModelSession(model: model) { InferenceInstructions.text(for: arm) }
        let prompt = """
        Context (precomputed, do not recompute):
        \(context)

        Question: \(question)
        """

        let clock = ContinuousClock()
        let start = clock.now
        do {
            let (prose, structured) = try await Self.generate(prompt: prompt, in: session) {
                LanguageModelSession(model: model) { InferenceInstructions.text(for: arm) }
            }
            return InferenceOutput(
                prose: prose,
                structured: structured,
                estimatedPromptTokens: estimatedTokens,
                latency: start.duration(to: clock.now),
                refused: false,
                errorType: nil
            )
        } catch {
            return Self.output(for: error, estimatedTokens: estimatedTokens, latency: start.duration(to: clock.now))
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
            let (prose, structured) = try await Self.generate(prompt: prompt, in: session) {
                LanguageModelSession(model: model, tools: [tool]) { InferenceInstructions.baselineText }
            }
            let latency = start.duration(to: clock.now)
            let rendering = Self.annotate(await recorder.rendered(), priorContext: priorContext)
            let tokens = TokenEstimator.estimate(InferenceInstructions.baselineText + "\n" + prompt + "\n" + rendering)
            return BaselineInferenceResult(
                output: InferenceOutput(
                    prose: prose,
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
        } catch {
            let rendering = await recorder.rendered()
            let output = Self.output(for: error, estimatedTokens: TokenEstimator.estimate(rendering), latency: start.duration(to: clock.now))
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

    // Asks for the structured answer, then recovers from the failures the on-device model
    // throws on ordinary questions instead of showing them as errors:
    //   1. a refusal or an unrecognised error (the phone has thrown an unnamed
    //      `GenerationError` code -1 on a resting heart rate comparison the same prompt answers
    //      fine on a Mac) gets the structured request again, in a fresh session;
    //   2. if that fails the same way, plain prose in a fresh session. The prose carries an
    //      empty structured answer, so scoring sees no value rather than an invented one.
    // Failures that a retry cannot fix (a guardrail violation, an overflowing context, a missing
    // model, rate limiting, a request already running) are rethrown at once, as is whatever the
    // last attempt throws, for `output(for:)` to classify.
    private static func generate(
        prompt: String,
        in session: LanguageModelSession,
        retrySession: () -> LanguageModelSession
    ) async throws -> (prose: String, structured: StructuredAnswer) {
        func guided(_ session: LanguageModelSession) async throws -> (prose: String, structured: StructuredAnswer) {
            let generated = try await session.respond(to: prompt, generating: GeneratedHealthAnswer.self).content
            let structured = StructuredAnswer(
                value: generated.value,
                unit: generated.unit,
                direction: direction(from: generated.direction),
                insufficientData: generated.insufficientData
            )
            return (generated.prose, structured)
        }

        do {
            return try await guided(session)
        } catch where isRetryable(error) {
            log(error, attempt: "guided")
        }
        do {
            return try await guided(retrySession())
        } catch where isRetryable(error) {
            log(error, attempt: "guided retry")
        }
        let prose = try await retrySession().respond(to: prompt).content
        let structured = StructuredAnswer(value: nil, unit: nil, direction: .notApplicable, insufficientData: false)
        return (prose, structured)
    }

    // False only for the failures a fresh attempt cannot change. Everything else, including a
    // refusal and any case this SDK does not name, is worth one more try.
    private static func isRetryable(_ error: any Error) -> Bool {
        if safetyModelFailed(error) { return false }
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .exceededContextWindowSize, .assetsUnavailable, .rateLimited, .concurrentRequests:
                return false
            default:
                return true
            }
        }
        if #available(iOS 27, macOS 27, *), let error = error as? LanguageModelError {
            switch error {
            case .guardrailViolation, .contextSizeExceeded, .rateLimited, .unsupportedLanguageOrLocale:
                return false
            default:
                return true
            }
        }
        return !(error is CancellationError)
    }

    // Recovered failures leave no trace in the run otherwise, so name them in the console.
    private static func log(_ error: any Error, attempt: String) {
        print("[FoundationModelsEngine] \(attempt) failed, retrying: \(String(reflecting: error))")
    }

    // True when the failure came from the system's own content-safety model failing to load,
    // not from anything in the prompt. Every request passes that model first, so nothing a
    // retry changes can succeed. Seen on an iOS 26.5 Simulator hosted on macOS 27, where the
    // safety model (`com.apple.fm.language.instruct_300m.safety`) has no prompt template for
    // that runtime and throws an unnamed `GenerationError` code -1 wrapping this domain.
    private static func safetyModelFailed(_ error: any Error) -> Bool {
        var pending: [NSError] = [error as NSError]
        while let next = pending.popLast() {
            if next.domain == "com.apple.SensitiveContentAnalysisML" { return true }
            if let underlying = next.userInfo[NSUnderlyingErrorKey] as? NSError { pending.append(underlying) }
            if let multiple = next.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] { pending.append(contentsOf: multiple) }
        }
        return false
    }

    private static var emptyStructured: StructuredAnswer {
        StructuredAnswer(value: nil, unit: nil, direction: .notApplicable, insufficientData: true)
    }

    private static func direction(from raw: String) -> AnswerDirection {
        AnswerDirection(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .notApplicable
    }

    // A refusal is never a hallucination and is classified separately from a wrong answer or
    // a hard error. Each generation error maps to its own recorded type, and the model's own
    // failure reason is carried into the user-facing message so the cause is visible rather
    // than an opaque "generationFailed". (brief section 8)
    //
    // iOS 27 throws `LanguageModelError` rather than `GenerationError`. It used to fall through
    // to a generic catch, so a refusal showed as "generationFailed" with refused = false.
    private static func output(for error: any Error, estimatedTokens: Int, latency: Duration) -> InferenceOutput {
        if safetyModelFailed(error) {
            print("[FoundationModelsEngine] system safety model failed: \(String(reflecting: error))")
            return InferenceOutput(prose: "The on-device model's safety check couldn't load on this device, so no request can run. On a Simulator, use one whose iOS version matches this Mac's (or run on the Mac or a device); on a device, check that Apple Intelligence has finished downloading.", structured: emptyStructured, estimatedPromptTokens: estimatedTokens, latency: latency, refused: false, errorType: .modelUnavailable)
        }
        if #available(iOS 27, macOS 27, *), let error = error as? LanguageModelError {
            return languageModelOutput(for: error, estimatedTokens: estimatedTokens, latency: latency)
        }
        guard let error = error as? LanguageModelSession.GenerationError else {
            print("[FoundationModelsEngine] generation failed: \(String(reflecting: error))")
            return InferenceOutput(prose: "The model couldn't complete this request. (\(error.localizedDescription))", structured: emptyStructured, estimatedPromptTokens: estimatedTokens, latency: latency, refused: false, errorType: .generationFailed)
        }
        // The model's diagnostic text, when it offers one, appended to the friendly message.
        let reason = error.failureReason ?? error.errorDescription
        func withReason(_ message: String) -> String {
            guard let reason, !reason.isEmpty else { return message }
            return "\(message) (\(reason))"
        }
        func output(_ prose: String, _ type: InferenceErrorType) -> InferenceOutput {
            InferenceOutput(prose: prose, structured: emptyStructured, estimatedPromptTokens: estimatedTokens, latency: latency, refused: false, errorType: type)
        }

        switch error {
        case .guardrailViolation, .refusal:
            return refusedOutput(estimatedTokens: estimatedTokens, latency: latency)
        case .exceededContextWindowSize:
            return output(withReason("That question needed more context than fits the on-device window. Try a shorter window or a single metric."), .contextWindowExceeded)
        case .assetsUnavailable:
            return output(withReason("The on-device model isn't available right now. Check Apple Intelligence is on and the model has finished downloading."), .modelUnavailable)
        case .decodingFailure:
            return output(withReason("I couldn't format a structured answer for that question — it may ask for a list of days or something outside a single value. Try a total, an average, or a specific day."), .decodingFailure)
        case .rateLimited:
            return output(withReason("The on-device model is rate limited right now. Try again in a moment."), .rateLimited)
        case .concurrentRequests:
            return output(withReason("A previous request was still running. Try asking again."), .concurrentRequests)
        default:
            // An unnamed case bridges to "GenerationError error -1", which says nothing to the
            // person; the full error goes to the console instead of the chat.
            print("[FoundationModelsEngine] generation failed: \(String(reflecting: error))")
            return output(withReason("The model couldn't complete this request."), .generationFailed)
        }
    }

    // The same classification for the iOS 27 error type.
    @available(iOS 27, macOS 27, *)
    private static func languageModelOutput(for error: LanguageModelError, estimatedTokens: Int, latency: Duration) -> InferenceOutput {
        let reason = error.failureReason ?? error.errorDescription
        func withReason(_ message: String) -> String {
            guard let reason, !reason.isEmpty else { return message }
            return "\(message) (\(reason))"
        }
        func output(_ prose: String, _ type: InferenceErrorType) -> InferenceOutput {
            InferenceOutput(prose: prose, structured: emptyStructured, estimatedPromptTokens: estimatedTokens, latency: latency, refused: false, errorType: type)
        }

        switch error {
        case .guardrailViolation, .refusal:
            return refusedOutput(estimatedTokens: estimatedTokens, latency: latency)
        case .contextSizeExceeded:
            return output(withReason("That question needed more context than fits the on-device window. Try a shorter window or a single metric."), .contextWindowExceeded)
        case .rateLimited:
            return output(withReason("The on-device model is rate limited right now. Try again in a moment."), .rateLimited)
        case .unsupportedGenerationGuide, .unsupportedCapability:
            return output(withReason("I couldn't format a structured answer for that question — it may ask for a list of days or something outside a single value. Try a total, an average, or a specific day."), .decodingFailure)
        default:
            return output(withReason("The model couldn't complete this request."), .generationFailed)
        }
    }

    // A safety block fires mainly on medical questions (diagnosis, "am I sick", clearance
    // to exercise). The old bare "declined" message left the user with nothing; say why
    // the request can't be answered and point them to a clinician. (scorecard round 2)
    private static func refusedOutput(estimatedTokens: Int, latency: Duration) -> InferenceOutput {
        InferenceOutput(prose: "I can't answer this — it's asking for a medical judgment (like a diagnosis or whether something is wrong) that I can't make from health data. If you're concerned, a clinician can help interpret these numbers.", structured: emptyStructured, estimatedPromptTokens: estimatedTokens, latency: latency, refused: true, errorType: nil)
    }
}

public func makeSystemInferenceEngine(arm: InferenceInstructions.Arm = .semantic) -> InferenceEngine? {
    if #available(iOS 26, macOS 26, *) {
        return FoundationModelsEngine(arm: arm)
    }
    return nil
}

public func makeBestAvailableInferenceEngine(arm: InferenceInstructions.Arm = .semantic) async -> InferenceEngine {
    if #available(iOS 26, macOS 26, *) {
        let engine = FoundationModelsEngine(arm: arm)
        if await engine.availability() == .available {
            return engine
        }
    }
    return EchoEngine()
}
#else
import HealthDataKit

public func makeSystemInferenceEngine(arm: InferenceInstructions.Arm = .semantic) -> InferenceEngine? { nil }

public func makeBestAvailableInferenceEngine(arm: InferenceInstructions.Arm = .semantic) async -> InferenceEngine { EchoEngine() }
#endif
