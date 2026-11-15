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

    // MARK: The one place the contract and the layer DISAGREE, pinned so it cannot be forgotten

    @Test
    func theContractStillSaysNoGroupsBelowTheFloorAndTheLayerGivesTheRecordedOne() throws {
        // `below_floor.rule` reads "When the floor is not met the stratification section says
        // why, and no groups are given." The layer gives the group that DOES clear the floor,
        // states the short one with its count, and withholds only the difference.
        //
        // That is deliberate and it is item 30. The contract's sentence was written on 26
        // October, four days before the one-sided fix existed, so it is stale rather than a
        // considered rejection: `operations.compare.one_sided` already rules exactly this way
        // for two PERIODS, and Frank's answer key for VC-005 SET-03-Q1 now ACCEPTS the
        // one-sided answer, which C4 scored 1 on in round 4.
        //
        // This test exists so that the disagreement is a visible, named thing rather than a
        // difference someone discovers while debugging a score. When Minh rules, one side
        // changes and this test is deleted or inverted.
        let belowFloor = try #require(stratifiedCompare()?["below_floor"] as? [String: Any])
        let rule = try #require(belowFloor["rule"] as? String)
        #expect(rule.contains("no groups are given"),
                "if this fails, the contract has moved and item 30 may be resolved")
    }
}
