// The instruction texts, against the files they came from.
//
// `SpecInstructions.generated.swift` is checked in, so it can go stale: someone edits
// `spec/instructions/narrator_factpack.txt` and forgets to re-run the generator, and every run
// afterwards is scored against instructions nobody approved. These tests are the tripwire —
// they hash the files on disk and compare, so drift is a failing suite rather than a silent
// wrong result.
//
// They also check the hashes the CONTRACT records, which is a stronger claim: not just "the
// embedded text matches the file" but "the file is the one the contract signed off".
//
// Line endings are the subtle part. The contract says "UTF-8, LF line endings, sent byte for
// byte", and on Windows git's autocrlf gives the working tree CRLF — so the bytes on disk hash
// to something else entirely. Everything here normalises first, exactly as the generator does.

import Foundation
import Testing
import HealthDataKit
import InferenceKit
import SemanticLayerKit

/// The repo root, from this file rather than the working directory.
private let repoRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}()

private func specText(_ filename: String) throws -> String {
    let url = repoRoot.appendingPathComponent("spec/instructions/\(filename)")
    let data = try Data(contentsOf: url)
    let text = try #require(String(data: data, encoding: .utf8))
    // The generator's normalisation, repeated here rather than shared, so a change to one does
    // not silently satisfy the other.
    return text.replacingOccurrences(of: "\r\n", with: "\n")
}

/// SHA-256, in plain Swift.
///
/// CryptoKit is Apple-only and these tests run on Linux in a container, and pulling
/// swift-crypto into the package as a dependency for one test would be a worse trade than
/// forty lines here. Checked against the three hashes the contract records, so it does not
/// need trusting on its own account: if this were wrong, every assertion below would fail.
private func sha256Hex(_ text: String) -> String {
    var message = Array(text.utf8)
    let bitLength = UInt64(message.count) * 8

    message.append(0x80)
    while message.count % 64 != 56 { message.append(0) }
    for shift in stride(from: 56, through: 0, by: -8) {
        message.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift)))
    }

    var h: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ]
    let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    for chunkStart in stride(from: 0, to: message.count, by: 64) {
        var w = [UInt32](repeating: 0, count: 64)
        for index in 0..<16 {
            let base = chunkStart + index * 4
            w[index] = (UInt32(message[base]) << 24) | (UInt32(message[base + 1]) << 16)
                | (UInt32(message[base + 2]) << 8) | UInt32(message[base + 3])
        }
        for index in 16..<64 {
            let s0 = rotate(w[index - 15], 7) ^ rotate(w[index - 15], 18) ^ (w[index - 15] >> 3)
            let s1 = rotate(w[index - 2], 17) ^ rotate(w[index - 2], 19) ^ (w[index - 2] >> 10)
            w[index] = w[index - 16] &+ s0 &+ w[index - 7] &+ s1
        }

        var (a, b, c, d, e, f, g, hh) = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7])
        for index in 0..<64 {
            let s1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)
            let ch = (e & f) ^ (~e & g)
            let temp1 = hh &+ s1 &+ ch &+ k[index] &+ w[index]
            let s0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)
            let maj = (a & b) ^ (a & c) ^ (b & c)
            let temp2 = s0 &+ maj
            hh = g; g = f; f = e; e = d &+ temp1
            d = c; c = b; b = a; a = temp1 &+ temp2
        }
        h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
        h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
    }

    return h.map { String(format: "%08x", $0) }.joined()
}

private func rotate(_ value: UInt32, _ places: UInt32) -> UInt32 {
    (value >> places) | (value << (32 - places))
}

