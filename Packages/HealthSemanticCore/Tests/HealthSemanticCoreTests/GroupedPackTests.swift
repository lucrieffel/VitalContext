// A whole grouped pack, end to end.
//
// The figures here are mine, but the SENTENCES are the contract's: every template asserted
// below was taken from `spec/examples/stratified_*.json`, so this checks the wording a scored
// run would be judged on and not merely that something was produced.
//
// What it cannot check is the figures themselves, which need the real dataset. The arithmetic
// is pinned separately in StratificationTests and against the contract's own numbers in
// StratifiedGoldenTests.

import Foundation
import Testing
import HealthDataKit
import SemanticKit
import SemanticLayerKit

private let calendar = ReferenceClock.calendar
private let lastDay = calendar.startOfDay(for: ReferenceClock.datasetEnd)

private func day(_ offset: Int) -> Date {
    calendar.date(byAdding: .day, value: offset, to: lastDay)!
}

private func series(_ metric: HealthMetric, days: Int, value: (Int) -> Double?) -> HealthResult {
    let offsets = Array((-(days - 1))...0)
    let buckets = offsets.map { offset in
        MetricBucket(
            start: day(offset), end: day(offset + 1), value: value(offset),
            sampleCount: value(offset) == nil ? 0 : 1, sourceNames: ["Watch"]
        )
    }
    return HealthResult(
        metric: metric, unit: metric.canonicalUnit,
        interval: DateInterval(start: day(-(days - 1)), end: day(1)),
        summary: nil, buckets: buckets,
        coverage: Coverage(
            expectedBuckets: days,
            observedBuckets: buckets.filter { $0.value != nil }.count,
            missingDates: []
        ),
        sourceNames: ["Watch"], appliedNormalizationRules: []
    )
}

private func groupedPlan(
    target: HealthMetric,
    grouping: HealthMetric,
    days: Int,
    grain: PeriodGrain,
    bands: [GroupBand] = [],
    lagDays: Int = 0
) -> QueryPlan {
    QueryPlan(
        question: "q",
        operation: .stratifiedCompare,
        primary: HealthQuery(
            metric: target, start: day(-(days - 1)), end: day(1), aggregation: .mean
        ),
        primaryLabel: "past \(days) days",
        resolverVersion: "test",
        confidence: 1.0,
        metrics: [target, grouping],
        stratifyBy: StratificationSpec(
            metric: grouping, buckets: bands.isEmpty ? 3 : 2,
            bands: bands, lagDays: lagDays
        ),
        grain: grain
    )
}

private func builder() -> FactPackBuilder {
    FactPackBuilder(
        config: LayerConfig(representation: .full, referenceDate: ReferenceClock.datasetEnd),
        calendar: calendar
    )
}

@Suite("GroupedPack")
struct GroupedPackTests {

    /// 182 days of resting heart rate grouped by steps, every day recorded.
    private func wellFormedPack() -> FactPack {
        let target = series(.restingHeartRate, days: 182) { Double(60 + (abs($0) % 12)) }
        let grouping = series(.stepCount, days: 182) { Double(2_000 + (abs($0) % 40) * 200) }
        return builder().build(
            plan: groupedPlan(target: .restingHeartRate, grouping: .stepCount, days: 182, grain: .day),
            primary: target, comparison: nil, grouping: grouping
        )
    }

    // MARK: Shape

    @Test
    func theStratificationSectionIsCarriedAndIsNotAblatable() throws {
        let pack = wellFormedPack()
        #expect(pack.sectionStatus["stratification"] == .included)
        let section = try #require(pack.section(.stratification))
        // Required by the operation: the groups ARE the answer.
        #expect(section.ablatable == false)
        #expect(LayerConfig.required(for: .stratifiedCompare).contains(.stratification))
    }

    @Test
    func sectionsStayInRenderOrderWithStratificationThird() throws {
        let pack = wellFormedPack()
        let order = pack.sections.compactMap { SectionName.allCases.firstIndex(of: $0.name) }
        #expect(order == order.sorted())
        let names = pack.sections.map(\.name)
        #expect(names.firstIndex(of: .primary)! < names.firstIndex(of: .stratification)!)
    }

