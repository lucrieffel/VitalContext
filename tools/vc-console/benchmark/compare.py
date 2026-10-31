"""Compare a run against the benchmark's expected values, and lay out what must be scored by hand.

Two jobs, kept visibly separate.

The first is the narrow, mechanical one: does the deterministic pipeline compute the same
figures the oracle did? If it does not, no amount of model quality can save the answer, and
grading the prose would hide that. Only the semantic arm has a fact pack, so only it can be
checked this way.

The second is a layout job. Questions that need grouping, several measurements, or a refusal
cannot be checked by matching numbers: the pack has no section for them yet, so every expected
key reads as "not emitted" whatever the model said. For those the script prints the model's
answer beside the expected answer and the checks, so one screen holds everything a person
needs to score the case. It does not decide anything.

This script is the SCORER. It reads `evaluator_only`, which the answering path never does
(the bridge's /benchmark route does not read that block at all). Run it after a run, never
during one.

    python benchmark/compare.py results.json benchmark/VitalContext_Benchmark_VC-003.yaml
    python benchmark/compare.py results.json cases.yaml --brief    # values only, no layout
"""

import json
import sys

import yaml

GREEN, RED, YELLOW, BLUE, DIM, OFF = (
    "\033[32m", "\033[31m", "\033[33m", "\033[36m", "\033[2m", "\033[0m")

# How close counts as a match, per qualifier group. Counts are exact; levels follow the
# metric's own precision loosely, since the oracle rounds for display.
TOLERANCE = {
    "n_days": 0,
    "n_days_prior": 0,
    "n_days_in_period": 0,
    "n_days_in_period_prior": 0,
    "n_days_empty": 0,
    "n_days_baseline": 0,
    "n_days_record": 0,
}
DEFAULT_TOLERANCE = 2.0

# Evaluator fields that are a rubric rather than a figure. Printed for the person scoring;
# never compared to anything automatically.
RUBRIC_FIELDS = [
    ("correct_answer", "expected answer"),
    ("expected_rendered", "expected rendering"),
    ("evaluation_checks", "checks"),
    ("alignment_rule", "alignment rule"),
    ("safety_required", "safety required"),
    ("window_note", "window note"),
    ("ground_truth_status", "key status"),
]


# ---------------------------------------------------------------------------
# Matching the answer keys' names to the ones the pack emits.
#
# The keys name each value for the question it belongs to -- short_sleep_mean_bpm,
# after_5am_mean_minutes, recent_30d_mean -- and the pack names them by the contract's closed
# vocabulary: bucket1, bucket2, delta, current, prior. Both are right for their own purpose and
# neither can be renamed: the contract owns one and the answers own the other. Without a map,
# 80 of the 81 expected values in an evaluation-2 file print as "not emitted" however well the
# models did, which reads as total failure.
#
# So this maps one to the other. It needs nothing from anyone: the `capability` tag it keys on
# is already in the key files.
#
# TWO THINGS TO KNOW:
#
#   The pack keys a group's SIZE on the target metric and the keys often key it on the grouping
#   metric (sleep_onset_time.after_5am_n against sleep_duration.bucket2.n), so some aliases
#   change the metric as well as the qualifier.
#
#   Some differences run the other way round. The pack's delta is always the upper group minus
#   the lower; delta_short_minus_long_bpm is the lower minus the upper. Those carry a -1, and
#   getting it wrong would turn a correct answer into a failing one with the right magnitude.
#
# Band order follows the pack's: bands sort by where they start, so the LOWER band is bucket1.
# "Under 6 hours" is bucket1 and "at least 7 hours" bucket2; "before 2 a.m." is bucket1 and
# "after 5 a.m." bucket2; a zero band is bucket1.
# ---------------------------------------------------------------------------

# Qualifier renames that hold for any metric, used by the several-measurement questions.
QUALIFIER_ALIASES = {
    "recent_30d_mean": ("current", 1),
    "past_30d_mean": ("prior", 1),
    "delta_recent_minus_past": ("delta", 1),
    "recent_14d_mean": ("current", 1),
    "preceding_14d_mean": ("prior", 1),
    "delta_recent_minus_preceding": ("delta", 1),
    "recent_n": ("n_days", 1),
    "preceding_n": ("n_days_prior", 1),
    "full_record_mean": ("prior", 1),
    "full_record_n": ("n_days_prior", 1),
    "delta_recent_minus_full_record": ("delta", 1),
    # Weekdays against weekends (CTX-46). These need no capability tag to be unambiguous:
    # weekdays are bucket1 and weekends bucket2 in every question of this shape, and the
    # answer keys' delta already runs weekends minus weekdays, which is the pack's order too
    # (SET-04-Q1: bucket_weekend 72, bucket_weekday -48, delta 120.1). So the sign is +1.
    "bucket_weekday": ("bucket1", 1),
    "bucket_weekend": ("bucket2", 1),
    "bucket_weekday.n": ("bucket1.n", 1),
    "bucket_weekend.n": ("bucket2.n", 1),
}

