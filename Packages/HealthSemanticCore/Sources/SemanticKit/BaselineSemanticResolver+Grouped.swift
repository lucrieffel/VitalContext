// Reading a grouping question.
//
// "Over the last 56 days, compare my average resting heart rate on days following nights with
// less than 6 hours of sleep against days following nights with at least 7 hours."
//
// Four things have to come out of that: two measurements rather than one, which of them is
// being reported and which forms the groups, the groups themselves, and whether the two are
// paired on the same day. This is still a keyword resolver by design — the point of the
// baseline resolver is to be beatable — so these are keyword rules, with the places they would
// fail written down rather than discovered later.
//
// Until this existed, a grouping question resolved to `.value` over the DEFAULT seven days and
// answered with one overall average: the scorecard's "the semantic layer gave the model only
// one overall average, so the model could not answer".

import Foundation
import HealthDataKit

extension BaselineSemanticResolver {

    /// What a grouping question asks for, or nil when it is not one.
    struct GroupingRequest {
        let target: HealthMetric
        let spec: StratificationSpec
        let grain: PeriodGrain
        let metrics: [HealthMetric]
    }

    /// Phrases that make a question about one measurement GROUPED BY another, rather than about
    /// one measurement over a period.
    ///
    /// "compare" alone is not enough: "compare my steps with last month" is an ordinary
    /// two-period comparison. What marks a grouping question is a condition on days or weeks —
    /// "on days", "in weeks when", "between the third of weeks".
    static let groupingCues: [String] = [
        "on days", "on nights", "days when", "nights when", "days with", "nights with",
        "days following", "nights following", "in weeks", "weeks when", "weeks with",
        "third of weeks", "third of days", "thirds", "differ between", "difference between",
        "versus", "compared with days", "against days", "against nights"
    ]

    /// Cues that fix the grain outright. A named grain is honoured and never escalated, even
    /// over a year of data. (contract CTX-33)
    static let weekGrainCues = ["in weeks", "weeks when", "weeks with", "weekly", "third of weeks", "of weeks"]
    static let dayGrainCues = ["on days", "on nights", "days when", "nights when", "days with",
                               "nights with", "days following", "nights following", "third of days"]

    /// Reads a grouping question, or returns nil to leave the ordinary path alone.
    ///
    /// Which measurement is reported and which forms the groups is decided by where each sits
    /// relative to the CONDITION, not by the order they are named.
    ///
    /// A question usually states what it wants to know and then the condition — "compare my
    /// average resting heart rate | on days following nights with less than 6 hours of sleep" —
    /// so the measurement before the condition is the reported one. But it can lead with the
    /// condition instead: "On days I exercise, | what was my workout time?" Reading the first
    /// measurement named as the reported one gets that question exactly backwards, reporting
    /// exercise minutes grouped by workout time.
    ///
    /// So: the reported measurement is the first one BEFORE the condition begins; with none
    /// there, the question is condition-first and the measurement inside the condition is the
    /// grouping one, with the reported measurement following it.
    static func groupingRequest(
        in text: String,
        metrics: [(offset: Int, metric: HealthMetric)],
        windowDays: Int
    ) -> GroupingRequest? {
        guard metrics.count >= 2 else { return nil }
        // Where the condition starts: the earliest cue in the question.
        guard let conditionStart = groupingCues
            .compactMap({ text.range(of: $0).map { text.distance(from: text.startIndex, to: $0.lowerBound) } })
            .min() else { return nil }

        let before = metrics.filter { $0.offset < conditionStart }
        let after = metrics.filter { $0.offset >= conditionStart }

        let target: HealthMetric
        let grouping: HealthMetric
        if let reported = before.first {
            target = reported.metric
            guard let condition = after.first(where: { $0.metric != reported.metric })
                ?? before.dropFirst().first(where: { $0.metric != reported.metric }) else { return nil }
            grouping = condition.metric
        } else {
            // Condition-first. The measurement inside the condition groups; the one after it
            // is being reported.
            guard let condition = after.first,
                  let reported = after.first(where: { $0.metric != condition.metric }) else { return nil }
            grouping = condition.metric
            target = reported.metric
        }

        let grain = self.grain(in: text, windowDays: windowDays)
        let bands = self.bands(in: text, for: grouping)

        return GroupingRequest(
            target: target,
            spec: StratificationSpec(
                metric: grouping,
                buckets: bands.isEmpty ? 3 : bands.count,
                bands: bands,
                lagDays: lagDays(in: text)
            ),
            grain: grain,
            metrics: metrics.map(\.metric)
        )
    }

