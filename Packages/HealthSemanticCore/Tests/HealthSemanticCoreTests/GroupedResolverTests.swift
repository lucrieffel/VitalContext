// Reading a grouping question, against the round-2 questions verbatim.
//
// The question texts here are the ones Frank's evaluation files ask, copied exactly. Before
// this path existed each of them resolved to `.value` over the DEFAULT seven days and answered
// with one overall average — the scorecard's "the semantic layer gave the model only one
// overall average, so the model could not answer". A paraphrase would not prove that is fixed,
// so these are the real strings.
//
// They assert the PLAN only. Whether the figures are right is Stratification's business and is
// tested separately; whether the prose is right is the section's.

import Foundation
import Testing
import HealthDataKit
import SemanticLayerKit
import SyntheticSource
// @testable to reach the grouped reader's internal helpers directly, the same way
// SemanticLayerKitTests reaches ValueFormatter's. The plan assertions above go through the
// public resolve(), so the public contract is covered either way.
@testable import SemanticKit

private let reference = ReferenceClock.datasetEnd
private let resolver = BaselineSemanticResolver()

private func plan(_ question: String) throws -> QueryPlan {
    try resolver.resolve(question: question, now: reference)
}

/// For a question about the whole record, which cannot be placed from the clock alone.
private func plan(_ question: String, recordStart: Date) throws -> QueryPlan {
    try resolver.resolve(
        question: question, now: reference, priorContext: nil, recordStart: recordStart
    )
}

@Suite("GroupedResolver")
struct GroupedResolverTests {

    // MARK: The round-2 questions

    @Test
    func theWeeklyExerciseQuestionPlansWeeksOfWorkoutTime() throws {
        let built = try plan(
            "Over the last 182 days, how did my sleep differ between the third of weeks with "
            + "the most exercise and the third with the least exercise?"
        )
        #expect(built.operation == .stratifiedCompare)
        #expect(built.primary.metric == .sleepDuration, "sleep is what is reported")
        // Frank's correction for this case: "the weeks are ranked by exercise minutes, but the
        // question is scored on workout time". The bare word "exercise" now resolves to workout
        // time, so the plan matches the key.
        #expect(built.stratifyBy?.metric == .workoutDuration, "ranked by workout time")
        #expect(built.grain == .week, "'third of weeks' names the grain")
        #expect(built.stratifyBy?.bands.isEmpty == true, "thirds, not named bands")
        #expect(built.comparison == nil, "a grouped plan carries no comparison period")
    }

    @Test
    func theRestingHeartRateBySleepQuestionReadsItsTwoBands() throws {
        let built = try plan(
            "Over the last 56 days, compare my average resting heart rate on days following "
            + "nights with less than 6 hours of sleep against days following nights with at "
            + "least 7 hours of sleep. How large was the difference, and how many valid days "
            + "contributed to each group?"
        )
        #expect(built.operation == .stratifiedCompare)
        #expect(built.primary.metric == .restingHeartRate)
        #expect(built.stratifyBy?.metric == .sleepDuration)
        #expect(built.grain == .day, "'on days' names day grain even over 56 days")

        // "less than 6 hours" and "at least 7 hours", in canonical minutes, with the hour
        // between them belonging to neither group.
        let bands = try #require(built.stratifyBy?.bands)
        #expect(bands.count == 2)
        #expect(bands[0].upper == 360)
        #expect(bands[1].lower == 420)
        #expect(bands[0].contains(390) == false)
        #expect(bands[1].contains(390) == false)

        // Sleep is dated by the morning it ends, so "days following nights with" needs no
        // offset: the night before day D is the sleep row dated D.
        #expect(built.stratifyBy?.lagDays == 0)
    }

    @Test
    func theSleepAfterExerciseQuestionPairsThePreviousDay() throws {
        let built = try plan(
            "Over the last 84 days, compare my average sleep duration on nights following days "
            + "with at least 30 minutes of recorded exercise against nights following days with "
            + "no recorded exercise. Exclude days with missing exercise records and report the "
            + "number of valid comparisons in each group."
        )
        #expect(built.operation == .stratifiedCompare)
        #expect(built.primary.metric == .sleepDuration)
        // Frank's correction again: scored on workout time, not exercise minutes.
        #expect(built.stratifyBy?.metric == .workoutDuration)
        // The sleep dated D follows the day dated D-1, so this one DOES need the offset.
        #expect(built.stratifyBy?.lagDays == -1)

        let bands = try #require(built.stratifyBy?.bands)
        #expect(bands.count == 2)
        // "no recorded exercise" is exactly zero, written [0, 1) so a recorded 0 is in it and
        // a recorded 1 is not; "at least 30 minutes" is the other band. Days of 1 to 29
        // minutes are in neither, which is what the question asks for.
        #expect(bands[0].lower == 0)
        #expect(bands[0].upper == 1)
        #expect(bands[1].lower == 30)
        #expect(bands[0].contains(0))
        #expect(bands[0].contains(12) == false)
        #expect(bands[1].contains(12) == false)
    }

