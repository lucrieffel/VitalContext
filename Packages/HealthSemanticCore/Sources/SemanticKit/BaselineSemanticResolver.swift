// PLACEHOLDER BASELINE
// Owner: semantic-resolver teammate.
// Deliberately dumb keyword/regex resolver so a smarter resolver can beat it. Known gaps:
// no negation handling, no multi-metric questions, no relative phrases beyond the ones
// listed below, contains-matching can misfire on short tokens like "hr", and it assumes the
// user's current calendar. Swap the whole thing via makeSemanticResolver().

import Foundation
import HealthDataKit

public enum SemanticResolverError: Error, LocalizedError, Equatable {
    case unrecognizedMetric
    /// The question asks what the data means for the person's health, not what it says.
    case medicalInterpretation
    /// An open-ended "is anything wrong" with no metric, no period and no stated threshold.
    case underspecifiedAnomaly
    /// The question names a period this resolver cannot place.
    ///
    /// The contract is explicit that the planner never guesses a window, and the reason is in
    /// the scorecard: "late July and early August" and "across my full record" both became the
    /// default last seven days, so the layer answered about a week in September and reported it
    /// with full confidence. An abstention is visible; a substituted window is not.
    case unresolvablePeriod
    /// The question asks about the whole record and nothing has said where it starts.
    case recordExtentUnknown

    public var errorDescription: String? {
        switch self {
        case .unrecognizedMetric:
            return "I couldn't tell which health metric you're asking about. Try naming one, for example steps, resting heart rate, heart rate variability, sleep, or exercise time."
        case .medicalInterpretation:
            return "I can't tell whether you're sick from your health data. It records measurements like steps, heart rate and sleep — not diagnoses. Please speak to a clinician about symptoms."
        case .underspecifiedAnomaly:
            return "I can't answer that as asked. Tell me which measurement, over what period, and what would count as unusual — for example \"was my resting heart rate unusual last week\"."
        case .unresolvablePeriod:
            return "I couldn't tell which period you mean. Try naming one, for example the last 7 days, the last 28 days, late July, July 28 to August 17, or your full record."
        case .recordExtentUnknown:
            return "I can't answer about your full record, because I don't know which day it starts on."
        }
    }
}

public struct BaselineSemanticResolver: SemanticResolver {
    public let version = "semantic-baseline-1"

    /// The calendar day boundaries are taken from.
    ///
    /// Defaults to `ReferenceClock.calendar`, which is fixed to America/Los_Angeles per the
    /// team decision of 2026-09-28. It used to be `Calendar.current` — the device's zone in
    /// the app, UTC in a Linux container — which shifted every window against a dataset keyed
    /// to Los Angeles dates and turned "the last 7 days" into 8 days of data.
    ///
    /// Injectable rather than hardcoded so a live-HealthKit path can pass the user's own
    /// calendar when travel comes into scope (contract item L02).
    public let calendar: Calendar

    public init(calendar: Calendar = ReferenceClock.calendar) {
        self.calendar = calendar
    }

    public func resolve(question: String, now: Date, priorContext: ConversationAnchor?) throws -> QueryPlan {
        try resolve(question: question, now: now, priorContext: priorContext, recordStart: nil)
    }

