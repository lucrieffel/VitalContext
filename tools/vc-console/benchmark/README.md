# Running the benchmark

Windows + PowerShell. Every command here is run from `tools\vc-console`.

## Setup, once

1. **`claude` CLI**, signed in on your own subscription. `claude -p "hi"` should answer.
   The bridge shells out to it, so runs draw on your subscription rather than a metered key.
2. **Docker Desktop**, running. Swift builds in a `swift:6.1` container, because the Windows
   Swift toolchain needs Visual Studio.
3. **Python 3** and `pip install pyyaml`.
4. **A confirmed Supabase account** on the project. The `dataset_*` tables are RLS
   `for select to authenticated`, so an anon key alone is refused.
5. **`frontend\Secrets.xcconfig`** must exist — the bridge reads the Supabase host and anon
   key from the same file the app uses. It is found by searching upward from the bridge.
6. **Migration `backend\migrations\0006_model_usage.sql`** must have been run, or `-Push`
   fails on the unknown `reported_*` columns.

Allow local scripts to run, once per machine:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

## Every session

```powershell
cd C:\Users\bryce\Desktop\VitalContext\VitalContext\tools\vc-console

$env:VC_SUPABASE_EMAIL    = "you@example.com"
$env:VC_SUPABASE_PASSWORD = "..."

.\run.ps1          # wait for "dataset: signed in OK", then :q out of the chat
```

That leaves the `vc-bridge` window running. Leave it open; `bench.ps1` needs it.

The bridge reads those two variables **once, at startup**. If you set them after starting it,
close the window and rerun `run.ps1` — `bench.ps1` detects that case and says so.

## A run

```powershell
# free dry run: the official 24 questions, echo engine, no model calls
.\bench.ps1 -Cases db

# a real pass
.\bench.ps1 -Cases db -Condition baseline -Engine claude -Model claude-opus-5 -Out opus-baseline.json

# compare the computed figures against the answer keys
python benchmark\compare.py opus-baseline.json benchmark\VitalContext_Benchmark_Terminal_v1_2.yaml
```

`-Cases db` reads the team's 24 official questions from `benchmark_questions` in Supabase.
That table is the source of truth: each question is bound to **one** person, and the answers
were transcribed from the v1.1 spreadsheet. A YAML path still works for local experiments.

Add `-Push` to upsert the runs into `query_runs`. They land in `v_benchmark_results`
automatically — the view joins on person and question text, so there is no load step.

## The loop

Order matters.

1. **`.\bench.ps1 -Cases db`** — echo engine. Free, seconds, no model involved.
2. **`compare.py`** — does the deterministic layer compute the figures the oracle computed?
3. **Fix whichever side is wrong**, then repeat.
4. **Only then** `-Engine claude`, and grade the answers.

Steps 1–3 before step 4 because a disagreement about *figures* makes grading *prose*
meaningless. In the first real evaluation, five apparent model failures were all one
off-by-one window and one mean definition — none of them about the model.

## The arms

```powershell
.\bench.ps1 -Cases db -Engine claude -Arm A4       -Out a4.json        # the full pack
.\bench.ps1 -Cases db -Engine claude -Arm A3       -Out a3.json        # no baseline/provenance
.\bench.ps1 -Cases db -Engine claude -Arm A2       -Out a2.json        # daily rows only
.\bench.ps1 -Cases db -Engine claude -Arm DEGRADED -Out degraded.json
.\bench.ps1 -Cases db -Engine claude -Strategy raw -Out raw.json       # the control
.\bench.ps1 -Cases db -Engine claude -Condition baseline -Out base.json
```

Every record carries a `config_hash`. Group by it for the ablation matrix.

## Which cases run

`benchmark\blocked.yaml` lists, **per arm**, the cases this implementation cannot express,
with the reason. Those are **skipped, not scored zero** — a metric the layer does not
implement is a gap in the implementation, not a wrong answer, and a zero hides that.

As of 2026-10-26, verified case by case against each question's own text with the bridge
running:

```
semantic     15 of 24
baseline     21 of 24
intersection 15
```

**Accuracy Recovery must be computed over the intersection.** The arms do not share a runnable
set, so the extra baseline cases are diagnostics, not formula inputs.

