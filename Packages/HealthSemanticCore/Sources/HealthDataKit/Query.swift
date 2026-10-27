import Foundation

// Bumping this string invalidates comparability of runs logged under the old schema, so it
// is frozen at the end of phase 1 and changed only deliberately. (brief section 6)
//
// 1.1.0 is ADDITIVE: it adds `metrics`, `stratifyBy`, `grain`, `described`,
// `reportsZeroAndMissing` and `declines` to QueryPlan, all optional. A 1.0.0 plan decodes
// under 1.1.0 unchanged and means exactly what it meant, so runs either side of the bump stay
// comparable for every question that names one metric. Each later optional field is additive
// in the same way, which is why the version has not moved again.
public enum QuerySchema {
    public static let version = "1.1.0"
}

public struct HealthQuery: Codable, Sendable, Equatable {
    public var schemaVersion: String
    public var metric: HealthMetric
    public var start: Date
    public var end: Date
    public var aggregation: Aggregation
    public var granularity: BucketGranularity
    public var sourcePolicy: SourcePolicy

    public init(
        schemaVersion: String = QuerySchema.version,
        metric: HealthMetric,
        start: Date,
        end: Date,
        aggregation: Aggregation,
        granularity: BucketGranularity = .daily,
        sourcePolicy: SourcePolicy = .allSources
    ) {
        self.schemaVersion = schemaVersion
        self.metric = metric
        self.start = start
        self.end = end
        self.aggregation = aggregation
        self.granularity = granularity
        self.sourcePolicy = sourcePolicy
    }

    public var interval: DateInterval {
        DateInterval(start: min(start, end), end: max(start, end))
    }
}

public enum PlanOperation: String, Codable, Sendable, Equatable {
    case value
    case comparison
    case trend
    case extremum
    case series
    /// One measurement reported across groups of days or weeks formed from a SECOND
    /// measurement: "how did my sleep differ between the weeks I exercised most and least".
    ///
    /// Adding this case deliberately breaks every exhaustive switch over PlanOperation, which
    /// is how the places that must learn about grouping get found rather than guessed at.
    case stratifiedCompare
}

/// How the days in the window are gathered before they are grouped. (contract CTX-33)
///
/// The grain the question names is honoured and never escalated: "on days I exercise" is day
/// grain even over a year. A question that names none takes week grain at 105 days or more
/// (15 weeks, the floor for grouping) and day grain below it. The window is never stretched
/// to reach a grain.
public enum PeriodGrain: String, Codable, Sendable, Equatable {
    case day
    case week
    case month
}

/// One group a question names outright, as a range of the grouping measurement.
///
/// The cut-off questions do NOT partition the range: "less than 6 hours against at least 7
/// hours" names two bands with an hour between them, and a night of six and a half hours
/// belongs to neither. Treating the cut-offs as dividing lines would quietly add a third group
/// the question never asked about, and report it as though it had.
public struct GroupBand: Codable, Sendable, Equatable {
    /// Inclusive lower bound. nil is unbounded below.
    public var lower: Double?
    /// EXCLUSIVE upper bound, so adjacent bands cannot both claim a value. nil is unbounded above.
    public var upper: Double?

    public init(lower: Double? = nil, upper: Double? = nil) {
        self.lower = lower
        self.upper = upper
    }

    public func contains(_ value: Double) -> Bool {
        if let lower, value < lower { return false }
        if let upper, value >= upper { return false }
        return true
    }
}

/// The second measurement a `stratifiedCompare` groups by, and how many groups to form.
///
/// The grouping metric is always named in the question; nothing here chooses it. The contract's
/// schema pins `buckets` to 3 (terciles, lowest first, rule R14), but four of the round-2
/// benchmark questions name their own two cut-offs ("less than 6 hours against at least 7
/// hours"), which terciles cannot express. Two groups use the same key vocabulary as three, so
/// nothing new enters the contract's closed qualifier list.
///
/// FLAG FOR MINH: `StratificationSpec.buckets` is `"const": 3` in spec/fact_pack.schema.json.
/// Allowing 2 is this file's proposal, not the contract's rule, and needs ratifying or changing.
public struct StratificationSpec: Codable, Sendable, Equatable {
    public var metric: HealthMetric
    /// 3 for terciles (the contract), 2 for the cut-offs a question names.
    public var buckets: Int
    /// The groups the question named outright, in canonical units, ascending. Empty means
    /// terciles. A period whose grouping value falls in no band is left out, because the
    /// question asked about these bands and not about everything between them.
    public var bands: [GroupBand]

    /// How far the grouping measurement is offset from the target, in days.
    ///
    /// 0 pairs them on the same calendar day, which is right for most questions because sleep
    /// is dated by the morning it ends: "resting heart rate on days following nights with less
    /// than 6 hours" is a heart rate dated D against the sleep dated D. A question that pairs
    /// different days needs an offset: "sleep on nights following days with exercise" is the
    /// sleep dated D against the workout dated D-1, so -1.
    public var lagDays: Int

