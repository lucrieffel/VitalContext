// Deterministic rendering of every number that reaches the model (invariant I4).
//
// Implements spec/display_conventions.yaml §3–§5. The pack and the grounding check must agree
// on the exact text of every number, so this file and GroundingVerifier are a matched pair:
// each convention here has a parse-back rule there.
//
// Locale is never consulted. Identical input must produce byte-identical output on any machine
// (invariant I10), and NumberFormatter is locale-sensitive.

import Foundation
import HealthDataKit

public enum ValueFormatter {

    // MARK: - Rounding (§3)

    /// Half away from zero, via Decimal.
    ///
    /// Not `String(format: "%.1f")` and not `(x * 10).rounded() / 10`: both disagree at ties,
    /// and a tie rounded two ways renders a different number, breaking I10 across the Swift
    /// and Python paths. Contract test vectors: 15.549999999999999 → 15.5, 61.55 → 61.6,
    /// 42.5 → 43.
    public static func round(_ value: Double, places: Int) -> Decimal {
        // "\(value)" is Swift's shortest round-tripping representation, which is what the
        // contract says to parse as a decimal before rounding.
        var input = Decimal(string: "\(value)") ?? Decimal(value)
        var result = Decimal()
        NSDecimalRound(&result, &input, places, .plain)
        return result
    }

    /// Rounded to `places` and rendered plainly, with no grouping and no locale.
    static func decimal(_ value: Double, places: Int) -> String {
        let rounded = round(value, places: places)
        var text = "\(rounded)"
        guard places > 0 else { return text }
        // Decimal drops trailing zeros ("61.6" but also "49" for 49.0); the conventions want a
        // fixed number of places.
        if let dot = text.firstIndex(of: ".") {
            let existing = text.distance(from: text.index(after: dot), to: text.endIndex)
            if existing < places { text += String(repeating: "0", count: places - existing) }
        } else {
            text += "." + String(repeating: "0", count: places)
        }
        return text
    }

    static func whole(_ value: Double) -> Int {
        NSDecimalNumber(decimal: round(value, places: 0)).intValue
    }

    /// Comma thousands separator, built by hand so it is locale-independent.
    public static func grouped(_ value: Double) -> String {
        let rounded = whole(value)
        let digits = String(abs(rounded))
        var out = ""
        for (offset, character) in digits.reversed().enumerated() {
            if offset > 0 && offset % 3 == 0 { out.append(",") }
            out.append(character)
        }
        return (rounded < 0 ? "-" : "") + String(out.reversed())
    }

    // MARK: - Levels (§4)

    /// Renders a value already in the metric's canonical unit.
    public static func render(_ value: Double, metric: HealthMetric) -> String {
        switch metric {
        case .sleepDuration, .exerciseTime:
            return duration(minutes: value)
        case .stepCount:
            return grouped(value)
        case .activeEnergy:
            return "\(grouped(value)) kcal"
        case .restingHeartRate, .heartRate:
            return "\(decimal(value, places: 1)) bpm"
        case .heartRateVariabilitySDNN:
            return "\(whole(value)) ms"
        case .sleepEfficiency:
            return "\(decimal(value, places: 1))%"
        case .respiratoryRate:
            return "\(decimal(value, places: 1)) breaths/min"
        case .sleepOnsetTime:
            return clockTime(minutesFromMidnight: value)
        }
    }

    /// A bedtime, from SIGNED minutes either side of midnight: -48 is 11:12 p.m. and +72 is
    /// 1:12 a.m. Values are wrapped into the day first, so an average that lands outside
    /// -720...720 still renders as a real time rather than a negative hour.
    public static func clockTime(minutesFromMidnight value: Double) -> String {
        let minutesInDay = 1_440
        let wrapped = ((whole(value) % minutesInDay) + minutesInDay) % minutesInDay
        let hour24 = wrapped / 60
        let minute = wrapped % 60
        let suffix = hour24 < 12 ? "a.m." : "p.m."
        var hour12 = hour24 % 12
        if hour12 == 0 { hour12 = 12 }
        return String(format: "%d:%02d %@", hour12, minute, suffix)
    }

    /// `min` convention: whole minutes; below 60 minutes only, at or above 60 hours and
    /// ZERO-PADDED minutes. The whole quantity rounds first and is then split, so 359.6 gives
    /// 6h00m and never 5h60m.
    public static func duration(minutes: Double) -> String {
        let total = whole(minutes)
        let sign = total < 0 ? "-" : ""
        let magnitude = abs(total)
        if magnitude < 60 { return "\(sign)\(magnitude)m" }
        return String(format: "%@%dh%02dm", sign, magnitude / 60, magnitude % 60)
    }

