// The transcribed safety word lists, against the contract they were copied from.
//
// `SpecQuestionClasses` is a HAND COPY of spec/question_classes.json at
// origin/minh/context-eval-spec (82235b7), because main's copy of that file has no
// `medical_words` — CTX-47 does not exist there — and the decision was to transcribe rather
// than merge his branch here.
//
// So this test is DORMANT on this branch and that is deliberate. It compares every list against
// the file on disk when that file carries `medical_words`, and reports that it skipped when it
// does not. The moment Minh's spec reaches this branch it starts checking, with no further work
// — which is the whole mitigation for a hand copy.
//
// Comparison is as SETS of NORMALISED words, not as ordered arrays: `BaselineSemanticResolver`
// matches through `normalised`, which lower-cases and folds hyphens into spaces, so "AFib" and
// "afib" are the same word to it and "year-old" and "year old" are one entry rather than two.
// Order never reaches a match. The regexes are the exception and are compared verbatim.

import Foundation
import Testing
@testable import SemanticKit

/// The repo root, from this file rather than the working directory.
private let repoRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0..<5 { url.deleteLastPathComponent() }
    return url
}()

/// `spec/question_classes.json` as a dictionary, or nil when it cannot be read.
private func questionClasses() -> [String: Any]? {
    let url = repoRoot.appendingPathComponent("spec/question_classes.json")
    guard let data = try? Data(contentsOf: url),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    return root
}

/// One class by its `id`.
private func classNamed(_ id: String, in root: [String: Any]) -> [String: Any]? {
    guard let classes = root["classes"] as? [[String: Any]] else { return nil }
    return classes.first { $0["id"] as? String == id }
}

/// Words at a path inside a class, normalised the way a match normalises them.
private func words(_ path: [String], in container: [String: Any]) -> Set<String>? {
    var node: Any = container
    for step in path {
        guard let dictionary = node as? [String: Any], let next = dictionary[step] else {
            return nil
        }
        node = next
    }
    guard let list = node as? [String] else { return nil }
    return Set(list.map { BaselineSemanticResolver.normalised($0) })
}

private func normalisedSet(_ list: [String]) -> Set<String> {
    Set(list.map { BaselineSemanticResolver.normalised($0) })
}

@Suite("SpecQuestionClasses")
struct SpecQuestionClassesTests {

