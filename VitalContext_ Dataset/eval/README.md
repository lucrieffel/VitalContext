# Benchmark scoring (evaluator side)

`score_runs.py` turns a benchmark run's logged `query_runs` rows into a Run-Log-ready CSV for
`VitalContext_Benchmark_v1_1.xlsx`.

## What the app produces

In the app: **Setup → Benchmark**.

- **Run synthetic benchmark** — runs the six feasible questions against the Supabase dataset, each
  under both arms: `raw` (**C0**) and `factPack` (**C4**). Requires sign-in.
- **Run HealthKit systems run** — runs a generic "me"-worded set against the device's own HealthKit
  for latency/token/behavior only. **No ground truth — never scored for correctness.**

Every row is logged to `query_runs` with a `benchmark_id` (stable per question) and a shared
`session_id` (one per run). Find the `session_id` in the History tab or the `experiment_sessions`
table (title `Benchmark v1.1 · synthetic · C0/C4`).

## Scope of this pass

Only 6 of the 24 benchmark questions are in scope for the current pipeline (metric mapped +
window/operation supported). The other 18 are recorded in `BenchmarkCatalog.swift` with a
`skipReason` and are **not** run. The Scorecard will therefore read "Incomplete" — expected.

| Run | Person | Metric | Auto-scored? |
|---|---|---|---|
| SET-01-Q2 | VC-001 | active_energy (7-day sum) | yes |
| SET-02-Q1 | VC-002 | steps (28d vs prev 28d) | manual (comparison) |
| SET-05-Q2 | VC-005 | steps (28d mean, 22/28) | yes |
| SET-06-Q1 | VC-006 | sleep (7d mean, 6/7) | yes (hours→min) |
| SET-08-Q1 | VC-008 | sleep (28d mean, 28/28) | yes (hours→min) |
| SET-10-Q2 | VC-003 | causal guardrail | manual (refusal) |

## Run it

```bash
cd "../supabase" && source .venv/bin/activate      # supabase-py + .env with service_role key
cd ../eval
python3 score_runs.py --session <SESSION_UUID>     # or: --latest-benchmark
```

Output `runlog_scored.csv` has one row per (question × arm), keyed `C0-SET-..`/`C4-SET-..`, with:
model value/unit, the pipeline's precomputed `summary` (to tell model errors from pipeline errors),
coverage `obs/exp`, latency, tokens, and a **suggested** 0/1/2 with its basis. Confirm each score
by reading the response text, then paste into the xlsx **Run Log**; the Scorecard formulas compute.

`comparison` and `guardrail` questions are emitted as `review` (no auto-score) — the two-period
means/difference and the refusal-of-causation judgement need a human, per the benchmark's design.

## Reading the result

The thesis signal: **C4 (factPack) should meet the coverage/critical rules where C0 (raw) does
not**, at comparable or better latency/tokens. Expected-answer values live only here, never in the
app target.