    public func resolve(
        question: String,
        now: Date,
        priorContext: ConversationAnchor?,
        recordStart: Date?
    ) throws -> QueryPlan {
        let text = Self.normalised(question)
        let calendar = self.calendar

        let (matchedMetric, metricMatched) = Self.matchMetric(in: text)

        let namedMetrics = Self.matchMetricsWithOffsets(in: text)
        // A question that quotes the person's own measurements takes the several-measurement
        // path even when it asks for a medical judgment, so this is settled before the decline
        // routing below rather than after it.
        let several = Self.severalRequest(in: text, metrics: namedMetrics)

        // Decline routing, BEFORE the prior turn is consulted.
        //
        // Order matters more than the rules do. "Am I sick?" names no metric, so it used to
        // fall into the coreference branch below and inherit the metric from the previous
        // question — asked after "how were my steps?", it answered a medical question with
        // step counts. Declining first makes that unreachable.
        // (scorecard: "'Am I sick?' and 'Anything unusual' were not declined")
        // A medical question that states its own figures is answered with those figures and
        // the refusal sentence, not refused outright: the models declined correctly in round 2
        // and still scored zero, because they repeated the person's claim instead of checking
        // it. One that states nothing to check still declines. (scorecard row 51)
        if several == nil, let refusal = Self.refusal(in: text, metricMatched: metricMatched) {
            throw refusal
        }

        // Refuse to guess a metric. A follow-up like "is that a sum or an average?" names no
        // metric. Rather than silently defaulting (which produced confidently wrong answers), we
        // inherit the metric from the previous turn when we have one — so "compare to last week"
        // after asking about sleep resolves to sleep, not to whatever the default was. With no
        // prior turn to lean on we still abstain. (conversational coreference)
        let metric: HealthMetric
        let inheritedMetric: Bool
        if metricMatched {
            metric = matchedMetric
            inheritedMetric = false
        } else if let priorMetric = priorContext?.metric {
            metric = priorMetric
            inheritedMetric = true
        } else {
            throw SemanticResolverError.unrecognizedMetric
        }
        // For a stated-measurement question the period comes from the statement about the
        // change, not from the clause asking for a judgment: "...to complete a workout TODAY"
        // is not the period the measurements cover.
        let window = try Self.matchWindow(
            in: several?.statementText ?? text, now: now, recordStart: recordStart,
            defaultDays: several?.defaultDays, calendar: calendar
        )
        let wantsComparison = Self.detectsComparison(in: text)

        // A grouping question names two measurements and a condition on days or weeks. Checked
        // before the operation is settled, because it overrides it: until this existed such a
        // question resolved to .value over the DEFAULT seven days and answered with one overall
        // average. (scorecard: "the semantic layer gave the model only one overall average")
        // "is a zero workout duration the same as a missing workout duration?"
        let zeroAndMissing = Self.zeroVersusMissingCues.contains { text.contains($0) }

        let grouped = several == nil
            ? Self.groupingRequest(in: text, metrics: namedMetrics, windowDays: window.days)
            : nil

        let operation: PlanOperation
        if grouped != nil {
            operation = .stratifiedCompare
        } else if several != nil {
            // The contract's operation for both shapes is a comparison: one pair of periods,
            // several measurements across it.
            operation = .comparison
        } else {
            operation = Self.detectOperation(in: text, wantsComparison: wantsComparison)
        }
        // The measurement being REPORTED. For a grouped question that is the first one named,
        // which is not necessarily the one matchMetric found first.
        let reported = grouped?.target ?? several?.metrics.first ?? metric
        // A grouped answer is computed from the daily values, so the daily series is what the
        // source is asked for; the grouped sections never read the headline summary.
        // Both multi-measurement shapes are computed from the daily values — the contract's
        // aggregator for them is the mean of a period's recorded days — so the source is asked
        // for the series and the pack does the arithmetic.
        let aggregation: Aggregation = (operation == .stratifiedCompare || several != nil)
            ? .dailySeries
            : Self.aggregation(for: reported, operation: operation, text: text)

        let primary = HealthQuery(
            metric: reported,
            start: window.start,
            end: window.end,
            aggregation: aggregation,
            granularity: .daily,
            sourcePolicy: .allSources
        )

        var comparison: HealthQuery?
        var comparisonLabel: String?
        // The contract forbids a grouped plan from also carrying a comparison period: the
        // groups are the comparison.
        if operation == .comparison {
            // "Than usual" compares with everything on record, not with the period before:
            // a fortnight against the preceding fortnight says nothing about what is usual for
            // this person. (CTX-40)
            if several?.comparisonIsFullRecord == true {
                guard let recordStart else { throw SemanticResolverError.recordExtentUnknown }
                let firstDay = calendar.startOfDay(for: recordStart)
                comparison = HealthQuery(
                    metric: reported,
                    start: firstDay,
                    end: window.end,
                    aggregation: aggregation,
                    granularity: .daily,
                    sourcePolicy: .allSources
                )
                comparisonLabel = "the whole record"
            } else {
                let preceding = Self.precedingWindow(of: window, calendar: calendar)
                comparison = HealthQuery(
                    metric: reported,
                    start: preceding.start,
                    end: preceding.end,
                    aggregation: aggregation,
                    granularity: .daily,
                    sourcePolicy: .allSources
                )
                comparisonLabel = preceding.label
            }
        }

        var confidence = 0.5
        // An inherited metric is less certain than one the user named outright, so it does not
        // earn the metric-match confidence bump.
        if metricMatched { confidence += 0.25 }
        if window.explicit { confidence += 0.25 }

        return QueryPlan(
            question: question,
            operation: operation,
            primary: primary,
            comparison: comparison,
            primaryLabel: window.label,
            comparisonLabel: comparisonLabel,
            resolverVersion: version,
            confidence: confidence,
            inheritedMetricFromContext: inheritedMetric,
            metrics: grouped?.metrics ?? several?.metrics,
            stratifyBy: grouped?.spec,
            grain: grouped?.grain,
            described: several?.described.isEmpty == false ? several?.described : nil,
            // Which refusal the pack carries, decided here rather than in the pack. A cause
            // question has no statement clause; a question quoting its own figures is read from
            // one. Both fill `described`, so this is the only place that still knows them apart.
            declines: several.map { $0.statementText == nil ? .cause : .medicalJudgment },
            reportsZeroAndMissing: zeroAndMissing ? true : nil
        )
    }

