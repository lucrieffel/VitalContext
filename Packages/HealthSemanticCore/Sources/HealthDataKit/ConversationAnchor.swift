import Foundation

// A lightweight "what were we just talking about" hint carried from the previous turn into the
// next one. It exists so a follow-up that names no metric ("compare to last week", "what about
// the day before?") resolves against the MOST RECENT topic instead of abstaining or guessing.
//
// Deliberately minimal: it carries only the prior metric and a human window label, never the
// prior numbers. Each run still fetches and reasons over its own freshly-queried values, so
// per-run numeric isolation is preserved; only coreference — which metric "that" refers to — is
// inherited. A resolver/engine uses it ONLY when the current question names no metric of its own.
public struct ConversationAnchor: Sendable, Equatable {
    // The metric the most recent metric-bearing turn resolved to. Its rawValue matches both the
    // semantic resolver's metric set and the baseline tool's `metric` argument.
    public let metric: HealthMetric
    // The window that turn used, e.g. "past 7 days", for a more natural baseline prompt. Optional
    // because it isn't always recoverable (a baseline turn only records days back, not a label).
    public let windowLabel: String?

    public init(metric: HealthMetric, windowLabel: String? = nil) {
        self.metric = metric
        self.windowLabel = windowLabel
    }
}
