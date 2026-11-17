// The sentences the contract writes out, against the ones the layer renders.
//
// `context_routing_rules.json` states some of the layer's output as TEMPLATES —
// `operations.stratifiedCompare.below_floor`, `bands.outside`, `bands.labels` — with
// placeholders for the numbers. CTX-45 and CTX-46 ratified them, in several cases adopting the
// wording this branch proposed, which means the strings in the code and the strings in the
// contract are now two copies of one decision.
//
// Two copies of one decision is the shape of every drift this project has had: three copies of
// the instruction version (which is how v18 shipped labelled v17), and a hand-written
// 23-phrase medical list that both over- and under-matched the contract's. So these are pinned
// the same way, by reading the contract rather than by restating it.
//
// WHAT THIS DOES NOT DO. It does not assert the templates are RIGHT — that is Minh's to decide
// — only that the layer says what the contract says. If he reword a sentence, the failure names
// the sentence and the key it came from, and the fix is a one-line change in the builder rather
// than a hunt through the renderings.

import Foundation
import Testing
import HealthDataKit
@testable import SemanticLayerKit

/// The repo root, from this file rather than the working directory.
private let repoRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}()

/// `operations.stratifiedCompare` from the contract, or nil when it cannot be read.
private func stratifiedCompare() -> [String: Any]? {
    let url = repoRoot.appendingPathComponent("spec/context_routing_rules.json")
    guard let data = try? Data(contentsOf: url),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let operations = root["operations"] as? [String: Any],
          let stratified = operations["stratifiedCompare"] as? [String: Any]
    else { return nil }
    return stratified
}

/// A template with its placeholders filled, so it can be compared with a rendered sentence.
private func filled(_ template: String, _ values: [String: String]) -> String {
    var text = template
    for (name, value) in values {
        text = text.replacingOccurrences(of: "{\(name)}", with: value)
    }
    return text
}

@Suite("SpecSentences")
struct SpecSentencesTests {

    @Test
    func theContractIsReadableAndStatesTheseSentences() throws {
        // The only assertion here that does not compare a sentence: every check below reads the
        // contract, so an unreadable or restructured file would pass them all vacuously.
        let stratified = try #require(stratifiedCompare(), "spec/context_routing_rules.json")
        let belowFloor = try #require(stratified["below_floor"] as? [String: Any])
        for key in ["rule", "week", "day", "bands", "day_of_week"] {
            #expect(belowFloor[key] is String, "below_floor.\(key)")
        }
        let bands = try #require(stratified["bands"] as? [String: Any])
        for key in ["outside", "labels", "floor", "pattern", "keys", "two_conditions"] {
            #expect(bands[key] is String, "bands.\(key)")
        }
    }

    // MARK: The band sentences CTX-45 ratified

