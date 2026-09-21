// Grounded-number rate: of the numbers the model stated, how many trace back to a number the
// fact pack actually emitted?
//
// This is why FactSection carries `values` alongside `content` — verification compares
// numbers to numbers and never parses prose for meaning.
//
// Two modes, and the distinction matters for the research:
//   - measurement: log only. Used in every evaluation arm, so the metric reflects unmodified
//     model behaviour. Enforcing in an arm you are measuring contaminates the measurement.
//   - enforcement: fall back to the deterministic template. The shipped path only.

import Foundation
import HealthDataKit

/// A number as the model actually wrote it, carrying the precision it was written at.
///
/// The precision must travel with the number. "6h47m" reconstructs to 6.783333, but it was
/// stated to the nearest minute — inferring six decimals of precision from the reconstructed
/// double would demand a match to 5e-7 against a raw mean of 6.7805 and report a correctly
/// rounded answer as invented.
public struct StatedNumber: Sendable, Equatable {
    public let value: Double
    /// How far from an emitted value this may sit and still be the same number.
    public let tolerance: Double
}

public struct GroundingReport: Codable, Sendable, Equatable {
    public let statedCount: Int
    public let groundedCount: Int
    public let ungrounded: [Double]

    /// 1.0 when every stated number traces to an emitted value. A statement with no numbers
    /// is vacuously grounded — it cannot state a number it was not given.
    public var rate: Double {
        statedCount == 0 ? 1.0 : Double(groundedCount) / Double(statedCount)
    }

    public var passed: Bool { ungrounded.isEmpty }
}

public enum GroundingMode: String, Codable, Sendable {
    case measurement
    case enforcement
}

public struct GroundingVerifier: Sendable {
    public init() {}

    public func verify(text: String, against pack: FactPack) -> GroundingReport {
        let emitted = Array(pack.allValues.values)
        let stated = Self.numbers(in: text)

        var grounded = 0
        var ungrounded: [Double] = []
        for number in stated {
            if emitted.contains(where: { Self.matches(stated: number, emitted: $0) }) {
                grounded += 1
            } else {
                ungrounded.append(number.value)
            }
        }
        return GroundingReport(statedCount: stated.count, groundedCount: grounded, ungrounded: ungrounded)
    }

    /// In enforcement mode an ungrounded answer is replaced by the template rather than shown.
    public func enforce(
        text: String,
        pack: FactPack,
        plan: QueryPlan,
        renderer: TemplateRenderer = TemplateRenderer()
    ) -> (text: String, report: GroundingReport, fellBack: Bool) {
        let report = verify(text: text, against: pack)
        guard !report.passed else { return (text, report, false) }
        return (renderer.render(pack: pack, plan: plan), report, true)
    }

    // MARK: - Number extraction

    /// A stated number matches an emitted one if it agrees to the precision it was stated at.
    ///
    /// "about 6 hours" is stated to zero decimals, so it matches an emitted 6.2 — the model
    /// rounded, it did not invent. "6.4 hours" is stated to one decimal and does not match
    /// 6.2. A number matching nothing at any precision is a hallucinated figure.
    /// Magnitudes are compared, not signed values: the pack emits a signed delta (−1.65 hr)
    /// while a fluent answer carries the sign in words ("decreased by 1 hour 39 minutes").
    /// Penalising that as ungrounded would measure phrasing, not hallucination.
    static func matches(stated: StatedNumber, emitted: Double) -> Bool {
        // A small relative floor so large counts (65,101 steps) are not held to an absolute
        // half-unit that floating point cannot honour anyway.
        let tolerance = max(stated.tolerance, abs(emitted) * 1e-6)
        return abs(abs(stated.value) - abs(emitted)) <= tolerance
    }

    /// Half a unit of the last digit actually written: "6" admits ±0.5, "6.4" admits ±0.05.
    static func tolerance(forLiteral text: String) -> Double {
        guard let separator = text.firstIndex(of: ".") else { return 0.5 }
        let decimals = text.distance(from: text.index(after: separator), to: text.endIndex)
        return 0.5 * pow(10.0, -Double(decimals))
    }

    /// Extracts every number a reader would hear.
    ///
    /// Durations are the subtle case. The pack emits "6h47m", but a fluent model writes
    /// "6 hours 47 minutes" — one quantity either way. A naive scan reads two integers and
    /// reports the minutes as invented, which would make this metric useless for sleep, the
    /// project's largest metric family. Both spellings are consumed whole, longest form first.
    static func numbers(in text: String) -> [StatedNumber] {
        var found: [StatedNumber] = []
        var remaining = text
        /// A duration written to the minute is precise to half a minute, no further.
        let minutePrecision = 0.5 / 60

        // "6h47m", then "6 hours 47 minutes" / "6 hours and 47 mins".
        let compound = [
            "([0-9]+)\\s*h\\s*([0-9]+)\\s*m\\b",
            "([0-9]+)\\s*(?:hours?|hrs?)\\s*(?:and\\s+)?([0-9]+)\\s*(?:minutes?|mins?)"
        ]
        for pattern in compound {
            guard let regex = try? Regex(pattern).ignoresCase() else { continue }
            while let match = remaining.firstMatch(of: regex) {
                if let hourRange = match.output[1].range, let minuteRange = match.output[2].range,
                   let hours = Double(remaining[hourRange]), let minutes = Double(remaining[minuteRange]) {
                    found.append(StatedNumber(value: hours + minutes / 60, tolerance: minutePrecision))
                }
                remaining.replaceSubrange(match.range, with: " ")
            }
        }
        // A bare "6h" — but not a bare "6 hours", which the plain scan below reads correctly
        // as 6 and which must stay comparable to an emitted 6.2.
        if let bareHours = try? Regex("([0-9]+)h\\b") {
            while let match = remaining.firstMatch(of: bareHours) {
                if let range = match.output[1].range, let hours = Double(remaining[range]) {
                    found.append(StatedNumber(value: hours, tolerance: 0.5))
                }
                remaining.replaceSubrange(match.range, with: " ")
            }
        }

        // Everything else: optional sign, thousands separators, optional fraction.
        guard let plain = try? Regex("[-+\u{2212}]?[0-9][0-9,]*(\\.[0-9]+)?") else { return found }
        for match in remaining.matches(of: plain) {
            var token = String(remaining[match.range])
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "\u{2212}", with: "-")
            if token.hasPrefix("+") { token.removeFirst() }
            if let value = Double(token) {
                found.append(StatedNumber(value: value, tolerance: tolerance(forLiteral: token)))
            }
        }
        return found
    }
}
