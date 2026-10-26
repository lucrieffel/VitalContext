// Grounded-number rate: of the numbers the model stated, how many trace back to a number the
// fact pack actually emitted?
//
// This is why a section carries `values` and `dates` alongside `content` — verification
// compares numbers to numbers and dates to dates, and never parses prose for meaning.
//
// Implements spec/display_conventions.yaml §6 (verifier_parsing). It is a matched pair with
// ValueFormatter: every convention rendered there has a parse-back rule here. Extraction order
// matters and follows the contract: dates first, then durations, then hours, then minutes,
// then plain numbers — so "7 September" never reads as a 7, and "6h47m" never reads as 6 and 47.
//
// Two modes:
//   measurement — log only. Used in every evaluation arm, so the metric reflects unmodified
//                 model behaviour. Enforcing in an arm you are measuring contaminates it.
//   enforcement — fall back to the deterministic template. The shipped path only.

import Foundation
import HealthDataKit

/// A number as the model wrote it, carrying the precision it was written at.
///
/// Precision must travel with the number. "6h47m" reconstructs to 407 minutes but was stated
/// to the minute; inferring precision from the reconstructed double would demand a 1e-7 match
/// against an unrounded mean and report correct rounding as invented.
public struct StatedNumber: Sendable, Equatable {
    public let value: Double
    public let tolerance: Double
}

public struct GroundingReport: Codable, Sendable, Equatable {
    public let statedCount: Int
    public let groundedCount: Int
    public let ungrounded: [Double]
    /// Dates the model wrote that no section's dates mirror carries. Reported separately, since
    /// a wrong date is a different failure from a wrong number.
    public let ungroundedDates: [String]

    /// 1.0 when every stated number traces to an emitted value. A statement with no numbers is
    /// vacuously grounded — it cannot state a number it was not given.
    public var rate: Double {
        statedCount == 0 ? 1.0 : Double(groundedCount) / Double(statedCount)
    }

    public var passed: Bool { ungrounded.isEmpty && ungroundedDates.isEmpty }
}

public enum GroundingMode: String, Codable, Sendable {
    case measurement
    case enforcement
}

public struct GroundingVerifier: Sendable {
    public init() {}

