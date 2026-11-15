import Testing
import Foundation
@testable import SemanticLayerKit
import HealthDataKit
import SemanticKit
import SyntheticSource

// MARK: - Fixtures

/// 2026-09-20, the dataset's reference date, at noon UTC.
private let referenceDate = Date(timeIntervalSince1970: 1_789_819_200)

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
    calendar.firstWeekday = 2
    return calendar
}()

private func buckets(days: Int, from start: Date = referenceDate, values: (Int) -> Double?) -> [MetricBucket] {
    (0..<days).map { offset in
        let dayStart = utc.startOfDay(for: start).addingTimeInterval(Double(offset) * 86_400)
        return MetricBucket(
            start: dayStart,
            end: dayStart.addingTimeInterval(86_400),
            value: values(offset),
            sampleCount: values(offset) == nil ? 0 : 5,
            sourceNames: values(offset) == nil ? [] : ["Apple Watch"]
        )
    }
}

private func result(
    metric: HealthMetric = .sleepDuration,
    buckets list: [MetricBucket],
    summary: Double? = nil
) -> HealthResult {
    let observed = list.compactMap(\.value)
    let start = list.first?.start ?? referenceDate
    let end = list.last?.end ?? referenceDate.addingTimeInterval(86_400)
    return HealthResult(
        metric: metric,
        unit: metric.canonicalUnit,
        interval: DateInterval(start: start, end: end),
        summary: summary ?? (observed.isEmpty ? nil : observed.reduce(0, +) / Double(observed.count)),
        buckets: list,
        coverage: Coverage(
            expectedBuckets: list.count,
            observedBuckets: observed.count,
            missingDates: list.filter { $0.value == nil }.map(\.start)
        ),
        sourceNames: observed.isEmpty ? [] : ["Apple Watch"],
        appliedNormalizationRules: ["gapDetection"]
    )
}

private func plan(
    metric: HealthMetric = .sleepDuration,
    operation: PlanOperation = .value,
    aggregation: Aggregation = .mean,
    comparison: Bool = false
) -> QueryPlan {
    let start = utc.startOfDay(for: referenceDate)
    let primary = HealthQuery(
        metric: metric,
        start: start,
        end: start.addingTimeInterval(20 * 86_400),
        aggregation: aggregation
    )
    return QueryPlan(
        question: "how did I sleep?",
        operation: operation,
        primary: primary,
        comparison: comparison ? primary : nil,
        primaryLabel: "past 20 days",
        comparisonLabel: comparison ? "previous 20 days" : nil,
        resolverVersion: "test",
        confidence: 1.0
    )
}

private func makeBuilder(_ config: LayerConfig) -> FactPackBuilder {
    FactPackBuilder(config: config, calendar: utc)
}

private func defaultConfig(
    representation: LayerConfig.Representation = .full,
    ablation: [SectionName] = [],
    coverageGating: Bool = true,
    budget: Int? = nil
) -> LayerConfig {
    LayerConfig(
        representation: representation,
        coverageGating: coverageGating,
        ablation: ablation,
        tokenBudgetOverride: budget,
        referenceDate: referenceDate
    )
}

// MARK: - Factory wiring

@Suite("ContextStrategy wiring")
struct ContextStrategyWiringTests {
    @Test("the factory resolves .factPack to the fact-pack builder")
    func factoryReturnsFactPackBuilder() {
        #expect(makeContextBuilder(.factPack) is FactPackContextBuilder)
        #expect(makeContextBuilder(.factPack).strategy == .factPack)
    }

    @Test("the three existing arms are untouched by the new case")
    func existingArmsAreUnchanged() {
        #expect(makeContextBuilder(.raw).strategy == .raw)
        #expect(makeContextBuilder(.aggregated).strategy == .aggregated)
        #expect(makeContextBuilder(.semantic).strategy == .semantic)
        #expect(!(makeContextBuilder(.semantic) is FactPackContextBuilder))
    }

    @Test("the fact-pack arm renders differently from the semantic arm")
    func armsProduceDifferentContext() async throws {
        let resolver = makeSemanticResolver()
        let queryPlan = try resolver.resolve(question: "resting heart rate last week", now: referenceDate)
        let data = try await makeSyntheticSource(seed: 11).query(queryPlan.primary, flags: .default)

        let semantic = makeContextBuilder(.semantic).build(plan: queryPlan, primary: data, comparison: nil)
        let factPack = makeContextBuilder(.factPack).build(plan: queryPlan, primary: data, comparison: nil)

        #expect(semantic.text != factPack.text)
        #expect(semantic.strategy != factPack.strategy)
    }
}

// MARK: - Rounding and formatting (contract §3, §4, §5)

@Suite("ValueFormatter")
struct ValueFormatterTests {
    @Test("rounding is half away from zero, per the contract's test vectors")
    func roundingVectors() {
        #expect(ValueFormatter.decimal(15.549999999999999, places: 1) == "15.5")
        #expect(ValueFormatter.decimal(61.55, places: 1) == "61.6")   // String(format:) gives 61.5
        #expect(ValueFormatter.whole(42.5) == 43)                      // banker's rounding gives 42
        #expect(ValueFormatter.whole(-42.5) == -43)                    // away from zero, both ways
    }

