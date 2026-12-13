// The model's own token accounting, kept beside — never instead of — the pack's estimate.
//
// Why both: `estimated_tokens` is the pack measured with one reference tokenizer, and that is
// the study's independent variable. This is what the model reported it actually spent.
//
// READ THE INPUT FIGURES WITH CARE. A `claude -p` call carries Claude Code's own system prompt
// and tool definitions, so input and cache tokens are mostly harness: a trivial question
// reported 2 input tokens against 15,553 cached and 12,183 cache-creation. Only
// `outputTokens` and the durations describe the question asked. `includesHarnessPrompt` is
// carried on every record so nobody plots input tokens as a context size.
//
// The contract is explicit: "Use a single reference tokenizer for all counts. Record
// model-reported counts separately where available. Never mix them in one analysis."
//
// Lives in the console rather than in InferenceOutput so the package needs no change; the
// on-device engine has its own measured counts when that path is built.

import Foundation

struct ModelUsage: Sendable, Equatable {
    var inputTokens: Int?
    var outputTokens: Int?
    var cacheReadTokens: Int?
    var cacheCreationTokens: Int?
    var model: String?
    var apiMs: Double?
    /// Number of CLI invocations this covers. The baseline arm spends several on one question.
    var calls: Int = 1
    /// True for the CLI, whose input figures include its own system prompt and tools. False
    /// for the API engines, where input tokens are the prompt that was sent and nothing else.
    var includesHarnessPrompt = true

    static func from(_ raw: [String: Any]?) -> ModelUsage? {
        guard let raw, !raw.isEmpty else { return nil }
        func int(_ key: String) -> Int? {
            if let value = raw[key] as? Int { return value }
            if let value = raw[key] as? Double { return Int(value) }
            return nil
        }
        return ModelUsage(
            inputTokens: int("input_tokens"),
            outputTokens: int("output_tokens"),
            cacheReadTokens: int("cache_read_input_tokens"),
            cacheCreationTokens: int("cache_creation_input_tokens"),
            model: raw["model"] as? String,
            apiMs: raw["api_ms"] as? Double,
            // Absent means the CLI, which is every bridge before the API engines.
            includesHarnessPrompt: raw["includes_harness_prompt"] as? Bool ?? true
        )
    }

    /// Totals a multi-call turn. Only the sum describes the question in the baseline arm.
    static func + (lhs: ModelUsage, rhs: ModelUsage) -> ModelUsage {
        func add(_ a: Int?, _ b: Int?) -> Int? {
            if a == nil && b == nil { return nil }
            return (a ?? 0) + (b ?? 0)
        }
        return ModelUsage(
            inputTokens: add(lhs.inputTokens, rhs.inputTokens),
            outputTokens: add(lhs.outputTokens, rhs.outputTokens),
            cacheReadTokens: add(lhs.cacheReadTokens, rhs.cacheReadTokens),
            cacheCreationTokens: add(lhs.cacheCreationTokens, rhs.cacheCreationTokens),
            model: lhs.model ?? rhs.model,
            apiMs: (lhs.apiMs ?? 0) + (rhs.apiMs ?? 0),
            calls: lhs.calls + rhs.calls,
            includesHarnessPrompt: lhs.includesHarnessPrompt || rhs.includesHarnessPrompt
        )
    }

    var json: [String: Any] {
        var out: [String: Any] = [
            "calls": calls,
            // The caveat travels with the data.
            "includes_harness_prompt": includesHarnessPrompt
        ]
        if includesHarnessPrompt {
            out["note"] = "input and cache tokens include the claude CLI's own system prompt; "
                        + "use estimated_tokens for the pack's size"
        }
        if let inputTokens { out["input_tokens"] = inputTokens }
        if let outputTokens { out["output_tokens"] = outputTokens }
        if let cacheReadTokens { out["cache_read_input_tokens"] = cacheReadTokens }
        if let cacheCreationTokens { out["cache_creation_input_tokens"] = cacheCreationTokens }
        if let model { out["model"] = model }
        if let apiMs { out["api_ms"] = apiMs }
        return out
    }
}

/// The same mailbox for the bridge's `warning`, which says a run was defective — an answer
/// object with no prose, or a reply in neither shape. The baseline loop has always recorded
/// these; the semantic arm discarded them, so a row with raw JSON for prose was indistinguishable
/// from an ordinary answer.
final class WarningBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func add(_ warning: String?) {
        guard let warning, !warning.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        stored.append(warning)
    }

    func take() -> [String] {
        lock.lock(); defer { lock.unlock() }
        let value = stored
        stored = []
        return value
    }
}

/// A one-slot mailbox so a `Sendable` engine struct can hand usage back out of `answer()`,
/// which the InferenceEngine protocol gives no return channel for.
final class UsageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: ModelUsage?

    func set(_ usage: ModelUsage?) {
        lock.lock(); defer { lock.unlock() }
        stored = usage
    }

    func take() -> ModelUsage? {
        lock.lock(); defer { lock.unlock() }
        let value = stored
        stored = nil
        return value
    }
}