    /// `min_from_midnight` convention: round to the whole minute, wrap into a single day, and
    /// render a 12-hour clock with a lower-case meridiem. -90 -> 10:30pm, 465 -> 7:45am,
    /// 0 -> 12:00am. (display_conventions §4)
    public static func clockFromMidnight(_ minutes: Double) -> String {
        let m = ((whole(minutes) % 1440) + 1440) % 1440
        let hour24 = m / 60
        let minute = m % 60
        let meridiem = hour24 < 12 ? "am" : "pm"
        var hour12 = hour24 % 12
        if hour12 == 0 { hour12 = 12 }
        return String(format: "%d:%02d%@", hour12, minute, meridiem)
    }

    // MARK: - Derived quantities (§5)

    /// A difference in the metric's own convention with an explicit **ASCII** sign.
    ///
    /// When it rounds to zero at the metric's precision but is not exactly zero, no numeral is
    /// rendered: "+0m" beside the word "higher" hands the model a contradiction.
    public static func delta(_ value: Double, metric: HealthMetric) -> String {
        if value == 0 { return "no change" }
        // A difference between two bedtimes is an amount of time, not another bedtime.
        // render() would turn "two hours later" into "2:00 a.m.", which reads as a time of
        // day and is wrong by any reading. The key for SET-04-Q1 says "120.1 minutes later".
        if metric == .sleepOnsetTime {
            if isSubPrecision(value, metric: metric) { return "less than \(precisionPhrase(for: metric))" }
            return (value > 0 ? "+" : "-") + duration(minutes: abs(value))
        }
        let rendered = render(abs(value), metric: metric)
        if isSubPrecision(value, metric: metric) {
            return "less than \(precisionPhrase(for: metric))"
        }
        return (value > 0 ? "+" : "-") + rendered
    }

    /// True when the magnitude rounds away at the metric's rendering precision.
    static func isSubPrecision(_ value: Double, metric: HealthMetric) -> Bool {
        switch metric {
        case .sleepDuration, .exerciseTime, .stepCount, .activeEnergy, .heartRateVariabilitySDNN,
             .sleepOnsetTime:
            return whole(abs(value)) == 0
        case .restingHeartRate, .heartRate, .sleepEfficiency, .respiratoryRate:
            return round(abs(value), places: 1) == Decimal(0)
        }
    }

    public static func precisionPhrase(for metric: HealthMetric) -> String {
        switch metric {
        case .sleepDuration, .exerciseTime: return "a minute"
        case .stepCount: return "one step"
        case .activeEnergy: return "one kilocalorie"
        case .restingHeartRate, .heartRate: return "a tenth of a beat per minute"
        case .heartRateVariabilitySDNN: return "one millisecond"
        case .sleepEfficiency: return "a tenth of a percent"
        case .respiratoryRate: return "a tenth of a breath per minute"
        case .sleepOnsetTime: return "a minute"
        }
    }

    /// `delta_pct`: one decimal with an explicit sign. Omitted entirely when the prior figure
    /// is zero or null — that is the caller's job (see FactPackBuilder).
    public static func percentChange(_ value: Double) -> String {
        if value == 0 { return "no change" }
        if round(abs(value), places: 1) == Decimal(0) { return "less than a tenth of a percent" }
        return (value > 0 ? "+" : "-") + decimal(abs(value), places: 1) + "%"
    }

    /// Robust z: one decimal, explicit sign, and never "-0.0".
    public static func zScore(_ value: Double) -> String {
        let rounded = round(value, places: 1)
        if rounded == Decimal(0) { return "0.0" }
        return (value > 0 ? "+" : "-") + decimal(abs(value), places: 1)
    }

    public static func coveragePercent(observed: Int, expected: Int) -> Int {
        guard expected > 0 else { return 0 }
        return whole(Double(observed) / Double(expected) * 100)
    }

    /// "6 of 7 nights (86%)" — the contract's `coverage_template`.
    public static func coverage(observed: Int, expected: Int, metric: HealthMetric) -> String {
        let noun = MetricID.countNoun(for: metric)
        return "\(observed) of \(expected) \(noun) (\(coveragePercent(observed: observed, expected: expected))%)"
    }

    // MARK: - Dates (§2)

    /// "7 September", with the year only when it differs from the reference date's year.
    public static func day(_ date: Date, calendar: Calendar, referenceYear: Int) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = parts.day ?? 1
        let month = monthNames[(parts.month ?? 1) - 1]
        guard let year = parts.year, year != referenceYear else { return "\(day) \(month)" }
        return "\(day) \(month) \(year)"
    }

    /// "7 September to 13 September".
    public static func range(from: Date, to: Date, calendar: Calendar, referenceYear: Int) -> String {
        "\(day(from, calendar: calendar, referenceYear: referenceYear)) to \(day(to, calendar: calendar, referenceYear: referenceYear))"
    }

    /// ISO form for the dates mirror.
    public static func isoDate(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]
}