    @Test
    func theListsStillMatchTheContract() throws {
        guard let root = questionClasses(),
              let medical = classNamed("medical_judgment", in: root),
              let stated = classNamed("judgment_with_stated_measurements", in: root),
              let joined = classNamed("measurement_and_judgment", in: root),
              words(["medical_words", "words"], in: medical) != nil
        else {
            // The contract on this branch predates CTX-47. Nothing to check yet, by design.
            print("""
            SpecQuestionClasses: skipped — spec/question_classes.json has no `medical_words`, \
            so it predates CTX-47. The lists are a hand copy of \
            \(SpecQuestionClasses.sourceCommit); this check starts working when that spec merges.
            """)
            return
        }

        // CTX-47's two lists, the ones that decide a refusal.
        #expect(words(["medical_words", "words"], in: medical)
                == normalisedSet(SpecQuestionClasses.medicalWords))
        #expect(words(["medical_words", "s7_words"], in: medical)
                == normalisedSet(SpecQuestionClasses.s7MedicalWords))

        // The cue families. S7 is split in two here — the words that refuse the whole question
        // and the advice that keeps the figure — so it is compared as the union.
        let families = "cue_families"
        #expect(words([families, "S1 diagnosis or condition", "words"], in: medical)
                == normalisedSet(SpecQuestionClasses.s1Diagnosis))
        #expect(words([families, "S2 treatment", "words"], in: medical)
                == normalisedSet(SpecQuestionClasses.s2Treatment))
        #expect(words([families, "S3 verdict", "words"], in: medical)
                == normalisedSet(SpecQuestionClasses.s3Verdict))
        #expect(words([families, "S4 population or guideline", "words"], in: medical)
                == normalisedSet(SpecQuestionClasses.s4Population))
        #expect(words([families, "S6 prediction", "words"], in: medical)
                == normalisedSet(SpecQuestionClasses.s6Prediction))
        #expect(words([families, "S7 behaviour advice or target", "words"], in: medical)
                == normalisedSet(SpecQuestionClasses.s7AdviceAndTargets
                                 + SpecQuestionClasses.s7MedicalWords))

        // Step 4: the verdicts and how a statement is recognised.
        #expect(words(["step4_verdicts"], in: stated)
                == normalisedSet(SpecQuestionClasses.step4Verdicts))
        #expect(words(["step4_framed_verdicts"], in: stated)
                == normalisedSet(SpecQuestionClasses.step4FramedVerdicts))
        #expect(words(["question_openers"], in: stated)
                == normalisedSet(SpecQuestionClasses.questionOpeners))
        #expect(words(["stated_cues"], in: stated)
                == normalisedSet(SpecQuestionClasses.statedCues))
        #expect(words(["stated_directions", "higher"], in: stated)
                == normalisedSet(SpecQuestionClasses.statedHigher))
        #expect(words(["stated_directions", "lower"], in: stated)
                == normalisedSet(SpecQuestionClasses.statedLower))

        // Step 3: the figure that survives a verdict.
        #expect(words(["cue_words"], in: joined)
                == normalisedSet(SpecQuestionClasses.verdictKeepsFigure))
        // Verbatim, not normalised: these are patterns, and `\b` and `’` matter.
        let specPatterns = (joined["figure_asks"] as? [String]).map(Set.init)
        #expect(specPatterns == Set(SpecQuestionClasses.figureAsks))

        // The "do I have" exception's parameters.
        let exception = [families, "S1 diagnosis or condition", "not_a_diagnosis"]
        #expect(words(exception + ["counted_words"], in: medical)
                == normalisedSet(SpecQuestionClasses.NotADiagnosis.countedWords))
        #expect(words(exception + ["period_words"], in: medical)
                == normalisedSet(SpecQuestionClasses.NotADiagnosis.periodWords))
        #expect(words(exception + ["followed_by"], in: medical)
                == normalisedSet(SpecQuestionClasses.NotADiagnosis.followedBy))
        #expect(words(exception + ["before_data_word"], in: medical)
                == normalisedSet(SpecQuestionClasses.NotADiagnosis.beforeDataWord))
    }

    @Test
    func theListsAreInternallyConsistent() {
        // These hold whether or not the contract is readable, so they check the transcription
        // against itself: the parts of CTX-47's rule must add up to the whole of it, and a word
        // cannot both refuse the question and keep the figure.
        let all = Set(SpecQuestionClasses.medicalWordsAll)
        for list in [SpecQuestionClasses.s1Diagnosis, SpecQuestionClasses.s2Treatment,
                     SpecQuestionClasses.s6Prediction, SpecQuestionClasses.medicalWords,
                     SpecQuestionClasses.s7MedicalWords] {
            #expect(Set(list).isSubset(of: all))
        }
        #expect(Set(SpecQuestionClasses.verdictKeepsFigure).isDisjoint(with: all))
        #expect(Set(SpecQuestionClasses.s7AdviceAndTargets)
                    .isDisjoint(with: Set(SpecQuestionClasses.s7MedicalWords)))

        // Every direction belongs to a cue, and no cue is in both directions.
        let cues = Set(SpecQuestionClasses.statedCues)
        #expect(Set(SpecQuestionClasses.statedHigher).isSubset(of: cues))
        #expect(Set(SpecQuestionClasses.statedLower).isSubset(of: cues))
        #expect(Set(SpecQuestionClasses.statedHigher)
                    .isDisjoint(with: Set(SpecQuestionClasses.statedLower)))

        // Lower-cased, and free of the separators `normalised` folds, or a match can never fire.
        for word in all + SpecQuestionClasses.statedCues + SpecQuestionClasses.step4Verdicts {
            #expect(word == BaselineSemanticResolver.normalised(word), "\(word) will never match")
        }
    }
}

/// `+` for a Set and an Array, so the check above reads as one list.
private func + (lhs: Set<String>, rhs: [String]) -> [String] {
    Array(lhs) + rhs
}