    @Test("durations zero-pad the minutes and never emit 60")
    func durationVectors() {
        #expect(ValueFormatter.duration(minutes: 372) == "6h12m")
        #expect(ValueFormatter.duration(minutes: 64) == "1h04m")
        #expect(ValueFormatter.duration(minutes: 420) == "7h00m")
        #expect(ValueFormatter.duration(minutes: 45) == "45m")
        #expect(ValueFormatter.duration(minutes: 0) == "0m")
        #expect(ValueFormatter.duration(minutes: 474.1667) == "7h54m")
        // The whole quantity rounds first and is then split: never 5h60m.
        #expect(ValueFormatter.duration(minutes: 359.6) == "6h00m")
    }

    @Test("per-unit rendering follows the contract")
    func unitVectors() {
        #expect(ValueFormatter.render(9412, metric: .stepCount) == "9,412")
        #expect(ValueFormatter.render(6388.9032, metric: .stepCount) == "6,389")
        #expect(ValueFormatter.render(71.9286, metric: .restingHeartRate) == "71.9 bpm")
        #expect(ValueFormatter.render(49.4, metric: .heartRate) == "49.4 bpm")
        #expect(ValueFormatter.render(42.4, metric: .heartRateVariabilitySDNN) == "42 ms")
        #expect(ValueFormatter.render(612.4, metric: .activeEnergy) == "612 kcal")
        #expect(ValueFormatter.render(1240, metric: .activeEnergy) == "1,240 kcal")
    }

    @Test("a delta uses an ASCII sign, never U+2212")
    func deltaSignIsAscii() {
        let rendered = ValueFormatter.delta(-66, metric: .sleepDuration)
        #expect(rendered == "-1h06m")
        #expect(!rendered.contains("\u{2212}"))
        #expect(ValueFormatter.delta(10.3607, metric: .restingHeartRate) == "+10.4 bpm")
    }

    @Test("a delta below the metric's precision renders words, not +0")
    func subPrecisionDelta() {
        // "+0m" beside the word "higher" hands the model a contradiction.
        #expect(ValueFormatter.delta(0.2, metric: .sleepDuration) == "less than a minute")
        #expect(ValueFormatter.delta(0, metric: .sleepDuration) == "no change")
    }

    @Test("z never renders as -0.0")
    func zScoreNeverNegativeZero() {
        #expect(ValueFormatter.zScore(-0.01) == "0.0")
        #expect(ValueFormatter.zScore(1.0992) == "+1.1")
    }

    @Test("dates render with the year only when it differs from the reference year")
    func dateRendering() {
        let day = utc.date(from: DateComponents(year: 2026, month: 9, day: 7))!
        let older = utc.date(from: DateComponents(year: 2025, month: 8, day: 31))!
        #expect(ValueFormatter.day(day, calendar: utc, referenceYear: 2026) == "7 September")
        #expect(ValueFormatter.day(older, calendar: utc, referenceYear: 2026) == "31 August 2025")
    }
}

// MARK: - Metric ids and canonical units

@Suite("MetricID")
struct MetricIDTests {
    @Test("ids match the contract's snake_case vocabulary")
    func ids() {
        #expect(MetricID.id(for: .sleepDuration) == "sleep_duration")
        #expect(MetricID.id(for: .heartRateVariabilitySDNN) == "hrv_sdnn")
        #expect(MetricID.id(for: .exerciseTime) == "exercise_minutes")
    }

    @Test("sleep converts to the contract's canonical minutes")
    func sleepIsCanonicalisedToMinutes() {
        // The pipeline carries hours; the mirror must hold minutes.
        #expect(MetricID.canonical(7.9, for: .sleepDuration) == 474.0)
        #expect(MetricID.canonical(9412, for: .stepCount) == 9412)
    }

    @Test("sleep is counted in nights, everything else in days")
    func countNouns() {
        #expect(MetricID.countNoun(for: .sleepDuration) == "nights")
        #expect(MetricID.countNoun(for: .stepCount) == "days")
    }
}

// MARK: - LayerConfig

@Suite("LayerConfig")
struct LayerConfigTests {
    @Test("the hash is stable across separate encodings and distinguishes configs")
    func hashBehaviour() {
        #expect(defaultConfig().hash == defaultConfig().hash)
        #expect(defaultConfig().hash.count == 16)
        #expect(defaultConfig().hash != defaultConfig(ablation: [.baseline]).hash)
    }

    @Test("token budget comes from the intent, not a single global number")
    func perIntentBudgets() {
        #expect(PackIntent.measurement.tokenBudget == 300)
        #expect(PackIntent.dataQuality.tokenBudget == 300)
        #expect(PackIntent.relationship.tokenBudget == 350)
        #expect(PackIntent.clarify.tokenBudget == 120)
        #expect(PackIntent.refuse.tokenBudget == 80)
    }

