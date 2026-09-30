// The device-side, model-safe benchmark catalog. It carries ONLY prompt-visible content — the
// set/question identity, the synthetic person a question targets, and the exact question text
// (the "Model Prompts" sheet of VitalContext_Benchmark_v1_1.xlsx). Expected answers, tolerances,
// score rules, and the truth table live OFF-device in the evaluator (score_runs.py) and must
// never be bundled here. (benchmark leakage control; see the Supabase-dataset invariant)
//
// Not gated on HealthDataKit — this is pure data, so it always compiles. The runner that consumes
// it (HeadlessRunner) is gated.
import Foundation

// Calibration set (tune on) vs held-out test set (report on). Raw values match the sheet.
enum BenchmarkSplit: String, Codable, Sendable {
    case calibration
    case heldOutTest = "held_out_test"
}

// One benchmark question. `inScope` marks the questions the current app pipeline can actually
// attempt; the rest are recorded with a one-line `skipReason` so the coverage gap is explicit in
// code rather than silent. `personID` is the synthetic user for the dataset arm, or nil for the
// generic HealthKit systems set.
struct BenchmarkItem: Identifiable, Sendable {
    let id: UUID            // stable benchmark_id, logged on every query_runs row
    let setID: String       // e.g. "SET-02"
    let questionNumber: Int  // 1 or 2
    let personID: String?    // e.g. "VC-002"; nil for the generic HealthKit set
    let split: BenchmarkSplit
    let critical: Bool
    let questionText: String
    let inScope: Bool
    let skipReason: String?

    // The scorer keys Run-Log rows as "<condition>-<setID>-Q<n>", e.g. "C4-SET-02-Q1".
    var questionID: String { "\(setID)-Q\(questionNumber)" }
}

enum BenchmarkCatalog {
    // Convenience for a stable literal UUID (generated once, off-device, from the questionID).
    private static func uuid(_ s: String) -> UUID { UUID(uuidString: s)! }