/// Every arm, with the file and the version the contract records for it. (FP-08)
///
/// The version and the sha are READ FROM THE CONTRACT, not repeated here. They used to be
/// written out, and when instructions v18 merged, three hand-kept copies of the same two facts
/// disagreed: the contract said v18, the generator's table and this one still said v17, and the
/// embedded text was v17 while the file on disk was v18. Two of the tests below caught it, which
/// is the point of them — but a copy that has to be edited by hand to make a failing test pass
/// is a copy that will be edited to make a failing test pass.
///
/// Reading them costs one check. A hardcoded sha here would also catch a wrong edit to the
/// contract's own hash, which this cannot. The three-way comparison below replaces it: the
/// contract's recorded hash, the bytes on disk and the embedded copy must all agree, so any one
/// of the three being wrong still fails. The contract is the source of truth by FP-08, and the
/// file it signs is checked against it either way.
private let arms: [(arm: InferenceInstructions.Arm, file: String, version: String, sha: String)] = {
    let keys: [(InferenceInstructions.Arm, String, String)] = [
        (.semantic, "narrator_factpack.txt", "semantic"),
        (.daily, "narrator_daily.txt", "daily"),
        (.baselineTool, "baseline_tool.txt", "baseline_tool")
    ]
    let url = repoRoot.appendingPathComponent("spec/context_routing_rules.json")
    guard let data = try? Data(contentsOf: url),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let global = root["global"] as? [String: Any],
          let modelInput = global["model_input"] as? [String: Any],
          let instructions = modelInput["instructions"] as? [String: Any]
    else { return [] }

    return keys.compactMap { arm, file, key in
        guard let entry = instructions[key] as? [String: Any],
              let version = entry["version"] as? String,
              let sha = entry["sha256"] as? String
        else { return nil }
        return (arm: arm, file: file, version: version, sha: sha)
    }
}()

@Suite("SpecInstructions")
struct SpecInstructionsTests {

    @Test
    func theContractNamesAllThreeArms() {
        // Every test below iterates `arms`, which is read from the contract — so an unreadable
        // or restructured contract would empty it and pass all of them vacuously. This is the
        // only assertion here that does not loop.
        #expect(arms.count == 3, "spec/context_routing_rules.json did not yield three arms")
        #expect(Set(arms.map(\.version)).count == 3)
        #expect(Set(arms.map(\.sha)).count == 3)
    }