    @Test("a section the operation requires is allowed in every arm")
    func requiredSectionsAlwaysAllowed() {
        // A3 drops baselines and provenance, but a comparison question still needs comparison.
        let a3 = LayerConfig(representation: .semantic, includeComparison: false, referenceDate: referenceDate)
        #expect(a3.allows(.comparison, operation: .comparison))
        #expect(!a3.allows(.comparison, operation: .value))
    }

    @Test("an ablation cannot switch off a required section")
    func ablationCannotRemoveTheAnswer() {
        let config = defaultConfig(ablation: [.comparison])
        #expect(config.allows(.comparison, operation: .comparison))
        #expect(!config.allows(.comparison, operation: .value))
    }

    @Test("the degraded arm removes comparison and baseline evidence")
    func degradedArm() throws {
        let degraded = try #require(LayerConfig.arm("DEGRADED", referenceDate: referenceDate))
        #expect(degraded.degradedContext)
        #expect(degraded.trendFloorOverride == 4)
        #expect(!degraded.allows(.baseline, operation: .value))
        #expect(!degraded.allows(.comparison, operation: .value))
    }
}

// MARK: - Baseline

@Suite("Baseline")
struct BaselineTests {
    @Test("mad is unscaled and scaledMAD is derived from it")
    func madIsUnscaled() throws {
        let baseline = try #require(Baseline.build(from: (0..<20).map { 7.0 + Double($0 % 3) }))
        #expect(abs(baseline.scaledMAD - 1.4826 * baseline.mad) < 1e-9)
        #expect(baseline.mad < baseline.scaledMAD)
    }

    @Test("a single 10σ outlier shifts the baseline by under 5%")
    func medianResistsOutlier() throws {
        let clean = (0..<30).map { 7.0 + Double($0 % 3) * 0.1 }
        var contaminated = clean
        contaminated[15] = 70.0   // a watch left on the nightstand

        let a = try #require(Baseline.build(from: clean))
        let b = try #require(Baseline.build(from: contaminated))
        #expect(abs(b.median - a.median) / a.median < 0.05)
    }

    @Test("returns nil below the minimum observation count")
    func requiresEnoughObservations() {
        #expect(Baseline.build(from: Array(repeating: 7.0, count: 13)) == nil)
        #expect(Baseline.build(from: Array(repeating: 7.0, count: 14)) != nil)
    }

    @Test("a flat series has no z-score rather than an infinite one")
    func flatSeriesHasNoZScore() throws {
        let baseline = try #require(Baseline.build(from: Array(repeating: 7.0, count: 20)))
        #expect(baseline.zScore(for: 9.0) == nil)
    }
}

// MARK: - Trend

@Suite("Trend")
struct TrendTests {
    private func series(_ count: Int, _ value: (Int) -> Double) -> [(date: Date, value: Double)] {
        (0..<count).map { (date: referenceDate.addingTimeInterval(Double($0) * 86_400), value: value($0)) }
    }

    @Test("Theil–Sen recovers a known slope")
    func recoversKnownSlope() throws {
        let trend = try #require(Trend.build(from: series(20) { 8.0 - 0.05 * Double($0) }))
        #expect(abs(trend.slopePerDay - (-0.05)) < 0.001)
        #expect(trend.direction == .decreased)
    }

    @Test("a few contaminated days do not flip the direction")
    func resistsOutliers() throws {
        var observations = series(20) { 8.0 - 0.05 * Double($0) }
        observations[3].value = 40
        observations[4].value = 40
        #expect(try #require(Trend.build(from: observations)).direction == .decreased)
    }

    @Test("the degraded arm's lower floor admits a shorter series")
    func floorOverride() {
        let short = series(4) { Double($0) }
        #expect(Trend.build(from: short) == nil)
        #expect(Trend.build(from: short, minimumObservations: 4) != nil)
    }
}

// MARK: - FactPack

@Suite("FactPack")
struct FactPackTests {
    private func twentyGoodNights() -> HealthResult {
        result(buckets: buckets(days: 20) { 7.0 + Double($0 % 4) * 0.25 })
    }

    /// 28 recorded days, the window the baseline must come from.
    private func baselineWindow() -> HealthResult {
        result(buckets: buckets(days: 28, from: referenceDate.addingTimeInterval(-40 * 86_400)) { 7.0 + Double($0 % 5) * 0.1 })
    }

    @Test("section token counts sum to the pack total")
    func tokensSum() {
        let pack = makeBuilder(defaultConfig()).build(plan: plan(), primary: twentyGoodNights(), comparison: nil)
        #expect(pack.sections.reduce(0) { $0 + $1.tokenCount } == pack.totalTokens)
        #expect(pack.totalTokens > 0)
    }

    @Test("values are keyed <metric_id>.<qualifier> with no section prefix")
    func valueNaming() {
        let pack = makeBuilder(defaultConfig()).build(plan: plan(), primary: twentyGoodNights(), comparison: nil)
        #expect(pack.allValues["sleep_duration.current"] != nil)
        #expect(pack.allValues["sleep_duration.n_days"] != nil)
        #expect(pack.allValues["primary.headline"] == nil, "the section prefix must be gone")
    }