    @Test
    func aPlanWithNoGroupingSeriesSaysTheGroupsWereNotFormed() throws {
        // The failure this prevents: answering about the whole window instead, which reads as
        // an answer to the question that was asked.
        //
        // This test used to assert the opposite of its own comment — that the stratification
        // section was ABSENT — and that absence was the failure: with no grouped sections the
        // pack fell through to the ordinary primary path and stated one overall average, with
        // nothing in it saying the question had not been answered. The section the operation
        // requires is present and says why it is empty.
        let target = series(.restingHeartRate, days: 182) { _ in 62 }
        let pack = builder().build(
            plan: groupedPlan(target: .restingHeartRate, grouping: .stepCount, days: 182, grain: .day),
            primary: target, comparison: nil, grouping: nil
        )
        #expect(pack.sectionStatus["stratification"] == .included)
        let section = try #require(pack.section(.stratification))
        #expect(section.content == "The days were not split into thirds, because too few days "
            + "have both resting heart rate and steps.")
        #expect(section.values.isEmpty, "no group figures, because there are no groups")

        // The primary section is the grouped one: how many periods had both measurements, not
        // an average over the window.
        let primary = try #require(pack.section(.primary))
        #expect(primary.content.contains("0 of the 182 days"))
        #expect(primary.content.contains("averaged") == false, "no overall figure")