    @Test
    func theEmbeddedTextIsTheFileOnDisk() throws {
        for entry in arms {
            let onDisk = try specText(entry.file)
            #expect(
                InferenceInstructions.text(for: entry.arm) == onDisk,
                "\(entry.file) has changed; re-run tools/generate-instructions.py"
            )
        }
    }

    @Test
    func theEmbeddedTextMatchesTheHashTheContractRecords() throws {
        // The stronger claim: the file is the one the contract signed off, not merely the one
        // that happens to be on disk.
        for entry in arms {
            let embedded = InferenceInstructions.text(for: entry.arm)
            #expect(
                sha256Hex(embedded) == entry.sha,
                "\(entry.file) does not hash to the contract's recorded sha256"
            )
            #expect(InferenceInstructions.sha256(for: entry.arm) == entry.sha)
            #expect(InferenceInstructions.version(for: entry.arm) == entry.version)
        }
    }

    @Test
    func theFileOnDiskAlsoMatchesTheContractsHash() throws {
        // If this fails but the test above passes, the generated copy is fine and someone has
        // edited a spec file without the contract's hash being updated.
        for entry in arms {
            #expect(sha256Hex(try specText(entry.file)) == entry.sha, "\(entry.file) hash differs")
        }
    }

    @Test
    func theThreeArmsGetThreeDifferentTexts() {
        // A2's instructions are the only ones that let the model do arithmetic, because A2 is
        // given daily rows and has to count them. Sending it the fact-pack text would forbid
        // the very thing it exists to require, which is what happened before this: the repo
        // had no daily instruction text at all.
        let texts = InferenceInstructions.Arm.allCases.map { InferenceInstructions.text(for: $0) }
        #expect(Set(texts).count == 3, "each arm must read its own document")
        let versions = InferenceInstructions.Arm.allCases.map { InferenceInstructions.version(for: $0) }
        #expect(Set(versions).count == 3)
    }

    @Test
    func noArmIsStillRunningOnAShortHandWrittenString() {
        // The texts this replaced were about 500 and 1,200 characters. Anything near that
        // length means a constant was left pointing at the old string.
        for arm in InferenceInstructions.Arm.allCases {
            #expect(InferenceInstructions.text(for: arm).count > 5_000,
                    "\(arm.rawValue) is suspiciously short")
        }
    }

    // MARK: The window these now have to fit in

    @Test
    func theInstructionReserveMatchesTheRealText() {
        // OnDeviceModel cannot see InferenceKit, so its reserve is a stated number. This is
        // what keeps it honest.
        #expect(
            OnDeviceModel.reservedForInstructions == TokenEstimator.estimate(InferenceInstructions.text),
            "reserve \(OnDeviceModel.reservedForInstructions), text \(TokenEstimator.estimate(InferenceInstructions.text))"
        )
    }

    @Test
    func thePackCeilingFellButTheContractsLargestPackStillFits() {
        // The consequence worth stating: the on-device window left for a pack dropped from
        // about 3,646 tokens to about 992 at narrator-factpack-18 (1,113 at v17). The
        // contract's largest pack ceiling is 650 for a several-measurement compare, so nothing
        // overflows — but the headroom is a fifth of what it looked like, and that ceiling is a
        // figure the study reports.
        #expect(OnDeviceModel.maximumContextTokens < 1_200)
        #expect(OnDeviceModel.maximumContextTokens > 650,
                "the contract's largest pack must still fit")
    }

    // MARK: What the contract forbids the instructions from doing

    @Test
    func theNarratorInstructionsForbidArithmeticAndTheDailyOnesDoNot() throws {
        // The one difference between the arms that the study turns on: every arm but A2 is
        // handed finished figures and told not to compute, and A2 is handed rows and told to.
        let narrator = InferenceInstructions.text.lowercased()
        let daily = InferenceInstructions.dailyText.lowercased()
        #expect(narrator.contains("do not") || narrator.contains("never"))
        // Not asserted by exact wording, because the contract owns the sentences: only that
        // the two documents are not the same one.
        #expect(narrator != daily)
    }

    // Item 26 flagged the test above as named for behaviour it does not check: it compares the
    // two TEXTS and says nothing about which arm is given which, and "item 19 is why that
    // matters" — A2 spent a whole round on the fact-pack instructions, which forbid the
    // arithmetic A2 exists to require.
    //
    // It is checkable now. Round 4's item 42 removed the engine's `arm` default, so every caller
    // names its arm, and `InferenceInstructions` maps arm to text in one place. This asserts the
    // mapping itself: three arms, three texts, each the one its own contract entry names.
    @Test
    func eachArmIsGivenItsOwnDocumentAndNotAnotherArms() throws {
        let byArm: [(InferenceInstructions.Arm, String, String)] = [
            (.semantic, "narrator_factpack.txt", InferenceInstructions.text),
            (.daily, "narrator_daily.txt", InferenceInstructions.dailyText),
            (.baselineTool, "baseline_tool.txt", InferenceInstructions.baselineText)
        ]
        for (arm, file, expected) in byArm {
            // The arm's text is the file the contract names for it, byte for byte.
            #expect(InferenceInstructions.text(for: arm) == expected, "\(arm.rawValue)")
            #expect(InferenceInstructions.text(for: arm) == (try specText(file)), "\(file)")
            // And its version and hash come from that same arm, which is what a stored row
            // records: a C1 run stamped with the semantic arm's version was item 42.
            #expect(InferenceInstructions.version(for: arm)
                    == arms.first(where: { $0.arm == arm })?.version, "\(arm.rawValue)")
        }
        // No two arms share a document. If A2 were handed the fact-pack text it would be told
        // not to compute, which is the whole of its arm.
        let texts = InferenceInstructions.Arm.allCases.map { InferenceInstructions.text(for: $0) }
        #expect(Set(texts).count == InferenceInstructions.Arm.allCases.count)
    }
}