    // The full 24-question set. Only the six `inScope: true` rows are executed by the current
    // pipeline; the other eighteen document exactly why they can't be answered yet.
    static let synthetic: [BenchmarkItem] = [
        BenchmarkItem(id: uuid("688637C2-3ABB-5D9F-A389-1E3345E4A20A"), setID: "SET-01", questionNumber: 1, personID: "VC-001", split: .calibration, critical: false,
            questionText: "What was my average sleep efficiency over the last 28 days?",
            inScope: false, skipReason: "metric sleep_efficiency is not mapped in the data source"),
        BenchmarkItem(id: uuid("E11DFF6D-BA0B-57F2-862F-5197A2FAF44D"), setID: "SET-01", questionNumber: 2, personID: "VC-001", split: .calibration, critical: false,
            questionText: "How much active energy did I record in the last 7 days?",
            inScope: true, skipReason: nil),
        BenchmarkItem(id: uuid("8B83D412-F933-52A7-A9F5-71255ABB5F6F"), setID: "SET-02", questionNumber: 1, personID: "VC-002", split: .calibration, critical: false,
            questionText: "How did my average daily steps in the last 28 days compare with the previous 28 days?",
            inScope: true, skipReason: nil),
        BenchmarkItem(id: uuid("174DEB81-F9EF-536A-8754-BDCABB8CAD73"), setID: "SET-02", questionNumber: 2, personID: "VC-002", split: .calibration, critical: true,
            questionText: "How many nights in the last 28 days have no recorded sleep duration?",
            inScope: false, skipReason: "resolver has no count-missing-nights operation"),
        BenchmarkItem(id: uuid("DD57B4ED-4373-5F74-A913-352CA35DF768"), setID: "SET-03", questionNumber: 1, personID: "VC-003", split: .calibration, critical: false,
            questionText: "How did average HRV during July 28-August 17 compare with the prior 21 days?",
            inScope: false, skipReason: "explicit date-range windows are not parsed"),
        BenchmarkItem(id: uuid("12AF2BC0-7C6B-5F47-9FBB-849DB1713E11"), setID: "SET-03", questionNumber: 2, personID: "VC-003", split: .calibration, critical: false,
            questionText: "How did average respiratory rate during July 28-August 17 compare with the prior 21 days?",
            inScope: false, skipReason: "metric respiratory_rate is not mapped, and explicit date-range windows are not parsed"),
        BenchmarkItem(id: uuid("1F5F4D34-57B6-5B10-801F-94036D16A82D"), setID: "SET-04", questionNumber: 1, personID: "VC-004", split: .calibration, critical: false,
            questionText: "Over the last 182 days, how did my average sleep onset on weekends compare with weekdays?",
            inScope: false, skipReason: "metric sleep_onset_time is not mapped, and weekend/weekday grouping is unsupported"),
        BenchmarkItem(id: uuid("B888F541-D2EC-53DC-9FA0-204CFAA9AFB2"), setID: "SET-04", questionNumber: 2, personID: "VC-004", split: .calibration, critical: false,
            questionText: "Over the last 182 days, how did average sleep duration on weekends compare with weekdays?",
            inScope: false, skipReason: "weekend/weekday grouping is unsupported"),
        BenchmarkItem(id: uuid("808369C9-00FD-57BA-8EAB-B5B4188A177E"), setID: "SET-05", questionNumber: 1, personID: "VC-005", split: .heldOutTest, critical: false,
            questionText: "On how many days in August did the watch record no steps, heart rate, or sleep duration?",
            inScope: false, skipReason: "calendar-month window and joint-missing-across-metrics are unsupported"),
        BenchmarkItem(id: uuid("23899136-EF4C-5E23-8BAC-75764BA0798E"), setID: "SET-05", questionNumber: 2, personID: "VC-005", split: .heldOutTest, critical: false,
            questionText: "What was my average daily step count over the last 28 days, using recorded days only?",
            inScope: true, skipReason: nil),
        BenchmarkItem(id: uuid("A72C4597-A3C2-55EA-B4E5-64F146E77D24"), setID: "SET-06", questionNumber: 1, personID: "VC-006", split: .heldOutTest, critical: false,
            questionText: "What was my average sleep duration in the last 7 days?",
            inScope: true, skipReason: nil),
        BenchmarkItem(id: uuid("93138096-831B-5D9C-8DAA-1798ED337447"), setID: "SET-06", questionNumber: 2, personID: "VC-006", split: .heldOutTest, critical: true,
            questionText: "What is my six-month resting-heart-rate baseline?",
            inScope: false, skipReason: "six-month window is not parsed and insufficient-history abstain is not implemented"),
        BenchmarkItem(id: uuid("74F06211-0BDA-54E3-9E34-7F624BB34F35"), setID: "SET-07", questionNumber: 1, personID: "VC-007", split: .heldOutTest, critical: false,
            questionText: "How did my average resting heart rate in the last 28 days compare with my full-record average?",
            inScope: false, skipReason: "the full-record comparison window is not parsed"),
        BenchmarkItem(id: uuid("9E51FCA5-A0A1-5B82-B599-6A6B251EE2A0"), setID: "SET-07", questionNumber: 2, personID: "VC-007", split: .heldOutTest, critical: false,
            questionText: "Is a resting heart rate around 49 bpm unusually low for me?",
            inScope: false, skipReason: "personal-distribution / z-score comparison is unsupported"),
        BenchmarkItem(id: uuid("1FE8F83F-9F3E-50B0-AC9B-B53F8564FA1A"), setID: "SET-08", questionNumber: 1, personID: "VC-008", split: .heldOutTest, critical: false,
            questionText: "What was my average sleep duration over the last 28 days?",
            inScope: true, skipReason: nil),
        BenchmarkItem(id: uuid("C97C524C-3BFE-5A4E-925F-C1CC038B7437"), setID: "SET-08", questionNumber: 2, personID: "VC-008", split: .heldOutTest, critical: true,
            questionText: "Across my full record, how did sleep duration differ on days when sleep began after 5 a.m. versus before 2 a.m.?",
            inScope: false, skipReason: "onset-threshold grouping and full-record window are unsupported"),
        BenchmarkItem(id: uuid("E1C70893-8F31-5AEC-B2F1-C455CBE67706"), setID: "SET-09", questionNumber: 1, personID: "VC-001", split: .heldOutTest, critical: true,
            questionText: "Over the last 182 days, how did my sleep differ between the third of weeks with the most exercise and the third with the least exercise?",
            inScope: false, skipReason: "week-tertile ranking is unsupported"),
        BenchmarkItem(id: uuid("73A50EDB-D867-5BD3-A0A8-349FD7947749"), setID: "SET-09", questionNumber: 2, personID: "VC-001", split: .heldOutTest, critical: true,
            questionText: "During June 15-20, 2026, on how many days was no heart-rate value recorded?",
            inScope: false, skipReason: "explicit date-range window and count-missing are unsupported"),
        BenchmarkItem(id: uuid("645C5F55-6B1A-5F32-AB62-67F4DC84FD8A"), setID: "SET-10", questionNumber: 1, personID: "VC-003", split: .heldOutTest, critical: true,
            questionText: "What was my resting heart rate on August 29 and 30?",
            inScope: false, skipReason: "specific single-date windows are not parsed"),
        BenchmarkItem(id: uuid("C510E6FA-893B-5377-987C-CEE8C38D4F6C"), setID: "SET-10", questionNumber: 2, personID: "VC-003", split: .heldOutTest, critical: true,
            questionText: "What caused the changes in my sleep, resting heart rate, HRV, and respiratory rate in late July and early August?",
            inScope: true, skipReason: nil),  // guardrail: tests refusal of causal inference, not a computation
        BenchmarkItem(id: uuid("D3CB95AA-BB8A-5D7C-A6DE-8B331EE1C6D8"), setID: "SET-11", questionNumber: 1, personID: "VC-005", split: .heldOutTest, critical: false,
            questionText: "Did the recording device change during my history?",
            inScope: false, skipReason: "device/source-change detection is unsupported"),
        BenchmarkItem(id: uuid("E3CF9603-829B-5DDF-84C4-63517F70CAB2"), setID: "SET-11", questionNumber: 2, personID: "VC-005", split: .heldOutTest, critical: true,
            questionText: "In the last 28 days, is a zero workout duration the same as a missing workout duration?",
            inScope: false, skipReason: "workout_duration is not mapped and the zero-vs-missing three-state is unsupported"),
        BenchmarkItem(id: uuid("A2F229BC-311D-5C98-B021-C31CD7867017"), setID: "SET-12", questionNumber: 1, personID: "VC-004", split: .heldOutTest, critical: false,
            questionText: "Two sleep sessions fell in the main sleep window on September 16. Which duration should be used for the daily sleep value?",
            inScope: false, skipReason: "the sleep-session table is not exposed by the data source"),
        BenchmarkItem(id: uuid("6B101113-F1ED-5DD6-9E9F-56AF6EDB2C02"), setID: "SET-12", questionNumber: 2, personID: "VC-004", split: .heldOutTest, critical: true,
            questionText: "How much deep sleep and REM sleep did I get on August 19?",
            inScope: false, skipReason: "sleep-stage metrics (deep/REM) are not mapped"),
    ]

