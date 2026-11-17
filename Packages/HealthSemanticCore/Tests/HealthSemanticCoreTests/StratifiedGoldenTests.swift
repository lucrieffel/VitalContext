// The contract's own reference packs, used as a check on our arithmetic.
//
// `spec/examples/stratified_*.json` were built from the real dataset by the contract's author.
// We cannot reproduce their figures without that data, but we can check that the rules this
// repo implements are the rules those packs obey — the tercile split, the group sizes, the
// difference between the highest and lowest group, the edges, and the token count. If our
// formula disagreed with theirs, these would diverge on at least one of them.
//
// There were nine when this was written and there are thirteen now: CTX-48 and CTX-49 added
// four band packs. Nothing here counts them by hand any more — see
// `theReferencePacksOnDiskAreExactlyTheOnesTheContractLists`.
//
// This is also the only test that reads the spec directory, so it doubles as a tripwire: if
// the examples are regenerated with different rules, this fails rather than the disagreement
// being found during an evaluation run.

import Foundation
import Testing
import HealthDataKit
import SemanticLayerKit

/// The repo root, found from this file rather than from the working directory, so the test
/// passes whether it is run from the package directory or from a container mount.
private let repoRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { url.deleteLastPathComponent() }   // .../Tests/HealthSemanticCoreTests/<file>
    return url
}()

private struct GoldenPack {
    let name: String
    let grain: String
    let target: String
    let grouping: String?
    let statusCode: String
    /// Every section's values merged, as the pack's own mirror would be.
    let values: [String: Double]
    let sections: [(name: String, content: String, tokenCount: Int)]

    func value(_ qualifier: String, of metric: String? = nil) -> Double? {
        values["\((metric ?? target)).\(qualifier)"]
    }
}

private func loadGoldens() throws -> [GoldenPack] {
    let directory = repoRoot.appendingPathComponent("spec/examples")
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        .filter { $0.hasPrefix("stratified_") && $0.hasSuffix(".json") }
        .sorted()

    return try names.map { name in
        let data = try Data(contentsOf: directory.appendingPathComponent(name))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let plan = root["plan"] as? [String: Any] ?? [:]
        let status = root["status"] as? [String: Any] ?? [:]
        let rawSections = root["sections"] as? [[String: Any]] ?? []

        var merged: [String: Double] = [:]
        var sections: [(name: String, content: String, tokenCount: Int)] = []
        for section in rawSections {
            for (key, value) in (section["values"] as? [String: Any] ?? [:]) {
                if let number = value as? Double { merged[key] = number }
                else if let number = value as? Int { merged[key] = Double(number) }
            }
            sections.append((
                name: section["name"] as? String ?? "?",
                content: section["content"] as? String ?? "",
                tokenCount: section["tokenCount"] as? Int ?? -1
            ))
        }

        return GoldenPack(
            name: name,
            grain: plan["grain"] as? String ?? "?",
            target: (plan["metrics"] as? [String])?.first ?? "?",
            grouping: (plan["stratifyBy"] as? [String: Any])?["metric"] as? String,
            statusCode: status["code"] as? String ?? "?",
            values: merged,
            sections: sections
        )
    }
}

/// The `stratified_*` packs the contract's own class lists, rather than a count kept by hand.
private func contractStratifiedExamplePacks() throws -> Set<String> {
    let url = repoRoot.appendingPathComponent("spec/question_classes.json")
    let data = try Data(contentsOf: url)
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let classes = try #require(root["classes"] as? [[String: Any]])
    let names = classes
        .compactMap { $0["example_packs"] as? [String] }
        .flatMap { $0 }
        .filter { $0.hasPrefix("stratified_") }
    // Non-vacuity: reading the list means an unreadable or renamed field would make the set
    // empty, and an empty set would agree with an empty directory.
    #expect(!names.isEmpty, "the contract lists no stratified reference packs")
    return Set(names)
}

@Suite("StratifiedGoldens")
struct StratifiedGoldenTests {

    @Test
    func theReferencePacksOnDiskAreExactlyTheOnesTheContractLists() throws {
        // This used to assert nine by hand, and CTX-48's and CTX-49's four band packs turned it
        // red — a test failing because the contract gained reference data is a false alarm, and
        // bumping the literal to thirteen would only defer the next one. The contract's own
        // `example_packs` list is the statement of which packs should exist, so the check is now
        // that the directory and that list agree IN BOTH DIRECTIONS: a pack listed but missing
        // is a broken reference, and a pack present but unlisted is one nothing vouches for.
        let onDisk = Set(try loadGoldens().map {
            $0.name.replacingOccurrences(of: ".json", with: "")
        })
        let listed = try contractStratifiedExamplePacks()
        let unlisted = onDisk.subtracting(listed).sorted()
        let missing = listed.subtracting(onDisk).sorted()
        #expect(onDisk == listed, "on disk only: \(unlisted); listed only: \(missing)")

        // Both outcomes must be represented, or the checks below only prove the happy path.
        let goldens = try loadGoldens()
        #expect(goldens.contains { $0.statusCode == "ok" })
        #expect(goldens.contains { $0.statusCode == "insufficientData" })
    }

