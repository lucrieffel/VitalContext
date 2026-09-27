import Foundation

public enum AnswerDirection: String, Codable, Sendable, Equatable {
    case increased
    case decreased
    case unchanged
    case notApplicable
}

// Produced with guided generation, never by parsing prose, because automatic scoring
// depends on it. (brief section 6)
public struct StructuredAnswer: Codable, Sendable, Equatable {
    public var value: Double?
    public var unit: String?
    public var direction: AnswerDirection
    public var insufficientData: Bool

    public init(value: Double?, unit: String?, direction: AnswerDirection, insufficientData: Bool) {
        self.value = value
        self.unit = unit
        self.direction = direction
        self.insufficientData = insufficientData
    }
}

public enum InferenceErrorType: String, Codable, Sendable, Equatable {
    // Raw context overflowing the on-device window is a distinct, recorded error, not a
    // crash. (brief section 8)
    case contextWindowExceeded
    case modelUnavailable
    // The model produced output that could not be deserialized into the structured answer type
    // (often an enumeration/list question against the single-value schema, or generation cut
    // short). Distinguished from the generic failure so it is actionable.
    case decodingFailure
    // The on-device session was rate limited, or a second prompt was sent while the first was
    // still generating. Transient — retrying usually succeeds.
    case rateLimited
    case concurrentRequests
    case generationFailed
    case other
}

public struct InferenceOutput: Sendable, Equatable {
    public var prose: String
    public var structured: StructuredAnswer
    public var estimatedPromptTokens: Int
    public var latency: Duration
    // A refusal is classified separately from a wrong answer; it is never a hallucination.
    // (brief section 8)
    public var refused: Bool
    public var errorType: InferenceErrorType?

    public init(
        prose: String,
        structured: StructuredAnswer,
        estimatedPromptTokens: Int,
        latency: Duration,
        refused: Bool,
        errorType: InferenceErrorType?
    ) {
        self.prose = prose
        self.structured = structured
        self.estimatedPromptTokens = estimatedPromptTokens
        self.latency = latency
        self.refused = refused
        self.errorType = errorType
    }
}

public enum ModelUnavailableReason: String, Codable, Sendable, Equatable {
    case deviceNotEligible
    case appleIntelligenceOff
    case modelNotReady
    case notImplemented
}

public enum ModelAvailabilityState: Sendable, Equatable {
    case available
    case unavailable(reason: ModelUnavailableReason)
}
