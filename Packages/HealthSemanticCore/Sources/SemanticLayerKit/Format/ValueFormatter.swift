// Deterministic rendering of every number that reaches the model (brief I4).
//
// Fact packs contain "6h12m", never 6.2. Grounded-number rate is a project metric, and it
// requires that a number stated by the model traces back to a number the pack emitted.
//
// Everything here avoids NumberFormatter and locale entirely: identical input must produce
// byte-identical output on any machine (I10), and NumberFormatter is locale-sensitive.

import Foundation
import HealthDataKit

public enum ValueFormatter {
    /// Renders a metric value in its canonical unit, using the unit's natural human form.
    public static func render(_ value: Double, metric: HealthMetric) -> String {
        switch metric {
        case .sleepDuration:
            return duration(hours: value)
        case .exerciseTime:
            return "\(integer(value)) min"
        case .stepCount:
            return "\(integer(value)) steps"
        case .activeEnergy:
            return "\(integer(value)) kcal"
        case .restingHeartRate, .heartRate:
            return "\(decimal(value, places: 0)) bpm"
        case .heartRateVariabilitySDNN:
            return "\(decimal(value, places: 0)) ms"
        }
    }

    /// A signed delta, rendered in the same shape as the value it compares.
    public static func renderDelta(_ value: Double, metric: HealthMetric) -> String {
        let sign = value >= 0 ? "+" : "−"
        return sign + render(abs(value), metric: metric)
    }

    /// "6h12m" from 6.2 hours. Minutes are rounded, and 60 rounds up into the hour so
    /// "5h60m" can never be emitted.
    public static func duration(hours: Double) -> String {
        let totalMinutes = Int((hours * 60).rounded())
        let wholeHours = totalMinutes / 60
        let minutes = totalMinutes % 60
        return minutes == 0 ? "\(wholeHours)h" : "\(wholeHours)h\(minutes)m"
    }

    /// Thousands-separated integer, built by hand so it is locale-independent.
    public static func integer(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        let digits = String(abs(rounded))
        var grouped = ""
        for (offset, character) in digits.reversed().enumerated() {
            if offset > 0 && offset % 3 == 0 { grouped.append(",") }
            grouped.append(character)
        }
        return (rounded < 0 ? "-" : "") + String(grouped.reversed())
    }

    public static func decimal(_ value: Double, places: Int) -> String {
        String(format: "%.\(places)f", value)
    }

    public static func percent(_ value: Double) -> String {
        String(format: "%+.1f%%", value)
    }

    /// Coverage as whole percent: "6 of 7 days (86%)".
    public static func coverage(observed: Int, expected: Int) -> String {
        guard expected > 0 else { return "no days in window" }
        let percent = Int((Double(observed) / Double(expected) * 100).rounded())
        return "\(observed) of \(expected) days (\(percent)%)"
    }
}