    @Test
    func theStepsQuestionReadsAThousandsSeparator() throws {
        let built = try plan(
            "During the last 90 days, was my average resting heart rate different on days with "
            + "at least 8,000 recorded steps compared with days fewer than 4,000? Calculate the "
            + "difference using only days with valid measurements for both metrics, and report "
            + "the sample sizes."
        )
        #expect(built.operation == .stratifiedCompare)
        #expect(built.primary.metric == .restingHeartRate)
        #expect(built.stratifyBy?.metric == .stepCount)

        let bands = try #require(built.stratifyBy?.bands)
        #expect(bands.count == 2)
        #expect(bands[0].upper == 4_000, "'fewer than 4,000' survives the comma")
        #expect(bands[1].lower == 8_000)
        // The four thousand steps between the bands belong to neither.
        #expect(bands[0].contains(6_000) == false)
        #expect(bands[1].contains(6_000) == false)
    }

    @Test
    func theBedtimeQuestionReadsClockTimesAsSignedMinutesFromMidnight() throws {
        // "Across my full record" needs the first day data exists for; the clock cannot
        // supply it. VC-003's record is 400 days.
        let recordStart = ReferenceClock.calendar.date(byAdding: .day, value: -399, to: reference)!
        let built = try plan(
            "Across my full record, how did sleep duration differ on days when sleep began "
            + "after 5 a.m. versus before 2 a.m.?",
            recordStart: recordStart
        )
        #expect(built.primary.start == ReferenceClock.calendar.startOfDay(for: recordStart))
        #expect(built.primaryLabel == "the whole record")
        #expect(built.operation == .stratifiedCompare)
        #expect(built.primary.metric == .sleepDuration, "sleep duration is what is reported")
        #expect(built.stratifyBy?.metric == .sleepOnsetTime, "the bedtime forms the groups")

        // The dataset stores a bedtime as signed minutes from midnight, so 2 a.m. is 120 and
        // 5 a.m. is 300.
        let bands = try #require(built.stratifyBy?.bands)
        #expect(bands.count == 2)
        #expect(bands.contains { $0.upper == 120 }, "before 2 a.m.")
        #expect(bands.contains { $0.lower == 300 }, "after 5 a.m.")
    }

    @Test
    func aQuestionThatLeadsWithItsConditionIsNotReadBackwards() throws {
        // "On days I exercise, what was my workout time?" states the condition first. Reading
        // the first measurement named as the reported one makes this report exercise minutes
        // grouped by workout time - exactly inverted. The roles come from each measurement's
        // position relative to the condition, not from the order they are named.
        // "exercise" and "workout time" now mean the same measure, so this needs two that do
        // not: the condition is about steps and the question is about resting heart rate.
        let built = try plan(
            "On days with more steps, what was my resting heart rate over the last 90 days?"
        )
        #expect(built.primary.metric == .restingHeartRate, "the heart rate is what is asked for")
        #expect(built.stratifyBy?.metric == .stepCount, "the condition groups by steps")
    }

    // MARK: Ordinary questions must not be dragged onto this path

    @Test
    func aSingleMetricQuestionIsUnaffected() throws {
        let built = try plan("What was my average sleep duration over the last 28 days?")
        #expect(built.operation == .value)
        #expect(built.stratifyBy == nil)
        #expect(built.metrics == nil)
        #expect(built.grain == nil)
    }

    @Test
    func aTwoPeriodComparisonIsStillAComparison() throws {
        // "compare" on its own is not a grouping cue: this is one measurement over two periods.
        let built = try plan(
            "How did my average daily steps in the last 28 days compare with the previous 28 days?"
        )
        #expect(built.operation == .comparison)
        #expect(built.stratifyBy == nil)
        #expect(built.comparison != nil)
    }

    @Test
    func aQuestionNamingTwoMeasuresButNoConditionIsNotGrouped() throws {
        // Two metrics is not enough; there has to be a condition on days or weeks.
        let built = try plan("What were my steps and resting heart rate over the last 28 days?")
        #expect(built.operation != .stratifiedCompare)
        #expect(built.stratifyBy == nil)
    }

    // MARK: End to end