That file is about *our code*, not the benchmark, which is why it is here and not in
`benchmark_questions`. Our coverage gaps should never look like benchmark content — and for the
same reason the three YAML files in this folder no longer carry `blocked:` markers of their own.
They did, written in October and never revised, so a run against a YAML file skipped six cases
that a `-Cases db` run executed. `blocked.yaml` is the only authority for both routes; for a
per-person file the bridge strips the `VC003-` prefix, because whether an arm can express a
question does not depend on whose data it is. A case the file judges neither way fails the run
rather than defaulting to unblocked.

## Reading the output

`results.json` has one record per case, keyed to match the `query_runs` columns, so a push is
a field mapping rather than a translation. Per record: the resolved plan, the fact pack with
per-section token counts, the model's answer, the deterministic template answer (the control),
the grounding rate, model-reported usage, and per-stage timings.

Two different token measures, deliberately kept apart:

| | What it is |
|---|---|
| `estimated_tokens`, `section_tokens` | the pack, measured with one reference tokenizer (chars÷4). **The study's independent variable.** |
| `reported_output_tokens`, `reported_usage` | what the model says it spent. The input and cache figures include the claude CLI's own system prompt, so they are **not** a measure of context size. |

Never mix them in one analysis.

## When something fails

| Symptom | Cause |
|---|---|
| `No bridge is listening on :8765` | start it with `.\run.ps1` |
| `bridge ... has no Supabase credentials` | it started before you set the env vars; close the window and rerun |
| `does not serve /benchmark` | a bridge older than the runner; close and rerun |
| `could not read benchmark_questions` | sign-in failed; check the bridge window |
| `column ... does not exist` on `-Push` | migration `0006` has not been run |
| `cannot be loaded because running scripts is disabled` | `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` |

To kill a stray bridge, match on the **command line**, not the process name — depending on how
Python was installed the process may report as `python.exe` or `python3.12`:

```powershell
Get-CimInstance Win32_Process |
  Where-Object { $_.CommandLine -like "*vc_bridge*" -and $_.Name -like "python*" } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
```

## Known gaps

`blocked.yaml` is the live, per-arm list and says which of the 24 questions each arm can
express. `spec/OPEN_ITEMS.md` used to track this and no longer exists. As of 2026-10-26:

- `deep_sleep_minutes` and `rem_sleep_minutes` have no `HealthMetric` case. The other dataset
  measures all do, including `workout_duration`, which is DISTINCT from `exercise_minutes` and
  is what the answer keys score "exercise" and "workout" questions on. `walking_distance` and
  `vo2_max` have no case either, so a cause question carries nine of the contract's eleven
  measurements.
- `sourceBreakdown` is not implemented, and `HealthResult` carries source names with no
  per-period first-seen dates, so neither arm can say when a device changed (SET-11-Q1, B24).
- A plan can carry several measurements, but only to REPORT each over one pair of periods.
  Intersecting them — the days on which all three are absent at once — is a different operation
  and is not implemented (J07, SET-05-Q1).
- Grouping by a second measurement IS implemented, in thirds or at the question's own cut-offs,
  at day or week grain. A calendar-categorical split (weekday against weekend) is not a form
  the contract has, which is what still blocks SET-04 (raised with Minh).
- Periods: relative phrases, absolute calendar dates, month parts, "six months" and the whole
  record all resolve. A phrase outside the table ABSTAINS rather than silently becoming the
  default seven days. The whole record is not yet available as a COMPARISON window, which is
  what blocks SET-07-Q1.
- `BaselineSemanticResolver` maps "workout" to `.workoutDuration` and the bare word "exercise"
  to it as well, which is what the answer keys score. Fixed 2026-10-26.
- The baseline tool reaches 400 days, the whole record. It capped at 90 until 2026-10-26, which
  is why round-2 runs show the model declining for a limit of the tool rather than of the data.
- Means are the equal-weight mean of daily values by default, matching the oracle.
  `NormalizationFlags.dailyWeightedMean` defaults to `true` and `:weighted` in the interactive
  console flips it if you want to see the difference.
- The app does not write `person_id` on every path, so most existing `query_runs` rows cannot
  be joined to a benchmark question.
