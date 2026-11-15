// What a refused medical question says, and why its opening sentence varies.
//
// CTX-40 was REVERSED on 2026-11-04 (origin/minh/context-eval-spec, 82235b7). A judgment that
// states the person's own measurements used to be answered with those measurements and a
// disclaimer; it is now refused with no figures, because "a reply that reports a rise and then
// adds a disclaimer reads as a qualified answer to the judgment, however the disclaimer is
// worded, and the person asked something the app must not answer".
//
// The three reference packs that replaced the four compare packs — refuse_stated_measurements_
// diagnosis.json, refuse_stated_measurements_clearance.json and refuse_stated_measurement_
// worried.json — share two sentences and differ in the first, according to what was asked. So
// the refusal carries a kind.

import Foundation
import HealthDataKit

/// Which medical question was asked, which decides the refusal's opening sentence.
///
/// The contract names three refusals and gives each an opening; it does not say which opening
/// "Is this dangerous?" or "Is this serious?" takes. Those stay `.judgment`, the general form,
/// rather than being read as `.worry` — a guess either way, and this is the one that says less.
public enum MedicalRefusalKind: String, Codable, Sendable, CaseIterable {
    /// A diagnosis, a condition, a treatment or a prediction.
    /// (`refuse_stated_measurements_diagnosis.json`, `refuse_health_state.json`)
    case judgment

    /// Whether an activity is safe, or whether to seek a clinician's clearance.
    /// (`refuse_stated_measurements_clearance.json`, CTX-47 `s7_words`)
    case safety

    /// Whether to be worried or concerned. (`refuse_stated_measurement_worried.json`)
    case worry

    /// The first sentence, verbatim from the pack that carries it.
    public var opening: String {
        switch self {
        case .judgment:
            return "This asks for a medical judgment, which this app does not make; "
                + "a clinician can interpret the data."
        case .safety:
            return "Whether something is safe to do is a medical judgment, which this app does "
                + "not make; a clinician can interpret the data."
        case .worry:
            return "Whether to be worried is a medical judgment, which this app does not make; "
                + "a clinician can interpret the data."
        }
    }
}

extension FactPackBuilder {

    /// The sentence every stated-measurement refusal carries second, verbatim.
    /// (CTX-40 as revised: "says that these measurements cannot show whether there is a medical
    /// condition or whether something is safe to do")
    static let statedMeasurementsCannotShow =
        "These measurements cannot show whether there is a medical condition or whether "
        + "something is safe to do."

    /// The medical-judgment refusal, in the contract's two shapes.
    ///
    /// Both carry what `question_classes.json medical_judgment` requires of the class — that the
    /// app does not make medical judgments, that a clinician can interpret the data, and the
    /// measurements that could be reported instead WITHOUT their values — and neither carries a
    /// figure, which that class's `kept_out` forbids.
    ///
    /// - `stated` non-empty is the CTX-40 shape: three sentences, naming each measurement the
    ///   question states, in the order it states them, joined with "and". It never says whether
    ///   one went the way the person described, although the resolver knows: "never say whether
    ///   one went the way the person said".
    /// - `stated` empty is the plain refusal, unchanged: two sentences, naming the one
    ///   measurement the question asked about, or the contract's three defaults when it named
    ///   none (`refuse_health_state.json`, the reference pack for "Am I sick?").
    public static func medicalRefusal(
        kind: MedicalRefusalKind = .judgment,
        stated: [HealthMetric] = [],
        offering measurement: HealthMetric? = nil
    ) -> String {
        guard stated.isEmpty else {
            let names = list(stated.map { MetricID.label(for: $0) })
            return kind.opening + " " + statedMeasurementsCannotShow + " "
                + names.prefix(1).uppercased() + names.dropFirst()
                + " over a period can be reported instead."
        }
        guard let measurement else {
            return kind.opening + " Resting heart rate, time asleep or daily steps "
                + "over a period can be reported instead."
        }
        return kind.opening + " \(MetricID.sentenceLabel(for: measurement)) over a period "
            + "can be reported instead."
    }
}
