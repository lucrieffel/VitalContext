# Round 2: what needs a decision from someone else

Questions and action items arising from the round-2 scorecard fixes on
`bryce/round2-console-fixes`, and from a pass over the whole repo on 2026-10-26 once those
fixes were in. Kept here as the work goes in rather than reconstructed at review time, so
nothing I had to guess about gets merged as though it were settled.

Nothing in this file is a complaint about anyone's work. Every item is either a place the
contract does not yet say what to do, a place where two parts of the repo disagree and I had
to pick one to keep going, or something the audit found that is not mine to fix. Anything
that audit found in vc-console or the semantic layer and that produced a wrong answer or a
crash is **fixed on this branch**; what is left here is the app, the database, and questions
for the contract. Every claim is checked against the code rather than inferred, and carries a
file and a line so it can be disagreed with on the evidence.

**Ordered by priority, worst first** — 🔴 blocks a benchmark question ·
🟡 affects results but not blocking · ⚪️ tidy-up · ✅ done.
Item numbers are the ones they were given as they were written, and have deliberately NOT
been resequenced: they are referenced in commit messages and in conversation, so 11b and 6b
stay 11b and 6b wherever they now sit.

### Your items, if you are looking for your own

| Owner | 🔴 | 🟡 | ⚪️ | ✅ |
|---|---|---|---|---|
| Luc | 17, 19, 18, 11c, 11b, 13 | 20 | 14, 21 | 11, 12 |
| Database | 22 | — | — | — |
| Minh | 1, 2 | 3, 4, 5, 6, 6b, 8b, 8c, 24 | 7, 8 | — |
| Minh / team | — | 9, 10 | — | — |
| Team | — | 10b, 23 | 25, 26 | — |
| Frank | — | — | 16 | 15 |

---

## 🔴 Blocking a benchmark question

Ordered by how much is actually broken, not by item number. The first two break something
that runs today; the last two block a question but break nothing.

### 🔴 17. [Luc] The app answers every grouped question with the wrong thing

This is the most serious item in this file, and it is new because the layer moved, not because
anything in the app broke.

`PipelineRunner.swift:83-91` resolves the question and then queries **exactly two** things: the
primary window and the comparison window. The resolver now also produces:

- `plan.stratifyBy` — a grouped question ("how did my sleep differ between the thirds of weeks
  I exercised most and least") needs the SECOND measurement's daily series
- `plan.metrics` with several entries — a cause or stated-measurement question needs each
  measurement over both periods

Neither is fetched. The pack is then built with `grouping: nil` and `measurements: []`, so
before this branch it fell through to the ordinary primary section and the app answered a
grouped question **with one overall average over the whole window** — no groups, no mention
that the question had not been answered.

I fixed the layer half: `FactPackBuilder.groupedSections` no longer returns nil for a grouped
plan with no grouping series. It now emits the stratification section saying *"The days were not
split into thirds, because too few days have both X and Y"*, so the app's answer is at least
honest about what it did not do. **It is still not an answer to the question**, and that part is
yours: the app has to query `plan.stratifyBy.metric` over the primary window (with
`spec.lagDays` applied to the start) and pass it as `grouping:`, and loop `plan.metrics` for the
several-measurement case. `ConsolePipeline.runSemantic` (`tools/vc-console/Sources/VCConsole/Pipeline.swift:109-156`)
is the working version — about 30 lines, and it is deliberately written to mirror yours.

### 🔴 22. [Database] Migration 0005 cannot complete

`backend/migrations/0005_benchmark_runs.sql:124` ends with:

```sql
join public.benchmark_questions q on q.id = r.benchmark_id;
```

`supabase/migrations/20260929_benchmark_eval.sql:16-19` does `drop table if exists
public.benchmark_questions cascade` and recreates it with `question_id text primary key` — there
is **no `id` column any more**. So `create or replace view public.benchmark_summary` fails with
"column q.id does not exist", and that view does not exist in the live database. If the file is
run as one transaction, none of 0005's `alter table ... add column` statements landed either,
and `0006_model_usage.sql` selects several of those columns (`reported_output_tokens`,
`model_calls`, `reported_api_ms`). 0006's own join is correct — it joins on
`person_id + question_norm`, the same join the team's view uses.

Two related things while I was in there:

- **`condition_summary.accuracy` has been NULL for every row ever written.** `0003_views.sql:10`
  computes `avg((is_correct)::int)`, and **nothing in the repo writes `is_correct`** — not the
  app, not the console, not the bridge. I grepped all three.
- **There are two migration directories with no shared ordering**: `backend/migrations/`
  (0001–0006) and `supabase/migrations/` (dated). The dated file drops and rebuilds a table the
  numbered ones depend on, so which was applied when is not recoverable from the filenames.

### 🔴 19. [Luc] A2 on device is still on the wrong instructions (extends item 11c)

Item 11c said A2's results were invalid because the arm was given the fact-pack instructions,
which say *"never compute, estimate, or infer values yourself"*, while A2 exists precisely to
make the model count daily rows. I fixed that **in the console only** —
`InferenceInstructions.text(for:)` exists and `ClaudeBridgeEngine` uses it.

`FoundationModelsEngine` does not. Lines 43 and 64 both read `InferenceInstructions.text`
unconditionally, so an A2 run on device still gets the semantic text. My note said this was
fixed; it is fixed for console rows and not for device rows, and I should have been clearer.
The change is to thread the arm into the engine and call `text(for:)`.

### 🔴 18. [Luc] "across my full record" abstains in the app and answers in the console

`HealthDataSource.recordExtent()` has a protocol default of `nil` (`Protocols.swift:23`), and
the **only** implementation in the repo is the console's (`BridgeDatasetSource.swift:76`). The
app's sources do not override it, and `PipelineRunner.swift:83` calls the three-argument
`resolve(question:now:priorContext:)`, which passes no `recordStart` at all.

So every "whole record" question throws `recordExtentUnknown` on device and abstains. That is
the SAFE failure — it was designed to abstain rather than answer about some other window — but
it means the app and the console give different answers to the same question, which makes any
comparison between an app run and a console run unsound for those cases. Implementing it on
`SupabaseDatasetSource` is a `dataset_person` read of `record_start`/`record_days`, which the
bridge already does.

### 🔴 11c. [Luc] A2's results are not valid, and were not before this branch either

This is the one worth reading twice.

`spec/README.md`: "**A2 has its own instructions**, which let it count and average its rows.
The other arms' instructions forbid arithmetic, because every figure is already computed."

The repo had **no daily instruction text at all**. A2 was sent the fact-pack instructions, whose
first lines were:

> You are given precomputed statistics in the context. Use ONLY those numbers. Never compute,
> estimate, or infer values yourself; everything you need is already provided.

A2 is the arm that is handed daily rows and has to count and average them. It was being told not
to do the one thing it exists to measure, in round 1 and in round 2.

`narrator_daily.txt` is now wired to the daily representation, so this is fixed going forward —
but **any A2 figure already collected measures an arm under the wrong instructions** and should
not be compared with the others. Flagging to whoever owns the results, not just to Minh.

### 🔴 11b. [Luc] A cause question carries 9 of the 11 measurements it should

The contract's `cause_list` is eleven measurements. Two of them have no `HealthMetric` case:

- `walking_distance` — named explicitly in the scorecard's row 50 ("report which other
  measures changed (steps, walking, workouts, active energy, heart rate)")
- `vo2_max` — in `cause_list`, and in Frank's expected keys for the cause question

Both are in the dataset, with ranges already in `validate_dataset.py`. Promoting them is
append-only in the package and about ten lines.

**Why it is yours as much as mine:** adding a `HealthMetric` case breaks
`SupabaseDatasetSource.variableID`, which is an exhaustive switch with no `default` — exactly
how `workoutDuration` broke the console's copy. So the two halves have to land together or your
build stops compiling. Say when, and I will do the package and console side in one commit for
you to add the app's two lines to.

Until then a cause question answers over nine measurements and does not say that two are
missing, which is the one place this branch is knowingly incomplete rather than deliberately
narrow.

### 🔴 13. [Luc] Does the TestFlight build on Frank's phone have the date fixes?

Scorecard row 56: the phone's tool returned **92 days for a 90-day request**. Either the build
predates your fix or the fix did not cover it. Row 45 asks the same about the bedtime update.
Neither is checkable from this side.

### 🔴 1. [Minh] `StratificationSpec.buckets` is pinned to 3, but four questions name two cut-offs

`spec/fact_pack.schema.json` has `"buckets": {"type": "integer", "const": 3}` — terciles only.
Four of the ten round-2 questions give their own two cut-offs instead:

- *"less than 6 hours of sleep against at least 7 hours"* (SET-03-Q1)
- *"at least 30 minutes of recorded exercise against no recorded exercise"* (SET-03-Q2)
- *"at least 8,000 recorded steps compared with fewer than 4,000"* (SET-04-Q1)
- *"sleep began after 5 a.m. versus before 2 a.m."* (SET-01-Q2)

and SET-04-Q2 needs **two conditions at once** (at least 7 hours of sleep *and* at least 30
minutes of exercise, against under 6 hours *and* under 15 minutes), which is a third shape again.

Terciles cannot express any of these. The scorecard's row 45 and row 47 both say *"add groups at
the question's own cut-offs… the spec only splits into thirds"*, assigned to Minh and Bryce
jointly, and I could find no cut-off or threshold rule anywhere in `spec/` — the only
`threshold` hits in `context_routing_rules.json` are coverage thresholds.

**The cut-offs are not dividing lines.** This is the part worth your attention. Every one of
those questions names **two bands with a gap between them**:

| question | lower band | gap — belongs to neither | upper band |
|---|---|---|---|
| SET-03-Q1 | under 6 hours | 6h to 7h | 7 hours or more |
| SET-04-Q1 | under 4,000 steps | 4,000 to 8,000 | 8,000 or more |
| SET-03-Q2 | no recorded exercise (exactly 0) | 1 to 29 minutes | 30 minutes or more |

A night of six and a half hours is evidence about neither group. My first implementation treated
the cut-offs as thresholds that partition the range, which silently produced a **third group the
question never asked about** and would have reported it as though it had. Caught by writing the
test for the gap case, which my earlier test had avoided by accident.

**What I built, pending your ruling:** named bands — each group is an explicit range, inclusive
below and exclusive above so two bands cannot both claim a value. Periods in no band are counted
and stated, not moved to the nearest group. It reuses the tercile key vocabulary exactly, so
nothing new enters the closed qualifier list: `bucket1` is the lower group, `bucket2` the upper,
`delta` is `bucket2 - bucket1`, and `bucketN.min`/`.max` carry each group's observed edges. The
per-group floor of 5 still applies; the 15-period floor does not, since the question asked about
two specific bands rather than about the shape of the distribution.

**Needed from you:** relax `buckets` to `2` or `3`, or tell me the form you want instead. Also
whether the conjunction shape (SET-04-Q2 — at least 7 hours of sleep *and* at least 30 minutes of
exercise) is in scope, or should stay unsupported.

### 🔴 2. [Minh] Weekday/weekend grouping is not expressible as `stratifiedCompare`

`blocked.yaml` skips four cases for *"weekday/weekend grouping needs stratifiedCompare"*. But
`StratificationSpec` is terciles **of a second measurement**, and weekday/weekend is a
calendar-categorical split with no second measurement at all. Two different grouping kinds are
sharing one section name.

**Needed from you:** either a separate operation/spec shape for a categorical split, or a
decision that those cases stay out of scope.

---

## 🟡 Affects results, not blocking

In the order they were written, so sequences that read as one argument stay together.

### 🟡 3. [Minh] No day-grain wording for the below-floor case

The only below-floor example is week grain:

> "The weeks were not split into thirds, because too few weeks have workout time recorded on
> every day and time asleep data."

That names the complete-weeks condition, which by CTX-42 does not exist at day grain (*"at day
grain a day is grouped when both measurements have a value"*). So the sentence cannot be reused.

**What I did:** mirrored the day-grain *primary* sentence instead — "…because too few days have
both resting heart rate and steps." Marked in `FactPackBuilder+Grouped.swift`.

### 🟡 4. [Minh] A week only partly inside the window

CTX-42 says a period is grouped only when the grouping measurement has a value on *"every day
of it"*. All nine reference packs run 182 days and align to whole weeks, so none exercises a
week that is half outside the window.

**What I did:** judged a partial week against the days it actually has inside the window, so a
window starting mid-week keeps its first period rather than silently dropping those days.
Written down in `GroupedPeriods.swift` rather than left implicit.

### 🟡 5. [Minh] `n_periods_thin` is self-contradictory

`context_routing_rules.json` (CTX-42, `thin_periods`): *"a left-out period is **not** counted
again"*.
`display_conventions.yaml:99`: *"under stratifiedCompare each metric is counted separately,
**excluded periods included**"*.

Also one says per-metric while the emit list gives a single `<target>.n_periods_thin`. No
reference pack emits the key, so there is no tiebreaker. I have not implemented it.

### 🟡 6. [Minh] The emit lists omit keys the reference packs actually carry

`stratifiedCompare.emit.limitations` lists only `n_periods_excluded` and `n_periods_thin`, but
`stratified_insufficient_short_record.json` emits `sleep_duration.n_days_record` and
`.n_days_before_record`, and `compare_cause_one_measurement.json` emits `heart_rate.n_days_partial`.

Either the emit lists are operation-specific and each guard adds its own mirrors (which is what
I have assumed), or they are closed lists and the examples are invalid. The spec does not say.

### 🟡 6b. [Minh] No wording exists for the two sentences a band answer needs

Because the contract has no band mode, it has no sentence for either of these, and I had to
write them:

- **the group labels.** Terciles get "Lowest third", "Middle third", "Highest third" from the
  reference packs. For named bands I use "Lower group" and "Upper group". The question's own
  words would read far better — "Nights under 6 hours, …" — but inventing that phrasing from
  the question text is not something I want to do unilaterally.
- **the periods in the gap.** "`N` days fell outside both groups and were left out." Stated in
  limitations, separately from the data-gap sentence, because having no data and being outside
  the bands the question named are different facts.

### 🟡 8b. [Minh] Calendar periods are approximated as trailing windows

The contract distinguishes two kinds of period and this resolver only implements one:

| phrase | contract | this resolver |
|---|---|---|
| "last week" | `calendarWeek: -1` — Monday to Sunday of the previous week | trailing 7 days |
| "this week" | `calendarWeek: 0` — Monday to now | trailing 7 days |
| "last month" | `calendarMonth: -1` — the whole previous month | trailing 30 days |
| "this month" | `calendarMonth: 0`, partial | trailing 30 days |
| "the month before" | `calendarMonth: -2` | not recognised |

So "how did I sleep last week", asked on Sunday 20 September, answers about 14-20 September
rather than 7-13 September. **This is pre-existing** — it is how the resolver has always
behaved — but it is now the only remaining place where a period is quietly answered as
something other than what the contract says, since the silent seven-day default is gone.

Implementing them is not hard (`calendar.dateInterval(of: .weekOfYear ...)`) but it changes
the answer to every question using those phrases, so it is a decision rather than a fix. Three
of the four relative phrases in the per-person benchmark files say "last week" or "last month".

### 🟡 8c. [Minh] A relative phrase older than about thirteen months is unreachable

`mostRecent(month:day:onOrBefore:)` looks back one year only, so a calendar date more than
~13 months before the reference day resolves to the wrong year or not at all. Out of scope for
this dataset (400 days of record) and noted in the source.

### 🟡 9. [Minh / team] The contract's measure names differ from the app's for five of eleven metrics

`display_conventions.yaml` → `measurement_labels` is the contract's prose vocabulary. The
registry's `displayName` is the app's UI name. They disagree:

| metric | registry `displayName` | contract label |
|---|---|---|
| `sleep_duration` | Sleep duration | **time asleep** |
| `exercise_minutes` | Exercise time | **exercise minutes** |
| `sleep_onset_time` | Sleep onset time | **bedtime** |
| `hrv_sdnn` | Heart rate variability (SDNN) | **heart rate variability** |
| `respiratory_rate` | Respiratory rate | **breathing rate** |

The new grouped section uses the contract's wording, because it had the reference packs to match
against. **Every other section still builds its prose from `displayName`**, so an existing pack
says "Sleep duration" where the contract says "time asleep".

**Needed:** a decision. Sweeping the rest is a one-line change per section but it alters the
model-facing text of every question in A3 and A4, which is a deliberate change to the arms
rather than a tidy-up. I have not done it.

### 🟡 10. [Minh / team] The provenance section fires where the contract's examples do not

Ours emits "Recorded by Watch." whenever a result carries any source name. All nine reference
packs have `provenance: notTriggered`. The trigger is presumably narrower in the contract —
more than one source, or a device change. Pre-existing and affects every operation, not just
grouping.

### 🟡 10b. [Team] Week-grain grouping cannot succeed on the synthetic source

`SyntheticSource` drops a non-wear day every ninth day by design, so almost no week has the
grouping measurement recorded on *every* one of its days. The completeness rule (CTX-42) then
leaves nearly all of them out and the answer is correctly `insufficientData`.

That is not a defect in either the source or the rule. But anything sweeping a week-grain
grouping question over synthetic data will see nothing but below-floor packs, which reads as a
broken feature rather than as a property of the fixture. Real data is far cleaner: the
contract's own week-grain example groups 23 of 26 weeks.

Pinned by a test, so it is stated rather than rediscovered as a mystery.

### 🟡 20. [Luc] The app's fact pack is pinned to the real clock and the host calendar

`makeContextBuilder(.factPack)` builds `LayerConfig(representation: .full, referenceDate: Date())`
(`ContextBuilders.swift:141`), and `FactPackBuilder`'s calendar defaults to `.current`. Against a
dataset fixed at 2026-09-20 in America/Los_Angeles, that renders every window's dates in the
device's zone and prices the pack against today's date. The console passes
`settings.resolveNow` and `ReferenceClock.calendar` for exactly this reason. The comment two
lines above already says individual callers should construct `FactPackContextBuilder` with their
own config, so this may just be the app taking the convenience path.

### 🟡 23. [Team] Console-pushed rows are mostly blank in `v_benchmark_results`

The view selects eleven flat columns from `query_runs`: `metric`, `answer_value`,
`answer_direction`, `result_summary`, `result_unit`, `coverage_observed`, `coverage_expected`,
`coverage_missing`, `prompt_tokens`, `completion_tokens`, `total_tokens`
(`20260929_benchmark_eval.sql:140-158`).

The console writes none of them. `BenchmarkRunner.record()` writes the same facts as **nested
JSON** — `query_plan`, `health_result`, `structured_answer` — and `push_runs` upserts the record
through unchanged, so a pushed run appears in the view with its `answer_text` and `expected_answer`
side by side and every flat field null. The data is in the row, under a different shape.

I have not flattened them, because which shape the team wants is the team's call: either the
console flattens on push, or the view reads the JSON (`r.structured_answer->>'value'`). Say
which and it is a short change either way.

Also: `push_runs` strips `status` (the column does not exist), and an **abstained** run then
looks like an answered one — its `answer_text` is the abstain message and it carries no
`error_type`. An errored run is still identifiable by `error_type`. Fixing that needs somewhere
to put it, which is a schema decision rather than a bug I can fix alone.

### 🟡 24. [Minh] Four more contract disagreements the code has to pick a side on

Each of these is a place where the code and `spec/` do not agree. I kept the code as it is and
flagged it in the source; none is a guess about what you meant.

| | Where | The disagreement |
|---|---|---|
| Qualifiers outside the closed list | `FactPackBuilder.swift` (zero-vs-missing), `+Several.swift` | `recorded_zero_days`, `recorded_positive_days`, `missing_days` and `as_described` are emitted and are not in `display_conventions`' qualifier list, so a pack that answers SET-11-Q2 or a stated-measurement question fails its own schema. Items 7 and 6 cover two of these; the zero/missing three are new. |
| Enum raw values | `FactPack.swift`, `Query.swift` | `SectionStatus.dropped` against the schema's `droppedForBudget`; `PlanOperation.comparison` against `compare`; the schema has `notInRepresentation` and we have no case for it. A consumer validating our JSON against `fact_pack.schema.json` rejects it. |
| `metrics_allowed` | `fact_pack.schema.json` | The cause pack emits nine metric ids in one pack; the schema's `metrics_allowed` for that question class does not admit them all. |
| The sleep unit on the wire | `HealthResult.unit` | The pipeline carries sleep in **hours** and the contract's canonical unit is minutes. The pack canonicalises before emitting, so the pack is right — but `result_unit` reaches `query_runs` and the view as `"hr"`, beside figures in minutes. |

---

## ⚪️ Tidy-up

### ⚪️ 7. [Minh] `as_described` is missing from the closed qualifier list

`display_conventions.yaml:37-39` says the qualifier list is closed and that the schema carries
the same list, and that *"the two must not drift."* They have: `as_described` is in the schema's
`values` regex and in four example packs, but absent from both the schema's `x-qualifiers` array
and the conventions' own list.

### ⚪️ 8. [Minh] `below_threshold_behaviour` asks for a value nothing can emit

`cross_metric_relation` says *"Status insufficientData with `n_periods` and the smallest bucket
size"*, but there is no qualifier for a bucket size on an ungrouped pack, and both
insufficient-data reference packs carry `"values": {}` in their stratification section.

### ⚪️ 14. [Luc] My changes do not break your build — but they do change what the app ANSWERS

`QueryPlan` gained five optional fields and a new `PlanOperation` case, and
`FactSection.values` became `[String: Double?]`. I checked the app:

- it reads `plan.operation.rawValue` only, and has **no exhaustive switch** over `PlanOperation`
- it never references `FactPack`, `FactSection`, `allValues` or any pack type

So nothing needs changing for it to **compile**. I originally wrote "nothing needs changing on
your side", and that was too strong: it is true of the build and false of the behaviour. The app
now resolves grouped and several-measurement plans and then cannot fetch what they ask for —
see item 17, which is now the first item in this file and the most serious thing in it. If
you later read pack values, use `FactPack.statedValues` (the subset that carries a number)
rather than `allValues`, which now includes keys the pack deliberately left blank.

### ⚪️ 16. [Frank] Figures typed as text in the key files

42 of the eval-2 expected values are strings rather than numbers, including `'254.7,'` with a
trailing comma from a copied table cell, and 5 are still `null`. `compare.py` now parses and
reports these rather than raising on them, so they are visible in the output — but they are
worth fixing at source.

### ⚪️ 21. [Luc] The Inspector measures the pack against 4,096 tokens, not 1,113

`ModelLimits.contextWindowTokens` is 4,096 (`VitalContext/App/Utils/ModelLimits.swift:8`), and
the package's own `OnDeviceModel.defaultContextBudget` is **1,200** with a measured ceiling well
below the window. A pack that the Inspector shows as comfortably inside the window can still not
fit on device. See item 12, in the done tier at the end, for the measured figure.

### ⚪️ 25. [Team] Dead code and switches that cannot be reached

Not bugs, but each one is a thing a reader will assume is live:

- **The baseline section is unreachable from every production caller.** `FactPackBuilder.build`
  takes a `baseline:` window, and `FactPackContextBuilder` (the only path the app uses) cannot
  pass one — the `ContextBuilder` protocol has no parameter for it, which its own doc comment
  says. So A4 and A3 differ by provenance and limitations only, not by the baseline, and
  SET-07-Q2 is blocked for exactly this reason (see `blocked.yaml`).
- `PackIntent.forOperation` and `LayerConfig.allows(.stratification)` are never called.
- `tokenBudgetOverride` is always set by the console (`Settings.tokenBudget`), so the contract's
  per-intent ceilings never apply to a console run — including the relationship budget that
  `PackIntent.forOperation` exists to grant.
- `LayerConfig.ablation` and `rendering` are never varied by any runner; `degradedContext` was
  unsettable until this branch.
- `MetricRegistry.aliases` is dead, and now contradicts the resolver on "workout"/"exercise".
- `/answer_key` in the bridge is called by nothing (`compare.py` reads the YAML directly), and
  `blocked_conditions`, `case_ids`, `record_days` and `BenchmarkCase.metrics` are plumbed and
  unread.

### ⚪️ 26. [Team] Test gaps worth knowing about

Four tests are named for behaviour they do not check, which is worse than no test because the
name reads as coverage:

- `theGroupedPackGetsTheWiderRelationshipBudget` — asserts the budget constant, not that a
  grouped pack is built with it (it is not; see item 25).
- `aGroupOfFewerThanFiveDoesNotGroup` — passes because the window is below the 15-period floor,
  so the per-bucket floor it names is never reached.
- `theNarratorInstructionsForbidArithmeticAndTheDailyOnesDoNot` — checks the two texts differ,
  not which one any arm is given (item 19 is why that matters).
- `aPlanWithNoGroupingSeriesDoesNotInventGroups` — **asserted the opposite of its own comment**
  and so pinned the bug in item 17. Fixed and renamed on this branch.

---

## ✅ Done — but read before re-running

Closed on this branch. They are here because each one changes what a re-run should expect.

### ✅ 11. [Luc] The instruction files are loaded — and this closes your three entries too

Three scorecard rows asked you to "load Minh's baseline instructions (`baseline_tool.txt`) in
place of the old short text". **Nothing needs doing on the app side.**
`InferenceInstructions.baselineText` now IS `baseline_tool.txt`, embedded from the file, and
`FoundationModelsEngine` already reads that constant — so the on-device tool arm runs the
contract's text with no change from you. Please rebuild and confirm.

Two things to know about it:

- The texts are generated into Swift by `tools/generate-instructions.py` rather than bundled
  as a resource, because `InferenceInstructions.text` is read at three non-throwing
  `LanguageModelSession` call sites that cannot fail today and `Bundle.module` would add a
  failure mode at each. A test hashes the files on disk and compares, so a stale copy fails the
  suite instead of reaching a scored run.
- Everything is normalised to LF first. The contract says "UTF-8, LF line endings, sent byte for
  byte" and records a sha256 per file; on Windows git's autocrlf gives the working tree CRLF, so
  the bytes on disk hash to something else entirely. Embedding them as found would have sent the
  model CRLF text and produced different embedded text on your Mac than on mine.

### ✅ 12. [Luc] The on-device token ceiling has moved — please read before re-running

`spec/instructions/*.txt` are ~2,700 tokens each. The Swift strings they replace are ~124 and
~292. `OnDeviceModel.reservedForInstructions` is **120**, so loading the real text drops
`maximumContextTokens` from **3,646 to roughly 1,066**.

The contract's own largest pack ceiling is 650, so nothing overflows — but that ceiling is a
number the study reports, and it affects the on-device arms (C1 and C3) far more than the
console ones. Done: `OnDeviceModel.reservedForInstructions` is 2,653 and the ceiling is now about 1,113, with a test that fails if the two drift. Nothing overflows, but the on-device arms have a fifth of the headroom they appeared to, and the ceiling is a figure the study reports.

### ✅ 15. [Frank] `compare.py` now matches the eval-2 expected keys — one thing still to check

Of 81 distinct `expected_values` keys in the VC-003 eval-2 file, exactly one
(`workout_duration.n_days_in_period`) is a name the fact pack emits. The rest are bespoke per
question — `resting_heart_rate.short_sleep_mean_bpm`, `sleep_duration.after_5am_mean_minutes`,
`resting_heart_rate.well_rested_active_mean_bpm` — and match neither the contract's `bucket1`
vocabulary nor each other.

That is not a defect in the keys; they describe exactly what each question asks. But it means
`compare.py` prints 80 yellow "not emitted" lines per case however well the models do.

**Nothing needed from you, and it is done.** compare.py now maps your key names to the ones
the pack emits, keyed on each case's `capability` tag, so the grouped and several-measurement
questions are auto-checkable without you renaming anything.

**One thing to confirm, though:** that tag is in the eval-2 files you sent, and **no YAML
checked into the repo carries one** — not the terminal file and not either per-person file. So
the alias table is inert against anything in the repo and only takes effect on your files. If
the tag is not in the copies you actually run, the mapping does nothing and you will see the 80
"not emitted" lines again. Worth a quick grep for `capability:` before the next pass.

Two things it handles that are worth knowing. The pack keys a group's SIZE on the target
metric while your keys often key it on the grouping metric, so some aliases change the metric
as well as the qualifier. And some differences run the other way round: the pack's delta is
always the upper group minus the lower, while `delta_short_minus_long_bpm` is the lower minus
the upper — those carry a sign flip, and the output says so when it applies one, because
getting it wrong would turn a correct answer into a failing one with the right magnitude.

Also note `compare.py` now reports three things separately instead of lumping them: values that
mismatched, values the pack did not emit, and values that have **no pack to compare against at
all** (the baseline arm builds none). A C1/C2 run no longer reads as a total failure for a
structural reason.

---


---

## Decisions I made that someone should ratify

Each of these is written into the source at the point it applies, so none of them is hiding.

| Decision | Where | Ratifier |
|---|---|---|
| Named bands reuse the tercile key vocabulary | `Stratification.swift` | Minh |
| Bands do not partition: a period in the gap is left out, not reassigned | `Stratification.swift` | Minh |
| "Lower group" / "Upper group" as band labels | `FactPackBuilder+Grouped.swift` | Minh |
| "N days fell outside both groups and were left out." | `FactPackBuilder+Grouped.swift` | Minh |
| A partial week is judged against its in-window days | `GroupedPeriods.swift` | Minh |
| Day-grain below-floor wording mirrors the primary sentence | `FactPackBuilder+Grouped.swift` | Minh |
| Only the grouped section uses the contract's measure labels | `MetricID.swift` | Minh / team |
| `"workout"` resolves to workout time; bare `"exercise"` left on exercise minutes | `BaselineSemanticResolver.swift` | Frank / Minh |
| Schema bumped to 1.1.0 as additive, so 1.0.0 runs stay comparable | `Query.swift` | team |
| An unresolvable period declines rather than defaulting to 7 days | `BaselineSemanticResolver.swift` | team |
| A medical question that STATES its measurements is answered with them plus the refusal sentence, rather than refused outright | `BaselineSemanticResolver+Several.swift` | Minh / team |
| For a stated-measurement question, the period and the measurements come from the statement clause only, not the whole question | `BaselineSemanticResolver+Several.swift` | Minh |
| Breathing rate counts in days, not nights (the contract's `sleep_metrics` is the six `sleep_*` ids) | `MetricID.swift` | Minh |
| "last year" deliberately NOT a recognised phrase (ambiguous, and it swallows longer phrases) | `BaselineSemanticResolver+Periods.swift` | Minh |
| The record's extent comes from the data source, not the clock | `Protocols.swift` | team |
| A grouped or several-measurement pack's limitations section is REQUIRED, not ablatable, so the refusal survives A3 and A2 | `FactPackBuilder.swift` | Minh |
| `declines` on the plan decides the refusal sentence, rather than inferring it from `described` | `Query.swift` | Minh |
| No `delta_pct` for a bedtime: a percentage of a time of day has no zero to be a proportion of | `FactPackBuilder.swift` | Minh |
| Three or more named bands are "groups", never "thirds", and are numbered rather than ranked | `FactPackBuilder+Grouped.swift` | Minh |
| `blocked.yaml` is the only authority on skipping, for a Supabase run and a YAML run alike, with the person prefix stripped | `blocked.yaml`, `vc_bridge.py` | Frank / team |
| A baseline run records no pack configuration and no `config_hash`, rather than the semantic arm's | `BenchmarkRunner.swift` | team |