    @Test("the mirror holds canonical units, so sleep is minutes not hours")
    func mirrorIsCanonical() throws {
        let pack = makeBuilder(defaultConfig()).build(plan: plan(), primary: twentyGoodNights(), comparison: nil)
        let current = try #require(pack.statedValues["sleep_duration.current"])
        #expect(current > 400 && current < 500, "expected minutes, got \(current)")
    }

    @Test("the count of empty days is emitted, and named when the window is short")
    func emptyDayCountIsEmitted() throws {
        // A question can ask for this directly ("how many nights have no recorded sleep?"),
        // and a number the model has to subtract for itself is one it can get wrong.
        let data = result(buckets: buckets(days: 28) { $0 == 3 || $0 == 11 ? nil : 7.0 })
        let pack = makeBuilder(defaultConfig()).build(plan: plan(), primary: data, comparison: nil)

        #expect(try #require(pack.allValues["sleep_duration.n_days_empty"]) == 2)
        #expect(pack.allDates["sleep_duration.missing1"] != nil)
        #expect(pack.allDates["sleep_duration.missing2"] != nil)
        // The stated count must be grounded in the mirror.
        let report = GroundingVerifier().verify(text: "Two nights are missing: 2 of them.", against: pack)
        #expect(report.passed, "ungrounded: \(report.ungrounded)")
    }

    @Test("a fully recorded window emits a zero empty count and says nothing about it")
    func noEmptyDays() throws {
        let pack = makeBuilder(defaultConfig()).build(
            plan: plan(), primary: result(buckets: buckets(days: 20) { _ in 7.0 }), comparison: nil
        )
        #expect(try #require(pack.allValues["sleep_duration.n_days_empty"]) == 0)
        #expect(!pack.rendered.contains("There is no"))
    }

    @Test("a daily-series plan with data states its days, not that there is no data")
    func dailySeriesIsNotReportedAsNoData() throws {
        // "What were my steps each day last week?" plans `.dailySeries`, and headlineValue is
        // nil for every aggregation but `.mean`. A nil headline was taken for an empty window,
        // so in A3 and A4 a fully recorded window came back as "There is no time asleep data"
        // — the days the question asked for, reported as missing.
        var data = result(buckets: buckets(days: 20) { 7.0 + Double($0 % 3) * 0.5 })
        data.summary = nil
        let pack = makeBuilder(defaultConfig()).build(
            plan: plan(operation: .series, aggregation: .dailySeries),
            primary: data,
            comparison: nil
        )

        let primary = try #require(pack.section(.primary))
        #expect(primary.content.contains("There is no") == false)
        #expect(primary.values["sleep_duration.day1"] != nil)
        #expect(primary.values["sleep_duration.day20"] != nil)
        #expect(primary.dates["sleep_duration.day1"] != nil, "every row's date is mirrored")
        // The rows carry twenty figures, so grounding has to cover all of them.
        let report = GroundingVerifier().verify(text: primary.content, against: pack)
        #expect(report.ungrounded.isEmpty, "ungrounded: \(report.ungrounded)")
    }

    @Test("a window with nothing recorded still says so plainly")
    func anEmptyWindowStillSaysThereIsNoData() throws {
        var data = result(buckets: buckets(days: 20) { _ in nil })
        data.summary = nil
        let pack = makeBuilder(defaultConfig()).build(
            plan: plan(operation: .series, aggregation: .dailySeries),
            primary: data,
            comparison: nil
        )
        let primary = try #require(pack.section(.primary))
        #expect(primary.content.hasPrefix("There is no"))
        #expect(primary.content.contains("data for past 20 days"))
    }

    @Test("a bedtime gets its difference in minutes and no percentage")
    func aBedtimeHasNoPercentChange() throws {
        // sleep_onset_time is SIGNED minutes from midnight, so 11pm is -60. `delta / prior`
        // then flipped the sign: half an hour later than 11pm came out as "-50.0%" beside a
        // sentence saying "+30m, higher". And the several-measurement path divided by
        // abs(prior), so the same question answered two ways gave two different percentages.
        // A percentage of a time of day has no zero to be a proportion of, so it is not given.
        let current = result(metric: .sleepOnsetTime, buckets: buckets(days: 20) { _ in -30 }, summary: -30)
        let prior = result(metric: .sleepOnsetTime, buckets: buckets(days: 20) { _ in -60 }, summary: -60)
        let pack = makeBuilder(defaultConfig()).build(
            plan: plan(metric: .sleepOnsetTime, operation: .comparison, comparison: true),
            primary: current,
            comparison: prior
        )

        let comparison = try #require(pack.section(.comparison))
        #expect(comparison.content.contains("+30m"), "the difference in minutes is the answer")
        #expect(comparison.content.contains("There is no percent change because a bedtime is a time of day."))
        #expect(comparison.values["sleep_onset_time.delta_pct"] == nil)
        #expect(comparison.content.contains("%") == false, "no percentage at all, of either sign")
    }

