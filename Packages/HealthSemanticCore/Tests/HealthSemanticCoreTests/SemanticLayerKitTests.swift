import Testing
import Foundation
@testable import SemanticLayerKit
import HealthDataKit
import SemanticKit
import SyntheticSource

// MARK: - Fixtures

private let referenceDate = Date(timeIntervalSince1970: 1_780_000_000)  // fixed, so tests are stable

private func buckets(
    days: Int,
    values: (Int) -> Double?,
    from start: Date = referenceDate
) -> [MetricBucket] {
    (0..<days).map { offset in
        let dayStart = start.addingTimeInterval(Double(offset) * 86_400)
        return MetricBucket(
            start: dayStart,
            end: dayStart.addingTimeInterval(86_400),
            value: values(offset),
            sampleCount: values(offset) == nil ? 0 : 5,
            sourceNames: values(offset) == nil ? [] : ["Synthetic Watch"]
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
        sourceNames: ["Synthetic Watch"],
        appliedNormalizationRules: ["gapDetection"]
    )
}

private func plan(
    metric: HealthMetric = .sleepDuration,
    operation: PlanOperation = .value,
    aggregation: Aggregation = .mean,
    comparison: Bool = false
) -> QueryPlan {
    let primary = HealthQuery(
        metric: metric,
        start: referenceDate,
        end: referenceDate.addingTimeInterval(20 * 86_400),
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

    // Rows logged under the two arms must be distinguishable, or the comparison the arm
    // exists to support cannot be made after the fact.
    @Test("the fact-pack arm renders differently from the semantic arm")
    func armsProduceDifferentContext() async throws {
        let resolver = makeSemanticResolver()
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        let queryPlan = try resolver.resolve(question: "resting heart rate last week", now: now)
        let data = try await makeSyntheticSource(seed: 11).query(queryPlan.primary, flags: .default)

        let semantic = makeContextBuilder(.semantic).build(plan: queryPlan, primary: data, comparison: nil)
        let factPack = makeContextBuilder(.factPack).build(plan: queryPlan, primary: data, comparison: nil)

        #expect(semantic.text != factPack.text)
        #expect(semantic.strategy != factPack.strategy)
    }
}

// MARK: - LayerConfig

@Suite("LayerConfig")
struct LayerConfigTests {
    @Test("the hash is stable across separate encodings of an equal value")
    func hashIsStable() {
        let a = LayerConfig(referenceDate: referenceDate)
        let b = LayerConfig(referenceDate: referenceDate)
        #expect(a.hash == b.hash)
        // Not Swift's seeded hashValue, which would differ between processes.
        #expect(a.hash.count == 16)
    }

    @Test("changing any switch changes the hash")
    func hashDistinguishesConfigurations() {
        let full = LayerConfig(referenceDate: referenceDate)
        let noProvenance = LayerConfig(includeProvenance: false, referenceDate: referenceDate)
        #expect(full.hash != noProvenance.hash)
    }

    @Test("the named arms nest: daily ⊂ semantic ⊂ full")
    func armsNest() throws {
        let a2 = try #require(LayerConfig.arm("A2", referenceDate: referenceDate))
        let a3 = try #require(LayerConfig.arm("A3", referenceDate: referenceDate))
        let a4 = try #require(LayerConfig.arm("A4", referenceDate: referenceDate))

        #expect(!a2.allows(.coverage))
        #expect(a3.allows(.coverage))
        #expect(!a3.allows(.provenance))
        #expect(a4.allows(.provenance))
        // primary is never ablatable, in any arm.
        #expect(a2.allows(.primary) && a3.allows(.primary) && a4.allows(.primary))
    }
}

// MARK: - Baseline (brief Step 8 gate)

@Suite("Baseline")
struct BaselineTests {
    @Test("a single 10σ outlier shifts the baseline by under 5%")
    func medianResistsOutlier() throws {
        let clean = (0..<30).map { 7.0 + Double($0 % 3) * 0.1 }
        var contaminated = clean
        contaminated[15] = 70.0   // a watch left on the nightstand

        let a = try #require(Baseline.build(from: clean))
        let b = try #require(Baseline.build(from: contaminated))

        let shift = abs(b.median - a.median) / a.median
        #expect(shift < 0.05)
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
        #expect(baseline.descriptor(for: 9.0) == "typical")
    }
}

// MARK: - Trend

@Suite("Trend")
struct TrendTests {
    @Test("Theil–Sen recovers a known slope")
    func recoversKnownSlope() throws {
        let observations = (0..<20).map { day in
            (date: referenceDate.addingTimeInterval(Double(day) * 86_400), value: 8.0 - 0.05 * Double(day))
        }
        let trend = try #require(Trend.build(from: observations))
        #expect(abs(trend.slopePerDay - (-0.05)) < 0.001)
        #expect(trend.direction == .decreased)
    }

    @Test("a few contaminated days do not flip the direction")
    func resistsOutliers() throws {
        var observations = (0..<20).map { day in
            (date: referenceDate.addingTimeInterval(Double(day) * 86_400), value: 8.0 - 0.05 * Double(day))
        }
        observations[3].value = 40
        observations[4].value = 40
        let trend = try #require(Trend.build(from: observations))
        #expect(trend.direction == .decreased)
    }

    @Test("a flat series reads as unchanged, not as a direction")
    func flatSeriesIsUnchanged() throws {
        let observations = (0..<20).map { day in
            (date: referenceDate.addingTimeInterval(Double(day) * 86_400), value: 7.0)
        }
        let trend = try #require(Trend.build(from: observations))
        #expect(trend.direction == .unchanged)
    }

    @Test("too few observations produce no trend at all")
    func requiresEnoughObservations() {
        let observations = (0..<4).map { day in
            (date: referenceDate.addingTimeInterval(Double(day) * 86_400), value: Double(day))
        }
        #expect(Trend.build(from: observations) == nil)
    }
}

// MARK: - Formatting (brief I4)

@Suite("ValueFormatter")
struct ValueFormatterTests {
    @Test("hours render as a duration, never as a decimal")
    func durationRendering() {
        #expect(ValueFormatter.duration(hours: 6.2) == "6h12m")
        #expect(ValueFormatter.duration(hours: 6.0) == "6h")
        // 59.7 minutes must round into the hour rather than emit "5h60m".
        #expect(ValueFormatter.duration(hours: 5.995) == "6h")
    }

    @Test("integers group without depending on locale")
    func integerGrouping() {
        #expect(ValueFormatter.integer(65_101) == "65,101")
        #expect(ValueFormatter.integer(999) == "999")
        #expect(ValueFormatter.integer(1_000) == "1,000")
        #expect(ValueFormatter.integer(-1_234) == "-1,234")
    }
}

// MARK: - FactPack (brief Step 11 gate)

@Suite("FactPack")
struct FactPackTests {
    private func twentyGoodDays() -> HealthResult {
        result(buckets: buckets(days: 20) { 7.0 + Double($0 % 4) * 0.25 })
    }

    @Test("section token counts sum to the pack total")
    func tokensSum() {
        let pack = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(plan: plan(), primary: twentyGoodDays(), comparison: nil)
        #expect(pack.sections.reduce(0) { $0 + $1.tokenCount } == pack.totalTokens)
        #expect(pack.totalTokens > 0)
    }

    @Test("disabling provenance reduces the total by exactly the provenance section's count")
    func ablationIsExact() throws {
        let result = twentyGoodDays()
        let withProvenance = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(plan: plan(), primary: result, comparison: nil)
        let provenance = try #require(withProvenance.section(.provenance))

        let without = FactPackBuilder(config: LayerConfig(includeProvenance: false, referenceDate: referenceDate))
            .build(plan: plan(), primary: result, comparison: nil)

        #expect(without.section(.provenance) == nil)
        #expect(without.totalTokens == withProvenance.totalTokens - provenance.tokenCount)
    }

    @Test("primary is never ablatable; every other section is")
    func onlyPrimaryIsProtected() {
        let pack = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(plan: plan(), primary: twentyGoodDays(), comparison: nil)
        for section in pack.sections {
            #expect(section.ablatable == (section.name != .primary))
        }
    }

    @Test("a tight budget drops sections in the specified order, keeping primary")
    func budgetDropsFromTheTail() {
        let pack = FactPackBuilder(config: LayerConfig(tokenBudget: 20, referenceDate: referenceDate))
            .build(plan: plan(), primary: twentyGoodDays(), comparison: nil)
        #expect(pack.section(.primary) != nil)
        #expect(pack.droppedSections.first == .limitations || pack.droppedSections.first == .provenance)
    }

    @Test("the default budget leaves the on-device model room to answer")
    func defaultBudgetFitsTheWindow() {
        // The brief's 3000 would have spent 73% of the 4,096-token window before the question.
        #expect(LayerConfig(referenceDate: referenceDate).tokenBudget <= OnDeviceModel.maximumContextTokens)
        #expect(OnDeviceModel.maximumContextTokens < OnDeviceModel.contextWindowTokens)
        #expect(!OnDeviceModel.fits(OnDeviceModel.contextWindowTokens))
    }

    @Test("a semantic pack sits far inside the on-device window")
    func semanticPackIsSmall() {
        let pack = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(plan: plan(), primary: twentyGoodDays(), comparison: nil)
        #expect(pack.fitsOnDeviceWindow)
        #expect(pack.totalTokens < 200, "a semantic pack should cost tens of tokens, not hundreds")
    }

    @Test("identical input and configuration produce byte-identical output")
    func isDeterministic() {
        let result = twentyGoodDays()
        let builder = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
        let a = builder.build(plan: plan(), primary: result, comparison: nil, runID: "fixed")
        let b = builder.build(plan: plan(), primary: result, comparison: nil, runID: "fixed")
        #expect(a == b)
        #expect(a.rendered == b.rendered)
    }

    @Test("every emitted number is mirrored into values for grounding")
    func valuesMirrorContent() {
        let pack = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(plan: plan(), primary: twentyGoodDays(), comparison: nil)
        #expect(pack.allValues["primary.headline"] != nil)
        #expect(pack.allValues["coverage.observedDays"] != nil)
    }

    @Test("turning off coverage gating counts missing days as zero — the naive failure")
    func ablationReproducesTheNaiveFailure() throws {
        // 20 days, 5 of them missing. The correct mean divides by 15; the naive one by 20.
        let list = buckets(days: 20) { $0 % 4 == 0 ? nil : 8.0 }
        let data = result(buckets: list)

        let correct = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(plan: plan(), primary: data, comparison: nil)
        let naive = FactPackBuilder(config: LayerConfig(coverageGating: false, referenceDate: referenceDate))
            .build(plan: plan(), primary: data, comparison: nil)

        let correctValue = try #require(correct.allValues["primary.headline"])
        let naiveValue = try #require(naive.allValues["primary.headline"])

        #expect(abs(correctValue - 8.0) < 0.001)
        #expect(abs(naiveValue - 6.0) < 0.001)    // 15 days × 8h ÷ 20 days
        #expect(naiveValue < correctValue)         // the switch must make it WRONG, not different
    }
}

// MARK: - Grounding (brief Step 17 gate)

@Suite("GroundingVerifier")
struct GroundingVerifierTests {
    private func pack() -> FactPack {
        FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(
                plan: plan(),
                primary: result(buckets: buckets(days: 20) { _ in 6.2 }, summary: 6.2),
                comparison: nil
            )
    }

    @Test("\"about 6 hours\" is grounded by an emitted 6h12m")
    func roundingIsGrounded() {
        let report = GroundingVerifier().verify(text: "You slept about 6 hours.", against: pack())
        #expect(report.passed)
        #expect(report.rate == 1.0)
    }

    @Test("a number absent from every section fails")
    func inventedNumberFails() {
        let report = GroundingVerifier().verify(text: "You slept 9.4 hours.", against: pack())
        #expect(!report.passed)
        #expect(report.ungrounded.contains(9.4))
    }

    @Test("a statement with no numbers is vacuously grounded")
    func noNumbersPasses() {
        let report = GroundingVerifier().verify(text: "You slept well.", against: pack())
        #expect(report.passed)
        #expect(report.statedCount == 0)
    }

    @Test("a duration written 6h12m is read as one quantity, not two integers")
    func durationIsOneNumber() {
        let parsed = GroundingVerifier.numbers(in: "6h12m")
        #expect(parsed.count == 1)
        #expect(abs((parsed.first?.value ?? 0) - 6.2) < 0.001)
    }

    @Test("thousands separators do not split one number into two")
    func groupedNumbersParse() {
        #expect(GroundingVerifier.numbers(in: "65,101 steps").map(\.value) == [65_101])
    }

    @Test("a spelled-out duration is one quantity, not two integers")
    func spelledDurationIsOneNumber() {
        for spelling in ["6 hours 47 minutes", "6 hours and 47 minutes", "6 hrs 47 mins"] {
            let parsed = GroundingVerifier.numbers(in: spelling)
            #expect(parsed.count == 1, "\(spelling) parsed as \(parsed)")
            #expect(abs((parsed.first?.value ?? 0) - (6 + 47.0 / 60)) < 0.001)
        }
    }

    @Test("a magnitude matches a signed emitted delta — sign lives in the prose")
    func magnitudeMatchesSignedDelta() {
        let stated = StatedNumber(value: 1.65, tolerance: 0.5 / 60)
        #expect(GroundingVerifier.matches(stated: stated, emitted: -1.65))
    }

    // Regression: a duration is only ever stated to the minute. Inferring precision from the
    // reconstructed double demanded a 5e-7 match and reported correct rounding as invented.
    @Test("a duration matches the unrounded value it was rendered from")
    func durationToleranceIsMinuteLevel() throws {
        let stated = try #require(GroundingVerifier.numbers(in: "6h47m").first)
        // 6.7805 renders as 6h47m; the reconstructed 6.78333 must still match it.
        #expect(GroundingVerifier.matches(stated: stated, emitted: 6.7805))
        #expect(!GroundingVerifier.matches(stated: stated, emitted: 6.9))
    }

    @Test("precision comes from the literal as written, not the parsed double")
    func precisionFollowsTheLiteral() throws {
        let coarse = try #require(GroundingVerifier.numbers(in: "about 6 hours").first)
        let precise = try #require(GroundingVerifier.numbers(in: "6.4 hours").first)
        #expect(GroundingVerifier.matches(stated: coarse, emitted: 6.2))
        #expect(!GroundingVerifier.matches(stated: precise, emitted: 6.2))
    }

    // Regression: this exact sentence came back from Haiku and scored 3/7, with every
    // duration component reported as invented.
    @Test("a fluent trend answer is fully grounded")
    func fluentTrendAnswerIsGrounded() throws {
        let data = result(buckets: buckets(days: 30) { 7.5 - 0.055 * Double($0) })
        let queryPlan = plan(operation: .trend)
        let pack = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(plan: queryPlan, primary: data, comparison: nil)

        // Phrase the pack's own numbers the way a fluent model does, so the test exercises the
        // spelling rather than hard-coding a slope.
        let change = abs(try #require(pack.allValues["primary.trendChangeOverWindow"]))
        let days = Int(try #require(pack.allValues["primary.trendWindowDays"]))
        let hours = Int(change)
        let minutes = Int(((change - Double(hours)) * 60).rounded())

        let answer = "Your sleep decreased by \(hours) hour and \(minutes) minutes over the past \(days) days."
        let report = GroundingVerifier().verify(text: answer, against: pack)
        #expect(report.statedCount == 2, "expected one duration and one day count, got \(report.statedCount)")
        #expect(report.passed, "ungrounded: \(report.ungrounded)")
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
            let pack = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
                .build(plan: queryPlan, primary: data, comparison: operation == .comparison ? data : nil)
            let text = TemplateRenderer().render(pack: pack, plan: queryPlan)
            #expect(!text.isEmpty)
            #expect(!text.contains("Optional"))
        }
    }

    @Test("the template's own numbers are grounded in the pack it rendered from")
    func templateIsSelfGrounded() {
        let data = result(buckets: buckets(days: 20) { _ in 6.2 }, summary: 6.2)
        let queryPlan = plan()
        let pack = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(plan: queryPlan, primary: data, comparison: nil)
        let text = TemplateRenderer().render(pack: pack, plan: queryPlan)
        let report = GroundingVerifier().verify(text: text, against: pack)
        #expect(report.passed, "template emitted an ungrounded number: \(report.ungrounded)")
    }

    // Regression: the daily arm derives no headline value, and reading that as "no data"
    // reported absence for a window holding 27 observed days.
    @Test("the daily arm is not mistaken for missing data")
    func dailyArmIsNotMissingData() throws {
        let data = result(buckets: buckets(days: 30) { $0 % 10 == 0 ? nil : 7.0 })
        let queryPlan = plan()
        let config = try #require(LayerConfig.arm("A2", referenceDate: referenceDate))
        let pack = FactPackBuilder(config: config).build(plan: queryPlan, primary: data, comparison: nil)

        #expect(pack.allValues["primary.headline"] == nil, "A2 derives nothing")
        let text = TemplateRenderer().render(pack: pack, plan: queryPlan)
        #expect(!text.contains("No sleep"), "reported absence for data that exists: \(text)")
    }

    @Test("no data produces an explicit statement, never a zero")
    func missingDataIsNotZero() {
        let data = result(buckets: buckets(days: 20) { _ in nil })
        let queryPlan = plan()
        let pack = FactPackBuilder(config: LayerConfig(referenceDate: referenceDate))
            .build(plan: queryPlan, primary: data, comparison: nil)
        let text = TemplateRenderer().render(pack: pack, plan: queryPlan)
        #expect(text.contains("No"))
        #expect(!text.contains("0h"))
    }
}
