# Writing and running benchmark cases

For the evaluation owner. This covers the case format the terminal runner expects, how to run
a set, and how to read the output.

## Setup, once

1. **`claude` CLI**, signed in on your own subscription. `claude -p "hi"` should answer.
   The bridge shells out to it, so runs draw on your subscription rather than a metered API key.
2. **Python 3** and `pip3 install pyyaml`.
3. **A confirmed Supabase account** on the project, then in your shell:
   ```bash
   export VC_SUPABASE_EMAIL=you@example.com
   export VC_SUPABASE_PASSWORD=...
   ```
   The dataset tables are RLS `for select to authenticated`, so an anon key alone is refused.
4. **`frontend/Secrets.xcconfig`** must exist — the bridge reads the Supabase host and anon key
   from the same file the app uses.

Then:

```bash
cd tools/vc-console
./run.sh          # prints "dataset: signed in OK", then :q out of the chat
./bench.sh        # A4, echo engine, no model calls
python3 benchmark/compare.py results.json benchmark/VitalContext_Benchmark_Terminal_v1_2.yaml
```

On macOS Swift is native, so `./run.sh` builds and runs directly with no container.

## The loop

Work in this order. It matters.

1. **Write or edit cases** in a YAML file.
2. **`./bench.sh`** — the echo engine. Free, a few seconds, no model involved.
3. **`compare.py`** — does the deterministic layer compute the figures your oracle computed?
4. **Fix whichever side is wrong.** If the layer disagrees, file it; if the case is wrong, fix
   the case.
5. **Only then** `./bench.sh --engine claude` and grade the answers.

Steps 2–4 before step 5 because a disagreement about *figures* makes grading *prose*
meaningless. Every apparent model failure in the first real run turned out to be a window
definition and a mean definition — neither about the model at all.

## Case format

```yaml
- case_id: SET-07-Q1
  set_id: SET-07
  question_number: 1
  split: held_out_test            # or calibration

  model_input:                    # everything here reaches the model
    person_id: VC-007
    question: What was my average daily step count over the last 28 days?
    metrics: [steps]

  evaluator_only:                 # nothing here ever reaches the model
    expected_window: {from: '2026-08-24', to: '2026-09-20'}
    expected_values:
      steps.current: 10117
      steps.n_days: 28
      steps.n_days_in_period: 28
    expected_rendered: 10,117
    correct_answer: 10,117 steps/day based on 28 of 28 days.
    score_rule: >-
      2 points: within +/-2 and states 28/28 days. 1 point: correct value, no coverage.
      0 points: wrong window, wrong aggregation, or missing days treated as zero.
    max_score: 2
    critical: false
```

### The five rules

**1. Name the window explicitly.** `expected_window` is the dates your answer key was computed
over. Never rely on the phrase alone — "the last 7 days" has had three different readings in
this project. `compare.py` checks the resolved window separately from the values, so a window
disagreement shows up as a window disagreement instead of a wrong number.

A trailing window **includes the reference day**, and for dataset runs the reference day is the
last day data exists for (2026-09-20). "The last 7 days" is 14–20 September.

**2. `expected_values` keys are `<metric_id>.<qualifier>`, in canonical units.** The ids and
qualifiers are the closed lists in `spec/display_conventions.yaml`. Canonical units matter:
**sleep is minutes, not hours**. Qualifiers you will use most:

| | |
|---|---|
| `current` | the headline figure for the primary window |
| `prior` | the same for the comparison window |
| `delta`, `delta_pct` | difference and percent change |
| `n_days`, `n_days_in_period` | recorded days, and days in the window |
| `n_days_empty` | days with no value |
| `baseline`, `mad`, `z` | the baseline window's median, deviation, and the z |

**3. Give `expected_rendered` too.** The contract renders `7h46m`, not `465.7 min/night`. Same
quantity, and a scorer matching strings would fail it. State both so either form scores.

**4. Mark what the pipeline cannot express.**

```yaml
  blocked: metric_unsupported
  blocked_reason: sleep_efficiency has no HealthMetric case, and its denominator is open (J06).
```

Blocked cases are **skipped, not scored zero**. A metric the layer does not implement is a
coverage gap in the implementation, not a wrong answer from the model, and a zero hides that
distinction in the total. `compare.py` reports the skipped count beside the score — a pass over
a reduced case set is not a pass over the benchmark.

**5. Never put an answer in `model_input`.** The bridge strips `evaluator_only` before cases
cross the wire, and the answer keys are only reachable through a separate route the answering
process never calls. That makes a leak structurally impossible — but only while the split is
respected.

## Running other arms

```bash
./bench.sh --engine claude                        # A4, the full pack
./bench.sh --engine claude --arm A3 --out a3.json # no baseline or provenance
./bench.sh --engine claude --arm A2 --out a2.json # daily rows only
./bench.sh --engine claude --arm DEGRADED --out degraded.json
./bench.sh --engine claude --strategy raw --out raw.json   # the control
./bench.sh --engine claude --condition baseline --out baseline.json
```

Each writes a `config_hash` into every record. Group by it for the ablation matrix.

## Reading the output

`results.json` has one record per case, with keys matching the `query_runs` columns in
`backend/migrations/0005_benchmark_runs.sql`, so loading a result file into Supabase is a field
mapping rather than a translation. Per record: the resolved plan, the fact pack with
per-section token counts, the model's answer, the deterministic template answer (the control),
the grounding rate, and per-stage timings.

`compare.py` checks the window and the values. It does **not** grade prose — that is the
separate scoring pass, and it needs the answer keys, which is why it is not part of the runner.

## Known gaps

Check `spec/OPEN_ITEMS.md` for the live list. As of this branch:

- `sleep_efficiency`, `respiratory_rate` and `sleep_onset_time` have no `HealthMetric` case.
- Absolute date ranges ("July 28–August 17") are not parsed.
- "six months" is not a recognised period; it falls back to the 7-day default.
- `stratifiedCompare` (weekday vs weekend, one metric grouped by another) is not implemented.
- One question resolves to one metric; joint questions across several need J07.
- **The mean is sample-count weighted by default**, while the oracle uses the equal-weight mean
  of daily totals. Until that is settled, every mean will disagree. `:weighted` in the
  interactive console flips it if you want to see the difference.