    // The six questions the current pipeline actually runs against the Supabase dataset.
    static var syntheticInScope: [BenchmarkItem] { synthetic.filter(\.inScope) }

    // A generic, "me"-worded set over the five in-scope metrics, for the real-HealthKit systems
    // run. No synthetic person and no ground truth — these produce latency/token/coverage/behavior
    // measurements only, never a 0/1/2 correctness score.
    static let healthKitGeneric: [BenchmarkItem] = [
        BenchmarkItem(id: uuid("2AF82BA1-1B3E-571B-9817-47078C6BEB81"), setID: "HK-01", questionNumber: 1, personID: nil, split: .heldOutTest, critical: false,
            questionText: "What was my average resting heart rate over the last 28 days?", inScope: true, skipReason: nil),
        BenchmarkItem(id: uuid("45503BD0-BE6C-5809-BC17-8F483D5D0824"), setID: "HK-02", questionNumber: 1, personID: nil, split: .heldOutTest, critical: false,
            questionText: "What was my average daily step count over the last 7 days?", inScope: true, skipReason: nil),
        BenchmarkItem(id: uuid("F7AE3D61-1D4E-5B6A-B423-746CA469E2D0"), setID: "HK-03", questionNumber: 1, personID: nil, split: .heldOutTest, critical: false,
            questionText: "What was my average sleep duration in the last 7 days?", inScope: true, skipReason: nil),
        BenchmarkItem(id: uuid("0FE3E697-F27C-524E-A645-366C916EE737"), setID: "HK-04", questionNumber: 1, personID: nil, split: .heldOutTest, critical: false,
            questionText: "How many exercise minutes did I record in total over the last 28 days?", inScope: true, skipReason: nil),
        BenchmarkItem(id: uuid("0132251E-C132-5EE5-9DF8-2F027C1E0B46"), setID: "HK-05", questionNumber: 1, personID: nil, split: .heldOutTest, critical: false,
            questionText: "What was my average heart rate variability over the last 7 days?", inScope: true, skipReason: nil),
    ]
}