    @Test
    func ourTercileFormulaReproducesEveryReferenceSplit() throws {
        var checked = 0
        for pack in try loadGoldens() {
            let sizes = (1...3).compactMap { pack.value("bucket\($0).n").map(Int.init) }
            guard sizes.count == 3 else { continue }   // the insufficient-data packs
            let grouped = Int(try #require(pack.value("n_periods")))

            // The rule this repo implements, independently of our Swift: the remainder goes to
            // the lowest group first, then the middle.
            let expected = (0..<3).map { grouped / 3 + ($0 < grouped % 3 ? 1 : 0) }
            #expect(sizes == expected, "\(pack.name): split \(sizes), formula gives \(expected)")
            #expect(sizes.reduce(0, +) == grouped, "\(pack.name): groups do not sum to n_periods")
            checked += 1
        }
        #expect(checked == 7, "expected 7 grouped reference packs, checked \(checked)")
    }

    @Test
    func theDifferenceIsAlwaysHighestMinusLowest() throws {
        for pack in try loadGoldens() {
            guard let lowest = pack.value("bucket1"), let highest = pack.value("bucket3"),
                  let delta = pack.value("delta") else { continue }
            #expect(abs(delta - (highest - lowest)) < 1e-9, "\(pack.name)")
        }
    }

    @Test
    func groupEdgesAscendAndAreKeyedOnTheGroupingMetric() throws {
        for pack in try loadGoldens() {
            guard let grouping = pack.grouping, pack.value("bucket1") != nil else { continue }
            let edges = (1...3).map {
                (pack.value("bucket\($0).min", of: grouping), pack.value("bucket\($0).max", of: grouping))
            }
            for (index, edge) in edges.enumerated() {
                let number = index + 1
                // A band with no figure carries no edges, and neither does a third band that a
                // two-band question never named. Asserting their ABSENCE rather than skipping
                // them is the stronger check: CTX-45's `keys` and CTX-48 both say these are not
                // emitted, so emitting them would be a silent contract break that reads as a
                // richer pack. This is what the four band packs added — before them every
                // reference pack had three fully edged groups, and the loop could assume it.
                guard pack.value("bucket\(number)") != nil else {
                    #expect(edge.0 == nil && edge.1 == nil,
                            "\(pack.name): bucket\(number) has no figure but carries edges")
                    continue
                }
                #expect(edge.0 != nil && edge.1 != nil, "\(pack.name): bucket\(number) has no edges")
                if let low = edge.0, let high = edge.1 {
                    #expect(low <= high, "\(pack.name): bucket\(number) edges inverted")
                }
            }
            // Ascending, and allowed to touch: a tie can straddle a boundary.
            for index in 0..<2 {
                if let upper = edges[index].1, let nextLower = edges[index + 1].0 {
                    #expect(upper <= nextLower, "\(pack.name): bucket\(index + 1) overlaps the next")
                }
            }
            // The target carries the group MEAN and never an edge; the grouping metric carries
            // the edges and never a mean. Nothing states this in the contract, but both emit
            // blocks imply it and a mix-up would be invisible in the prose.
            #expect(pack.value("bucket1", of: grouping) == nil, "\(pack.name): grouping metric has a bare bucket value")
            #expect(pack.value("bucket1.min") == nil, "\(pack.name): target metric carries an edge")
        }
    }

    @Test
    func groupedAndExcludedAccountForEveryPeriodInRange() throws {
        for pack in try loadGoldens() {
            guard let grouped = pack.value("n_periods"),
                  let inRange = pack.value("n_periods_in_range"),
                  let excluded = pack.value("n_periods_excluded") else { continue }
            #expect(grouped + excluded == inRange, "\(pack.name): \(grouped) + \(excluded) != \(inRange)")
        }
    }

    @Test
    func anInsufficientPackStillCarriesAStratificationSectionWithNoFigures() throws {
        let insufficient = try loadGoldens().filter { $0.statusCode == "insufficientData" }
        #expect(insufficient.count == 2)
        for pack in insufficient {
            let section = try #require(pack.sections.first { $0.name == "stratification" })
            #expect(section.content.contains("were not split into thirds"))
            // The absence is reported, not hidden: no group figures exist to state.
            #expect(pack.value("bucket1") == nil)
            #expect(pack.value("delta") == nil)
        }
    }

    @Test
    func ourTokenCounterAgreesWithTheContractsOnEverySection() throws {
        // The pack's token count is the study's independent variable, so our counter and the
        // contract's have to be the same function. Both are characters over four, rounded up.
        for pack in try loadGoldens() {
            for section in pack.sections {
                let ours = TokenEstimator.estimate(section.content)
                #expect(
                    ours == section.tokenCount,
                    "\(pack.name)/\(section.name): ours \(ours), contract \(section.tokenCount)"
                )
            }
        }
    }

    @Test
    func everyGroupedPackEndsItsStratificationWithTheAssociationSentence() throws {
        // Required verbatim on every grouped answer, and last. (invariant I9)
        let ending = "This shows an association only. "
            + "It does not show that one measurement caused the other."
        for pack in try loadGoldens() where pack.statusCode == "ok" {
            let section = try #require(pack.sections.first { $0.name == "stratification" })
            #expect(section.content.hasSuffix(ending), "\(pack.name) does not end with it")
        }
    }
}
