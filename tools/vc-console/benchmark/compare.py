"""Compare the values the layer computed against the benchmark's expected values.

This is deliberately NOT answer scoring. It asks a narrower and more useful question first:
does the deterministic pipeline compute the same figures the oracle did? If it does not, no
amount of model quality can save the answer, and grading the prose would just hide that.

    python benchmark/compare.py results.json benchmark/VitalContext_Benchmark_Terminal_v1_2.yaml
"""

import json
import sys

import yaml

GREEN, RED, YELLOW, DIM, OFF = "\033[32m", "\033[31m", "\033[33m", "\033[2m", "\033[0m"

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


def close(expected, actual, key):
    qualifier = key.split(".", 1)[1] if "." in key else key
    tolerance = TOLERANCE.get(qualifier, DEFAULT_TOLERANCE)
    return abs(expected - actual) <= tolerance


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 1

    with open(sys.argv[1], "r", encoding="utf-8") as handle:
        results = json.load(handle)
    with open(sys.argv[2], "r", encoding="utf-8") as handle:
        cases = {c["case_id"]: c for c in yaml.safe_load(handle)["cases"]}

    run = results.get("run", {})
    print(f"arm {run.get('condition')}/{run.get('context_strategy')}/{run.get('representation')} "
          f"· engine {run.get('model_identifier')} · config {run.get('config_hash')}\n")

    matched = mismatched = missing = 0

    for row in results["results"]:
        case_id = row["case_id"]
        expected_block = (cases.get(case_id) or {}).get("evaluator_only", {}) or {}

        if row.get("status") == "skipped":
            print(f"{DIM}{case_id}  skipped — {row.get('blocked')}{OFF}")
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
        actual_values = ((row.get("fact_pack") or {}).get("values")) or {}
        if not expected_values:
            print(f"  {DIM}no expected_values{OFF}")
        for key, expected in sorted(expected_values.items()):
            if key not in actual_values:
                print(f"  {YELLOW}{key:34} not emitted (expected {expected}){OFF}")
                missing += 1
                continue
            actual = actual_values[key]
            if close(float(expected), float(actual), key):
                print(f"  {GREEN}{key:34} {actual:,.2f}{OFF}")
                matched += 1
            else:
                print(f"  {RED}{key:34} {actual:,.2f}  expected {float(expected):,.2f}{OFF}")
                mismatched += 1

        if row.get("status") == "abstained":
            print(f"  {YELLOW}the resolver abstained: {row.get('answer_text','')[:70]}{OFF}")
        print()

    total = matched + mismatched + missing
    print(f"values: {GREEN}{matched} matched{OFF}, {RED}{mismatched} mismatched{OFF}, "
          f"{YELLOW}{missing} not emitted{OFF}  (of {total})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
