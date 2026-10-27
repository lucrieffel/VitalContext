// Workout time against Apple exercise minutes.
//
// The dataset stores both (workout_duration and exercise_minutes) and they are not the same
// measure: a day can have zero workout time and non-zero exercise minutes, because Apple
// credits brisk walking as exercise without a recorded workout. The benchmark answer keys
// score every "workout" question on workout_duration, so resolving one to exerciseTime
// produces a confidently wrong answer rather than a near one — VC-003 has 18 days with a zero
// workout against 7 with zero exercise minutes, and VC-005 18 against 9.
//
// The resolver mapped "workout" and "workout time" to .exerciseTime, which is how four round-2
// cases were lost. These tests pin the split so it cannot quietly close again.
// (scorecard round 2: "used exercise time instead of workout time")

import Foundation
import Testing
import HealthDataKit
import SemanticKit
import SemanticLayerKit

private let reference = ReferenceClock.datasetEnd

@Suite("WorkoutMetric")
struct WorkoutMetricTests {
    private let resolver = BaselineSemanticResolver()

    private func metric(_ question: String) throws -> HealthMetric {
        try resolver.resolve(question: question, now: reference).primary.metric
    }

    // MARK: The split

    @Test
    func workoutResolvesToWorkoutDuration() throws {
        #expect(try metric("How much workout time did I record in the last 28 days?") == .workoutDuration)
        #expect(try metric("What was my average workout duration over the last 7 days?") == .workoutDuration)
        #expect(try metric("How many minutes of workouts did I do last week?") == .workoutDuration)
    }

    @Test
    func theBareWordExerciseNowMeansWorkoutTime() throws {
        // This test used to assert the opposite, on the grounds that remapping the bare word
        // would re-point every existing exercise question. It does, and it was taken anyway
        // (decision 2026-10-26): the scorecard says to "read 'exercise' in a question as
        // workout time, as the answer keys do", and the keys are the authority on what a
        // scored question means.
        #expect(try metric("How much exercise did I get in the last 28 days?") == .workoutDuration)
        #expect(try metric("Did I exercise much in the last 7 days?") == .workoutDuration)
    }

    @Test
    func appleExerciseMinutesStayReachableByName() throws {
        // The measure does not become unreachable: naming it wins, because "exercise time" and
        // "exercise minutes" are longer phrases than "exercise" and the table is sorted
        // longest-first.
        #expect(try metric("What were my exercise minutes over the last 7 days?") == .exerciseTime)
        #expect(try metric("How much exercise time did I record last week?") == .exerciseTime)
    }

    @Test
    func aZeroWorkoutQuestionDoesNotResolveToExerciseMinutes() throws {
        // The shape of the case that was scored wrong: the question is about workouts, and
        // answering it from exercise minutes gives a different count of zero days.
        let question = "In the last 28 days, is a zero workout duration the same as a missing one?"
        #expect(try metric(question) == .workoutDuration)
    }

    // MARK: Precedence

    @Test
    func workoutTimeBeatsTheBareExerciseWord() throws {
        // Both words appear. Longest-match ordering has to pick the one the question is about:
        // "workout time" is longer than "exercise", so it wins regardless of word order.
        #expect(try metric("Did my workout time change on days I exercise, over the last 90 days?") == .workoutDuration)
        #expect(try metric("On days I exercise, what was my workout time in the last 90 days?") == .workoutDuration)
    }

    @Test
    func exerciseTimeIsStillLongerThanWorkout() throws {
        // The mirror of the above: "exercise time" (13) outranks "workout" (7), so a question
        // naming exercise time explicitly is not dragged onto workoutDuration.
        #expect(try metric("How did my exercise time compare on workout days in the last 90 days?") == .exerciseTime)
    }

    // MARK: Registration

    @Test
    func theTwoMetricsAreDistinctThroughoutTheRegistry() {
        let workout = MetricRegistry.definition(for: .workoutDuration)
        let exercise = MetricRegistry.definition(for: .exerciseTime)
        #expect(workout.id != exercise.id)
        #expect(workout.displayName != exercise.displayName)
        // Both are minutes summed over the window, which is exactly why they are easy to
        // confuse and why the distinction has to live in the synonyms.
        #expect(workout.canonicalUnit == exercise.canonicalUnit)
        #expect(workout.kind == .cumulative)
    }

    @Test
    func workoutDurationStaysOutOfTheGenerableSet() {
        // Queryable by the tool and the dataset source, not widened into the on-device
        // guided-decoding enum: that is an app-side decision.
        #expect(GenerableMetric(.workoutDuration) == nil)
    }

    @Test
    func theirDatasetVariablesDoNotCollide() {
        // The ids the fact pack emits and the dataset keys off. If these ever matched, the
        // two measures would be indistinguishable downstream of the resolver.
        #expect(MetricID.id(for: .workoutDuration) == "workout_duration")
        #expect(MetricID.id(for: .exerciseTime) == "exercise_minutes")
    }
}