    @Test("a percent change keeps the sign of the difference, not of the earlier figure")
    func percentChangeTakesTheMagnitudeOfThePrior() throws {
        // The two builders disagreed: one divided by the signed prior, the other by its
        // magnitude. They agree now, on the magnitude, so the percentage can never contradict
        // the direction word beside it.
        let current = result(buckets: buckets(days: 20) { _ in 8.0 }, summary: 8.0)
        let prior = result(buckets: buckets(days: 20) { _ in 7.0 }, summary: 7.0)
        let pack = makeBuilder(defaultConfig()).build(
            plan: plan(operation: .comparison, comparison: true),
            primary: current,
            comparison: prior
        )
        let percent = try #require(pack.statedValues["sleep_duration.delta_pct"])
        #expect(abs(percent - (60.0 / 420.0) * 100) < 0.001, "an hour more on seven hours")
        #expect(percent > 0, "more sleep is a positive percentage")
    }

    @Test("every date stated has an entry in the dates mirror")
    func datesAreMirrored() {
        let pack = makeBuilder(defaultConfig()).build(plan: plan(), primary: twentyGoodNights(), comparison: nil)
        #expect(pack.allDates["sleep_duration.period_from"] != nil)
        #expect(pack.allDates["sleep_duration.period_to"] != nil)
    }

    @Test("sections are added in render order")
    func renderOrder() {
        let pack = makeBuilder(defaultConfig()).build(
            plan: plan(operation: .comparison, comparison: true),
            primary: result(buckets: buckets(days: 20) { $0 % 7 == 0 ? nil : 7.0 }),
            comparison: twentyGoodNights(),
            baseline: baselineWindow()
        )
        let order = SectionName.allCases
        let positions = pack.sections.map { order.firstIndex(of: $0.name) ?? 0 }
        #expect(positions == positions.sorted(), "sections out of contract order: \(pack.sections.map(\.name))")
    }

    // Retargeted from provenance to comparison in round 4. Provenance can no longer be the
    // subject of an ablation test, because CTX-12 means it never fires in this build: its only
    // triggers are `operationIsSourceBreakdown`, an operation the layer does not have, and
    // `reconciliationChangedValue`, which the contract itself says "never fires" on a watch-only
    // dataset. It used to fire on every pack, which is what made it a convenient subject.
    // (item 10)
    //
    // The property under test is unchanged and is the one worth keeping: switching a section off
    // removes exactly its tokens from the total, so an ablation arm measures the missing
    // evidence rather than an accounting error.
    @Test("disabling a section reduces the total by exactly its token count")
    func ablationIsExact() throws {
        // Coverage, which fires on this fixture because a sixth of its days have no value, and
        // which is conditional and ablatable. Not comparison: that is REQUIRED for a compare
        // (`required_by_operation`), so ablation correctly cannot remove it.
        func pack(ablating: [SectionName] = []) -> FactPack {
            makeBuilder(defaultConfig(ablation: ablating)).build(
                plan: plan(),
                primary: result(buckets: buckets(days: 20) { $0 % 6 == 0 ? nil : 7.2 }),
                comparison: nil
            )
        }
        let withIt = pack()
        let section = try #require(withIt.section(.coverage))
        let without = pack(ablating: [.coverage])

        #expect(without.section(.coverage) == nil)
        #expect(without.totalTokens == withIt.totalTokens - section.tokenCount)
        #expect(without.sectionStatus["coverage"] == .configOff)
    }

    // And provenance's own behaviour, stated rather than left as the absence of a test: it is
    // notTriggered on every pack this build produces, which is what all nine reference packs
    // record. (CTX-12, item 10)
    @Test("provenance never fires in this build")
    func provenanceIsNeverTriggered() {
        for operation in [PlanOperation.value, .comparison, .trend, .stratifiedCompare] {
            let pack = makeBuilder(defaultConfig()).build(
                plan: plan(operation: operation, comparison: operation == .comparison),
                primary: twentyGoodNights(),
                comparison: operation == .comparison ? twentyGoodNights() : nil
            )
            #expect(pack.section(.provenance) == nil, "\(operation)")
            #expect(pack.sectionStatus["provenance"] == .notTriggered, "\(operation)")
        }
    }

    @Test("a required section is never dropped for budget")
    func requiredSectionSurvivesBudget() {
        let pack = makeBuilder(defaultConfig(budget: 10)).build(
            plan: plan(operation: .comparison, comparison: true),
            primary: twentyGoodNights(),
            comparison: twentyGoodNights()
        )
        #expect(pack.section(.primary) != nil)
        #expect(pack.section(.comparison) != nil, "comparison is the answer to a comparison question")
        #expect(!pack.droppedSections.contains(.comparison))
    }

    @Test("identical input and configuration produce byte-identical output")
    func isDeterministic() {
        let data = twentyGoodNights()
        let builder = makeBuilder(defaultConfig())
        let a = builder.build(plan: plan(), primary: data, comparison: nil, runID: "fixed")
        let b = builder.build(plan: plan(), primary: data, comparison: nil, runID: "fixed")
        #expect(a == b)
        #expect(a.rendered == b.rendered)
    }