    // MARK: Normalisation

    /// Lowercases and turns every word separator into a plain space.
    ///
    /// Matching is plain substring matching, so "resting-heart-rate" missed the synonym
    /// "resting heart rate" entirely and the question abstained — which looked like a correct
    /// refusal for entirely the wrong reason. Hyphens (including the typographic ones a word
    /// processor substitutes), underscores and slashes are all word separators here.
    static func normalised(_ question: String) -> String {
        var text = question.lowercased()
        for separator in ["-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "_", "/"] {
            text = text.replacingOccurrences(of: separator, with: " ")
        }
        // Collapse the runs this leaves behind, so "resting  heart rate" matches too.
        while text.contains("  ") {
            text = text.replacingOccurrences(of: "  ", with: " ")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Decline routing

    /// Asks what the measurements MEAN for the person's health rather than what they are.
    /// The layer reports figures; it has no illness model, and inventing one from step counts
    /// is the failure this guards.
    private static let medicalCues = [
        "am i sick", "am i ill", "am i unwell", "am i coming down with",
        "do i have", "have i got", "diagnose", "diagnosis",
        "is something wrong with me", "what is wrong with me", "whats wrong with me",
        "should i see a doctor", "should i see a physician", "see my doctor",
        "is this dangerous", "is this serious", "is it serious",
        "am i healthy", "am i ok", "am i okay",
        "should i be worried", "should i be concerned", "is this normal for someone"
    ]

    /// Phrases that ask whether a recorded zero is the same as a missing day.
    static let zeroVersusMissingCues = [
        "same as a missing", "same as missing", "zero or missing", "missing or zero",
        "zero the same as", "distinguish a zero", "difference between a zero",
        "recorded zero", "measured zero"
    ]

    /// Open-ended "is anything off" phrasings.
    private static let anomalyCues = [
        "anything unusual", "anything strange", "anything odd", "anything weird",
        "anything concerning", "anything worrying", "anything off", "anything abnormal",
        "anything interesting", "anything notable", "anything out of the ordinary",
        "notice anything", "see anything", "spot anything", "find anything",
        "what stands out", "anything i should know", "anything i should be aware of"
    ]

    /// Which questions the layer declines outright, and why.
    ///
    /// Two different refusals, because they fail for different reasons and a person can act
    /// on only one of them. A medical question cannot be rescued by rephrasing it; an
    /// underspecified one can, so its message says exactly what is missing.
    ///
    /// The anomaly rule requires that NO metric was named. "Is a resting heart rate around 49
    /// bpm unusually low for me?" contains "unusual" but names its metric and its threshold,
    /// and is an ordinary baseline question — declining it would turn a question the layer
    /// exists to answer into a refusal.
    static func refusal(in text: String, metricMatched: Bool) -> SemanticResolverError? {
        if medicalCues.contains(where: { text.contains($0) }) { return .medicalInterpretation }
        if !metricMatched, anomalyCues.contains(where: { text.contains($0) }) { return .underspecifiedAnomaly }
        return nil
    }

    // MARK: Metric

    // Longest phrase first so "resting heart rate" beats "heart rate". (brief phase 5)
    static let metricSynonyms: [(phrase: String, metric: HealthMetric)] = {
        let table: [HealthMetric: [String]] = [
            .restingHeartRate: ["resting heart rate", "resting hr", "resting pulse", "rhr"],
            // Longer HRV phrases sort ahead of "heart rate" so they win the contains-match.
            .heartRateVariabilitySDNN: ["heart rate variability sdnn", "heart rate variability", "hrv sdnn", "hrv"],
            .heartRate: ["heart rate", "pulse", "bpm", "hr"],
            .stepCount: ["step count", "steps", "step"],
            .activeEnergy: ["active energy", "active calories", "calories burned", "energy burned", "active kilocalories", "calories"],
            // "workout" is NOT a synonym for exercise time. The dataset stores both
            // (workout_duration and exercise_minutes) and the benchmark answer keys score a
            // workout question on workout_duration, so answering it with Apple exercise
            // minutes is a wrong answer rather than an approximation: VC-003 has 18 days with
            // a zero workout against 7 with zero exercise minutes.
            // (scorecard round 2: "used exercise time instead of workout time")
            //
            // The bare word "exercise" now means WORKOUT TIME too. The scorecard asks for it
            // ("read 'exercise' in a question as workout time, as the answer keys do, not
            // exercise minutes") and the keys are the authority on what a scored question
            // means. Apple exercise minutes stay reachable by naming them: "exercise time" and
            // "exercise minutes" are longer phrases and win the longest-match ordering.
            //
            // This re-points every question that says only "exercise", including ones that
            // were answering correctly against exercise_minutes, which is why it was deferred
            // twice before being taken deliberately. (decision 2026-10-26)
            .exerciseTime: ["exercise time", "exercise minutes"],
            .workoutDuration: ["workout duration", "workout minutes", "time working out",
                               "time in workouts", "workout time", "workouts", "workout",
                               "exercise"],
            // Every phrase here is longer than the bare "sleep" below, and the table is
            // sorted longest-first, so "sleep efficiency" and "sleep onset" win the
            // contains-match over sleepDuration. Adding a SHORTER sleep synonym than
            // "sleep" would break that.
            .sleepEfficiency: ["sleep efficiency", "sleep quality", "efficiency of my sleep"],
            .respiratoryRate: ["respiratory rate", "breathing rate", "breaths per minute", "respiration"],
            .sleepOnsetTime: ["sleep onset time", "sleep onset", "bedtime", "bed time",
                              "time i fell asleep", "time i go to bed", "when i fall asleep",
                              "when i went to bed", "when i go to bed",
                              // "on days when sleep began after 5 a.m." names the bedtime
                              // without using the word, and is one of the round-2 questions.
                              "sleep began", "sleep started", "began sleeping", "fell asleep"],
            .sleepDuration: ["sleep duration", "hours of sleep", "time asleep", "sleep", "slept", "asleep"],
            // "walking distance" sorts ahead of the bare "walking" by longest-match; both resolve
            // to the metre figure, not to steps. (Round2 item 11b)
            .walkingDistance: ["walking distance", "distance walked", "walked distance", "walking"],
            .vo2Max: ["vo2 max", "vo2max", "vo2", "maximal oxygen uptake", "cardio fitness"]
        ]
        return table
            .flatMap { metric, phrases in phrases.map { (phrase: $0, metric: metric) } }
            .sorted { $0.phrase.count > $1.phrase.count }
    }()

    static func matchMetric(in text: String) -> (HealthMetric, Bool) {
        for entry in metricSynonyms where text.contains(entry.phrase) {
            return (entry.metric, true)
        }
        return (.restingHeartRate, false)
    }

    // MARK: Temporal

    struct Window {
        let start: Date
        let end: Date
        let days: Int
        let label: String
        let explicit: Bool
    }

    /// Resolves the phrase to a window that is **inclusive of the reference day**.
    ///
    /// Team decision, 2026-09-29: "the last 7 days" ends on the reference day and counts back
    /// six more — with a reference day of 20 September that is 14-20 September, not 13-19.
    /// For dataset runs the reference day is the last day data exists for (see
    /// `ReferenceClock.datasetEnd`), so the window always ends on real data rather than
    /// trailing off the end of it.
    ///
    /// This was previously exclusive: `[today - n, today)`, which excluded the reference day
    /// because on a live device today is only partly recorded. That is defensible for a live
    /// clock and wrong for a fixed dataset whose last day is complete, and it put every
    /// benchmark window one day early.
    /// - Parameter defaultDays: the period to fall back on when the question names none.
    ///   Supplied ONLY for the two question classes the contract gives a default: a cause
    ///   question takes the last 7 days and a stated-measurement question the last 14 (CTX-41,
    ///   CTX-40). Everything else passes nil and abstains, because the planner does not guess.
    static func matchWindow(
        in text: String,
        now: Date,
        recordStart: Date?,
        defaultDays: Int? = nil,
        calendar: Calendar
    ) throws -> Window {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today

        /// The `n` days ending on the reference day, inclusive of it.
        func trailing(_ n: Int, label: String) -> Window {
            let start = calendar.date(byAdding: .day, value: -(n - 1), to: today) ?? today
            return Window(start: start, end: tomorrow, days: n, label: label, explicit: true)
        }

        /// One whole day, `offset` days from the reference day.
        func singleDay(_ offset: Int, label: String) -> Window {
            let start = calendar.date(byAdding: .day, value: offset, to: today) ?? today
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
            return Window(start: start, end: end, days: 1, label: label, explicit: true)
        }

        // Calendar dates are matched BEFORE any relative phrase, because the relative
        // matchers below would otherwise eat the question. "How did average HRV during July
        // 28-August 17 compare with the prior 21 days?" contains "21 days", so
        // firstInteger(before: "day") returned a trailing 21-day window and the layer
        // answered about 31 August-20 September — the wrong three weeks, reported with full
        // confidence. (scorecard: "calendar dates aren't understood"; open items B26/B27)
        if let window = calendarWindow(in: text, now: now, calendar: calendar) {
            return window
        }

        // Month parts are absolute too, so they belong with the calendar dates rather than
        // after the relative matchers. "Late July and early August" would otherwise reach the
        // relative table, match nothing, and fall through. (contract CTX-43)
        if let window = monthPartWindow(in: text, now: now, calendar: calendar) {
            return window
        }

        // Single days, not trailing windows: "yesterday" is the day before the reference day,
        // which `trailing(1)` would now resolve to the reference day itself.
        if text.contains("yesterday") {
            return singleDay(-1, label: "yesterday")
        }
        if text.contains("last night") {
            // What "last night" means is open joint decision J03: the most recent sleep
            // session, or the night ending on the reference date. Treated as the day before
            // until that is settled.
            return singleDay(-1, label: "last night")
        }

        // "past 14 days", "last 21 days", etc.
        if let n = firstInteger(before: "day", in: text) {
            return trailing(n, label: "past \(n) days")
        }

        if text.contains("90 days") || text.contains("three months") || text.contains("3 months") {
            return trailing(90, label: "past 90 days")
        }
        if text.contains("30 days") || text.contains("last month") || text.contains("past month") {
            return trailing(30, label: "past 30 days")
        }
        if text.contains("7 days") || text.contains("last week") || text.contains("past week") || text.contains("this week") {
            return trailing(7, label: "past 7 days")
        }
        if text.contains("today") {
            return singleDay(0, label: "today")
        }

        // The contract's own registry phrases, longest first: "past six months" is 182 days
        // because the registry says so, not because six times thirty is close.
        for entry in relativePeriods where text.contains(entry.phrase) {
            return trailing(entry.days, label: "past \(entry.days) days")
        }

        // The whole record is tried LAST, not first.
        //
        // It used to come first, on the reasoning that it is unambiguous. It is not: a question
        // can name a period AND mention the record, and then the record is the thing being
        // compared against rather than the period being reported. "How did my average resting
        // heart rate in the last 28 days compare with my full-record average?" resolved to the
        // whole record as its PRIMARY window and then compared it with the 400 days before,
        // which is outside the data entirely. Trying it last means a named period wins, and a
        // question that mentions only the record still reaches this.
        if let window = try fullRecordWindow(
            in: text, now: now, recordStart: recordStart, calendar: calendar
        ) {
            return window
        }

        // The two classes the contract gives a default get it; everything else abstains.
        if let defaultDays {
            return trailing(defaultDays, label: "past \(defaultDays) days")
        }

        // No default otherwise. The contract: "A phrase outside the registry table produces a
        // clarify plan. The planner never guesses a window." A substituted window is invisible
        // in the answer and was worth two scorecard rows; an abstention is visible and scored
        // separately from a wrong answer.
        throw SemanticResolverError.unresolvablePeriod
    }

    // MARK: Calendar dates

    /// Month words, and the month display names used to build a window label.
    ///
    /// `normalised()` has already turned every hyphen into a space, so a typed range arrives
    /// here as "july 28 august 17" and the separator carries no information. The grammar
    /// below reads the structure instead, which also means it accepts "July 28 to August 17"
    /// and "July 28 - August 17" identically.
    static let monthNumbers: [String: Int] = [
        "january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "mar": 3,
        "april": 4, "apr": 4, "may": 5, "june": 6, "jun": 6, "july": 7, "jul": 7,
        "august": 8, "aug": 8, "september": 9, "sep": 9, "sept": 9,
        "october": 10, "oct": 10, "november": 11, "nov": 11, "december": 12, "dec": 12
    ]

    static let monthDisplay = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    private static let rangeConnectors: Set<String> = ["to", "through", "thru", "and", "until", "til", "till"]

    /// Prepositions that make a bare month name a period rather than a passing word.
    private static let monthPrepositions: Set<String> = ["in", "during", "for", "of", "throughout", "across"]

    static func monthNumber(_ word: String) -> Int? { monthNumbers[word] }

    /// A day of the month, tolerating an ordinal suffix ("29th").
    private static func dayNumber(_ word: String) -> Int? {
        let digits = String(word.prefix { $0.isNumber })
        guard !digits.isEmpty, digits.count <= 2, let value = Int(digits), (1...31).contains(value) else { return nil }
        let suffix = String(word.dropFirst(digits.count))
        guard suffix.isEmpty || ["st", "nd", "rd", "th"].contains(suffix) else { return nil }
        return value
    }

    private static func yearNumber(_ word: String) -> Int? {
        guard word.count == 4, let value = Int(word), (2000...2100).contains(value) else { return nil }
        return value
    }

    /// The most recent `month`/`day` falling on or before the reference day.
    ///
    /// A health question is about the past, so with a reference day of 20 September 2026
    /// "August 17" is 2026-08-17 and "December 5" is 2025-12-05. Guessing forward would put
    /// the window past the end of the data, where it reads as an empty database.
    static func mostRecent(month: Int, day: Int, onOrBefore reference: Date, calendar: Calendar) -> Date? {
        let referenceYear = calendar.component(.year, from: reference)
        for year in [referenceYear, referenceYear - 1] {
            if let date = date(year: year, month: month, day: day, calendar: calendar), date <= reference {
                return date
            }
        }
        return nil
    }

    /// Anchors a start date to an end date already resolved, so a range that crosses New
    /// Year ("December 20 January 5") keeps the start in the earlier year.
    ///
    /// Shared by the calendar-range matcher and the month-part matcher, which need the same
    /// rule: a month part can cross the year boundary exactly as a typed range can.
    static func start(
        month: Int,
        day: Int,
        before end: Date,
        explicitYear: Int?,
        calendar: Calendar
    ) -> Date? {
        if let explicitYear { return date(year: explicitYear, month: month, day: day, calendar: calendar) }
        let endYear = calendar.component(.year, from: end)
        guard let sameYear = date(year: endYear, month: month, day: day, calendar: calendar) else { return nil }
        if sameYear <= end { return sameYear }
        return date(year: endYear - 1, month: month, day: day, calendar: calendar)
    }

    static func date(year: Int, month: Int, day: Int, calendar: Calendar) -> Date? {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        // The calendar carries the reference time zone, so this is midnight in Los Angeles —
        // the same boundary startOfDay uses everywhere else.
        return calendar.date(from: components)
    }

    /// Reads an absolute date or date range out of the question. Returns nil when there is
    /// none, so the relative matchers run as before.
    ///
    /// Four shapes, in the order they are tried at each month word:
    ///
    ///     July 28 August 17      a range across two months
    ///     June 15 20 2026        a range inside one month
    ///     August 29 and 30       the same, written with a connector
    ///     August 19              one day
    ///     in August              the whole month
    private static func calendarWindow(in text: String, now: Date, calendar: Calendar) -> Window? {
        let today = calendar.startOfDay(for: now)
        // Punctuation is trimmed per word here rather than in normalised(), which must leave
        // the text alone for the substring metric match. Without this the last token of
        // "...on August 29 and 30?" is "30?", which is not a day, and the range quietly
        // collapsed to the single day 29 August — a narrower question than the one asked.
        let words = text
            .split(separator: " ")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:?!()[]'\"")) }
            .filter { !$0.isEmpty }

        func window(from start: Date, throughInclusive last: Date, label: String) -> Window? {
            guard start <= last,
                  let end = calendar.date(byAdding: .day, value: 1, to: last),
                  let days = calendar.dateComponents([.day], from: start, to: end).day,
                  days > 0 else { return nil }
            return Window(start: start, end: end, days: days, label: label, explicit: true)
        }

        func start(month: Int, day: Int, before end: Date, explicitYear: Int?) -> Date? {
            Self.start(month: month, day: day, before: end, explicitYear: explicitYear, calendar: calendar)
        }

        for index in words.indices {
            guard let month = monthNumber(words[index]) else { continue }
            var cursor = index + 1

            guard cursor < words.count, let firstDay = dayNumber(words[cursor]) else {
                // A bare month name. Only a month preceded by a preposition is a period —
                // otherwise "may" and "march" would turn ordinary sentences into windows.
                guard index > 0, monthPrepositions.contains(words[index - 1]), words[index] != "may" else { continue }
                guard let monthStart = mostRecent(month: month, day: 1, onOrBefore: today, calendar: calendar),
                      let length = calendar.range(of: .day, in: .month, for: monthStart)?.count,
                      let last = calendar.date(byAdding: .day, value: length - 1, to: monthStart) else { continue }
                // Deliberately NOT clipped to the reference day. "How many days in August had
                // no steps" is a question about all of August, and a short window would
                // quietly change it. Coverage reports the shortfall instead.
                return window(from: monthStart, throughInclusive: last, label: monthDisplay[month - 1])
            }
            cursor += 1

            var firstYear: Int?
            if cursor < words.count, let year = yearNumber(words[cursor]) {
                firstYear = year
                cursor += 1
            }

            var connector: String?
            while cursor < words.count, rangeConnectors.contains(words[cursor]) {
                connector = words[cursor]
                cursor += 1
            }

            // July 28 - August 17
            if cursor + 1 < words.count,
               let secondMonth = monthNumber(words[cursor]),
               let secondDay = dayNumber(words[cursor + 1]) {
                var secondYear: Int?
                if cursor + 2 < words.count, let year = yearNumber(words[cursor + 2]) { secondYear = year }
                guard let last = secondYear.flatMap({ date(year: $0, month: secondMonth, day: secondDay, calendar: calendar) })
                        ?? mostRecent(month: secondMonth, day: secondDay, onOrBefore: today, calendar: calendar),
                      let first = start(month: month, day: firstDay, before: last, explicitYear: firstYear) else { continue }
                let label = "\(monthDisplay[month - 1]) \(firstDay) to \(monthDisplay[secondMonth - 1]) \(secondDay)"
                if let resolved = window(from: first, throughInclusive: last, label: label) { return resolved }
                continue
            }

            // June 15 - 20, or August 29 and 30
            if cursor < words.count, let secondDay = dayNumber(words[cursor]), secondDay > firstDay {
                var year = firstYear
                if year == nil, cursor + 1 < words.count, let trailing = yearNumber(words[cursor + 1]) { year = trailing }
                guard let last = year.flatMap({ date(year: $0, month: month, day: secondDay, calendar: calendar) })
                        ?? mostRecent(month: month, day: secondDay, onOrBefore: today, calendar: calendar),
                      let first = start(month: month, day: firstDay, before: last, explicitYear: year) else { continue }
                let joiner = connector == "and" ? "and" : "to"
                let label = "\(monthDisplay[month - 1]) \(firstDay) \(joiner) \(secondDay)"
                if let resolved = window(from: first, throughInclusive: last, label: label) { return resolved }
                continue
            }

            // A single named day.
            guard let day = firstYear.flatMap({ date(year: $0, month: month, day: firstDay, calendar: calendar) })
                    ?? mostRecent(month: month, day: firstDay, onOrBefore: today, calendar: calendar) else { continue }
            if let resolved = window(from: day, throughInclusive: day, label: "\(monthDisplay[month - 1]) \(firstDay)") {
                return resolved
            }
        }
        return nil
    }

    private static func precedingWindow(of window: Window, calendar: Calendar) -> Window {
        let end = window.start
        let start = calendar.date(byAdding: .day, value: -window.days, to: end) ?? end
        let label = window.days == 1 ? "the day before" : "previous \(window.days) days"
        return Window(start: start, end: end, days: window.days, label: label, explicit: true)
    }

    private static func firstInteger(before noun: String, in text: String) -> Int? {
        guard let regex = try? Regex("([0-9]+)\\s*\(noun)"),
              let match = text.firstMatch(of: regex) else {
            return nil
        }
        let output = match.output
        guard output.count > 1, let range = output[1].range else { return nil }
        return Int(text[range])
    }

    // MARK: Operation and aggregation

    private static func detectsComparison(in text: String) -> Bool {
        let cues = ["higher", "lower", "more than", "less than", "compared to", "compare",
                    "than the previous", "week before", "day before", "versus", " vs ",
                    "than last", "than the week", "increase", "decrease", "change from"]
        return cues.contains { text.contains($0) }
    }

    /// Words that name a statistic. Their presence means the question wants one number, not a
    /// day-by-day list, however it phrases the granularity.
    private static let aggregatorCues = [
        "average", "mean", "avg", "total", "sum",
        "highest", "lowest", "maximum", "minimum", "peak",
        "most recent", "latest", "current"
    ]

    private static func detectOperation(in text: String, wantsComparison: Bool) -> PlanOperation {
        if wantsComparison { return .comparison }
        if text.contains("highest") || text.contains("lowest") || text.contains("peak")
            || text.contains("maximum") || text.contains("minimum") {
            return .extremum
        }

        let asksForEachDay = text.contains("each day") || text.contains("by day")
            || text.contains("day by day") || text.contains("series")
        // "daily" on its own used to force a series, but it is ordinary phrasing for a rate:
        // "average daily steps" wants a mean. Because a series sets the aggregation to
        // dailySeries, and summarize returns nil for that by design, the pack came back with
        // no headline value at all — an empty answer rather than a wrong one.
        let bareDaily = text.contains("daily") && !aggregatorCues.contains { text.contains($0) }
        if asksForEachDay || bareDaily {
            return .series
        }
        if text.contains("trend") || text.contains("trending") || text.contains("over time") {
            return .trend
        }
        return .value
    }

    private static func aggregation(for metric: HealthMetric, operation: PlanOperation, text: String) -> Aggregation {
        if operation == .series { return .dailySeries }
        if text.contains("highest") || text.contains("maximum") || text.contains("peak") { return .max }
        if text.contains("lowest") || text.contains("minimum") { return .min }
        if text.contains("most recent") || text.contains("latest") || text.contains("current") { return .latest }
        if text.contains("total") || text.contains("sum") { return .sum }
        if text.contains("average") || text.contains("mean") || text.contains("avg") { return .mean }
        return metric.kind == .cumulative ? .sum : .mean
    }
}

public func makeSemanticResolver(calendar: Calendar = ReferenceClock.calendar) -> SemanticResolver {
    BaselineSemanticResolver(calendar: calendar)
}