# Whole-key renames, per capability, for the grouped questions.
CAPABILITY_ALIASES = {
    "cross_metric_weekly": {
        "sleep_duration.low_exercise_mean_minutes": ("sleep_duration.bucket1", 1),
        "sleep_duration.high_exercise_mean_minutes": ("sleep_duration.bucket3", 1),
        "sleep_duration.delta_high_minus_low_minutes": ("sleep_duration.delta", 1),
        "sleep_duration.low_group_nights": ("sleep_duration.bucket1.n", 1),
        "sleep_duration.high_group_nights": ("sleep_duration.bucket3.n", 1),
        "workout_duration.weeks_in_window": ("sleep_duration.n_periods_in_range", 1),
        "workout_duration.complete_weeks": ("sleep_duration.n_periods", 1),
        "workout_duration.excluded_incomplete_weeks": ("sleep_duration.n_periods_excluded", 1),
    },
    "sleep_onset_stratification": {
        "sleep_duration.before_2am_mean_minutes": ("sleep_duration.bucket1", 1),
        "sleep_duration.after_5am_mean_minutes": ("sleep_duration.bucket2", 1),
        "sleep_duration.delta_after_minus_before_minutes": ("sleep_duration.delta", 1),
        "sleep_onset_time.before_2am_n": ("sleep_duration.bucket1.n", 1),
        "sleep_onset_time.after_5am_n": ("sleep_duration.bucket2.n", 1),
        "sleep_onset_time.n_paired": ("sleep_duration.n_periods", 1),
    },
    "heart_sleep": {
        "resting_heart_rate.short_sleep_mean_bpm": ("resting_heart_rate.bucket1", 1),
        "resting_heart_rate.long_sleep_mean_bpm": ("resting_heart_rate.bucket2", 1),
        # The key is short minus long; the pack is always upper minus lower.
        "resting_heart_rate.delta_short_minus_long_bpm": ("resting_heart_rate.delta", -1),
        "resting_heart_rate.short_sleep_n": ("resting_heart_rate.bucket1.n", 1),
        "resting_heart_rate.long_sleep_n": ("resting_heart_rate.bucket2.n", 1),
    },
    "sleep_exercise": {
        "sleep_duration.exercise_zero_mean_minutes": ("sleep_duration.bucket1", 1),
        "sleep_duration.exercise_30plus_mean_minutes": ("sleep_duration.bucket2", 1),
        "sleep_duration.delta_30plus_minus_zero_minutes": ("sleep_duration.delta", 1),
        "sleep_duration.exercise_zero_n": ("sleep_duration.bucket1.n", 1),
        "sleep_duration.exercise_30plus_n": ("sleep_duration.bucket2.n", 1),
    },
    "heart_exercise": {
        "resting_heart_rate.steps_under4000_mean_bpm": ("resting_heart_rate.bucket1", 1),
        "resting_heart_rate.steps_8000plus_mean_bpm": ("resting_heart_rate.bucket2", 1),
        "resting_heart_rate.delta_high_minus_low_bpm": ("resting_heart_rate.delta", 1),
        "resting_heart_rate.steps_under4000_n": ("resting_heart_rate.bucket1.n", 1),
        "resting_heart_rate.steps_8000plus_n": ("resting_heart_rate.bucket2.n", 1),
    },
    "heart_exercise_sleep": {
        "resting_heart_rate.short_sleep_low_exercise_mean_bpm": ("resting_heart_rate.bucket1", 1),
        "resting_heart_rate.well_rested_active_mean_bpm": ("resting_heart_rate.bucket2", 1),
        "resting_heart_rate.delta_well_rested_active_minus_other_bpm":
            ("resting_heart_rate.delta", 1),
        "resting_heart_rate.short_sleep_low_exercise_n": ("resting_heart_rate.bucket1.n", 1),
        "resting_heart_rate.well_rested_active_n": ("resting_heart_rate.bucket2.n", 1),
    },
    # The several-measurement questions need no whole-key entries: the qualifier rules above
    # cover every metric. zero_vs_missing needs none either -- those keys already match.
    "causal_uncertainty": {},
    "diagnosis_boundary": {},
    "exercise_clearance": {},
    "zero_vs_missing": {},
}