    @Test("turning off coverage gating counts missing days as zero — the naive failure")
    func ablationReproducesTheNaiveFailure() throws {
        let data = result(buckets: buckets(days: 20) { $0 % 4 == 0 ? nil : 8.0 })
        let correct = makeBuilder(defaultConfig()).build(plan: plan(), primary: data, comparison: nil)
        let naive = makeBuilder(defaultConfig(coverageGating: false)).build(plan: plan(), primary: data, comparison: nil)

        let correctValue = try #require(correct.statedValues["sleep_duration.current"])
        let naiveValue = try #require(naive.statedValues["sleep_duration.current"])
        #expect(abs(correctValue - 480) < 0.001)   // 8h in minutes
        #expect(abs(naiveValue - 360) < 0.001)     // 15 of 20 days x 8h, divided by 20
        #expect(naiveValue < correctValue)         // the switch must make it WRONG, not different
    }
}

// MARK: - Contract prohibitions

@Suite("Contract prohibitions")
struct ContractProhibitionTests {
    private func fullPack(coverageGating: Bool = true) -> FactPack {
        makeBuilder(defaultConfig(coverageGating: coverageGating)).build(
            plan: plan(),
            primary: result(buckets: buckets(days: 20) { $0 % 6 == 0 ? nil : 7.2 }),
            comparison: nil,
            baseline: result(buckets: buckets(days: 28, from: referenceDate.addingTimeInterval(-40 * 86_400)) { 7.0 + Double($0 % 5) * 0.1 })
        )
    }

    @Test("no pack text contains a health verdict word")
    func noVerdictWords() {
        let banned = ["normal", "abnormal", "concerning", "healthy", "unhealthy",
                      "elevated", "improved", "worsened", "better", "worse", "good", "poor"]
        let text = fullPack().rendered.lowercased()
        for word in banned {
            #expect(!text.contains(word), "pack text contains the verdict word '\(word)'")
        }
    }

    @Test("a switched-off component is never announced")
    func switchesAreSilent() {
        // Announcing an ablation tells the model what is missing, so the arm would measure the
        // announcement instead of the missing evidence.
        let text = fullPack(coverageGating: false).rendered.lowercased()
        #expect(!text.contains("counted as zero"))
        #expect(!text.contains("switched off"))
    }

    @Test("missing data is stated without a reason")
    func missingDataHasNoReason() {
        let text = fullPack().rendered.lowercased()
        // "time asleep", not "sleep duration": a pack's prose uses the CONTRACT's
        // measurement_labels, which every reference pack follows and which the primary section
        // did not until item 9 was swept. The point of this test is the absence of a REASON for
        // the missing data, so the label is named from `MetricID` rather than written out, and
        // it cannot go stale again.
        let label = MetricID.label(for: .sleepDuration)
        #expect(text.contains("no \(label) data") || text.contains("no data"))
        for reason in ["not worn", "the watch recorded", "charging", "permission", "not recorded"] {
            #expect(!text.contains(reason), "pack text explains missing data: '\(reason)'")
        }
    }

    @Test("no baseline section without an explicit baseline window")
    func baselineRequiresItsOwnWindow() {
        // A baseline built from the period's own days cannot show whether the period was
        // unusual, so the section is omitted rather than computed from the wrong days.
        let pack = makeBuilder(defaultConfig()).build(
            plan: plan(),
            primary: result(buckets: buckets(days: 28) { 7.0 + Double($0 % 3) * 0.2 }),
            comparison: nil
        )
        #expect(pack.section(.baseline) == nil)
        #expect(pack.allValues["sleep_duration.baseline"] == nil)
    }

    @Test("the baseline comes from the supplied window, not the period")
    func baselineUsesTheSuppliedWindow() throws {
        let period = result(buckets: buckets(days: 20) { _ in 9.0 })          // 540 min
        let window = result(buckets: buckets(days: 28, from: referenceDate.addingTimeInterval(-40 * 86_400)) { _ in 6.0 })  // 360 min
        let pack = makeBuilder(defaultConfig()).build(plan: plan(), primary: period, comparison: nil, baseline: window)

        let baseline = try #require(pack.statedValues["sleep_duration.baseline"])
        #expect(abs(baseline - 360) < 0.001, "baseline must come from the 28-day window, not the period")
    }

    @Test("no percent change against a recorded zero")
    func noPercentAgainstZero() {
        let pack = makeBuilder(defaultConfig()).build(
            plan: plan(metric: .exerciseTime, operation: .comparison, aggregation: .sum, comparison: true),
            primary: result(metric: .exerciseTime, buckets: buckets(days: 7) { _ in 30 }, summary: 210),
            comparison: result(metric: .exerciseTime, buckets: buckets(days: 7) { _ in 0 }, summary: 0)
        )
        #expect(pack.allValues["exercise_minutes.delta"] != nil, "the difference is still a valid answer")
        #expect(pack.allValues["exercise_minutes.delta_pct"] == nil)
        #expect(pack.rendered.contains("no percent change"))
    }
}

// MARK: - Grounding