    public func verify(text: String, against pack: FactPack) -> GroundingReport {
        // statedValues, not allValues: a withheld figure is not a number the pack stated, so
        // it cannot ground one the model wrote.
        let emitted = Array(pack.statedValues.values)
        let emittedDates = pack.allDates.values.compactMap(StatedDate.fromISO)

        // Dates come out first so their numerals never reach the number scan.
        let (remaining, dates) = Self.extractDates(from: text)
        let ungroundedDates = dates
            .filter { stated in !emittedDates.contains(where: { stated.matches($0) }) }
            .map(\.description)

        let stated = Self.numbers(in: remaining)
        var grounded = 0
        var ungrounded: [Double] = []
        for number in stated {
            if emitted.contains(where: { Self.matches(stated: number, emitted: $0) }) {
                grounded += 1
            } else {
                ungrounded.append(number.value)
            }
        }

        return GroundingReport(
            statedCount: stated.count,
            groundedCount: grounded,
            ungrounded: ungrounded,
            ungroundedDates: ungroundedDates
        )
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

    // MARK: - Matching

    /// Magnitudes are compared, not signed values: the pack emits a signed delta (−99 min)
    /// while a fluent answer carries the sign in words ("down by 1h39m"). Penalising that
    /// would measure phrasing, not hallucination.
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

    // MARK: - Dates

    static let monthPattern = "(January|February|March|April|May|June|July|August|September|October|November|December)"

    /// A date as the model wrote it. The year is optional because most prose omits it.
    struct StatedDate: Equatable, CustomStringConvertible {
        let month: Int
        let day: Int
        /// Only set when the model actually wrote a year.
        let year: Int?

        /// Matched by month and day, and by year only when one was written.
        ///
        /// Comparing ISO strings instead meant a date written without a year — which is most
        /// of them, since the formatter omits the year inside the reference year — could never
        /// match an emitted "2026-09-20", and every answer that cited a date lost grounding.
        func matches(_ emitted: StatedDate) -> Bool {
            guard month == emitted.month, day == emitted.day else { return false }
            guard let year else { return true }
            return year == emitted.year
        }

        var description: String {
            year.map { String(format: "%04d-%02d-%02d", $0, month, day) }
                ?? String(format: "??-%02d-%02d", month, day)
        }

        static func fromISO(_ text: String) -> StatedDate? {
            let parts = text.split(separator: "-")
            guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else {
                return nil
            }
            return StatedDate(month: m, day: d, year: y)
        }
    }

    /// Removes every date surface form and returns the dates it denotes, so a date never
    /// reaches the number scan.
    ///
    /// Ranges are taken before single dates. "14 to 20 September" shares one month name, so
    /// matching single dates first would consume "20 September" and leave an orphaned "14"
    /// to be scored as an invented number.
    static func extractDates(from text: String) -> (remaining: String, dates: [StatedDate]) {
        var remaining = text
        var found: [StatedDate] = []
        let ordinal = "(?:st|nd|rd|th)?"
        let sep = "\\s*(?:to|-|–|—|through|until)\\s*"

        // --- ranges, both orders -------------------------------------------------------
        // "14 to 20 September 2026", "14-20 September"
        let dayRange = "([0-9]{1,2})\(ordinal)\(sep)([0-9]{1,2})\(ordinal)\\s+\(monthPattern)(?:\\s+([0-9]{4}))?"
        // "September 14 to 20", "September 14-20 2026"
        let monthRange = "\(monthPattern)\\s+([0-9]{1,2})\(ordinal)\(sep)([0-9]{1,2})\(ordinal)(?:\\s*,?\\s*([0-9]{4}))?"

        for (pattern, firstDay, secondDay, monthIndex, yearIndex) in
            [(dayRange, 1, 2, 3, 4), (monthRange, 2, 3, 1, 4)] {
            guard let regex = try? Regex(pattern) else { continue }
            while let match = remaining.firstMatch(of: regex) {
                let month = match.output[monthIndex].range.flatMap { monthNumber(String(remaining[$0])) }
                let year = match.output[yearIndex].range.flatMap { Int(remaining[$0]) }
                if let month {
                    for index in [firstDay, secondDay] {
                        if let day = match.output[index].range.flatMap({ Int(remaining[$0]) }) {
                            found.append(StatedDate(month: month, day: day, year: year))
                        }
                    }
                }
                remaining.replaceSubrange(match.range, with: " ")
            }
        }

        // --- single dates ---------------------------------------------------------------
        // "7 September 2025" / "7th of September", optionally with a weekday in front.
        let dayFirst = "([0-9]{1,2})\(ordinal)\\s+(?:of\\s+)?\(monthPattern)(?:\\s+([0-9]{4}))?"
        // "September 7, 2025". The lookahead keeps "September 7,412 steps" out: that is a
        // comma-grouped number, not a date.
        let monthFirst = "\(monthPattern)\\s+([0-9]{1,2})\(ordinal)(?!\\s*,\\s*[0-9]{3})(?:\\s*,?\\s*([0-9]{4}))?"

        for (pattern, dayIndex, monthIndex, yearIndex) in [(dayFirst, 1, 2, 3), (monthFirst, 2, 1, 3)] {
            guard let regex = try? Regex(pattern) else { continue }
            while let match = remaining.firstMatch(of: regex) {
                let day = match.output[dayIndex].range.flatMap { Int(remaining[$0]) }
                let month = match.output[monthIndex].range.flatMap { monthNumber(String(remaining[$0])) }
                let year = match.output[yearIndex].range.flatMap { Int(remaining[$0]) }
                if let day, let month {
                    found.append(StatedDate(month: month, day: day, year: year))
                }
                remaining.replaceSubrange(match.range, with: " ")
            }
        }
        return (remaining, found)
    }

    static func monthNumber(_ name: String) -> Int? {
        ValueFormatter.monthNames.firstIndex(of: name).map { $0 + 1 }
    }

    // MARK: - Numbers

    /// Extracts every number a reader would hear, in the contract's order.
    static func numbers(in text: String) -> [StatedNumber] {
        var found: [StatedNumber] = []
        var remaining = text
        let minutePrecision = 0.5   // a duration written to the minute is precise to half a minute

        // 1. Compound durations: "6h47m", "9h12min", "7 h 54 m", "6 hours 47 minutes".
        let compound = [
            "([0-9]+)\\s*h\\s*([0-9]+)\\s*(?:m|min|mins|minutes)\\b",
            "([0-9]+)\\s*(?:hours?|hrs?)\\s*(?:and\\s+)?([0-9]+)\\s*(?:minutes?|mins?|m)\\b"
        ]
        for pattern in compound {
            guard let regex = try? Regex(pattern).ignoresCase() else { continue }
            while let match = remaining.firstMatch(of: regex) {
                if let h = match.output[1].range.flatMap({ Double(remaining[$0]) }),
                   let m = match.output[2].range.flatMap({ Double(remaining[$0]) }) {
                    found.append(StatedNumber(value: h * 60 + m, tolerance: minutePrecision))
                }
                remaining.replaceSubrange(match.range, with: " ")
            }
        }

        // 2. Bare hours, matched as minutes within half the last written digit:
        //    "about 7.9 hours" is 474 ± 3 min.
        if let regex = try? Regex("([0-9]+(?:\\.[0-9]+)?)\\s*(?:hours?|hrs?|h)\\b").ignoresCase() {
            while let match = remaining.firstMatch(of: regex) {
                if let range = match.output[1].range {
                    let literal = String(remaining[range])
                    if let hours = Double(literal) {
                        found.append(StatedNumber(
                            value: hours * 60,
                            tolerance: tolerance(forLiteral: literal) * 60
                        ))
                    }
                }
                remaining.replaceSubrange(match.range, with: " ")
            }
        }

        // 3. Bare minutes: "54min", "480 mins", "1,240 minutes".
        if let regex = try? Regex("([0-9][0-9,]*(?:\\.[0-9]+)?)\\s*(?:minutes?|mins?|m)\\b").ignoresCase() {
            while let match = remaining.firstMatch(of: regex) {
                if let range = match.output[1].range {
                    let literal = String(remaining[range]).replacingOccurrences(of: ",", with: "")
                    if let minutes = Double(literal) {
                        found.append(StatedNumber(value: minutes, tolerance: tolerance(forLiteral: literal)))
                    }
                }
                remaining.replaceSubrange(match.range, with: " ")
            }
        }

        // 4. Everything else.
        //
        // The preceding character is inspected directly rather than with a lookbehind:
        // Swift's regex engine rejects `(?<!...)`, and because the pattern is built with
        // `try?` a rejected pattern would silently extract nothing at all — every bare number
        // would sail through as grounded. Explicit is safer than clever here.
        guard let plain = try? Regex("[-+]?[0-9][0-9,]*(?:\\.[0-9]+)?") else {
            assertionFailure("the plain-number pattern must compile, or nothing is verified")
            return found
        }
        for match in remaining.matches(of: plain) {
            // A digit glued after a letter or a dot is an identifier (VO2, Q1, p25), not a
            // numeral.
            if match.range.lowerBound > remaining.startIndex {
                let previous = remaining[remaining.index(before: match.range.lowerBound)]
                if previous.isLetter || previous == "." { continue }
            }
            var token = String(remaining[match.range]).replacingOccurrences(of: ",", with: "")
            if token.hasPrefix("+") { token.removeFirst() }
            if let value = Double(token) {
                found.append(StatedNumber(value: value, tolerance: tolerance(forLiteral: token)))
            }
        }
        return found
    }
}