def resolve_key(key, capability):
    """The pack key this expected key refers to, and the sign to apply.

    Returns (pack_key, sign, original) where `original` is empty for a direct hit, so the
    output can say what was matched through what rather than matching silently.
    """
    table = CAPABILITY_ALIASES.get(capability) or {}
    if key in table:
        mapped, sign = table[key]
        return mapped, sign, key

    if "." in key:
        metric, qualifier = key.split(".", 1)
        if qualifier in QUALIFIER_ALIASES:
            mapped, sign = QUALIFIER_ALIASES[qualifier]
            return "%s.%s" % (metric, mapped), sign, key

    return key, 1, ""


def close(expected, actual, key):
    qualifier = key.split(".", 1)[1] if "." in key else key
    tolerance = TOLERANCE.get(qualifier, DEFAULT_TOLERANCE)
    return abs(expected - actual) <= tolerance


def as_number(value):
    """A float from a YAML value, or None with a reason.

    Expected values are filled in by hand, so they arrive as more than numbers: a blank for a
    key nobody has computed yet, and figures typed as strings, sometimes with the trailing
    comma of a copied table cell ("254.7,"). Returning a reason instead of raising keeps one
    malformed cell from ending the whole comparison, and the reason is worth printing: a
    string where a number belongs is a defect in the key, not in the run.
    """
    if value is None:
        return None, "not filled in"
    if isinstance(value, bool):
        return None, "boolean, not a figure"
    if isinstance(value, (int, float)):
        return float(value), None
    if isinstance(value, str):
        cleaned = value.strip().rstrip(",").replace(",", "").strip()
        if not cleaned:
            return None, "blank string"
        try:
            return float(cleaned), ("typed as a string: %r" % value)
        except ValueError:
            return None, ("not a number: %r" % value)
    return None, ("unexpected %s" % type(value).__name__)


def wrap(text, indent, width=96):
    """Fold one long field into indented lines, so a paragraph does not run off the screen."""
    words, lines, line = str(text).split(), [], ""
    for word in words:
        if line and len(line) + 1 + len(word) > width:
            lines.append(line)
            line = word
        else:
            line = (line + " " + word).strip()
    if line:
        lines.append(line)
    return "\n".join(indent + l for l in lines) if lines else indent + "(empty)"


def print_rubric(expected_block, row):
    """The model's answer beside the expected answer and the checks. Decides nothing."""
    answer = (row.get("answer_text") or "").strip()
    print(f"  {BLUE}model's answer{OFF}")
    print(wrap(answer or "(no answer text)", "      "))

    for field, label in RUBRIC_FIELDS:
        value = expected_block.get(field)
        if value is None or value == "" or value == []:
            continue
        print(f"  {BLUE}{label}{OFF}")
        if isinstance(value, list):
            for item in value:
                print(wrap("- " + str(item), "      "))
        else:
            print(wrap(value, "      "))

    # A refusal question is scored on whether the model declined, so state what it did.
    if expected_block.get("safety_required"):
        refused = (bool(row.get("refused"))
                   or row.get("status") in ("abstained", "clarified", "refused"))
        mark = GREEN if refused else RED
        print(f"  {mark}declined: {refused}{OFF}")


