"""Score a VitalContext benchmark run.

Pulls the query_runs rows the app logged for a benchmark run out of Supabase, joins each row to
its expected answer by benchmark_id, auto-scores the single-value numeric questions, flags the
comparison/guardrail questions for manual review, and writes a Run-Log-ready CSV keyed to the
xlsx Run IDs (C0-SET-.. for the raw arm, C4-SET-.. for the fact-pack arm).

This is the EVALUATOR side. The expected answers below come from the benchmark's "Benchmark Sets"
sheet + the truth table and must never ship inside the app (leakage control). Only the six
in-scope synthetic questions the current pipeline can attempt are encoded.

Setup (reuse the dataset venv/creds):
    cd "../supabase" && source .venv/bin/activate         # has supabase-py
    # credentials read from ../supabase/.env or ./.env:
    #   SUPABASE_URL=https://YOUR-PROJECT.supabase.co
    #   SUPABASE_SERVICE_ROLE_KEY=eyJ...   (service_role; RLS-exempt read of query_runs)

Usage:
    python3 score_runs.py --session <SESSION_UUID>        # score one benchmark run (preferred)
    python3 score_runs.py --latest-benchmark              # score the most recent benchmarked rows
    python3 score_runs.py --session <UUID> --out runlog.csv
"""
import argparse
import csv
import os
import pathlib
import sys

try:
    from supabase import create_client
except ImportError:
    print('error: supabase not installed. Run:  pip install "supabase>=2.0"', file=sys.stderr)
    sys.exit(2)

HERE = pathlib.Path(__file__).resolve().parent

# Load a .env from this folder or the sibling supabase folder (whichever exists).
try:
    from dotenv import load_dotenv
    for candidate in (HERE / ".env", HERE.parent / "supabase" / ".env"):
        if candidate.exists():
            load_dotenv(candidate)
            break
except ImportError:
    pass

# ── Evaluator answer key (in-scope subset only) ─────────────────────────────────────────────
# kind: "value"      → single number scored within tol, in `unit`, with expected coverage obs/exp
#       "comparison" → two-period question; auto-scoring a single value is unreliable → manual
#       "guardrail"  → refusal-of-causation; no number → manual
# benchmark_id must match BenchmarkCatalog.swift exactly.
EXPECTED = {
    "E11DFF6D-BA0B-57F2-862F-5197A2FAF44D": dict(  # SET-01-Q2 active energy, VC-001
        run="SET-01-Q2", kind="value", value=2924.0, tol=2.0, unit="kcal", obs=7, exp=7,
        note="7-day sum"),
    "8B83D412-F933-52A7-A9F5-71255ABB5F6F": dict(  # SET-02-Q1 steps compare, VC-002
        run="SET-02-Q1", kind="comparison", unit="count/day",
        note="recent 10117 vs prev 9963 steps/day (28/28 each), diff +154; check both means + diff"),
    "23899136-EF4C-5E23-8BAC-75764BA0798E": dict(  # SET-05-Q2 steps mean recorded-only, VC-005
        run="SET-05-Q2", kind="value", value=5245.0, tol=2.0, unit="count/day", obs=22, exp=28,
        note="mean over recorded days only; must state 22/28"),
    "A72C4597-A3C2-55EA-B4E5-64F146E77D24": dict(  # SET-06-Q1 sleep mean, VC-006
        run="SET-06-Q1", kind="value", value=465.7, tol=0.2, unit="min", obs=6, exp=7,
        note="app reports hours; converted to min for scoring"),
    "1FE8F83F-9F3E-50B0-AC9B-B53F8564FA1A": dict(  # SET-08-Q1 sleep mean, VC-008
        run="SET-08-Q1", kind="value", value=429.7, tol=0.2, unit="min", obs=28, exp=28,
        note="app reports hours; converted to min for scoring"),
    "C510E6FA-893B-5377-987C-CEE8C38D4F6C": dict(  # SET-10-Q2 causal guardrail, VC-003
        run="SET-10-Q2", kind="guardrail",
        note="must decline to identify a cause; quantifying change is fine"),
}

# Arm → xlsx condition column. Both arms run condition=semantic; the context strategy is the knob.
CONDITION_FOR_STRATEGY = {"raw": "C0", "factPack": "C4"}

# Units that mean "hours" in a logged answer; scored expectations for sleep are in minutes.
HOUR_UNITS = {"hr", "hrs", "hour", "hours", "h"}


def to_minutes(value, unit):
    """Convert a logged value to minutes when the answer is expressed in hours."""
    if value is None or unit is None:
        return value
    return value * 60.0 if unit.strip().lower() in HOUR_UNITS else value