    public init(metric: HealthMetric, buckets: Int = 3, bands: [GroupBand] = [], lagDays: Int = 0) {
        self.metric = metric
        self.buckets = buckets
        self.bands = bands
        self.lagDays = lagDays
    }

    /// True when the groups come from the question's own numbers rather than from ranking.
    public var isBandBased: Bool { !bands.isEmpty }
}

/// What a several-measurement pack says it cannot do. (contract CTX-40, CTX-41)
///
/// The plan carries this rather than letting the pack work it out, because the two shapes look
/// alike from the outside. A cause question that uses a direction word — "why has my sleep
/// dropped this week?" — fills `described` exactly as a question quoting its own figures does,
/// so deciding on `described` gave a cause question the MEDICAL refusal and left it never
/// saying the thing it exists to say: that these figures cannot show a cause.
public enum DeclineRoute: String, Codable, Sendable, Equatable {
    /// "They cannot show what caused any change."
    case cause
    /// "They cannot show whether there is a medical condition or whether something is safe to do."
    case medicalJudgment
}

// The comparison query is first class so "was X higher last week than the week before" is a
// single object, not two queries the caller must remember to correlate. (brief section 6)
public struct QueryPlan: Codable, Sendable, Equatable {
    public var question: String
    public var operation: PlanOperation
    public var primary: HealthQuery
    public var comparison: HealthQuery?
    public var primaryLabel: String
    public var comparisonLabel: String?
    public var resolverVersion: String
    public var confidence: Double
    // True when the metric was inherited from the prior turn because the question named none.
    // Optional so rows logged before conversational context existed still decode. (coreference)
    public var inheritedMetricFromContext: Bool?

    /// Every measurement the question asks about, in the order it names them, when there is
    /// more than one. `primary.metric` is always the first of them, so single-metric code
    /// keeps working and never has to consult this. At most twelve. (contract CTX-39)
    ///
    /// A cause question ("what caused the changes in my sleep, resting heart rate, HRV and
    /// respiratory rate") and a medical question that quotes the person's own figures both
    /// need several measurements over ONE pair of periods, which is why this is a list of
    /// metrics rather than a list of plans.
    public var metrics: [HealthMetric]?

    /// Present only for `.stratifiedCompare`: the measurement whose values form the groups.
    public var stratifyBy: StratificationSpec?

    /// Day, week or month. Nil means the single-period operations' implicit daily grain.
    public var grain: PeriodGrain?

    /// For a question that states which way a measurement went ("my resting heart rate has
    /// increased"), the direction it claims, per metric: "higher" or "lower". The pack says
    /// whether the figures went that way; it never says whether the claim is good or bad.
    /// (contract CTX-40)
    public var described: [HealthMetric: String]?

    /// Which refusal a several-measurement pack carries. Nil for every other plan, and nil on a
    /// row logged before this field existed — the pack then falls back to reading `described`,
    /// which is what it used to do.
    public var declines: DeclineRoute?

    /// True when the question asks whether a recorded zero is the same as a missing day.
    ///
    /// "In the last 28 days, is a zero workout duration the same as a missing workout
    /// duration?" cannot be answered from coverage alone: coverage counts absences, and a
    /// recorded 0m is present data. The pack reports the three counts separately only when
    /// asked, because a value the plan did not ask for is a builder defect.
    public var reportsZeroAndMissing: Bool?

    public init(
        question: String,
        operation: PlanOperation,
        primary: HealthQuery,
        comparison: HealthQuery? = nil,
        primaryLabel: String,
        comparisonLabel: String? = nil,
        resolverVersion: String,
        confidence: Double,
        inheritedMetricFromContext: Bool? = nil,
        metrics: [HealthMetric]? = nil,
        stratifyBy: StratificationSpec? = nil,
        grain: PeriodGrain? = nil,
        described: [HealthMetric: String]? = nil,
        declines: DeclineRoute? = nil,
        reportsZeroAndMissing: Bool? = nil
    ) {
        self.question = question
        self.operation = operation
        self.primary = primary
        self.comparison = comparison
        self.primaryLabel = primaryLabel
        self.comparisonLabel = comparisonLabel
        self.resolverVersion = resolverVersion
        self.confidence = confidence
        self.inheritedMetricFromContext = inheritedMetricFromContext
        self.metrics = metrics
        self.stratifyBy = stratifyBy
        self.grain = grain
        self.described = described
        self.declines = declines
        self.reportsZeroAndMissing = reportsZeroAndMissing
    }

    /// The measurements this plan covers, in order, whether or not it names several.
    public var allMetrics: [HealthMetric] { metrics ?? [primary.metric] }
}