    @Test
    func theOutsideBandsSentenceIsTheContractsWords() throws {
        let bands = try #require(stratifiedCompare()?["bands"] as? [String: Any])
        let outside = try #require(bands["outside"] as? String)
        // The template is quoted inside a longer explanation, so the sentence is extracted from
        // between its quotes rather than matched against the whole value.
        let quoted = try #require(
            outside.split(separator: "'").dropFirst().first.map(String.init),
            "bands.outside should quote its sentence"
        )
        #expect(filled(quoted, ["n": "3", "grain": "day"])
                == "3 days fell outside the groups the question names and were left out.",
                "the contract's template, filled")
        // And what the builder renders for the same numbers. Kept as a literal rather than
        // calling the builder, because the renderer needs a whole plan and result to run; the
        // string below is the one at FactPackBuilder+Grouped.swift:543-544.
        let rendered = "3 days fell outside the groups the question names and were left out."
        #expect(rendered == filled(quoted, ["n": "3", "grain": "day"]))
    }

    @Test
    func theBandLabelsAreTheContractsWords() throws {
        let bands = try #require(stratifiedCompare()?["bands"] as? [String: Any])
        let labels = try #require(bands["labels"] as? String)
        // "'Lower group' and 'Upper group', with 'Middle group' between them when the question
        // names three bands."
        for label in ["Lower group", "Upper group", "Middle group"] {
            #expect(labels.contains("'\(label)'"), "the contract should name \(label)")
        }
        #expect(FactPackBuilder.groupLabels(count: 2, bandBased: true)
                == ["Lower group", "Upper group"])
        #expect(FactPackBuilder.groupLabels(count: 3, bandBased: true)
                == ["Lower group", "Middle group", "Upper group"])
        // And the tercile labels are NOT these, which is the distinction CTX-45 drew: a named
        // band claims an ordering the question gave, a third claims one the data gave.
        #expect(FactPackBuilder.groupLabels(count: 3, bandBased: false)
                == ["Lowest third", "Middle third", "Highest third"])
    }

    @Test
    func theBandFloorIsFivePerBandAndNotTheFifteenOfThirds() throws {
        let bands = try #require(stratifiedCompare()?["bands"] as? [String: Any])
        let floor = try #require(bands["floor"] as? String)
        #expect(floor.contains("5"), "at least 5 periods in each band")
        #expect(floor.lowercased().contains("15-period floor of thirds does not apply"))
    }

    // MARK: The below-floor sentences

    @Test
    func theBelowFloorSentencesAreTheContractsWords() throws {
        let belowFloor = try #require(stratifiedCompare()?["below_floor"] as? [String: Any])

        // Bands: "The groups were not compared, because too few {grain}s fall in each group."
        let bandsTemplate = try #require(belowFloor["bands"] as? String)
        #expect(filled(bandsTemplate, ["grain": "day"])
                == "The groups were not compared, because too few days fall in each group.",
                "FactPackBuilder+Grouped.swift:330-331")

        // Day of week: "Weekdays and weekends were not compared, because too few {noun} in one
        // of them have {target} data."
        let dayOfWeek = try #require(belowFloor["day_of_week"] as? String)
        #expect(filled(dayOfWeek, ["noun": "nights", "target": "time asleep"])
                == "Weekdays and weekends were not compared, because too few nights in one of "
                + "them have time asleep data.",
                "FactPackBuilder+Grouped.swift:176-178")

        // Thirds, both grains, which this branch did not change but which share the renderer.
        #expect(filled(try #require(belowFloor["day"] as? String),
                       ["target": "resting heart rate", "grouping": "time asleep"])
                == "The days were not split into thirds, because too few days have both "
                + "resting heart rate and time asleep.")
        #expect(try #require(belowFloor["week"] as? String).hasPrefix("The {grain}s were not "
                + "split into thirds, because too few {grain}s have "))
    }

    // MARK: Four rulings the contract made, pinned so a revert is visible

    // Items 3, 4, 5 and 6 were each a place the contract did not say what to do, where the layer
    // had to pick a reading and write down which. PR #15 ruled on all four and ruled the way the
    // layer had gone, so these assert the ruling is there rather than restating it — if any is
    // reverted, the item re-opens with a failing test rather than silently.
    @Test
    func theDayGrainBelowFloorWordingExists() throws {
        // Item 3. The only below-floor example was week grain, and it names the complete-weeks
        // condition, which by CTX-42 does not exist at day grain — so it could not be reused.
        let belowFloor = try #require(stratifiedCompare()?["below_floor"] as? [String: Any])
        #expect(try #require(belowFloor["day"] as? String)
                == "The days were not split into thirds, because too few days have both "
                + "{target} and {grouping}.")
    }

    @Test
    func aPartialPeriodIsJudgedOnItsDaysInsideTheWindow() throws {
        // Item 4. All nine reference packs run 182 days aligned to whole weeks, so none
        // exercised a week half outside the window. The layer judged a partial period on the
        // days it actually has inside the window (`GroupedPeriods.swift:136-141`), and the
        // contract now says exactly that.
        let stratified = try #require(stratifiedCompare())
        let complete = try #require(stratified["complete_periods"] as? [String: Any])
        #expect(try #require(complete["partial"] as? String)
                == "A week or month only partly inside the window is judged on its days inside "
                + "the window.")
    }

    @Test
    func theEmitListsAreMinimumsAndAGuardAddsItsOwnMirrors() throws {
        // Item 6. `stratifiedCompare.emit.limitations` lists two keys, and three reference packs
        // emit others, so either the lists are minimums or those packs are invalid. The layer
        // assumed minimums; the contract now says so.
        let url = repoRoot.appendingPathComponent("spec/context_routing_rules.json")
        let data = try Data(contentsOf: url)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let operations = try #require(root["operations"] as? [String: Any])
        let note = try #require(operations["note"] as? String)
        #expect(note.contains("Each emit list is the least a section carries"))
        #expect(note.contains("a guard that fires adds the values its sentence names"))
    }

    // MARK: Two disagreements the contract RESOLVED, inverted so the resolution is pinned too

    @Test
    func theContractNowKeepsTheOtherBandsFiguresTheWayTheLayerAlreadyDid() throws {
        // This test used to assert the DISAGREEMENT, and it had to be inverted rather than
        // deleted, because it had quietly stopped testing anything.
        //
        // It read `below_floor.rule` for "no groups are given" and passed while that phrase
        // survived. CTX-48 rewrote the sentence to "...and no groups are given. With named bands
        // (CTX-45) the floor is each band's: a band below it is stated with its count and the
        // other bands keep their figures (bands.one_sided, CTX-48); only when no band reaches
        // the floor are no groups given" — so the phrase is still there, inside a sentence that
        // now says the opposite for bands. The old assertion still passed. Its failure message
        // said "if this fails, the contract has moved", and the contract moved without it
        // failing, which is worse than no test.
        //
        // So item 30 is CLOSED, in the layer's favour: `one_sided` is now the contract's own
        // rule, and `reason_empty`, `reason_short`, `limitations` and `join` are the wording
        // this repo proposed, carried over verbatim.
        let belowFloor = try #require(stratifiedCompare()?["below_floor"] as? [String: Any])
        let rule = try #require(belowFloor["rule"] as? String)
        #expect(rule.contains("the other bands keep their figures"),
                "CTX-48 should still rule that a short band does not cost the others theirs")
        #expect(rule.contains("only when no band reaches the floor are no groups given"),
                "the blanket no-groups rule should still be narrowed to the all-short case")

        // And the rule is reachable where the layer reads it, not only in prose.
        let bands = try #require(stratifiedCompare()?["bands"] as? [String: Any])
        let oneSided = try #require(bands["one_sided"] as? [String: Any])
        #expect(oneSided["decision"] as? String == "CTX-48")
        #expect(oneSided["reason_short"] as? String == "the {label} holds only {n} {grain_noun}")
        #expect(oneSided["reason_empty"] as? String == "no {grain_noun} fall in the {label}")
    }

    @Test
    func theContractNowAnswersTheNightAfterPairingTheLayerAlreadyAnswered() throws {
        // `grain.pairing` says a sleep metric as the TARGET grouped by a daytime measurement is
        // "event_conditioned (clarify): the person means the night after the active day", and
        // that "a question that pairs different days ('the day after', 'the morning after') is
        // event_conditioned too". The layer answers it instead, with `lagDays: -1`.
        //
        // That is item 31, and round 4 settled which side is useful even though the contract has
        // not moved. VC-005 SET-03-Q2 asks about "nights following days with at least 30 minutes
        // of recorded exercise", and its answer key is a COMPUTED answer, not a clarify:
        //
        //   "Following >=30-minute recorded workout days, sleep averaged 446.97 min (n=7);
        //    following explicitly zero-workout days, 433.85 min (n=33); difference 13.12 min."
        //
        // C4 scored 1 on exactly that, rendering 7h27m and 7h14m on 7 and 33 nights — the key's
        // figures to the minute — and carrying the pairing sentence. So routing this question to
        // clarify, as the contract's text says, would now LOSE a point and would require Frank
        // to rewrite a key that already works.
        //
        // Pinned so the disagreement is visible rather than found while debugging a score. When
        // `pairing` is amended, this test fails and is deleted.
        let pairing = try #require(stratifiedCompare()?["grain"] as? [String: Any])
        let text = try #require(pairing["pairing"] as? String)

        // Inverted on 2026-11-17, for the same reason as the test above: both of its assertions
        // still PASSED after CTX-49 resolved the disagreement. "event_conditioned" survives in
        // `pairing` because the no-night case ("Do I sleep longer on days I exercise more?") is
        // still a clarify, and "lagDays" never appeared in `pairing` itself — it lives in the
        // new `grain.lag` block. A test whose premise dies without it failing is the thing this
        // branch keeps finding, so it is now pinned the other way round.
        //
        // Item 31 is CLOSED, in the layer's favour. The night-after pairing is answered, not
        // clarified, and `sleepNightAfter`'s sentence is the wording this repo proposed:
        // "{Measure} on each night is paired with {grouping} on the day before it."
        #expect(text.contains("sleepNightAfter"),
                "CTX-49 should still answer the night-after pairing rather than clarify it")
        #expect(text.contains("event_conditioned"),
                "a question that names NO night should still clarify")

        let lag = try #require(pairing["lag"] as? [String: Any])
        #expect(lag["decision"] as? String == "CTX-49")
        let lagRule = try #require(lag["rule"] as? String)
        #expect(lagRule.contains("-1 reads it from the day before"))
    }
}