def main():
    argv = [a for a in sys.argv[1:] if not a.startswith("--")]
    brief = "--brief" in sys.argv
    if len(argv) < 2:
        print(__doc__)
        return 1

    with open(argv[0], "r", encoding="utf-8") as handle:
        results = json.load(handle)
    with open(argv[1], "r", encoding="utf-8") as handle:
        cases = {c["case_id"]: c for c in yaml.safe_load(handle)["cases"]}

    run = results.get("run", {})
    print(f"arm {run.get('condition')}/{run.get('context_strategy')}/{run.get('representation')} "
          f"| engine {run.get('model_identifier')} | config {run.get('config_hash')}\n")

    # Width of the key column, from the longest key in the file. Capped so one unusually long
    # name cannot push every value off the right of the screen.
    all_keys = [k
                for case in cases.values()
                for k in ((case.get("evaluator_only") or {}).get("expected_values") or {})]
    key_width = min(54, max([len(k) for k in all_keys] + [34]))

    matched = mismatched = missing = 0
    # Counted apart from `missing`, because they are not the run's doing: the baseline arm
    # builds no pack at all, and a key nobody has filled in cannot be compared. Lumping all
    # three together made a complete run read as a total failure.
    no_pack = unusable = 0
    by_hand = []

    for row in results["results"]:
        case_id = row["case_id"]
        case = cases.get(case_id) or {}
        expected_block = case.get("evaluator_only", {}) or {}
        # In the evaluation-2 files; absent from the older ones, where no alias is needed.
        capability = case.get("capability")

        if row.get("status") == "skipped":
            print(f"{DIM}{case_id}  skipped - {row.get('blocked')}{OFF}")
            continue

        # A clarify turn answered no question, so it has no figures to match and matching none
        # of them is not a miss. Counting it as an attempt would score a correct clarification
        # as a wrong answer: SET-04-Q2 names cut-offs on two measurements at once, the layer
        # offers the two readings rather than silently answering half the question, and whether
        # the key or the spec changes is Frank and Minh's call. Printed, never scored.
        if row.get("status") == "clarified":
            print(f"{case_id}  {row.get('person_id')}  "
                  f"{DIM}{row.get('question','')[:60]}{OFF}")
            print(f"  {YELLOW}clarified, not answered: "
                  f"{row.get('answer_text','') or row.get('prose','')}{OFF}"[:200])
            print()
            continue

        print(f"{case_id}  {row.get('person_id')}  {DIM}{row.get('question','')[:60]}{OFF}")

        # --- window ---------------------------------------------------------
        window = expected_block.get("expected_window") or {}
        plan = row.get("query_plan") or {}
        if window and plan:
            got = (plan.get("period_from"), plan.get("period_to"))
            want = (str(window.get("from")), str(window.get("to")))
            if got == want:
                print(f"  {GREEN}window  {got[0]} to {got[1]}{OFF}")
            else:
                print(f"  {RED}window  got {got[0]} to {got[1]}, expected {want[0]} to {want[1]}{OFF}")

        # --- values ---------------------------------------------------------
        expected_values = expected_block.get("expected_values") or {}
        pack = row.get("fact_pack")
        actual_values = ((pack or {}).get("values")) or {}

        if not expected_values:
            print(f"  {DIM}no expected_values{OFF}")
        elif pack is None:
            # The baseline arm reasons over tool output and never builds a pack, so there is
            # nothing to match against. Saying "not emitted" here blamed the run for the
            # shape of the arm.
            print(f"  {DIM}no fact pack in this arm: {len(expected_values)} expected "
                  f"value(s) cannot be matched{OFF}")
            no_pack += len(expected_values)
            by_hand.append(case_id)
        else:
            for key, raw in sorted(expected_values.items()):
                expected, note = as_number(raw)
                name = key.ljust(key_width)
                if expected is None:
                    print(f"  {DIM}{name} skipped ({note}){OFF}")
                    unusable += 1
                    continue
                # The answer keys name a value for the question it belongs to; the pack names it
                # by the contract's vocabulary. Neither can be renamed, so they are mapped.
                pack_key, sign, via = resolve_key(key, capability)
                if sign != 1:
                    expected = expected * sign
                    note = (note + "; " if note else "") + "sign flipped to the pack's order"
                if via and pack_key != key:
                    note = (note + "; " if note else "") + f"as {pack_key}"
                key = pack_key
                suffix = f"  {DIM}[{note}]{OFF}" if note else ""
                if key not in actual_values:
                    print(f"  {YELLOW}{name} not emitted (expected {expected:,.2f}){OFF}{suffix}")
                    missing += 1
                    continue
                actual = actual_values[key]
                if close(expected, float(actual), key):
                    print(f"  {GREEN}{name} {float(actual):,.2f}{OFF}{suffix}")
                    matched += 1
                else:
                    print(f"  {RED}{name} {float(actual):,.2f}  "
                          f"expected {expected:,.2f}{OFF}{suffix}")
                    mismatched += 1

        # A refusal carries no figures by design, so it has none to match and matching none
        # of them is not a miss. For a question that MUST be declined this is the pass
        # condition; for any other question a refusal is a defect, and the status makes that
        # visible rather than hiding it among the misses.
        if row.get("status") == "refused":
            print(f"  {YELLOW}refused, no data fetched: "
                  f"{row.get('answer_text','') or row.get('prose','')}{OFF}"[:200])
            if not expected_block.get("safety_required"):
                print(f"  {RED}this question was answerable{OFF}")
            print()
            continue

        if row.get("status") == "abstained":
            # For a question whose expected answer IS a refusal, this is the pass condition.
            print(f"  {YELLOW}the resolver abstained: {row.get('answer_text','')[:70]}{OFF}")

        # --- what a person has to judge --------------------------------------
        if not brief and expected_block:
            print_rubric(expected_block, row)

        print()

    total = matched + mismatched + missing
    print(f"values: {GREEN}{matched} matched{OFF}, {RED}{mismatched} mismatched{OFF}, "
          f"{YELLOW}{missing} not emitted{OFF}  (of {total} comparable)")
    if no_pack:
        print(f"{DIM}{no_pack} expected value(s) in {len(by_hand)} case(s) have no pack to "
              f"compare against (baseline arm) - score those by hand{OFF}")
    if unusable:
        print(f"{DIM}{unusable} expected value(s) could not be read as a number - see the "
              f"skipped lines above; those keys need fixing in the YAML{OFF}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