    /// Resolves the question, fetches both series the way the console does, and builds the pack.
    private func packFor(_ question: String, seed: UInt64 = 31) async throws -> (QueryPlan, FactPack) {
        let built = try plan(question)
        let source = makeSyntheticSource(seed: seed)
        let primary = try await source.query(built.primary, flags: .default)

        var groupingQuery = built.primary
        groupingQuery.metric = try #require(built.stratifyBy?.metric)
        groupingQuery.aggregation = .dailySeries
        let grouping = try await source.query(groupingQuery, flags: .default)

        let pack = FactPackBuilder(
            config: LayerConfig(representation: .full, referenceDate: reference),
            calendar: ReferenceClock.calendar
        ).build(plan: built, primary: primary, comparison: nil, grouping: grouping)
        return (built, pack)
    }

    @Test
    func aQuestionStringProducesAGroupedPackWithNoHandBuiltPlan() async throws {
        // The whole point of this phase: a question goes in, groups come out. Everything before
        // it needed a plan built by hand, so nothing a person could type reached the section.
        let (built, pack) = try await packFor(
            "Over the last 182 days, compare my resting heart rate on days with more steps "
            + "against days with fewer steps."
        )
        #expect(built.operation == .stratifiedCompare)
        #expect(built.grain == .day)

        #expect(pack.sectionStatus["stratification"] == .included)
        let section = try #require(pack.section(.stratification))
        #expect(section.content.hasPrefix("Days were split into thirds by steps."))
        #expect(section.content.hasSuffix(
            "This shows an association only. It does not show that one measurement caused the other."
        ))
        // Three groups, each mirrored, and the difference between the outer two.
        #expect(section.values["resting_heart_rate.bucket1"] != nil)
        #expect(section.values["resting_heart_rate.bucket3"] != nil)
        #expect(section.values["resting_heart_rate.delta"] != nil)
        #expect(section.values["steps.bucket1.min"] != nil)
        // Fully grounded, so the model is handed nothing it cannot cite.
        #expect(GroundingVerifier().verify(text: section.content, against: pack).ungrounded.isEmpty)
    }

    @Test
    func weekGrainOnTheSyntheticSourceFallsBelowTheFloorAndSaysSo() async throws {
        // Not a defect, and worth pinning: SyntheticSource drops a non-wear day every ninth day
        // by design, so almost no week has the grouping measurement recorded on EVERY one of its
        // days and the completeness rule leaves nearly all of them out. The honest outcome is
        // the below-floor section rather than groups built from the weeks that happen to be
        // whole.
        //
        // Real data is far cleaner: the contract's own week-grain example groups 23 of 26 weeks.
        // Anything sweeping week-grain grouping over the synthetic source will see this, so it
        // is better stated here than rediscovered as a mystery.
        let (built, pack) = try await packFor(
            "Over the last 182 days, how did my sleep differ between the third of weeks with "
            + "the most exercise and the third with the least exercise?"
        )
        #expect(built.grain == .week)
        #expect(pack.sectionStatus["stratification"] == .included)

        let section = try #require(pack.section(.stratification))
        #expect(section.content.contains("were not split into thirds, because too few weeks"))
        #expect(section.values.isEmpty)

        let limitations = try #require(pack.section(.limitations))
        #expect(limitations.content.contains("so it was not computed."))
    }

    // MARK: Finding every measurement, in order

    @Test
    func theLongerPhraseClaimsItsSpanSoHeartRateIsNotDoubleCounted() {
        // "resting heart rate" contains "heart rate". Masking each match before looking again
        // is what stops one phrase being read as two measurements.
        let found = BaselineSemanticResolver.matchMetrics(
            in: "compare my resting heart rate on days with more steps"
        )
        #expect(found == [.restingHeartRate, .stepCount])
        #expect(found.contains(.heartRate) == false)
    }

    @Test
    func measurementsComeBackInTheOrderTheQuestionNamesThem() {
        let forward = BaselineSemanticResolver.matchMetrics(
            in: "how did my sleep differ on days with more steps"
        )
        #expect(forward == [.sleepDuration, .stepCount])

        let reversed = BaselineSemanticResolver.matchMetrics(
            in: "how did my steps differ on days with more sleep"
        )
        #expect(reversed == [.stepCount, .sleepDuration])
    }

    // MARK: Grain

    @Test
    func aNamedGrainIsHonouredAndNeverEscalated() {
        // CTX-33: "on days I exercise" is day grain even over a year, and the window is never
        // stretched to reach a grain.
        #expect(BaselineSemanticResolver.grain(in: "on days with more steps", windowDays: 365) == .day)
        #expect(BaselineSemanticResolver.grain(in: "in weeks when i exercised", windowDays: 30) == .week)
    }

    @Test
    func anUnnamedGrainFollowsTheWindowLength() {
        // Fifteen weeks is the floor for grouping, so a shorter window cannot be grouped by week.
        #expect(BaselineSemanticResolver.grain(in: "differ between thirds", windowDays: 104) == .day)
        #expect(BaselineSemanticResolver.grain(in: "differ between thirds", windowDays: 105) == .week)
    }
}
