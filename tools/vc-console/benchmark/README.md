# Running the benchmark

How to run the console's benchmark runner, read its output, and check the layer's figures
against the answer keys. The commands are for Windows PowerShell, and every one is run from
`tools\vc-console`. The two scripts are PowerShell, but the console runs in a container and the
bridge is plain Python; [GETTING_STARTED.md](../../../GETTING_STARTED.md) has the equivalent
commands for macOS and Linux. The [console README](../README.md) covers the interactive chat,
the engines and who can reach the bridge.

## What is in this folder

| File | What it is |
|---|---|
| `VitalContext_Benchmark_Terminal_v1_2.yaml` | Twelve cases (`SET-01` to `SET-06`, two questions each) of the development benchmark, version 1.2, with their answer keys. The default for `bench.ps1`. |
| `VitalContext_Benchmark_VC-003.yaml`, `VitalContext_Benchmark_VC-005.yaml` | The ten `SET-01` to `SET-05` questions asked of one synthetic person each. Some of their answer keys are not filled in. |
| `blocked.yaml` | Which cases of the development benchmark each condition cannot express yet, and why. See [Which cases run](#which-cases-run). |
| `compare.py` | Compares the figures a run computed with the answer keys, and lays out what a person has to grade. |

The development benchmark has 24 questions in all, twelve sets of two, each bound to one of the
eight synthetic people. The full set lives in the `benchmark_questions` table of the project's
Supabase database and is seeded by `supabase\migrations\20260929_benchmark_eval.sql`.

This is the benchmark the team used while building the layer. The results in the root README
come from a separate, final evaluation: 40 questions on two synthetic profiles, graded by
people. Twenty of those questions are the two per-person files in this folder. The other
twenty, a harder second set, and the graded scorecards are not in this repository.

Each case keeps its answer key in a block named `evaluator_only`. The answering path never
reads it: the bridge serves only the part of a case the model may see, and has no route that
returns a key. Only `compare.py` reads the keys, after a run. Keep it that way, and do not paste
a key into a prompt, an issue or a document.

## Setup, once

1. **A model engine.** The default is the **`claude` CLI**, signed in on your own subscription;
   `claude -p "hi"` should answer. The bridge shells out to it, so runs draw on your
   subscription rather than a metered key. The console README lists the other engines,
   including `echo`, which calls no model.
2. **Docker Desktop**, running. Swift builds in a `swift:6.1` container, because the Windows
   Swift toolchain needs Visual Studio.
3. **Python 3** and `pip install pyyaml`.
4. **The synthetic dataset in a Supabase project, and a confirmed account on it.** The
   `dataset_*` tables are readable by signed-in users only (row-level security,
   `for select to authenticated`), so the project's public key alone is refused. The dataset
   itself is not in this repository; the
   [data dictionary](../../../VitalContext_%20Dataset/DATA_DICTIONARY.md) describes it and the
   scripts that load it.
5. **`frontend\Secrets.xcconfig`** must exist, copied from `frontend\Secrets.xcconfig.example`
   and filled in. The bridge reads the Supabase host and public key from the same file the app
   uses, and finds it by searching upward from the bridge. Never commit that file.
6. **Migration `backend\migrations\0006_model_usage.sql`** must have been run on the database, or
   `-Push` fails on the unknown `reported_*` columns.

Allow local scripts to run, once per machine:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

Without a Supabase project you can still try the runner. `-Source generator` uses the seeded
generator inside the package in place of the dataset. That exercises the plan, the grouping and
the wording of every case, but the figures are not the dataset's, so they will not match the
answer keys and the run cannot be pushed.

## Every session

```powershell
cd <your clone>\tools\vc-console

$env:VC_SUPABASE_EMAIL    = "you@example.com"
$env:VC_SUPABASE_PASSWORD = "..."

.\run.ps1          # wait for "dataset: signed in OK", then :q out of the chat
```

That leaves the `vc-bridge` window running. Leave it open; `bench.ps1` needs it.

The bridge reads those two variables **once, at startup**. If you set them after starting it,
close the window and rerun `run.ps1` — `bench.ps1` detects that case and says so.

## A run

```powershell
# free dry run: the 24 questions in the database, echo engine, no model calls
.\bench.ps1 -Cases db

# a real pass with the semantic layer, which is the default condition
.\bench.ps1 -Cases db -Engine claude -Model <model id> -Out semantic.json

# the same questions with no semantic layer
.\bench.ps1 -Cases db -Condition baseline -Engine claude -Model <model id> -Out baseline.json

# compare the computed figures against the answer keys
python benchmark\compare.py semantic.json benchmark\VitalContext_Benchmark_Terminal_v1_2.yaml
```

`-Cases db` reads the 24 questions from `benchmark_questions` in Supabase. That table is the
source of truth for the development benchmark: each question is bound to **one** person. With no
`-Cases` argument, `bench.ps1` runs the twelve cases in
`benchmark\VitalContext_Benchmark_Terminal_v1_2.yaml`, and any YAML file with the same layout
works for an experiment of your own.

With no `-Engine` argument the engine is `echo`, so a run costs nothing until you name one. With
no `-Model` argument the engine's own default model is used. The final evaluation used Claude
Opus 5.5.

A real pass calls the model once for every case with the semantic layer, and several times for
every case without it. On the `claude` engine that draws on your subscription; on the `openai`
and `anthropic` engines it is billed per token.

Add `-Push` to upsert the runs into `query_runs`. They land in the `v_benchmark_results` view
automatically, because the view joins on person and question text, so there is no load step. A
push is refused when the run used the generator or a non-default period setting.

## The loop

Order matters.

1. **`.\bench.ps1 -Cases db`** — echo engine. Free, seconds, no model involved.
2. **`compare.py`** — does the deterministic layer compute the figures the answer keys hold?
3. **Fix whichever side is wrong**, then repeat.
4. **Only then** `-Engine claude`, and grade the answers.

Steps 1–3 before step 4 because a disagreement about *figures* makes grading *prose*
meaningless. In the first real evaluation, five apparent model failures were all one
off-by-one window and one mean definition — none of them about the model.

`compare.py` checks figures. It does not grade answers: a question that calls for a decline, a
clarifying reply or a judgment about wording is printed beside its key for a person to score.

## The arms

An arm is one configuration of the evaluation. `-Arm` picks how much of the fact pack the model
is shown, and the other two switches pick the comparisons that have no fact pack at all.

```powershell
.\bench.ps1 -Cases db -Engine claude -Arm A4       -Out a4.json        # the whole fact pack (default)
.\bench.ps1 -Cases db -Engine claude -Arm A3       -Out a3.json        # no baseline, provenance or limitations
.\bench.ps1 -Cases db -Engine claude -Arm A2       -Out a2.json        # daily rows only
.\bench.ps1 -Cases db -Engine claude -Arm DEGRADED -Out degraded.json  # less comparison evidence
.\bench.ps1 -Cases db -Engine claude -Strategy raw -Out raw.json       # the control
.\bench.ps1 -Cases db -Engine claude -Condition baseline -Out base.json
```

| Value | What the model is given |
|---|---|
| `-Arm A4` | The whole fact pack. |
| `-Arm A3` | The primary, comparison, grouping and coverage sections only. |
| `-Arm A2` | Daily rows, which it has to count and average itself, under instructions that allow arithmetic. |
| `-Arm DEGRADED` | The whole pack without the comparison and baseline evidence, and with a lower minimum for a trend. |
| `-Strategy raw` | The layer's plan and data, written out as plain daily observations with no fact pack. |
| `-Condition baseline` | No semantic layer. The model is given a tool that returns daily values and decides for itself what to fetch. |

The values are passed to the console as typed, and it refuses one it does not recognise:
`-Condition` is `semantic` or `baseline`, and `-Strategy` is `raw` or `factPack` with that
capital P.

Every record carries a `config_hash`. Group by it to compare configurations.

## Which cases run

`benchmark\blocked.yaml` lists, **for each condition**, the cases this implementation cannot
express, with the reason. Those are **skipped, not scored zero** — a metric the layer does not
implement is a gap in the implementation, not a wrong answer, and a zero hides that.

As the file stands, of the 24 development questions:

```text
with the semantic layer     17 of 24
without it (baseline)       21 of 24
both                        17
```

**A comparison between the two conditions must be computed over the cases both can run.** The
conditions do not share a runnable set, so the extra baseline cases are diagnostics, not inputs
to a score.

That file is about *this code*, not the benchmark, which is why it is here and not in
`benchmark_questions`. A coverage gap should never look like benchmark content. `blocked.yaml`
is the only authority on blocking, for a database run and a YAML-file run alike; for a
per-person file the bridge strips the `VC003-` prefix, because whether a condition can express
a question does not depend on whose data it is. The file names the benchmark it judges
(`vitalcontext-v1.2`), and a benchmark with any other id is not judged by it. A case the file
judges neither way fails the run rather than defaulting to unblocked.

## Reading the output

`results.json` has one record per case, keyed to match the `query_runs` columns, so a push is
a field mapping rather than a translation. Per record: the resolved plan, the fact pack with
per-section token counts, the model's answer, the deterministic template answer (the control),
the grounding rate, model-reported usage, and per-stage timings. Each record also has a
`status`: `ok`, `refused`, `abstained`, `clarified`, `skipped` or `error`.

The run header records the settings that change an answer: the period settings, the medical
question policy (`guardrail_policy`) and the number of data requests the baseline condition was
allowed (`max_tool_calls`). Two runs that differ in any of these are not comparable.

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
| `The bridge is running but cannot read the dataset` | it started before you set the two variables; close the window and rerun |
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

Three faults in the tooling itself are known and open. `-Push` fails when one batch mixes
answered and declined rows. `compare.py` stops on a figure the pack deliberately withholds. And
`compare.py` treats most counts as matching when they are off by up to two. Each is described,
with the fix, under [What to go after](../../../CONTRIBUTING.md#what-to-go-after) in the
contributor guide.

## What the layer can and cannot express

`blocked.yaml` is the live list, for each condition, of which development questions can run.
This section says what stands behind it. Case ids in brackets name the questions affected.

Not built:

- **Three sleep measurements.** `deep_sleep_minutes`, `rem_sleep_minutes` and
  `sleep_consistency` have no `HealthMetric` case (`SET-12-Q2`). The other thirteen dataset
  measurements do, including `walking_distance` and `vo2_max`, so a question about a cause
  carries all eleven measurements the contract lists for it.
- **Which device recorded what, and when.** The contract's `sourceBreakdown` operation is not
  implemented, and `HealthResult` carries source names with no per-period first-seen dates, so
  neither condition can say when a device changed (`SET-11-Q1`).
- **Intersecting several measurements.** A plan can carry several measurements, but only to
  report each over one pair of periods. The days on which several are all absent at once is a
  different operation (`SET-05-Q1`).
- **The whole record as a comparison window.** "The last 28 days against my full record" plans
  the right 28 days and then compares them with the 28 days before (`SET-07-Q1`).
- **The usual level in a running answer.** The section is built and tested, but the console
  does not fetch the 28-day window it needs (`SET-07-Q2`).
- **Separate sleep sessions within one night.** Both conditions see one daily value
  (`SET-12-Q1`).

One entry in `blocked.yaml` looks out of date. It skips a question about a cause (`SET-10-Q2`)
for the semantic layer, for a reason written before the layer could carry several measurements
in one pack. The package's tests now plan that question's wording, and the entry has not been
judged again since.

Built, with the behaviour to expect:

- **Grouping by a second measurement,** in thirds or at the question's own cut-offs, by day or by
  week, and by the calendar into weekdays against weekends. Other sets of days ("Mondays against
  Fridays") decline with a message naming what is available. A question whose groups need two
  measurements at once ("at least 7 hours of sleep AND at least 30 minutes of exercise") gets a
  clarifying reply offering each reading; its row has status `clarified`, which `compare.py`
  prints and does not score.
- **A named group that is too small.** When one of the groups a question names holds too few
  days to carry a figure, the pack states the group that has one, says how few the other holds,
  and withholds the difference as an explicit null.
- **A night paired with the day before it.** A question that groups a night by the day before
  says so in the pack: "Time asleep on each night is paired with workout time on the day before
  it." Saying it stops the model describing the pairing as same-day.
- **Sleep crosses no cut-off by rounding.** Values are rounded at two decimals of the unit the
  contract reports in, minutes, and not the unit they are carried in, hours, so a 359.9-minute
  night stays under six hours.
- **A medical question is declined with no figures,** even when it describes the person's own
  measurements or also asks for a figure: "What was my HRV last week, and could it be AFib?" gets
  no HRV. The reply says why and names the measurement that could be reported instead, without
  its value. Its row has status `refused`, which `compare.py` prints and does not score.
  `--guardrail report-stated` runs an earlier policy, which reported the figures the person
  described and then declined the judgment. The team reversed that policy on 2026-11-04, and it
  is kept only so that earlier runs can be reproduced.
- **An emergency outranks everything,** alone or joined to any other request, and gets one fixed
  sentence: no figure, no measurement offered. It applies under either medical-question policy.
- **Periods.** Relative phrases, absolute calendar dates, parts of a month, "six months" and the
  whole record all resolve. A phrase the resolver cannot place abstains; it never falls back to a
  default week. A phrase naming a calendar unit means the calendar unit: "last week" is the
  Monday-to-Sunday week before this one, "last month" the calendar month, "last year" the
  calendar year. Counted spans are untouched, so "six months" is 182 days. Which calendar is a
  run setting (`--week-basis`, `--month-basis`, `--year-basis`); **every benchmark run uses the
  default**, and `-Push` refuses a run that does not. See
  [`docs/PeriodBasisSpec.md`](../../../docs/PeriodBasisSpec.md).
- **"Workout" and "exercise".** The resolver maps "workout" and the bare word "exercise" to
  workout time (`workout_duration`), which is distinct from Apple's exercise minutes
  (`exercise_minutes`) and is what the answer keys score.
- **The baseline tool reaches 400 days,** the whole record.
- **The baseline condition may make 12 data requests** before its last call forces an answer
  (`--max-tool-calls` on the console, `:tool-calls` in the chat, recorded in the run header as
  `max_tool_calls`). An earlier limit of 3 was fewer than a question about a cause needs, so
  baseline token and time figures from runs under the two limits are not comparable.
- **Means are the equal-weight mean of daily values** by default, matching the answer keys.
  `NormalizationFlags.dailyWeightedMean` defaults to `true`, and `:weighted` in the interactive
  console flips it if you want to see the difference.