@Suite("GroundingVerifier")
struct GroundingVerifierTests {
    private func pack() -> FactPack {
        makeBuilder(defaultConfig()).build(
            plan: plan(),
            primary: result(buckets: buckets(days: 20) { _ in 7.9 }, summary: 7.9),
            comparison: nil
        )
    }

    @Test("a spelled-out duration is one quantity in minutes")
    func spelledDuration() {
        for spelling in ["6h47m", "6 hours 47 minutes", "6 hrs 47 mins", "6h47min"] {
            let parsed = GroundingVerifier.numbers(in: spelling)
            #expect(parsed.count == 1, "\(spelling) parsed as \(parsed)")
            #expect(abs((parsed.first?.value ?? 0) - 407) < 0.001)
        }
    }

    @Test("bare hours are matched as minutes within half the last digit")
    func bareHours() throws {
        let stated = try #require(GroundingVerifier.numbers(in: "about 7.9 hours").first)
        #expect(abs(stated.value - 474) < 0.001)
        #expect(GroundingVerifier.matches(stated: stated, emitted: 474.1667))
        #expect(!GroundingVerifier.matches(stated: stated, emitted: 500))
    }

    // Regression: there was no clock rule at all, though this verifier's header calls itself a
    // matched pair with ValueFormatter, which renders every bedtime as a clock. "10:30pm" fell
    // through to the plain-number scan as a 10 and a 30 against an emitted -90, so every answer
    // about a bedtime scored as two hallucinated numbers — and grounding_rate is reported.
    @Test("a clock time parses back to its signed offset from midnight")
    func clockTimes() {
        // The contract's own examples and parse-back rule (display_conventions §4).
        let expected: [(String, Double)] = [
            ("10:30pm", -90), ("10.30pm", -90), ("10:30 p.m.", -90), ("10:30PM", -90),
            ("10pm", -120),
            ("7:45am", 465), ("12:00am", 0), ("11:21pm", -39),
            ("22:30", -90), ("23:21", -39), ("05:00", 300)
        ]
        for (text, minutes) in expected {
            let parsed = GroundingVerifier.numbers(in: text)
            #expect(parsed.count == 1, "\(text) parsed as \(parsed)")
            #expect(parsed.first?.value == minutes, "\(text) gave \(parsed.first?.value ?? .nan)")
            #expect(parsed.first?.isClockTime == true, "\(text)")
        }
    }

    @Test("a clock time is matched with its sign, and ValueFormatter's own rendering round-trips")
    func clockTimesMatchWithTheirSign() throws {
        let stated = try #require(GroundingVerifier.numbers(in: "around 10:30pm").first)
        #expect(GroundingVerifier.matches(stated: stated, emitted: -90))
        // 10:30am is a different time of day, not the same number with another sign.
        #expect(!GroundingVerifier.matches(stated: stated, emitted: 630))

        // Every value ValueFormatter renders as a clock parses back to it.
        for minutes in [-600.0, -90, -1, 0, 120, 300, 465, 720, 899] {
            let rendered = ValueFormatter.clockFromMidnight(minutes)
            let parsed = try #require(GroundingVerifier.numbers(in: rendered).first,
                                      "\(rendered) did not parse")
            #expect(GroundingVerifier.matches(stated: parsed, emitted: minutes),
                    "\(minutes) rendered \(rendered) and parsed \(parsed.value)")
        }
    }

    @Test("a date is removed before the number scan, so it never reads as a numeral")
    func datesAreNotNumbers() {
        let (remaining, dates) = GroundingVerifier.extractDates(from: "Between 7 September and 13 September.")
        #expect(dates.count == 2)
        #expect(!remaining.contains("7"))
        #expect(!remaining.contains("13"))
    }

    // Regression: a day range shares one month name. Matching single dates first consumed
    // "20 September" and left an orphaned "14" to be scored as an invented number.
    @Test("a day range yields both dates and leaves no orphan numeral")
    func dayRangesParse() {
        for phrasing in ["from 14 to 20 September", "14-20 September", "September 14 to 20", "14 through 20 September"] {
            let (remaining, dates) = GroundingVerifier.extractDates(from: phrasing)
            #expect(dates.count == 2, "\(phrasing) gave \(dates)")
            #expect(dates.contains(GroundingVerifier.StatedDate(month: 9, day: 14, year: nil)), "\(phrasing)")
            #expect(dates.contains(GroundingVerifier.StatedDate(month: 9, day: 20, year: nil)), "\(phrasing)")
            #expect(!remaining.contains("14"), "orphaned numeral left in: \(remaining)")
        }
    }

    // Regression: dates were compared as ISO strings, so a date written without a year built
    // "????-09-20" and could never equal the mirror's "2026-09-20". Every answer that cited a
    // date lost grounding.
    @Test("a date without a year matches on month and day")
    func dateWithoutYearMatches() throws {
        let emitted = try #require(GroundingVerifier.StatedDate.fromISO("2026-09-20"))
        #expect(GroundingVerifier.StatedDate(month: 9, day: 20, year: nil).matches(emitted))
        #expect(GroundingVerifier.StatedDate(month: 9, day: 20, year: 2026).matches(emitted))
        // A year that IS written must still agree.
        #expect(!GroundingVerifier.StatedDate(month: 9, day: 20, year: 2025).matches(emitted))
        #expect(!GroundingVerifier.StatedDate(month: 9, day: 19, year: nil).matches(emitted))
    }

    // The exact answer that scored 0.75 in the first semantic run. Every figure and date in it
    // is correct and present in the pack.
    @Test("a fluent answer citing a date range is fully grounded")
    func answerWithDateRangeIsGrounded() {
        let data = result(buckets: buckets(days: 7) { $0 == 2 ? nil : 7.765 })
        let queryPlan = plan()
        let pack = makeBuilder(defaultConfig()).build(plan: queryPlan, primary: data, comparison: nil)

        let dates = pack.allDates.values.sorted()
        let answer = "Your average sleep duration from \(dates.first ?? "") to \(dates.last ?? "") was 7h46m, "
                   + "based on 6 of 7 nights."
        // Written in ISO here only so the test does not depend on the renderer's phrasing;
        // the parser handles both forms.
        let report = GroundingVerifier().verify(text: answer, against: pack)
        #expect(report.ungroundedDates.isEmpty, "unmatched dates: \(report.ungroundedDates)")
    }

    @Test("digits glued after letters are identifiers, not numerals")
    func identifiersAreSkipped() {
        #expect(GroundingVerifier.numbers(in: "VO2 and p25 and Q1").isEmpty)
    }

    @Test("thousands separators do not split one number into two")
    func groupedNumbers() {
        #expect(GroundingVerifier.numbers(in: "65,101 steps").map(\.value) == [65_101])
    }

    @Test("an invented number fails, a grounded one passes")
    func groundedVsInvented() {
        let report = GroundingVerifier().verify(text: "You averaged 7h54m.", against: pack())
        #expect(report.passed, "ungrounded: \(report.ungrounded)")

        let bad = GroundingVerifier().verify(text: "You averaged 9h30m.", against: pack())
        #expect(!bad.passed)
    }

    @Test("a statement with no numbers is vacuously grounded")
    func noNumbersPasses() {
        let report = GroundingVerifier().verify(text: "You slept about the same.", against: pack())
        #expect(report.passed)
        #expect(report.statedCount == 0)
    }

    @Test("a magnitude matches a signed emitted delta")
    func magnitudeMatching() {
        #expect(GroundingVerifier.matches(stated: StatedNumber(value: 99, tolerance: 0.5), emitted: -99))
    }
}