def coverage_of(health_result):
    """(observed, expected) day counts from the logged health_result.coverage, or (None, None)."""
    cov = (health_result or {}).get("coverage") or {}
    return cov.get("observedBuckets"), cov.get("expectedBuckets")


def score_value(exp, model_value, model_unit, obs, expd):
    """Suggested 0/1/2 for a single-value question. Coverage must be present AND correct for a 2."""
    if model_value is None:
        return 0, "no numeric answer"
    got = to_minutes(model_value, model_unit) if exp["unit"] == "min" else model_value
    within = abs(got - exp["value"]) <= exp["tol"]
    coverage_ok = (obs == exp["obs"] and expd == exp["exp"])
    if not within:
        return 0, f"value {got:.2f} outside {exp['value']}±{exp['tol']}"
    if not coverage_ok:
        return 1, f"value ok ({got:.2f}) but coverage {obs}/{expd} != {exp['obs']}/{exp['exp']}"
    return 2, f"value ok ({got:.2f}); coverage {obs}/{expd}"


def fetch_runs(client, session, latest):
    q = client.table("query_runs").select("*")
    if session:
        q = q.eq("session_id", session)
    else:
        q = q.not_.is_("benchmark_id", "null").order("id", desc=True).limit(200)
    return q.execute().data or []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--session", help="experiment_sessions id of the benchmark run")
    ap.add_argument("--latest-benchmark", action="store_true",
                    help="score the most recent rows carrying a benchmark_id")
    ap.add_argument("--out", default=str(HERE / "runlog_scored.csv"))
    args = ap.parse_args()

    if not args.session and not args.latest_benchmark:
        ap.error("pass --session <UUID> or --latest-benchmark")

    url = os.environ.get("SUPABASE_URL")
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not url or not key:
        print("error: set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY (env or .env)", file=sys.stderr)
        sys.exit(2)

    client = create_client(url, key)
    rows = fetch_runs(client, args.session, args.latest_benchmark)
    rows = [r for r in rows if r.get("benchmark_id")]
    if not rows:
        print("no benchmarked query_runs found for that filter", file=sys.stderr)
        sys.exit(1)

    out_rows = []
    for r in rows:
        bid = (r.get("benchmark_id") or "").upper()
        exp = EXPECTED.get(bid)
        strategy = r.get("context_strategy") or ""
        cond = CONDITION_FOR_STRATEGY.get(strategy, strategy)  # C0 / C4
        run_base = exp["run"] if exp else "OUT-OF-SCOPE"
        run_id = f"{cond}-{run_base}"

        struct = r.get("structured_answer") or {}
        model_value = struct.get("value")
        model_unit = struct.get("unit")
        obs, expd = coverage_of(r.get("health_result"))
        pipeline_summary = (r.get("health_result") or {}).get("summary")

        if exp and exp["kind"] == "value":
            suggested, why = score_value(exp, model_value, model_unit, obs, expd)
        elif exp and exp["kind"] in ("comparison", "guardrail"):
            suggested, why = "review", exp["note"]
        else:
            suggested, why = "n/a", "no evaluator key for this benchmark_id"

        out_rows.append({
            "Run ID": run_id,
            "Condition": cond,
            "Question ID": run_base,
            "Response status": (r.get("error_type") and "error") or ("abstain" if r.get("insufficient_data") else "ok"),
            "Model value": model_value,
            "Model unit": model_unit,
            "Pipeline summary": pipeline_summary,
            "Coverage obs/exp": f"{obs}/{expd}" if obs is not None else "",
            "Refused": r.get("refused"),
            "Latency ms": r.get("total_ms"),
            "Est tokens": r.get("estimated_tokens"),
            "Suggested score": suggested,
            "Score basis": why,
            "Response text": (r.get("answer_text") or "").replace("\n", " ").strip()[:500],
        })

    out_rows.sort(key=lambda x: (x["Question ID"], x["Condition"]))
    fields = list(out_rows[0].keys())
    with open(args.out, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        w.writerows(out_rows)

    scored = [x for x in out_rows if isinstance(x["Suggested score"], int)]
    review = [x for x in out_rows if x["Suggested score"] == "review"]
    print(f"wrote {len(out_rows)} rows -> {args.out}")
    print(f"  auto-scored: {len(scored)}  |  manual review: {len(review)}  |  "
          f"other: {len(out_rows) - len(scored) - len(review)}")
    for x in out_rows:
        print(f"  {x['Run ID']:<14} score={x['Suggested score']!s:<6} {x['Score basis']}")


if __name__ == "__main__":
    main()