    // MARK: Weekdays against weekends (contract CTX-46)

    /// Words that name the weekday side of the split, and words that name the weekend side.
    ///
    /// Taken from `question_classes.json` -> `relationship.day_of_week_cues`, which lists them
    /// explicitly so the two sides are a closed set rather than a guess. A question needs one
    /// word from each side: "on weekends" alone is a question about weekends, not a comparison
    /// between them and anything else.
    static let weekdaySideCues = ["weekday", "weekdays", "workday", "workdays", "work days",
                                  "working days", "monday to friday", "rest of the week",
                                  "during the week"]
    static let weekendSideCues = ["weekend", "weekends", "saturdays and sundays",
                                  "saturday and sunday"]

    /// A question comparing one measurement across the calendar, or nil.
    ///
    /// One measurement, day grain, two groups, and no grouping series: `spec.metric` is set to
    /// the target because callers outside this package read it and would stop compiling if it
    /// were optional. They fetch that series and pass it as `grouping:`; the pack ignores it.
    ///
    /// `named` guards the inherited-metric case: "and on weekends?" as a follow-up inherits its
    /// measurement from the previous turn, and grouping an inherited measurement by the calendar
    /// is a shape this resolver has no cue for. It falls through to the ordinary path.
    static func dayOfWeekRequest(
        in text: String,
        metric: HealthMetric,
        named: Bool
    ) -> GroupingRequest? {
        guard named, namesDayOfWeekPair(in: text) else { return nil }

        return GroupingRequest(
            target: metric,
            spec: StratificationSpec(metric: metric, buckets: 2, dayOfWeek: true),
            // Always day grain: the groups are days of the calendar, so there is no weekly
            // figure to form and nothing to escalate. (CTX-46)
            grain: .day,
            metrics: [metric]
        )
    }

    /// One word from each side of the split, which is what makes the question a comparison.
    ///
    /// "On weekends" alone is a question about weekends, not about them against anything.
    /// (CTX-46, `day_of_week_cues.rule`)
    static func namesDayOfWeekPair(in text: String) -> Bool {
        weekdaySideCues.contains(where: { text.contains($0) })
            && weekendSideCues.contains(where: { text.contains($0) })
    }

    /// A day set the contract declines rather than builds. (CTX-46 `not_built`)
    ///
    /// Two or more named days of the week ("Mondays against Fridays"), or a question asking for
    /// every one of them. Checked only after the weekday/weekend pair has failed to match, so
    /// "Saturdays and Sundays" — which names two days and is the weekend side — never lands here.
    static func namesUnbuiltDaySet(in text: String) -> Bool {
        if text.contains("each day of the week") || text.contains("every day of the week")
            || text.contains("day of the week") || text.contains("by day of week") {
            return true
        }
        let dayNames = ["monday", "tuesday", "wednesday", "thursday", "friday",
                        "saturday", "sunday"]
        return dayNames.count(where: { text.contains($0) }) >= 2
    }

    /// Every cut-off the question states, counting repeats. (CTX-45 `two_conditions`)
    ///
    /// `bands(in:for:)` reads the FIRST occurrence of each bound cue, which is all a
    /// single-measurement question has. A question that names cut-offs on two measurements at
    /// once states more than the bands can hold, and comparing this count with the bands built
    /// is what catches it — without this, "at least 7 hours of sleep and at least 30 minutes of
    /// exercise" built two bands from the sleep cut-offs and dropped the exercise ones in
    /// silence.
    static func statedBoundCount(in text: String) -> Int {
        var total = 0
        for phrase in lowerBoundCues + upperBoundCues {
            var cursor = text.startIndex
            while let found = text.range(of: phrase, range: cursor..<text.endIndex) {
                let words = text[found.upperBound...].split(separator: " ").map(String.init)
                // A cue followed by a number, where the number is not a length of time. "Over
                // the last 182 days" states no cut-off, and neither does "over 182 days": the
                // contract is explicit that another number in the question never makes a band.
                if let first = words.first, quantity(first) != nil,
                   !Self.windowUnitWords.contains(words.dropFirst().first ?? "") {
                    total += 1
                }
                cursor = found.upperBound
            }
        }
        return total
    }

