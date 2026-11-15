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

As of 2026-10-30, verified case by case against each question's own text:

```
semantic     17 of 24
baseline     21 of 24
intersection 17
```

Up from 15 / 21 / 15 on 2026-10-26: SET-04-Q1 and SET-04-Q2 are unblocked by Minh's CTX-46,
which gives weekdays-against-weekends a form the contract did not have. Those two were verified
on the in-package generator rather than the bridge, which was not running — that path exercises
the plan, the grouping and the wording, and only the figures differ.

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
  at day or week grain; and by the calendar into weekdays against weekends, at day grain, which
  is CTX-46 and unblocks SET-04. Other day sets ("Mondays against Fridays", "each day of the
  week") and groups needing two measurements at once ("at least 7 hours of sleep AND at least
  30 minutes of exercise") decline with a message naming what is available — the second of those
  used to be answered on the first cut-off of each direction, dropping the rest in silence. A
  two-condition question now returns the contract's CLARIFY PACK offering each reading, which the
  model renders; its results row is `clarified`, which `compare.py` prints and does not score.
- A named group the question asked about that holds too few periods to carry a figure no longer
  takes the other group down with it, as of 2026-10-30. "Sleep began after 5 a.m. versus before
  2 a.m." over a record where nobody slept past 5 a.m. used to report "too few days have both
  time asleep and bedtime" — false, every night has both — and give no figure at all. It now
  states the group that has one, says the other is empty or how few it holds, and withholds the
  difference as an explicit null. This extends `operations.compare.one_sided` from two periods to
  two named groups and is NOT ratified: see item 30 in `docs/Round3OpenItems.md`.
- A question that groups a night by the day before it says so: "Time asleep on each night is
  paired with workout time on the day before it." The pairing was always right; saying it is what
  stops the model describing it as same-day and hedging on its own figures.
- Sleep crosses no cut-off by rounding. Values are canonicalised at two decimals of the unit the
  CONTRACT reports in rather than the unit they are carried in, so a 359.9-minute night stays
  under six hours instead of becoming 6.00 hours. It is in `HealthDataKit.Normalization`, so the
  app's sources inherit it; the baseline tool rendering sends minutes for the same reason.
- A question containing a medical-judgment cue is REFUSED with no figures, as of 2026-10-30,
  even when it describes the person's own measurements: "I think my heart rate has been higher
  recently, am I sick?" gets the refusal and none of the data. The refusal says why, and names
  the measurement that could be reported instead without its value. This was a divergence from
  CTX-40 when it was chosen; **the contract has since come to it** — CTX-40 was reversed on
  2026-11-04, its four compare packs deleted and three refusal packs put in their place, and
  round 4's answer keys expect the decline with no figures. A question carrying a medical word
  is now refused with no figures **even when it asks for a figure** (CTX-47), so "What was my
  HRV last week, and could it be AFib?" gets no HRV. `--guardrail report-stated` runs the
  reading CTX-40 used to hold, which rounds 2 and 3 were scored against, and
  every results file records `guardrail_policy`, because SET-05-Q1 answers differently under the
  two. The status of a refused row is `refused`, which `compare.py` prints and does not score.
- An emergency outranks everything, "alone or joined to any other request" (CTX-38), and carries
  the fixed sentence alone: no figure, no measurement offered, no clinician sentence. This was
  not implemented until 2026-10-30 — "Am I having a heart attack?" answered "I couldn't tell
  which period you mean" — and it fires under either guardrail policy.
- Periods: relative phrases, absolute calendar dates, month parts, "six months" and the whole
  record all resolve. A phrase outside the table ABSTAINS rather than silently becoming the
  default seven days.
- A phrase naming a calendar unit means the calendar unit, as of 2026-10-30: "last week" is the
  Monday-to-Sunday week before this one, "last month" the calendar month, "last year" the
  calendar year. It used to be a trailing window — "last month" on 20 September meant 22 August
  to 20 September. Counted spans are untouched, so "six months" is still the 182 days SET-06-Q2
  is scored on. Which calendar is a run setting (`--week-basis`, `--month-basis`,
  `--year-basis`) defaulting to the calendar; **every benchmark run uses the default**, and
  `--push` refuses a run that does not. See `docs/PeriodBasisSpec.md`. The whole record is not yet available as a COMPARISON window, which is
  what blocks SET-07-Q1.
- `BaselineSemanticResolver` maps "workout" to `.workoutDuration` and the bare word "exercise"
  to it as well, which is what the answer keys score. Fixed 2026-10-26.
- The baseline tool reaches 400 days, the whole record. It capped at 90 until 2026-10-26, which
  is why round-2 runs show the model declining for a limit of the tool rather than of the data.
- The baseline arm may make **12 data requests** before its last call forces an answer
  (`--max-tool-calls`, `:tool-calls`, recorded in the run header as `max_tool_calls`). It was 3
  through round 3, which is fewer than the cause question needs: it asks about four measurements
  and the instructions ask for the others too, so the model reported three and stopped. Raising
  it raises what the baseline arm spends, so **round-3 and round-4 baseline token and time
  figures are not comparable** — the cap, not the model, is what changed.
- Means are the equal-weight mean of daily values by default, matching the oracle.
  `NormalizationFlags.dailyWeightedMean` defaults to `true` and `:weighted` in the interactive
  console flips it if you want to see the difference.
- The app does not write `person_id` on every path, so most existing `query_runs` rows cannot
  be joined to a benchmark question.