        let limitations = try #require(pack.section(.limitations))
        #expect(limitations.content.contains("so it was not computed."))
    }

    // MARK: More than two named bands

    /// `days` days grouped by steps, the grouping value cycling through one value per band.
    private func bandedPack(bands: [GroupBand], centres: [Double], days: Int) -> FactPack {
        let target = series(.restingHeartRate, days: days) { Double(60 + (abs($0) % 10)) }
        let grouping = series(.stepCount, days: days) { centres[abs($0) % centres.count] }
        return builder().build(
            plan: groupedPlan(
                target: .restingHeartRate, grouping: .stepCount, days: days, grain: .day,
                bands: bands
            ),
            primary: target, comparison: nil, grouping: grouping
        )
    }

    @Test
    func fourNamedBandsAreLabelledRatherThanTrapping() throws {
        // `labels[index]` indexed a TWO-element array, with the tercile labels substituted when
        // the count happened to be three, so four bands — which StratificationSpec.bands admits
        // and a question can name — walked off the end and trapped.
        let pack = bandedPack(
            bands: [
                GroupBand(upper: 2_000), GroupBand(lower: 2_000, upper: 4_000),
                GroupBand(lower: 4_000, upper: 6_000), GroupBand(lower: 6_000)
            ],
            centres: [1_000, 3_000, 5_000, 7_000],
            days: 60
        )
        let section = try #require(pack.section(.stratification))
        #expect(section.content.contains("were split into groups by steps."))
        for number in 1...4 {
            #expect(section.content.contains("Group \(number), "), "no label for group \(number)")
            #expect(section.values["resting_heart_rate.bucket\(number)"] != nil)
        }
        #expect(section.content.contains("third") == false, "four bands are not thirds")
    }

    @Test
    func threeNamedBandsAreNotCalledThirds() throws {
        // Three bands and three terciles are not the same claim: "the lowest third" says the
        // periods were RANKED and cut into three, which a question naming its own cut-offs
        // never asked for. This used to decide on the count alone.
        let pack = bandedPack(
            bands: [
                GroupBand(upper: 2_000), GroupBand(lower: 2_000, upper: 4_000),
                GroupBand(lower: 4_000)
            ],
            centres: [1_000, 3_000, 5_000],
            days: 45
        )
        let section = try #require(pack.section(.stratification))
        #expect(section.content.contains("were split into groups by steps."))
        #expect(section.content.contains("Lowest third") == false)
        // CTX-45 settled the three-band labels as the two-band pair with a middle between them,
        // where this used to number them ("Group 1") on the reasoning that a named band claims
        // no rank. The bands sort by where they start, so the order the labels imply is the
        // question's own.
        #expect(section.content.contains("Lower group, "))
        #expect(section.content.contains("Middle group, "))
        #expect(section.content.contains("Upper group, "))
    }

    @Test
    func twoBandsKeepTheWordingTheyHad() throws {
        let pack = bandedPack(
            bands: [GroupBand(upper: 4_000), GroupBand(lower: 6_000)],
            centres: [1_000, 7_000],
            days: 40
        )
        let section = try #require(pack.section(.stratification))
        #expect(section.content.contains("were split into groups by steps."))
        #expect(section.content.contains("Lower group, "))
        #expect(section.content.contains("Upper group, "))
    }

    @Test
    func everyOtherOperationStillMarksStratificationNotApplicable() {
        let target = series(.restingHeartRate, days: 7) { _ in 62 }
        let plan = QueryPlan(
            question: "q", operation: .value,
            primary: HealthQuery(metric: .restingHeartRate, start: day(-6), end: day(1), aggregation: .mean),
            primaryLabel: "past 7 days", resolverVersion: "test", confidence: 1.0
        )
        let pack = builder().build(plan: plan, primary: target, comparison: nil)
        #expect(pack.sectionStatus["stratification"] == .notApplicable)
    }

    // MARK: The contract's sentences

    @Test
    func theSectionEndsWithTheAssociationSentenceVerbatim() throws {
        let section = try #require(wellFormedPack().section(.stratification))
        #expect(section.content.hasSuffix(
            "This shows an association only. It does not show that one measurement caused the other."
        ))
    }

    @Test
    func theGroupLinesFollowTheContractsWording() throws {
        let section = try #require(wellFormedPack().section(.stratification))
        #expect(section.content.hasPrefix("Days were split into thirds by steps."))
        #expect(section.content.contains("Lowest third, "))
        #expect(section.content.contains("Middle third, "))
        #expect(section.content.contains("Highest third, "))
        #expect(section.content.contains(": resting heart rate averaged "))
        #expect(section.content.contains("Highest minus lowest: "))
    }

    @Test
    func aWeekGrainGroupingSaysPerRecordedDayForASummedMeasure() throws {
        // R25: a week with six recorded days of steps would otherwise rank below an identical
        // week with seven, so the ranking is per recorded day and the sentence says so.
        // Hours, because that is what a data source gives for sleep. The section converts.
        let target = series(.sleepDuration, days: 182) { 6.8 + Double(abs($0) % 30) / 30 }
        let grouping = series(.stepCount, days: 182) { Double(3_000 + (abs($0) % 20) * 300) }
        let pack = builder().build(
            plan: groupedPlan(target: .sleepDuration, grouping: .stepCount, days: 182, grain: .week),
            primary: target, comparison: nil, grouping: grouping
        )
        let section = try #require(pack.section(.stratification))
        #expect(section.content.hasPrefix("Weeks were split into thirds by steps per recorded day."))
        // A sleep target is averaged per night, and the figure says so.
        #expect(section.content.contains("time asleep averaged "))
        #expect(section.content.contains(" a night."))
    }

    @Test
    func groupingADaytimeMeasureBySleepSaysWhichNight() throws {
        // Sleep is dated by the morning it ends, so at day grain the night is the one BEFORE
        // the day being grouped. A reader would otherwise assume the night after.
        let target = series(.restingHeartRate, days: 120) { Double(60 + (abs($0) % 10)) }
        let grouping = series(.sleepDuration, days: 120) { 6.3 + Double(abs($0) % 60) / 60 }
        let pack = builder().build(
            plan: groupedPlan(target: .restingHeartRate, grouping: .sleepDuration, days: 120, grain: .day),
            primary: target, comparison: nil, grouping: grouping
        )
        let section = try #require(pack.section(.stratification))
        #expect(section.content.contains("Time asleep on each day is the night that ended that morning."))
        // And the edges are described in nights, not days.
        #expect(section.content.contains(" a night, "))
    }

    @Test
    func allDayHeartRateCarriesTheExerciseCaveatButRestingHeartRateDoesNot() throws {
        let caveat = "Heart rate includes the readings taken during exercise"

        let hr = series(.heartRate, days: 182) { Double(70 + (abs($0) % 10)) }
        let steps = series(.stepCount, days: 182) { Double(2_000 + (abs($0) % 40) * 200) }
        let withCaveat = builder().build(
            plan: groupedPlan(target: .heartRate, grouping: .stepCount, days: 182, grain: .day),
            primary: hr, comparison: nil, grouping: steps
        )
        #expect(try #require(withCaveat.section(.stratification)).content.contains(caveat))

        // Resting heart rate is measured at rest, so the caveat would be false for it.
        #expect(try #require(wellFormedPack().section(.stratification)).content.contains(caveat) == false)
    }

    // MARK: Primary and limitations

    @Test
    func theRelativeWindowKeepsItsArticle() throws {
        // The contract renders it "Over THE past six months". The article belongs only to the
        // relative labels: "over the 28 July to 17 August" would be wrong.
        let section = try #require(wellFormedPack().section(.primary))
        #expect(section.content.hasPrefix("Over the past 182 days, "))
    }

    @Test
    func theDayGrainPrimarySentenceNamesBothMeasurements() throws {
        let section = try #require(wellFormedPack().section(.primary))
        #expect(section.content.contains("have both resting heart rate and steps."))
        #expect(section.values["resting_heart_rate.n_periods"] != nil)
        #expect(section.values["resting_heart_rate.n_periods_in_range"] != nil)
    }

    @Test
    func theWeekGrainPrimarySentenceNamesTheCompletenessRule() throws {
        let target = series(.sleepDuration, days: 182) { 6.8 + Double(abs($0) % 30) / 30 }
        let grouping = series(.workoutDuration, days: 182) { $0 % 17 == 0 ? nil : Double(abs($0) % 45) }
        let pack = builder().build(
            plan: groupedPlan(target: .sleepDuration, grouping: .workoutDuration, days: 182, grain: .week),
            primary: target, comparison: nil, grouping: grouping
        )
        let section = try #require(pack.section(.primary))
        #expect(section.content.contains("workout time recorded on every day and time asleep data."))
    }

    @Test
    func leftOutDaysAreListedAsRunsWhileThereAreFewEnoughOfThem() throws {
        let target = series(.restingHeartRate, days: 60) { Double(60 + (abs($0) % 10)) }
        // Two runs: a three-day gap and a single day.
        let grouping = series(.stepCount, days: 60) {
            [-40, -39, -38, -5].contains($0) ? nil : Double(2_000 + (abs($0) % 20) * 300)
        }
        let pack = builder().build(
            plan: groupedPlan(target: .restingHeartRate, grouping: .stepCount, days: 60, grain: .day),
            primary: target, comparison: nil, grouping: grouping
        )
        let section = try #require(pack.section(.limitations))
        #expect(section.content.contains("4 days lacked one or both measurements and were left out ("))
        #expect(section.values["resting_heart_rate.n_periods_excluded"] == 4)
        // Each run is mirrored so the dates do not read as bare numbers.
        #expect(section.dates["resting_heart_rate.excluded1_from"] != nil)
        #expect(section.dates["resting_heart_rate.excluded2_from"] != nil)
        #expect(section.dates["resting_heart_rate.excluded3_from"] == nil)
    }

    @Test
    func manyLeftOutDaysGiveACountWithNoDates() throws {
        let target = series(.restingHeartRate, days: 120) { Double(60 + (abs($0) % 10)) }
        // Every third day missing: far more than four runs.
        let grouping = series(.stepCount, days: 120) { $0 % 3 == 0 ? nil : Double(3_000) }
        let pack = builder().build(
            plan: groupedPlan(target: .restingHeartRate, grouping: .stepCount, days: 120, grain: .day),
            primary: target, comparison: nil, grouping: grouping
        )
        let section = try #require(pack.section(.limitations))
        #expect(section.content.contains("lacked one or both measurements and were left out."))
        #expect(section.content.contains("(") == false, "no run list beyond four runs")
        #expect(section.dates.isEmpty, "and no dates mirror either")
    }

    @Test
    func aSleepFigureIsRenderedInHoursAndMinutesNotBareMinutes() throws {
        // The bug this catches: the pipeline carries sleep in HOURS and the contract renders it
        // from MINUTES, so a mean of 7.2 left unconverted prints as "7m" instead of "7h12m" -
        // a plausible-looking sentence that is wrong by a factor of sixty. Conversion happens
        // once, in GroupedPeriods, so every figure downstream is canonical.
        let target = series(.sleepDuration, days: 182) { 6.5 + Double(abs($0) % 90) / 60 }
        let grouping = series(.stepCount, days: 182) { Double(2_000 + (abs($0) % 40) * 200) }
        let pack = builder().build(
            plan: groupedPlan(target: .sleepDuration, grouping: .stepCount, days: 182, grain: .week),
            primary: target, comparison: nil, grouping: grouping
        )
        let section = try #require(pack.section(.stratification))

        // Every group figure must carry an hours component.
        #expect(section.content.contains("h"), "no hours component: \(section.content)")
        for number in [6, 7, 8] where section.content.contains("averaged \(number)h") {
            return
        }
        Issue.record("no group figure rendered as NhMMm: \(section.content)")
    }

    // MARK: A named group with no figure (round-3 scorecard rows 74, 203, 213, 223, 233)

    // VC-003 and VC-005 SET-01-Q2: "how did sleep duration differ on days when sleep began
    // after 5 a.m. versus before 2 a.m.?"
    //
    // No night began after 5 a.m., so that group is empty. The pack used to say "too few days
    // have both time asleep and bedtime" — false, all 400 nights have both — and gave no figure
    // for the 400 nights before 2 a.m. either. The figure that exists must survive the group
    // that does not.
    @Test
    func anEmptyNamedGroupDoesNotTakeTheOtherGroupsFigureWithIt() throws {
        // Bedtimes around 11 p.m. (signed minutes from midnight, so -60), every night recorded.
        let target = series(.sleepDuration, days: 60) { _ in 437.57 / 60 }
        let grouping = series(.sleepOnsetTime, days: 60) { _ in -60 }
        let pack = builder().build(
            plan: groupedPlan(
                target: .sleepDuration, grouping: .sleepOnsetTime, days: 60, grain: .day,
                // "before 2 a.m." is under +120; "after 5 a.m." is +300 or later.
                bands: [GroupBand(upper: 120), GroupBand(lower: 300)]
            ),
            primary: target, comparison: nil, grouping: grouping
        )

        let section = try #require(pack.section(.stratification))

        // The group that has data keeps its figure, and keeps being the question's FIRST group.
        #expect(section.content.contains("Lower group, "))
        #expect(section.content.contains("time asleep averaged 7h18m"))
        #expect(section.values["sleep_duration.bucket1"] != nil)
        #expect(section.values["sleep_duration.bucket1.n"] == 60)

        // The empty group is stated, and mirrored as an explicit null with a count of 0 — the
        // contract's distinction between a figure withheld and a figure never looked for.
        #expect(section.content.contains("Upper group: no days fall in it."))
        #expect(section.values.keys.contains("sleep_duration.bucket2"))
        #expect(section.values["sleep_duration.bucket2"] == .some(nil))
        #expect(section.values["sleep_duration.bucket2.n"] == 0)

        // No difference, and no number for one either.
        #expect(section.content.contains("Highest minus lowest") == false)
        #expect(section.values["sleep_duration.delta"] == .some(nil))

        // And the reason is the real one.
        let limitations = try #require(pack.section(.limitations))
        #expect(limitations.content.hasPrefix("No days fall in the upper group"))
        #expect(limitations.content.contains("so no difference between the groups is given"))
        #expect(limitations.content.contains("have both") == false,
                "the old sentence claimed a data gap that does not exist")
    }

    // VC-005 SET-03-Q1: one night under six hours against twenty over seven. The short group
    // cannot carry a figure; the twenty-night group can, and did not get to.
    @Test
    func anUnderFloorGroupIsNamedWithItsCountAndTheOtherGroupIsReported() throws {
        // One night of 5h, the rest 7h30m, over 28 days.
        let target = series(.restingHeartRate, days: 28) { $0 == 0 ? 64.8 : 65.11 }
        let grouping = series(.sleepDuration, days: 28) { $0 == 0 ? 5.0 : 7.5 }
        let pack = builder().build(
            plan: groupedPlan(
                target: .restingHeartRate, grouping: .sleepDuration, days: 28, grain: .day,
                bands: [GroupBand(upper: 360), GroupBand(lower: 420)]
            ),
            primary: target, comparison: nil, grouping: grouping
        )

        let section = try #require(pack.section(.stratification))
        #expect(section.content.contains("Lower group, 1 day: too few to give a figure, "
            + "which needs at least 5."))
        #expect(section.values["sleep_duration.bucket1"] == nil)
        #expect(section.values["resting_heart_rate.bucket1"] == .some(nil))
        #expect(section.values["resting_heart_rate.bucket1.n"] == 1)

        // The 27 nights over seven hours are reported as the question's second group.
        #expect(section.content.contains("Upper group, "))
        #expect(section.values["resting_heart_rate.bucket2"] != nil)
        #expect(section.values["resting_heart_rate.bucket2.n"] == 27)
        #expect(section.values["resting_heart_rate.delta"] == .some(nil))

        // CTX-48's two mirrors. Both are numbers the prose states, and before this they were
        // stated and mirrored by nothing, so no verifier could check either of them.
        //
        // `min_per_bucket` belongs to the stratification section because that is where the
        // sentence quoting it lives ("which needs at least 5"), and `bucketN.n_short` belongs to
        // limitations for the same reason — the two sections are ablatable independently, so a
        // reader given only one of them still has the figure its own sentence names.
        #expect(section.values["resting_heart_rate.min_per_bucket"] == 5)

        let limitations = try #require(pack.section(.limitations))
        #expect(limitations.content.contains("The lower group holds only 1 day"))
        #expect(limitations.values["resting_heart_rate.bucket1.n_short"] == 1)

        // The short band carries no edges: CTX-45's `keys` and CTX-48 both say so, and the
        // reference pack `stratified_bands_short_group` carries none.
        #expect(section.values["sleep_duration.bucket1.min"] == nil)
        #expect(section.values["sleep_duration.bucket1.max"] == nil)
    }

    @Test
    func anEmptyBandMirrorsNeitherNumberBecauseItsSentencesStateNone() throws {
        // The other half of CTX-48, and the reason both mirrors are conditional rather than
        // always emitted: "Upper group: no days fall in it" and "No days fall in the upper
        // group, so no difference..." quote no figure, so there is nothing to mirror. The
        // contract says it outright — "An empty band's sentences state no number, so it mirrors
        // neither" — and `stratified_bands_empty_group` carries neither key.
        //
        // Without this test the implementation would pass by emitting both unconditionally,
        // which would disagree with the reference pack while every sentence still read correctly.
        let target = series(.restingHeartRate, days: 28) { _ in 65.0 }
        let grouping = series(.sleepDuration, days: 28) { _ in 7.5 }
        let pack = builder().build(
            plan: groupedPlan(
                target: .restingHeartRate, grouping: .sleepDuration, days: 28, grain: .day,
                bands: [GroupBand(lower: 420), GroupBand(lower: 600)]
            ),
            primary: target, comparison: nil, grouping: grouping
        )

        let section = try #require(pack.section(.stratification))
        #expect(section.content.contains("Upper group: no days fall in it."))
        #expect(section.values["resting_heart_rate.bucket2"] == .some(nil))
        #expect(section.values["resting_heart_rate.bucket2.n"] == 0)
        #expect(section.values["resting_heart_rate.min_per_bucket"] == nil)

        let limitations = try #require(pack.section(.limitations))
        #expect(limitations.content.contains("No days fall in the upper group"))
        #expect(limitations.values["resting_heart_rate.bucket2.n_short"] == nil)
    }

    // MARK: Asking the question back (round-3 scorecard rows 75, 209, 219, 229, 239)

    // SET-04-Q2 names cut-offs on two measurements at once. The resolver declines it, and the
    // contract's shape for that decline is a clarify PACK offering the readings, not a bare
    // error string — `spec/examples/clarify_two_groupings.json` and the three other clarify
    // packs all take the same form.
    //
    // The reason sentence differs from that pack's, because its question is worded "more or
    // less exercise" where the benchmark's names explicit cut-offs. The SHAPE is what the
    // contract fixes, and that is what this asserts.
    @Test
    func aTwoConditionQuestionBecomesAClarifyPackOfferingItsReadings() throws {
        let readings = FactPackBuilder.twoConditionReadings(
            target: .restingHeartRate, conditions: [.sleepDuration, .workoutDuration]
        )
        let pack = builder().clarify(
            question: "Over the last 84 days, compare my average resting heart rate on days "
                + "following at least 7 hours of sleep and at least 30 minutes of exercise "
                + "on the previous day against days following less than 6 hours of sleep and "
                + "less than 15 minutes of exercise on the previous day.",
            reason: SemanticResolverError.twoConditionsReason,
            candidates: readings
        )

        // One primary section and nothing else, as section_policy.non_answer_packs requires.
        #expect(pack.sections.count == 1)
        #expect(pack.sections[0].name == .primary)
        #expect(pack.sections[0].ablatable == false)
        #expect(pack.sections[0].values.isEmpty, "a clarify pack states no figures")
        #expect(pack.sections[0].dates.isEmpty)
        #expect(pack.sectionStatus["stratification"] == .notApplicable)
        #expect(pack.sectionStatus["limitations"] == .notApplicable)

        // The reason, then the readings in the contract's own labels, joined with a comma
        // before "or" as all four reference packs join them.
        let content = try #require(pack.section(.primary)).content
        #expect(content == "The question's groups need two measurements at once; one grouping "
            + "is answered at a time. Possible readings: resting heart rate on days grouped by "
            + "time asleep alone, or resting heart rate on days grouped by workout time alone.")

        // Within the budget LayerConfig already allows for a clarify pack; the reference packs
        // run 47 to 56.
        #expect(pack.totalTokens <= 120)
    }

    // MARK: Which day is paired with which night (round-3 scorecard row 77)

    // VC-005 SET-03-Q2: "compare my average sleep duration on nights following days with at
    // least 30 minutes of recorded exercise against nights following days with no recorded
    // exercise."
    //
    // The figures and counts were right and the model would not stand behind them, because
    // nothing in the pack said which day each night was paired with, so it described the
    // pairing as same-day and hedged. `lagDays: -1` is the pairing; this is it said out loud.
    @Test
    func aNightGroupedByThePreviousDaySaysSo() throws {
        let target = series(.sleepDuration, days: 84) { abs($0) % 2 == 0 ? 7.45 : 7.23 }
        let grouping = series(.workoutDuration, days: 84) { abs($0) % 2 == 0 ? 35.0 : 0.0 }
        let pack = builder().build(
            plan: groupedPlan(
                target: .sleepDuration, grouping: .workoutDuration, days: 84, grain: .day,
                bands: [GroupBand(upper: 1), GroupBand(lower: 30)], lagDays: -1
            ),
            primary: target, comparison: nil, grouping: grouping
        )

        let section = try #require(pack.section(.stratification))
        #expect(section.content.contains("Time asleep on each night is paired with workout time "
            + "on the day before it."))
        // And not the other direction's sentence, which would be about the night before a day.
        #expect(section.content.contains("is the night that ended that morning") == false)
    }

    // Same-day pairing says nothing, because there is nothing surprising to say.
    @Test
    func aSameDayPairingGetsNoPairingSentence() throws {
        let target = series(.restingHeartRate, days: 56) { abs($0) % 2 == 0 ? 62.0 : 68.0 }
        let grouping = series(.stepCount, days: 56) { abs($0) % 2 == 0 ? 9_000 : 3_000 }
        let pack = builder().build(
            plan: groupedPlan(
                target: .restingHeartRate, grouping: .stepCount, days: 56, grain: .day,
                bands: [GroupBand(upper: 4_000), GroupBand(lower: 8_000)]
            ),
            primary: target, comparison: nil, grouping: grouping
        )

        let section = try #require(pack.section(.stratification))
        #expect(section.content.contains("paired with") == false)
    }

    // MARK: Named bands

    @Test
    func aBandPackNamesTwoGroupsAndReportsWhatFellBetweenThem() throws {
        // "compare my average resting heart rate on days following nights with less than 6
        // hours of sleep against days following nights with at least 7 hours" -- two bands with
        // an hour between them. Nights of six and a half hours are evidence about neither.
        let target = series(.restingHeartRate, days: 56) {
            let sleep = abs($0) % 3
            return sleep == 0 ? 68.0 : (sleep == 1 ? 65.0 : 62.0)
        }
        // Hours: 5h, 6h30m, 7h30m. The bands below are in canonical minutes.
        let grouping = series(.sleepDuration, days: 56) {
            let band = abs($0) % 3
            return band == 0 ? 5.0 : (band == 1 ? 6.5 : 7.5)
        }
        let pack = builder().build(
            plan: groupedPlan(
                target: .restingHeartRate, grouping: .sleepDuration, days: 56, grain: .day,
                bands: [GroupBand(upper: 360), GroupBand(lower: 420)]
            ),
            primary: target, comparison: nil, grouping: grouping
        )

        let section = try #require(pack.section(.stratification))
        #expect(section.content.hasPrefix("Days were split into groups by time asleep."))
        #expect(section.content.contains("Lower group, "))
        #expect(section.content.contains("Upper group, "))
        #expect(section.content.contains("third") == false, "two named bands are not thirds")
        // Only two groups are mirrored, so nothing claims a third.
        #expect(section.values["resting_heart_rate.bucket2"] != nil)
        #expect(section.values["resting_heart_rate.bucket3"] == nil)

        // The nights in the gap are stated, not swept into a group — in the contract's words
        // now, which do not assume there were two groups, and with the figure mirrored so a
        // verifier can check it. It was stated in prose and mirrored by nothing. (CTX-45)
        let limitations = try #require(pack.section(.limitations))
        #expect(limitations.content.contains(
            "fell outside the groups the question names and were left out."))
        #expect(limitations.values["resting_heart_rate.n_periods_outside"] != nil)

        // And the prose is still fully grounded.
        let report = GroundingVerifier().verify(text: section.content, against: pack)
        #expect(report.ungrounded.isEmpty, "ungrounded: \(report.ungrounded)")
    }

    // MARK: Below the floor

    @Test
    func tooLittleDataStillCarriesTheSectionAndSaysWhy() throws {
        // Nine days cannot be split into thirds of five. The absence is reported rather than
        // the question being answered about something else.
        let target = series(.restingHeartRate, days: 9) { Double(60 + abs($0)) }
        let grouping = series(.stepCount, days: 9) { Double(1_000 * abs($0)) }
        let pack = builder().build(
            plan: groupedPlan(target: .restingHeartRate, grouping: .stepCount, days: 9, grain: .day),
            primary: target, comparison: nil, grouping: grouping
        )
        let section = try #require(pack.section(.stratification))
        #expect(pack.sectionStatus["stratification"] == .included)
        #expect(section.content.contains("were not split into thirds, because too few days"))
        #expect(section.values.isEmpty, "no group figures exist to state")

        let limitations = try #require(pack.section(.limitations))
        #expect(limitations.content.contains("There were too few days with data for this, so it was not computed."))
    }

    // MARK: Grounding

    @Test
    func everyNumberInTheSectionIsInItsOwnValuesMirror() throws {
        // The verifier reads the mirror, so a group edge or size stated in the prose but left
        // out of the mirror reads to it as a number the model invented.
        let pack = wellFormedPack()
        let section = try #require(pack.section(.stratification))
        let report = GroundingVerifier().verify(text: section.content, against: pack)
        #expect(report.ungrounded.isEmpty, "ungrounded: \(report.ungrounded)")
        #expect(report.ungroundedDates.isEmpty)
    }

    @Test
    func theGroupedPackGetsTheWiderRelationshipBudget() {
        // Three group lines with edges and counts do not fit a single measurement's budget.
        #expect(PackIntent.forOperation(.stratifiedCompare) == .relationship)
        #expect(PackIntent.forOperation(.value) == .measurement)
    }
}