    /// Unit words that make a number a period rather than a cut-off. (CTX-45 `bands`)
    ///
    /// Not "hours" or "minutes", which is the distinction that matters: a window is counted in
    /// days, weeks and months, while a cut-off on a sleep or exercise measurement is counted in
    /// hours and minutes. "Over the last 182 days" and "at least 6 hours" both open with a
    /// bound cue and a number, and only the second one names a group.
    static let windowUnitWords: Set<String> = [
        "day", "days", "week", "weeks", "month", "months", "year", "years"
    ]

    /// The grain the question names, or the one its window implies. (CTX-33, CTX-07)
    static func grain(in text: String, windowDays: Int) -> PeriodGrain {
        if weekGrainCues.contains(where: { text.contains($0) }) { return .week }
        if dayGrainCues.contains(where: { text.contains($0) }) { return .day }
        // Fifteen weeks is the floor for grouping, so a window shorter than that cannot be
        // grouped by week at all. The window is never stretched to reach a grain.
        return windowDays >= 105 ? .week : .day
    }

    /// Whether the grouping measurement is read from a different day than the target.
    ///
    /// Sleep is dated by the morning it ends, so "resting heart rate on days following nights
    /// with little sleep" pairs a heart rate dated D with the sleep row dated D — the night
    /// before D IS the row dated D, and no offset is needed. The offset is needed the other way
    /// round: "sleep on nights following days with exercise" is the sleep dated D against the
    /// workout dated D-1.
    static func lagDays(in text: String) -> Int {
        let previousDay = ["nights following days", "night following a day", "previous day",
                           "day before", "preceding day", "on the previous"]
        return previousDay.contains(where: { text.contains($0) }) ? -1 : 0
    }

    // MARK: The groups a question names

    /// The bands a question states outright, ascending, in the grouping metric's canonical unit.
    ///
    /// Empty means no bands were stated and the periods are split into thirds instead.
    ///
    /// These bands do not partition the range: "less than 6 hours against at least 7 hours"
    /// leaves an hour between them, and that hour belongs to neither group. Each band is read
    /// separately and a gap between them is left as a gap. (see GroupBand)
    static func bands(in text: String, for metric: HealthMetric) -> [GroupBand] {
        var bounds: [(isLower: Bool, value: Double)] = []

        // "no recorded exercise", "with no workout": a band of exactly zero. Written as
        // [0, 1) rather than [0, 0] so a recorded zero is in it and a recorded 1 is not.
        let zeroPhrases = ["no recorded", "with no ", "zero "]
        let namesZero = zeroPhrases.contains { text.contains($0) }

        for (phrases, isLower) in [(lowerBoundCues, true), (upperBoundCues, false)] {
            for phrase in phrases {
                guard let value = firstQuantity(after: phrase, in: text, for: metric) else { continue }
                bounds.append((isLower: isLower, value: value))
            }
        }

        // Clock times, for a question that groups by bedtime: "after 5 a.m. versus before
        // 2 a.m.". Signed minutes from midnight, so 5 a.m. is 300 and 2 a.m. is 120.
        if metric == .sleepOnsetTime {
            if let after = clockMinutes(after: "after ", in: text) {
                bounds.append((isLower: true, value: after))
            }
            if let before = clockMinutes(after: "before ", in: text) {
                bounds.append((isLower: false, value: before))
            }
        }

        var bands: [GroupBand] = []
        if namesZero { bands.append(GroupBand(lower: 0, upper: 1)) }
        for bound in bounds {
            bands.append(bound.isLower ? GroupBand(lower: bound.value) : GroupBand(upper: bound.value))
        }

        // Ascending, by where each band starts. A band unbounded below sorts first.
        bands.sort { ($0.lower ?? -.greatestFiniteMagnitude) < ($1.lower ?? -.greatestFiniteMagnitude) }

        // One band is not a comparison, and more than three is not a shape this answers.
        guard (2...3).contains(bands.count) else { return [] }
        return bands
    }

    static let lowerBoundCues = ["at least ", "more than ", "over ", "at or above ", "above ",
                                 "greater than ", "or more "]
    static let upperBoundCues = ["less than ", "fewer than ", "under ", "below ", "shorter than "]