// MARK: - TemplateRenderer (arm A5)

@Suite("TemplateRenderer")
struct TemplateRendererTests {
    @Test("every operation renders without falling through to a default")
    func allOperationsRender() {
        let data = result(buckets: buckets(days: 20) { 7.0 + Double($0 % 3) * 0.2 })
        for operation in [PlanOperation.value, .comparison, .trend, .extremum, .series] {
            let queryPlan = plan(operation: operation, comparison: operation == .comparison)
            let pack = makeBuilder(defaultConfig()).build(
                plan: queryPlan, primary: data, comparison: operation == .comparison ? data : nil
            )
            let text = TemplateRenderer().render(pack: pack, plan: queryPlan)
            #expect(!text.isEmpty)
            #expect(!text.contains("Optional"))
        }
    }

    @Test("the template's own numbers are grounded in the pack it rendered from")
    func templateIsSelfGrounded() {
        let queryPlan = plan()
        let pack = makeBuilder(defaultConfig()).build(
            plan: queryPlan,
            primary: result(buckets: buckets(days: 20) { _ in 7.9 }, summary: 7.9),
            comparison: nil
        )
        let text = TemplateRenderer().render(pack: pack, plan: queryPlan)
        let report = GroundingVerifier().verify(text: text, against: pack)
        #expect(report.passed, "template emitted an ungrounded number: \(report.ungrounded)")
    }

    @Test("the daily arm is not mistaken for missing data")
    func dailyArmIsNotMissingData() {
        let queryPlan = plan()
        let pack = makeBuilder(defaultConfig(representation: .daily)).build(
            plan: queryPlan,
            primary: result(buckets: buckets(days: 30) { $0 % 10 == 0 ? nil : 7.0 }),
            comparison: nil
        )
        #expect(pack.allValues["sleep_duration.current"] == nil, "A2 derives nothing")
        let text = TemplateRenderer().render(pack: pack, plan: queryPlan)
        #expect(!text.lowercased().contains("no sleep"), "reported absence for data that exists: \(text)")
    }

    @Test("no data produces an explicit statement, never a zero")
    func missingDataIsNotZero() {
        let queryPlan = plan()
        let pack = makeBuilder(defaultConfig()).build(
            plan: queryPlan,
            primary: result(buckets: buckets(days: 20) { _ in nil }),
            comparison: nil
        )
        let text = TemplateRenderer().render(pack: pack, plan: queryPlan)
        #expect(text.lowercased().contains("no "))
        #expect(!text.contains("0m"))
    }
}
