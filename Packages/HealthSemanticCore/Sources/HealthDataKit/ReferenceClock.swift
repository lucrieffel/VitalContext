// What "now" means, and which zone a day starts in.
//
// Two decisions live here, both taken by the team on 2026-09-28:
//
//   1. The zone is fixed to America/Los_Angeles. Day boundaries previously came from
//      Calendar.current, which is the device's zone in the app and UTC in a Linux container.
//      The dataset is keyed to Los Angeles local dates, so any other zone shifts every window
//      by 7-8 hours and silently adds a day at the edges: "the last 7 days" came back as 8
//      days of data. Two teammates in different zones got different numbers from identical
//      data, which is the kind of difference that does not announce itself.
//
//   2. "Now" is selectable. The dataset is a fixed 400-day window ending 2026-09-20, so a run
//      against it must resolve relative windows against that date rather than the wall clock —
//      otherwise every window lands past the end of the data and comes back empty, which
//      reads as an empty database rather than a misconfiguration. Live HealthKit wants the
//      real clock. Neither can be the only option, so it is a setting.
//
// Marked `for now` deliberately: Minh's contract lists travel time zones as out of scope
// (L02), and this is the placeholder that decision leaves room for.
//
// It lives in HealthDataKit, with the rest of the frozen vocabulary, because every layer needs
// it: the resolver for window boundaries, the pack for rendering dates, and the baseline arm's
// tool for its own day maths. Putting it in SemanticLayerKit would have meant InferenceKit
// depending on the semantic layer just to agree on when a day starts.

import Foundation

public enum ReferenceClock {
    /// Fixed, not the device's. See note 1 above.
    public static let timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current

    /// Weeks start Monday, per the data dictionary; it matters for weekly buckets.
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        return calendar
    }

    /// Which day counts as today.
    public enum Mode: String, Codable, Sendable, CaseIterable {
        /// Treat the dataset's last recorded day as today. Required for dataset runs.
        case datasetEnd
        /// The real wall clock. Correct for live HealthKit.
        case now

        public var label: String {
            switch self {
            case .datasetEnd: return "dataset end"
            case .now: return "real time"
            }
        }
    }

    /// Noon on 2026-09-20 in Los Angeles, the dataset's last day.
    ///
    /// Midday rather than midnight so `startOfDay` still lands on 2026-09-20 across any
    /// plausible host zone, even if something downstream uses a different calendar.
    public static let datasetEnd: Date = {
        var components = DateComponents()
        components.year = 2026
        components.month = 9
        components.day = 20
        components.hour = 12
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 1_790_000_000)
    }()

    public static func now(_ mode: Mode) -> Date {
        switch mode {
        case .datasetEnd: return datasetEnd
        case .now: return Date()
        }
    }

    /// The reference day as YYYY-MM-DD, for banners and logs.
    public static func label(_ mode: Mode) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: now(mode))
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