    /// The first number after `phrase`, converted into the metric's canonical unit.
    ///
    /// Reads the unit word that follows, because "6 hours of sleep" and "30 minutes of
    /// exercise" are both minutes once canonical but differ by sixty. A number with no unit
    /// word is taken as the metric's own unit, which is what "fewer than 4,000 steps" wants.
    static func firstQuantity(after phrase: String, in text: String, for metric: HealthMetric) -> Double? {
        guard let range = text.range(of: phrase) else { return nil }
        let tail = text[range.upperBound...]
        let words = tail.split(separator: " ").map(String.init)
        guard let first = words.first, let number = quantity(first) else { return nil }

        // "6 hours", "90 minutes", "8,000 steps"
        let unitWord = words.dropFirst().first ?? ""
        if unitWord.hasPrefix("hour") { return number * 60 }
        if unitWord.hasPrefix("minute") || unitWord.hasPrefix("min") { return number }
        return number
    }

    /// A number, tolerating thousands separators: "8,000" and "8000" are the same.
    static func quantity(_ word: String) -> Double? {
        let cleaned = word
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".?!:;)("))
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return Double(cleaned)
    }

    /// A clock time as SIGNED minutes from midnight, the form the dataset stores a bedtime in:
    /// 11 p.m. is -60, midnight is 0, 2 a.m. is 120, 5 a.m. is 300.
    static func clockMinutes(after phrase: String, in text: String) -> Double? {
        guard let range = text.range(of: phrase) else { return nil }
        let words = text[range.upperBound...].split(separator: " ").map(String.init)
        guard let first = words.first, let hour = quantity(first), hour >= 1, hour <= 12 else {
            return nil
        }
        // normalised() leaves periods alone, so the meridiem arrives as "a.m." or "am".
        let rest = words.dropFirst().joined(separator: " ")
        let isMorning = rest.hasPrefix("a.m") || rest.hasPrefix("am")
        let isEvening = rest.hasPrefix("p.m") || rest.hasPrefix("pm")
        guard isMorning || isEvening else { return nil }

        if isMorning { return hour == 12 ? 0 : hour * 60 }
        // An evening hour is before midnight, so it is negative; noon is +720.
        return hour == 12 ? 720 : (hour - 12) * 60
    }

    // MARK: Every measurement a question names

    /// The measurements named in the question, in the order they appear, without double counting.
    ///
    /// `matchMetric` returns on the first hit, which is right for a single-metric question and
    /// cannot see a second one. This masks each match out of the text before looking again, so
    /// "resting heart rate" does not also register as "heart rate", and sorts by position so
    /// the first measurement named comes first.
    static func matchMetrics(in text: String) -> [HealthMetric] {
        matchMetricsWithOffsets(in: text).map(\.metric)
    }

    /// The same, with each measurement's position, which is what decides the roles above.
    static func matchMetricsWithOffsets(in text: String) -> [(offset: Int, metric: HealthMetric)] {
        var remaining = Array(text)
        var found: [(offset: Int, metric: HealthMetric)] = []

        // Longest phrase first, as the synonym table is already sorted, so a longer phrase
        // claims its span before a shorter one can.
        for entry in metricSynonyms {
            let phrase = Array(entry.phrase)
            guard let start = indexOf(phrase, in: remaining) else { continue }
            if !found.contains(where: { $0.metric == entry.metric }) {
                found.append((offset: start, metric: entry.metric))
            }
            // Mask every occurrence, so a repeated phrase cannot be claimed twice.
            var cursor = start
            while let next = indexOf(phrase, in: remaining, from: cursor) {
                for index in next..<(next + phrase.count) { remaining[index] = "\u{0}" }
                cursor = next + phrase.count
            }
        }

        return found.sorted { $0.offset < $1.offset }
    }

    private static func indexOf(_ needle: [Character], in haystack: [Character], from: Int = 0) -> Int? {
        guard !needle.isEmpty, haystack.count >= needle.count else { return nil }
        let last = haystack.count - needle.count
        guard from <= last else { return nil }
        for start in from...last {
            var matched = true
            for offset in 0..<needle.count where haystack[start + offset] != needle[offset] {
                matched = false
                break
            }
            if matched { return start }
        }
        return nil
    }
}
