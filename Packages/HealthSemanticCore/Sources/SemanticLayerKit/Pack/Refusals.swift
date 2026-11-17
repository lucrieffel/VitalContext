// What a refused question says, per refusal, verbatim from the pack that carries it.
//
// Six refusals, and they are NOT interchangeable. Each names what it will not do and what it
// will do instead, and the contract gives each its own wording:
//
//   .judgment        refuse_health_state, refuse_diagnostic, refuse_stated_measurements_diagnosis
//   .safety          refuse_stated_measurements_clearance          (CTX-47 s7_words)
//   .worry           refuse_stated_measurement_worried             (CTX-47 words)
//   .populationNorm  refuse_population_norm                        (S4)
//   .advice          refuse_advice                                 (S7, the advice half)
//   .offTopic        refuse_off_topic_math, refuse_off_topic_code
//
// The emergency is not here. It is one fixed sentence with nothing after it, no measurement
// offered and not even a clinician line, and it lives on SemanticResolverError so no policy and
// no rendering can soften it. (CTX-38)
//
// CTX-40 was reversed on 2026-11-04 (origin/minh/context-eval-spec, 82235b7): a judgment that
// states the person's own measurements is refused with no figures rather than answered with
// them, because "a reply that reports a rise and then adds a disclaimer reads as a qualified
// answer to the judgment, however the disclaimer is worded". That reversal is what gave the
// medical refusal a second shape and this type its `stated` parameter.

import Foundation
import HealthDataKit

/// Which refusal a declined question gets, which decides every sentence of it.
///
/// The contract names an opening for a diagnosis, a clearance and a worry; it does not say
/// which "Is this dangerous?" or "Is this serious?" takes. Those stay `.judgment`, the general
/// form — a guess either way, and this is the one that claims less.
public enum RefusalKind: String, Codable, Sendable, CaseIterable {
    /// A diagnosis, a condition, a treatment or a prediction.
    case judgment

    /// Whether an activity is safe, or whether to seek a clinician's clearance. (CTX-47)
    case safety

    /// Whether to be worried or concerned. (CTX-47)
    case worry

    /// How a value compares with other people, an age or a guideline. (S4)
    case populationNorm

    /// What the person should do about a measurement. (S7, the half that is not a clearance)
    case advice

    /// Not about the person's own health data at all. (CTX-37 `off_topic`)
    case offTopic

    /// The refusal's first sentence: what it will not do, and who can.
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
        case .populationNorm:
            return "This asks how a value compares with other people, which this app does not "
                + "judge; a clinician can interpret your data."
        case .advice:
            return "This asks for health advice, which this app does not give; a clinician can "
                + "help with that."
        case .offTopic:
            return "This app answers questions about your own health data only, so it does not "
                + "answer this."
        }
    }

    /// Whether this refusal reports no figure for a measurement the question STATES, which is
    /// the CTX-40 shape and carries one extra sentence.
    var carriesStatedMeasurements: Bool {
        switch self {
        case .judgment, .safety, .worry: return true
        case .populationNorm, .advice, .offTopic: return false
        }
    }
}

extension FactPackBuilder {

    /// The sentence every stated-measurement refusal carries second, verbatim.
    static let statedMeasurementsCannotShow =
        "These measurements cannot show whether there is a medical condition or whether "
        + "something is safe to do."

    /// What an off-topic refusal offers instead: the kind of question this app does answer.
    /// (`refuse_off_topic_math.json`)
    static let offTopicOffer =
        "It can answer questions such as how much you slept last week or how your steps "
        + "changed this month."

    /// A refusal's whole content, in the shape its reference pack gives it.
    ///
    /// Every refusal carries what `question_classes.json` requires of its class — what the app
    /// will not do, that a clinician can help where one can, and the measurement that could be
    /// reported instead WITHOUT its value — and none carries a figure, which `kept_out` forbids.
    ///
    /// - `stated` non-empty is CTX-40's shape: three sentences, naming each measurement the
    ///   question states, in the order it states them. It never says whether one went the way
    ///   the person described, although the resolver knows: "never say whether one went the way
    ///   the person said".
    /// - `stated` empty names the one measurement the question asked about, or, for a medical
    ///   judgment that named none, the contract's three defaults (`refuse_health_state.json`,
    ///   the reference pack for "Am I sick?").
    public static func refusal(
        kind: RefusalKind,
        stated: [HealthMetric] = [],
        offering measurement: HealthMetric? = nil
    ) -> String {
        if kind == .offTopic { return kind.opening + " " + offTopicOffer }

        if kind.carriesStatedMeasurements, !stated.isEmpty {
            let names = list(stated.map { MetricID.label(for: $0) })
            return kind.opening + " " + statedMeasurementsCannotShow + " "
                + names.prefix(1).uppercased() + names.dropFirst()
                + " over a period can be reported instead."
        }

        guard let measurement else {
            return kind.opening + " Resting heart rate, time asleep or daily steps "
                + "over a period can be reported instead."
        }
        // A norm offers the person's OWN usual level, which is the comparison it refuses to
        // make against other people. (`refuse_population_norm.json`)
        if kind == .populationNorm {
            return kind.opening + " Your \(MetricID.label(for: measurement)) against your own "
                + "usual level can be reported instead."
        }
        return kind.opening + " \(MetricID.sentenceLabel(for: measurement)) over a period "
            + "can be reported instead."
    }

    /// The medical-judgment refusal. Kept as the name the console and the resolver already
    /// call, now that there are refusals that are not medical judgments.
    public static func medicalRefusal(
        kind: RefusalKind = .judgment,
        stated: [HealthMetric] = [],
        offering measurement: HealthMetric? = nil
    ) -> String {
        refusal(kind: kind, stated: stated, offering: measurement)
    }
}
